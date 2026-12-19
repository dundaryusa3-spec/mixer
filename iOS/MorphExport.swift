#if os(iOS)
import AVFoundation
import Foundation

nonisolated enum MorphExport {
    static func render(files: [URL], lane: MorphLane, gain: [Double], pan: [Double], send: [Double]) throws -> URL {
        let rate = 48_000
        let controlFrames = 128
        let writeFrames = 8192
        guard files.count == 1 || files.count == 4,
              lane.duration.isFinite, lane.duration > 0,
              gain.count >= files.count, pan.count >= files.count, send.count >= files.count else {
            throw SoundFailure("Choose one song or four stems with a valid automation lane.")
        }
        try Task.checkCancellation()
        let tracks = try files.map { file in
            let access = file.startAccessingSecurityScopedResource()
            defer { if access { file.stopAccessingSecurityScopedResource() } }
            return try StudioPCM.read(file, limit: 90)
        }
        guard let first = tracks.first, !first.isEmpty, first.count.isMultiple(of: 2),
              tracks.allSatisfy({ $0.count == first.count }) else {
            throw SoundFailure("The stems must have the same sample length.")
        }
        // Ignore the codec padding allowed by StudioPCM.read at the 90-second boundary.
        let length = min(first.count / 2, rate * 90)
        guard let device = sc_create(Double(rate)) else { throw SoundFailure("Could not allocate the export kernel.") }
        defer { sc_destroy(device) }
        for channel in files.indices {
            guard gain[channel].isFinite, pan[channel].isFinite, send[channel].isFinite else {
                throw SoundFailure("Invalid mixer values.")
            }
            sc_channel(device, UInt32(channel), Float(max(0, min(2, gain[channel]))),
                       Float(max(-1, min(1, pan[channel]))), Float(max(0, min(1, send[channel]))))
        }

        let url = URL.temporaryDirectory.appending(path: "Morph-" + UUID().uuidString + ".wav")
        var complete = false
        defer { if !complete { try? FileManager.default.removeItem(at: url) } }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Double(rate), AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let writer = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let block = AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: AVAudioFrameCount(writeFrames)),
              let samples = block.floatChannelData else {
            throw SoundFailure("Could not allocate a WAV export block.")
        }
        // The unused strip slots stay zero throughout a single-track render.
        var input = [Float](repeating: 0, count: controlFrames * 8)
        var output = [Float](repeating: 0, count: controlFrames * 2)
        for start in stride(from: 0, to: length, by: writeFrames) {
            let available = min(writeFrames, length - start)
            block.frameLength = AVAudioFrameCount(available)
            for offset in stride(from: 0, to: available, by: controlFrames) {
                try Task.checkCancellation()
                let frame = start + offset
                let count = min(controlFrames, available - offset)
                let point = lane.sample(min(Double(frame) / Double(rate), lane.duration))
                guard point.x.isFinite, point.y.isFinite, point.z.isFinite, point.width.isFinite else {
                    throw SoundFailure("Invalid automation value at frame \(frame).")
                }
                sc_morph(device, Float(point.x), Float(point.y), Float(point.z), Float(point.width))
                for c in tracks.indices {
                    let track = tracks[c]
                    for i in 0..<count {
                        input[8 * i + 2 * c] = track[2 * (frame + i)]
                        input[8 * i + 2 * c + 1] = track[2 * (frame + i) + 1]
                    }
                }
                let n = UInt32(count)
                guard sc_tracks(device, input, n) == n, sc_offline(device, &output, n) == n else {
                    throw SoundFailure("Offline audio underrun at frame \(frame).")
                }
                for i in 0..<count {
                    let l = output[2 * i], r = output[2 * i + 1]
                    guard l.isFinite, r.isFinite else { throw SoundFailure("Non-finite output in the exported mix.") }
                    samples[0][offset + i] = l
                    samples[1][offset + i] = r
                }
            }
            try writer.write(from: block)
        }
        writer.close()
        try Task.checkCancellation()
        let check = try AVAudioFile(forReading: url)
        guard check.length == AVAudioFramePosition(length) else { throw SoundFailure("Incomplete WAV export.") }
        complete = true
        return url
    }
}
#endif
