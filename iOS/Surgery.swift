#if os(iOS)
import Foundation
import KodaCore
import UIKit

extension StudioState {
    /// Render only the editable interval and its available two-second handles.
    /// All DSP and file decoding are isolated from the UI actor.
    func surgical(_ r: EditRegion) {
        guard !busy else { return }
        guard let original = source else { message = "Choose source audio first."; return }
        guard items.count == 4, missing.isEmpty else {
            message = "Install the selected model from Create before repainting."
            return
        }
        guard r.start >= 0, r.end > r.start, r.end <= 90.001,
              r.low >= 0, r.high > r.low, r.high <= 24_000 else {
            message = "Select a valid interval and frequency band."
            return
        }
        let base = UUID().uuidString
        let destination = Engine.music.appending(path: base + ".wav")
        let prompt = style.trimmingCharacters(in: .whitespacesAndNewlines)
        let caption = prompt.isEmpty ? "Seamless transition matching the surrounding music, tempo and harmony" : prompt
        let name = title.isEmpty ? "Repaint · " + String(original.deletingPathExtension().lastPathComponent.prefix(45)) : title + " · Repaint"
        let words = lyrics
        let adapterPath = adapter?.path ?? ""
        let config = options
        let tempo = bpm
        busy = true
        resetMixer()
        phase = "Repaint"
        message = "Preparing audio and context…"
        UIApplication.shared.isIdleTimerDisabled = true
        operation = Task {
            defer {
                operation = nil
                busy = false
                phase = ""
                UIApplication.shared.isIdleTimerDisabled = false
            }
            do {
                let worker = Task.detached(priority: .userInitiated) { () throws -> Double in
                    let fm = FileManager.default
                    let work = URL.temporaryDirectory.appending(path: base)
                    try fm.createDirectory(at: work, withIntermediateDirectories: true)
                    defer { try? fm.removeItem(at: work) }
                    let clip = work.appending(path: "context.wav")
                    let wet = work.appending(path: "replacement.wav")
                    let n: Int
                    do {
                        let pcm = try StudioPCM.read(original, limit: 90)
                        n = pcm.count / 2
                        guard n <= 90 * 48_000 else { throw SoundFailure("Trim the source to 90 seconds or less.") }
                        let first = Int((r.start * 48_000).rounded())
                        let last = min(n, Int((r.end * 48_000).rounded()))
                        guard last > first + 8 else { throw SoundFailure("Choose a longer interval.") }
                        let left = max(0, first - 96_000)
                        let right = min(n, last + 96_000)
                        try StudioPCM.write(Array(pcm[(left * 2)..<(right * 2)]), clip)
                        var cfg = config
                        cfg.mode = "repaint"
                        cfg.output = "wav32"
                        cfg.tempo = tempo
                        cfg.seconds = max(1, Int(ceil(Double(right - left) / 48_000)))
                        let template = try cfg.json(caption, words, "generate")
                        guard var body = try JSONSerialization.jsonObject(with: Data(template.utf8)) as? [String: Any] else {
                            throw SoundFailure("Invalid repaint request.")
                        }
                        body["repainting_start"] = Double(first - left) / 48_000
                        body["repainting_end"] = Double(last - left) / 48_000
                        let request = String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self)
                        try Task.checkCancellation()
                        try Engine.render(json: request, file: wet, planning: false, source: clip.path,
                                          reference: "", adapter: adapterPath)
                    }
                    try Task.checkCancellation()
                    let result = try StudioPCM.splice(original, wet, r)
                    defer { try? fm.removeItem(at: result) }
                    try Task.checkCancellation()
                    try fm.createDirectory(at: Engine.music, withIntermediateDirectories: true)
                    try fm.moveItem(at: result, to: destination)
                    return Double(n) / 48_000
                }
                let length = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: {
                    worker.cancel()
                    cancelMixer()
                })
                try Task.checkCancellation()
                let song = Song(id: "mixer-" + destination.lastPathComponent, title: name, artistLine: caption, duration: length)
                songs.insert(song, at: 0)
                try save()
                message = "Repaint saved to My creations."
            } catch {
                songs.removeAll { $0.id == "mixer-" + destination.lastPathComponent }
                try? FileManager.default.removeItem(at: destination)
                message = Task.isCancelled ? "Repaint cancelled." : error.localizedDescription
            }
        }
    }
}
#endif
