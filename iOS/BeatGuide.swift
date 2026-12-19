#if os(iOS)
import Foundation

/// Renders the grid as an audio condition. Never send the annotation strings as sung text.
nonisolated enum BeatGuide {
    static func make(timing: String, duration: Int, source: URL?) throws -> URL {
        guard (1...300).contains(duration) else { throw SoundFailure("Choose a duration between 1 and 300 seconds.") }
        let rate = 48000
        let frames = duration * rate
        var samples = [Float](repeating: 0, count: frames * 2)
        if let source {
            let input = try StudioPCM.read(source, limit: 300)
            for i in 0..<min(input.count, samples.count) {
                if i % 65536 == 0 { try Task.checkCancellation() }
                let v = input[i]
                samples[i] = v.isFinite ? 0.68 * min(1, max(-1, v)) : 0
            }
        }
        let level = source == nil ? 0.72 : 0.30
        var emitted = 0
        var previous = 0
        for row in timing.split(separator: "\n") {
            try Task.checkCancellation()
            let fields = row.split(separator: " ", maxSplits: 4)
            guard fields.count == 5, fields[0].first == "[", fields[1].hasPrefix("stress=") else { continue }
            let pair = String(fields[0].dropFirst()).components(separatedBy: "..")
            guard pair.count == 2, let start = Double(pair[0]), let end = Double(pair[1]),
                  let weight = Double(fields[1].dropFirst(7)), (0.0...1.0).contains(weight),
                  start >= 0, start < Double(duration), end.isFinite, end > start else { continue }
            let a = Int((start * Double(rate)).rounded())
            let b = Int((min(Double(duration), end) * Double(rate)).rounded())
            guard a >= previous, b > a else { continue }
            previous = b
            if fields[4] == "<breath>" { continue }
            let length = min(b - a, 11520)
            let hz = weight >= 0.9 ? 220.0 : (weight > 0.5 ? 164.8138 : 146.8324)
            let amplitude = level * (0.45 + weight * 0.55)
            for i in 0..<length {
                let t = Double(i) / Double(rate)
                let edge = min(1.0, Double(length - i - 1) / 480)
                let attack = min(1.0, Double(i) / 48)
                let transient = sin(2 * Double.pi * 1450 * t) * exp(-200 * t)
                let note = sin(2 * Double.pi * hz * t) * exp(-13 * t)
                let pulse = Float(amplitude * edge * attack * (0.28 * transient + 0.72 * note))
                let k = 2 * (a + i)
                samples[k] += pulse
                samples[k + 1] += pulse
            }
            emitted += 1
        }
        guard emitted > 0 else { throw SoundFailure("Add lyrics with syllables inside the selected duration.") }
        try Task.checkCancellation()
        let output = URL.temporaryDirectory.appending(path: UUID().uuidString + ".wav")
        do {
            try StudioPCM.write(samples, output)
            return output
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw error
        }
    }
}
#endif
