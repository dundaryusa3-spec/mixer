import AVFoundation
import Foundation

@main
struct DropTests {
    static let rate = 16_000

    static func make(_ url: URL, frames: Int, mono: Bool, sample: (Int) -> Float) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Double(rate), AVNumberOfChannelsKey: mono ? 1 : 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let writer = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let block = AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: 4096)!
        let channels = block.floatChannelData!
        for start in stride(from: 0, to: frames, by: 4096) {
            let n = min(4096, frames - start)
            block.frameLength = AVAudioFrameCount(n)
            for j in 0..<n {
                let x = sample(start + j)
                channels[0][j] = x
                if !mono { channels[1][j] = -x }
            }
            try writer.write(from: block)
        }
        if #available(macOS 15, *) { writer.close() }
    }

    static func main() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let song = folder.appendingPathComponent("track.wav")
        try make(song, frames: 115 * rate, mono: false) { frame in
            let t = Double(frame) / Double(rate)
            if frame == 29 * rate { return 1 }
            let lead = sin(2 * Double.pi * 850 * t)
            if t < 92 { return Float(0.08 * lead) }
            if t < 96 { return Float(0.008 * lead) }
            let kick = exp(-12 * t.truncatingRemainder(dividingBy: 0.5))
            let bass = (0.4 + 0.35 * kick) * sin(2 * Double.pi * 65 * t)
            return Float(bass + 0.1 * lead)
        }
        FileHandle.standardError.write(Data("Drop created\n".utf8))
        let region = try DropFinder.scan(song)
        precondition(abs(region.impact - 96) < 0.11)
        precondition(abs(region.impact - region.start - 2) < 0.001)
        precondition((0...1).contains(region.score) && region.score > 0.5)
        FileHandle.standardError.write(Data("Drop scanned\n".utf8))
        let result = try DropFinder.preview(song, region: region)
        defer { try? FileManager.default.removeItem(at: result) }
        FileHandle.standardError.write(Data("Drop previewed\n".utf8))
        let preview = try AVAudioFile(forReading: result)
        precondition(preview.length == AVAudioFramePosition(15 * rate))
        precondition(preview.processingFormat.channelCount == 2)
        let data = AVAudioPCMBuffer(pcmFormat: preview.processingFormat, frameCapacity: AVAudioFrameCount(preview.length))!
        try preview.read(into: data)
        let samples = data.floatChannelData!
        precondition(samples[0][0] == 0 && samples[1][Int(preview.length) - 1] == 0)
        let k = 3 * rate + 47
        precondition(abs(samples[0][k]) > 0.02 && samples[0][k] == -samples[1][k])

        let short = folder.appendingPathComponent("short.wav")
        try make(short, frames: rate / 2 + 1, mono: true) { Float(0.25 * sin(Double($0) * 0.1)) }
        FileHandle.standardError.write(Data("Drop short\n".utf8))
        let brief = try DropFinder.scan(short)
        precondition(brief.start == 0 && brief.impact < brief.end)
        let shortResult = try DropFinder.preview(short, region: brief)
        defer { try? FileManager.default.removeItem(at: shortResult) }
        let briefAudio = try AVAudioFile(forReading: shortResult)
        precondition(briefAudio.length == AVAudioFramePosition(rate / 2 + 1))
        precondition(briefAudio.processingFormat.channelCount == 2)

        for spike in [false, true] {
            let empty = folder.appendingPathComponent(spike ? "click.wav" : "silence.wav")
            try make(empty, frames: rate * 2, mono: true) { spike && $0 == rate ? 1 : 0 }
            do {
                _ = try DropFinder.scan(empty)
                fatalError("Unexpected drop in a silent or single-click signal.")
            } catch {
                precondition(error.localizedDescription.contains("sustained audio"))
            }
        }
        print("PASS drop detection · late impact, anti-phase stereo, WAV fades, mono, silence and spike rejection")
    }
}
