import AVFoundation
import Foundation

nonisolated struct DropRegion: Sendable {
    let start: Double
    let impact: Double
    let end: Double
    let score: Double
}

private nonisolated struct DropError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private nonisolated struct DropBand {
    var dc = 0.0
    var low = 0.0
    var bass = 0.0

    mutating func process(_ sample: Double, highPass: Double, lowPass: Double) -> Double {
        dc += highPass * (sample - dc)
        let ac = sample - dc
        low += lowPass * (ac - low)
        bass += lowPass * (low - bass)
        return ac
    }
}

private nonisolated struct DropFrame {
    let power: Double
    let bass: Double
}

// Twenty observations per second. The lookahead and history share a fixed ring.
private nonisolated struct DropWindow {
    private var ring = [DropFrame](repeating: DropFrame(power: -100, bass: -100), count: 120)
    private var count = 0
    private var next = 0
    private var audible = 0
    private var bestScore = -1.0
    private var bestIndex = 0

    private func unit(_ x: Double) -> Double { min(1, max(0, x)) }
    private func frame(_ i: Int) -> DropFrame { ring[i % ring.count] }

    mutating func append(power: Double, bass: Double) {
        let value = DropFrame(power: 10 * log10(max(1e-10, power)),
                              bass: 10 * log10(max(1e-10, bass)))
        ring[count % ring.count] = value
        count += 1
        if value.power > -70 { audible += 1 }
        if count - next == 60 { evaluate() }
    }

    private mutating func evaluate() {
        let i = next
        next += 1
        let current = frame(i)
        guard current.power > -70 else { return }
        let history = min(60, i)
        let future = min(60, count - i)
        let tail = min(3, future - 1)
        var before = 0.0, beforeBass = 0.0
        var sustained = 0.0, sustainedBass = 0.0
        var active = 0, attacks = 0.0
        // A mean in dB limits the influence of isolated full-scale transients.
        for j in (i - history)..<i {
            let value = frame(j)
            before += value.power
            beforeBass += value.bass
        }
        if history == 0 {
            before = current.power
            beforeBass = current.bass
        } else {
            before /= Double(history)
            beforeBass /= Double(history)
        }
        for j in (i + tail)..<(i + future) {
            let value = frame(j)
            sustained += value.power
            sustainedBass += value.bass
            if value.power > -70 { active += 1 }
            if j > i {
                let old = frame(j - 1)
                let rise = max(value.power - old.power, value.bass - old.bass)
                attacks += unit((rise - 1.5) / 7)
            }
        }
        let samples = Double(future - tail)
        sustained /= samples
        sustainedBass /= samples
        let continuity = Double(active) / samples
        let shortPower = i > 0 ? frame(i - 1).power : current.power
        let shortBass = i > 0 ? frame(i - 1).bass : current.bass
        let rise = unit((sustained - before) / 14)
        let bassRise = unit((sustainedBass - beforeBass) / 18)
        let onset = unit((current.power - shortPower) / 12)
        let bassHit = unit((current.bass - shortBass) / 15)
        let body = unit((sustained + 58) / 48)
        let weight = unit((sustainedBass - sustained + 23) / 20)
        let pulse = unit(attacks * 6 / samples)
        let buildup = 0.32 * rise + 0.30 * bassRise + 0.14 * onset + 0.12 * bassHit
        let dynamics = buildup + 0.08 * pulse + 0.04 * weight
        let context = (0.35 + 0.65 * unit(Double(history) / 30)) * unit(Double(future) / 40)
        let support = 1 - 0.8 * unit((current.power - sustained - 12) / 22)
        let score = continuity * body * (0.08 + 0.92 * dynamics) * context * support
        if score > bestScore {
            bestIndex = i
            bestScore = score
        }
    }

    mutating func finish(frames: Int, hop: Int, rate: Double) throws -> DropRegion {
        guard audible >= min(6, max(1, (count + 1) / 2)) else {
            throw DropError("No sustained audio was found in this song.")
        }
        while next < count { evaluate() }
        let duration = Double(frames) / rate
        let impact = Double(bestIndex * hop) / rate
        let start = min(max(0, impact - 2), max(0, duration - 15))
        return DropRegion(start: start, impact: impact, end: min(duration, start + 15), score: unit(bestScore))
    }
}

nonisolated enum DropFinder {
    private static func open(_ url: URL) throws -> AVAudioFile {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        guard (1...2).contains(format.channelCount), (8_000...384_000).contains(format.sampleRate) else {
            throw DropError("Choose a mono or stereo song sampled at 8–384 kHz.")
        }
        return file
    }

    static func scan(_ url: URL) throws -> DropRegion {
        try Task.checkCancellation()
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let file = try open(url)
        let format = file.processingFormat
        let rate = format.sampleRate
        let channels = Int(format.channelCount)
        let hop = Int((rate / 20).rounded())
        let highPass = 1 - exp(-2 * Double.pi * 22 / rate)
        let lowPass = 1 - exp(-2 * Double.pi * 165 / rate)
        var filters = [DropBand](repeating: DropBand(), count: channels)
        var detector = DropWindow()
        var total = 0, filled = 0
        var power = 0.0, bass = 0.0
        guard let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192),
              let pcm = block.floatChannelData else { throw DropError("Cannot allocate the analysis buffer.") }
        let length = file.length
        guard length > 0 else { throw DropError("The audio file is empty.") }
        while AVAudioFramePosition(total) < length {
            try Task.checkCancellation()
            let remaining = length - AVAudioFramePosition(total)
            let request = AVAudioFrameCount(min(AVAudioFramePosition(block.frameCapacity), remaining))
            try file.read(into: block, frameCount: request)
            let n = Int(block.frameLength)
            if n == 0 { break }
            var offset = 0
            while offset < n {
                let size = min(n - offset, hop - filled)
                // Sum channel energies, never waveforms. Out-of-phase stereo still has bass.
                for c in 0..<channels {
                    var filter = filters[c]
                    let input = pcm[c]
                    for j in offset..<(offset + size) {
                        let x = Double(input[j])
                        guard x.isFinite else { throw DropError("Invalid audio sample.") }
                        let ac = filter.process(x, highPass: highPass, lowPass: lowPass)
                        power += ac * ac
                        bass += filter.bass * filter.bass
                    }
                    filters[c] = filter
                }
                filled += size
                offset += size
                total += size
                if filled == hop {
                    let scale = Double(filled * channels)
                    detector.append(power: power / scale, bass: bass / scale)
                    filled = 0
                    power = 0
                    bass = 0
                }
            }
        }
        if filled > 0 {
            let scale = Double(filled * channels)
            detector.append(power: power / scale, bass: bass / scale)
        }
        try Task.checkCancellation()
        return try detector.finish(frames: total, hop: hop, rate: rate)
    }

    static func preview(_ url: URL, region: DropRegion) throws -> URL {
        try Task.checkCancellation()
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let file = try open(url)
        let format = file.processingFormat
        let rate = format.sampleRate
        let duration = Double(file.length) / rate
        guard region.start.isFinite, region.end.isFinite, region.impact.isFinite,
              region.start >= 0, region.start <= region.impact,
              region.impact < min(region.end, duration, region.start + 15) else {
            throw DropError("The selected drop is outside the song.")
        }
        let first = AVAudioFramePosition((region.start * rate).rounded(.down))
        let length = min(file.length - first, AVAudioFramePosition(15 * rate),
                         AVAudioFramePosition(((min(duration, region.end) - region.start) * rate).rounded()))
        guard length > 0 else { throw DropError("The selected drop is empty.") }
        file.framePosition = first
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("Drop-" + UUID().uuidString + ".wav")
        var complete = false
        defer { if !complete { try? FileManager.default.removeItem(at: output) } }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let writer = try AVAudioFile(forWriting: output, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192),
              let source = input.floatChannelData,
              let block = AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: 8192),
              let stereo = block.floatChannelData else { throw DropError("Cannot allocate the preview buffer.") }
        let right = Int(format.channelCount) - 1
        let fade = min(Int(rate * 0.012), (Int(length) - 1) / 2)
        var position = 0
        while position < Int(length) {
            try Task.checkCancellation()
            let requested = min(8192, Int(length) - position)
            try file.read(into: input, frameCount: AVAudioFrameCount(requested))
            let n = Int(input.frameLength)
            guard n > 0 else { throw DropError("The song ended before the selected drop.") }
            block.frameLength = input.frameLength
            for j in 0..<n {
                let edge = min(position + j, Int(length) - 1 - position - j)
                let gain: Float = edge < fade ? Float(0.5 - 0.5 * cos(.pi * Double(edge) / Double(fade))) : 1
                let l = source[0][j], r = source[right][j]
                guard l.isFinite, r.isFinite else { throw DropError("Invalid audio sample.") }
                stereo[0][j] = l * gain
                stereo[1][j] = r * gain
            }
            try writer.write(from: block)
            position += n
        }
        if #available(iOS 18.0, macOS 15.0, *) { writer.close() }
        try Task.checkCancellation()
        complete = true
        return output
    }
}
