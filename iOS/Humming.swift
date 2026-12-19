#if os(iOS)
import SwiftUI
import Foundation
import AVFoundation
import Accelerate
import Synchronization
import Observation

// One writer, one reader. Samples behind the published index never change.
// A new tape is allocated for each take, so late callbacks cannot overwrite a new take.
private nonisolated final class HumTape: @unchecked Sendable {
    let rate: Double
    let capacity: Int
    let pcm: UnsafeMutablePointer<Float>
    let published = Atomic<Int>(0)

    init(_ rate: Double) {
        self.rate = rate
        capacity = Int(rate * 60)
        pcm = .allocate(capacity: capacity)
        pcm.initialize(repeating: 0, count: capacity)
    }

    deinit {
        pcm.deinitialize(count: capacity)
        pcm.deallocate()
    }

    // Built outside MainActor isolation so the audio callback never hops to the UI.
    func callback() -> AVAudioNodeTapBlock {
        { [self] buffer, _ in
            guard let source = buffer.floatChannelData?[0] else { return }
            let start = published.load(ordering: .relaxed)
            let n = min(capacity - start, Int(buffer.frameLength))
            guard n > 0 else { return }
            pcm.advanced(by: start).update(from: source, count: n)
            published.store(start + n, ordering: .releasing)
        }
    }
}

private nonisolated struct HumPoint: Codable, Sendable {
    let time: Double
    let midi: Double
    let confidence: Double
    let rms: Double
    let onset: Bool
}

private nonisolated struct HumTempo: Codable, Sendable {
    let time: Double
    let bpm: Int
}

private nonisolated struct HumMap: Codable, Sendable {
    var frames: [HumPoint] = []
    var tempo: [HumTempo] = []
    var hits: [Double] = []
}

private nonisolated struct HumSnapshot: Sendable {
    var recent: [HumPoint] = []
    var bpm = 0
    var seconds = 0.0
    var hits = 0
}

private nonisolated struct HumResult: Sendable {
    let wave: URL
    let midi: URL
    let map: URL
    let bpm: Int
    let tags: String
}

private nonisolated enum HumFailure: LocalizedError {
    case input, short, silent, permission
    var errorDescription: String? {
        switch self {
        case .input: "The microphone could not supply mono floating-point audio."
        case .short: "Record at least one second."
        case .silent: "No signal detected. Try moving closer to the microphone."
        case .permission: "Allow microphone access in Settings to record a guide."
        }
    }
}

private actor HumAnalyzer {
    private var position = 0
    private var floor = 0.0
    private var map = HumMap()
    private var periods: [Double] = []

    private func pulse(_ time: Double) {
        defer { map.hits.append(time) }
        guard let previous = map.hits.last else { return }
        var interval = time - previous
        guard interval > 0.11, interval < 2 else { return }
        while interval < 0.30 { interval *= 2 }
        while interval > 0.85 { interval /= 2 }
        periods.append(interval)
        if periods.count > 8 { periods.removeFirst() }
        guard periods.count >= 2 else { return }
        let sorted = periods.sorted()
        let bpm = Int((60 / sorted[sorted.count / 2]).rounded())
        if map.tempo.last?.bpm != bpm { map.tempo.append(HumTempo(time: time, bpm: bpm)) }
    }

    // Average adjacent samples before decimation. Compare equal-sized spans at all lags.
    private func pitch(_ ptr: UnsafePointer<Float>, count: Int, rate: Double) -> (Double, Double) {
        let step = max(1, Int((rate / 12000).rounded()))
        let fs = rate / Double(step)
        var x = [Float](repeating: 0, count: count / step)
        var mean: Float = 0
        vDSP_meanv(ptr, 1, &mean, vDSP_Length(count))
        for i in x.indices {
            var sum: Float = 0
            for j in 0..<step { sum += ptr[i * step + j] }
            x[i] = sum / Float(step) - mean
        }
        let low = max(2, Int(fs / 1100))
        let high = min(x.count / 2, Int(fs / 65))
        guard low + 2 < high else { return (-1, 0) }
        let n = vDSP_Length(x.count - high)
        var corr = [Float](repeating: 0, count: high + 1)
        x.withUnsafeBufferPointer { vector in
            guard let base = vector.baseAddress else { return }
            var energy: Float = 0
            vDSP_dotpr(base, 1, base, 1, &energy, n)
            for lag in (low - 1)...high {
                let b = base.advanced(by: lag)
                var product: Float = 0
                var tail: Float = 0
                vDSP_dotpr(base, 1, b, 1, &product, n)
                vDSP_dotpr(b, 1, b, 1, &tail, n)
                corr[lag] = product / sqrt(max(energy * tail, 1e-16))
            }
        }
        let peak = corr[low...high].max() ?? 0
        let threshold = max(Float(0.70), peak * 0.92)
        for i in low..<high where corr[i] >= threshold && corr[i] >= corr[i - 1] && corr[i] > corr[i + 1] {
            let denom = corr[i - 1] - 2 * corr[i] + corr[i + 1]
            let adjust: Float = abs(denom) > 1e-7 ? 0.5 * (corr[i-1] - corr[i+1]) / denom : 0
            let hertz = fs / (Double(i) + Double(adjust))
            return (69 + 12 * log2(hertz / 440), min(1, Double(corr[i])))
        }
        return (-1, 0)
    }

    func analyze(_ tape: HumTape) -> HumSnapshot {
        let available = tape.published.load(ordering: .acquiring)
        let hop = Int(tape.rate * 0.010)
        let win = 5 * hop
        while position + win <= available {
            let samples = UnsafePointer(tape.pcm.advanced(by: position))
            let t = Double(position) / tape.rate
            var rms: Float = 0
            vDSP_rmsqv(samples, 1, &rms, vDSP_Length(hop))
            let value = Double(rms)
            let onset = value > max(0.008, floor * 2.4) && t - (map.hits.last ?? -1) >= 0.115
            if onset { pulse(t) }
            floor = floor * 0.86 + value * 0.14
            let (midi, confidence) = value > 0.002 ? pitch(samples, count: win, rate: tape.rate) : (-1.0, 0.0)
            map.frames.append(HumPoint(time: t, midi: midi, confidence: confidence, rms: value, onset: onset))
            position += hop
        }
        return HumSnapshot(recent: Array(map.frames.suffix(240)), bpm: map.tempo.last?.bpm ?? 0,
                           seconds: Double(available) / tape.rate, hits: map.hits.count)
    }

    private struct Event {
        let tick: Int
        let order: Int
        let bytes: [UInt8]
    }

    private func midiData(_ bpm: Int) -> (Data, String) {
        let us = 60_000_000 / max(1,bpm)
        func tick(_ t: Double) -> Int { Int((t * 480_000_000 / Double(us)).rounded()) }
        var events = [Event(tick: 0, order: 0, bytes: [255, 81, 3, UInt8(us >> 16), UInt8((us >> 8) & 255), UInt8(us & 255)])]
        var notes: [String] = []
        let names = ["C","C#","D","D#","E","F","F#","G","G#","A","A#","B"]
        var i = 0
        while i < map.frames.count {
            let a = map.frames[i]
            guard a.midi >= 0 else { i += 1; continue }
            let key = min(127, max(0, Int(a.midi.rounded())))
            var end = i + 1
            while end < map.frames.count && abs(map.frames[end].midi - Double(key)) < 0.8 && !map.frames[end].onset { end += 1 }
            if end - i >= 5 {
                let level = UInt8(min(126, max(40, Int(a.rms * 640))))
                events.append(Event(tick: tick(a.time), order: 2, bytes: [0x90, UInt8(key), level]))
                events.append(Event(tick: tick(map.frames[end-1].time + 0.01), order: 1, bytes: [0x80,UInt8(key),0]))
                if notes.count < 32 { notes.append(names[key % 12] + String(key / 12 - 1)) }
            }
            i = end
        }
        for hit in map.hits {
            events.append(Event(tick: tick(hit),order: 2,bytes: [0x99,36,100]))
            events.append(Event(tick: tick(hit + 0.055),order: 1,bytes: [0x89,36,0]))
        }
        events.sort { ($0.tick, $0.order) < ($1.tick, $1.order) }
        var track = [UInt8]()
        var previous = 0
        for e in events {
            var delta = e.tick - previous
            var vlq = [UInt8(delta & 127)]
            delta >>= 7
            while delta > 0 { vlq.append(UInt8(delta & 127) | 128); delta >>= 7 }
            track.append(contentsOf: vlq.reversed())
            track.append(contentsOf: e.bytes)
            previous = e.tick
        }
        track += [0,255,47,0]
        var bytes: [UInt8] = [77,84,104,100,0,0,0,6,0,0,0,1,1,224,77,84,114,107]
        for shift in [24,16,8,0] { bytes.append(UInt8((track.count >> shift) & 255)) }
        bytes += track
        return (Data(bytes),notes.joined(separator: " "))
    }

    func finish(_ tape: HumTape) throws -> HumResult {
        let result = analyze(tape)
        guard result.seconds >= 1 else { throw HumFailure.short }
        guard map.frames.contains(where: { $0.rms > 0.003 }) else { throw HumFailure.silent }
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let wav = directory.appending(path: "Guide.wav")
        let midi = directory.appending(path: "Guide.mid")
        let json = directory.appending(path: "Contour.json")
        do {
            let out = try AVAudioFile(forWriting: wav, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: tape.rate,
                AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
            ])
            guard let buffer = AVAudioPCMBuffer(pcmFormat: out.processingFormat, frameCapacity: 8192),
                  let channel = buffer.floatChannelData?[0] else { throw HumFailure.input }
            let total = tape.published.load(ordering: .acquiring)
            var offset = 0
            while offset < total {
                let length = min(8192, total - offset)
                buffer.frameLength = AVAudioFrameCount(length)
                channel.update(from: tape.pcm.advanced(by: offset), count: length)
                try out.write(from: buffer)
                offset += length
            }
        }
        let (bytes, notes) = midiData(result.bpm > 0 ? result.bpm : 120)
        try bytes.write(to: midi, options: .atomic)
        try JSONEncoder().encode(map).write(to: json, options: .atomic)
        let hits = map.hits.prefix(16).map { String(format: "%.2f", $0) }.joined(separator: ",")
        var tags = "Preserve the timing and phrasing of the recorded guide."
        if !notes.isEmpty { tags += " Melody: " + notes + "." }
        if !hits.isEmpty { tags += " Accents at seconds " + hits + "." }
        return HumResult(wave: wav, midi: midi, map: json, bpm: result.bpm, tags: tags)
    }
}

@MainActor @Observable private final class HumRecorder {
    var live = false
    var busy = false
    var snapshot = HumSnapshot()
    var result: HumResult?
    var message = "Hum a tune or tap a rhythm"
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var monitor: Task<Void,Never>?
    @ObservationIgnored private var analyzer = HumAnalyzer()
    @ObservationIgnored private var tape: HumTape?
    @ObservationIgnored private var handler: ((URL,Int,String) -> Void)?
    @ObservationIgnored private var epoch = 0

    func start(_ complete: @escaping (URL,Int,String) -> Void) async {
        guard !busy && !live else { return }
        busy = true
        epoch += 1
        let token = epoch
        let allowed = await AVAudioApplication.requestRecordPermission()
        guard epoch == token else { return }
        defer { busy = false }
        do {
            guard allowed else { throw HumFailure.permission }
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord,mode:.measurement,options:[.defaultToSpeaker])
            try session.setActive(true)
            let next = AVAudioEngine()
            let input = next.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.channelCount > 0, format.sampleRate >= 8000, format.sampleRate <= 192000,
                  format.commonFormat == .pcmFormatFloat32, !format.isInterleaved else { throw HumFailure.input }
            let capture = HumTape(format.sampleRate)
            let reader = HumAnalyzer()
            snapshot = HumSnapshot()
            analyzer = reader
            result = nil
            tape = capture
            handler = complete
            input.installTap(onBus: 0, bufferSize: 512, format: format, block: capture.callback())
            engine = next
            next.prepare()
            try next.start()
            live = true
            message = "Recording · 60 s maximum"
            monitor = Task { [weak self] in
                while !Task.isCancelled {
                    let frame = await reader.analyze(capture)
                    guard !Task.isCancelled, let self, self.live, self.epoch == token else { return }
                    self.snapshot = frame
                    if frame.seconds >= 60 || self.engine?.isRunning != true { await self.finish(); return }
                    try? await Task.sleep(for: .milliseconds(40))
                }
            }
        } catch {
            closeInput()
            message = error.localizedDescription
        }
    }

    private func closeInput() {
        live = false
        monitor?.cancel()
        monitor = nil
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        engine = nil
        tape = nil
        let session = AVAudioSession.sharedInstance()
        if session.category == .playAndRecord {
            try? session.setActive(false,options:.notifyOthersOnDeactivation)
            try? session.setCategory(.playback,mode:.default)
            try? session.setActive(true)
        }
    }

    func finish() async {
        guard live, let tape else { return }
        let token = epoch
        busy = true
        closeInput()
        message = "Writing guide…"
        defer { if epoch == token { busy = false } }
        do {
            let value = try await analyzer.finish(tape)
            guard epoch == token else { return }
            result = value
            message = "Guide ready · use in Studio"
            handler?(value.wave, value.bpm, value.tags)
        } catch {
            if epoch == token { message = error.localizedDescription }
        }
    }

    func cancel() {
        epoch += 1
        if live { closeInput(); message = "Recording stopped" }
        busy = false
        handler = nil
    }
}

struct HumCapture: View {
    private let onReady: (URL,Int,String) -> Void
    @State private var recorder = HumRecorder()
    @Environment(\.scenePhase) private var phase

    init(onReady: @escaping (URL,Int,String) -> Void) { self.onReady = onReady }

    private var meter: some View {
        let samples = recorder.snapshot.recent
        return Canvas { ctx,size in
            var lines = Path()
            for i in 0...6 {
                let y = size.height * CGFloat(i) / 6
                lines.move(to: CGPoint(x:0,y:y))
                lines.addLine(to: CGPoint(x:size.width,y:y))
            }
            ctx.stroke(lines,with:.color(.white.opacity(0.09)),lineWidth:0.6)
            var trace = Path()
            var bars = Path()
            var beats = Path()
            var connected = false
            for (i,p) in samples.enumerated() {
                let x = CGFloat(i + 240 - samples.count) * size.width / 240
                let height = CGFloat(min(1,p.rms * 8)) * size.height * 0.45
                let mid = size.height / 2
                bars.move(to: CGPoint(x:x,y:mid-height))
                bars.addLine(to: CGPoint(x:x,y:mid+height))
                if p.onset {
                    beats.move(to: CGPoint(x:x,y:size.height))
                    beats.addLine(to: CGPoint(x:x,y:size.height-18))
                }
                if p.midi >= 0 {
                    let y = size.height * CGFloat(min(1,max(0,(89-p.midi)/54)))
                    let point = CGPoint(x:x,y:y)
                    if connected { trace.addLine(to:point) } else { trace.move(to:point) }
                    connected = true
                } else { connected = false }
            }
            ctx.stroke(bars,with:.color(.purple.opacity(0.7)),lineWidth:1.2)
            ctx.stroke(beats,with:.color(.pink),lineWidth:2.2)
            ctx.stroke(trace,with:.color(.mint),lineWidth:2.4)
        }.frame(height:118)
    }

    private func share(_ url:URL,_ label:String) -> some View {
        ShareLink(item:url) {
            Text(label).font(.caption.weight(.bold)).frame(maxWidth:.infinity).padding(.vertical,12)
                .background(.mint.opacity(0.12),in:Capsule())
        }.buttonStyle(.plain).foregroundStyle(.mint)
    }
    var body: some View {
        let frame = recorder.snapshot
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("Voice & rhythm").font(.title3.weight(.bold))
                Spacer()
                Text(frame.bpm == 0 ? "— BPM" : "\(frame.bpm) BPM")
                    .font(.system(.caption,design:.monospaced).bold()).foregroundStyle(.mint)
            }
            meter
            HStack {
                Text(String(format:"%.1f s",frame.seconds))
                Spacer()
                if let m = frame.recent.last?.midi, m >= 0 { Text(String(format:"MIDI %.1f",m)) }
                Spacer()
                Text("\(frame.hits) hits")
            }.font(.system(.caption,design:.monospaced)).foregroundStyle(.secondary)
            HStack(spacing:16) {
                ZStack {
                    Circle().fill(recorder.live ? Color.pink.opacity(0.17) : Color.mint.opacity(0.14))
                    Circle().stroke(recorder.live ? Color.pink : Color.mint,lineWidth:1.2)
                    Image(systemName:recorder.live ? "stop.fill" : "mic.fill")
                        .font(.title3).foregroundStyle(recorder.live ? Color.pink : Color.mint)
                }
                .frame(width:60,height:60).contentShape(Circle())
                .onTapGesture { toggle() }
                .accessibilityElement(children:.ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(recorder.live ? "Finish recording" : "Record guide")
                .accessibilityAction { toggle() }
                Text(recorder.message).font(.callout.weight(.medium)).fixedSize(horizontal:false,vertical:true)
            }
            if let result=recorder.result {
                HStack {share(result.wave,"WAV");share(result.midi,"MIDI");share(result.map,"Contour")}
            }
        }
        .foregroundStyle(.white).padding(18)
        .background(LinearGradient(colors:[Color(red:0.17,green:0.09,blue:0.22),Color(red:0.04,green:0.08,blue:0.13)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:25,style:.continuous))
        .onDisappear { recorder.cancel() }
        .onChange(of:phase) { _,v in if v == .background { recorder.cancel() } }
        .sensoryFeedback(.selection,trigger:recorder.live)
    }
    private func toggle() {
        guard !recorder.busy else { return }
        Task {
            if recorder.live { await recorder.finish() }
            else { await recorder.start(onReady) }
        }
    }
}
#endif
