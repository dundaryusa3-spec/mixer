extension AutoMixAnalyzer {
    func bestPart(for stream: ResolvedStream, duration: Double) async -> BestPart? {
        guard duration.isFinite, duration >= 4, !Task.isCancelled else { return nil }
        let id = stream.videoId
        if let known = memory[id] ?? load(id) {
            return BestPart.detect(known, duration: duration)
        }
        if let shared = running[id], let track = await shared.value {
            return Task.isCancelled ? nil : BestPart.detect(track, duration: duration)
        }
        guard !Task.isCancelled else { return nil }
        store?.beginUse(id)
        defer { store?.endUse(id) }
        let file: URL
        var temporary: URL?
        defer { if let temporary { try? FileManager.default.removeItem(at: temporary) } }
        if let url = store?.completeStream(id)?.url, url.isFileURL {
            file = url
        } else if stream.url.isFileURL {
            file = stream.url
        } else {
            guard let url = try? await Self.download(stream) else { return nil }
            temporary = url
            file = url
        }

        // Keep only the level contour and beat grids between decode windows.
        let window: Double = 180
        var offset: Double = 0
        var levels: [Float] = []
        var beats: [BeatGrid] = []
        while offset < duration {
            let length = min(duration - offset, window)
            if length < 0.5 { break }
            guard !Task.isCancelled,
                  let pcm = try? await Self.decode(file, limit: length, from: offset),
                  !Task.isCancelled, !pcm.isEmpty else { return nil }
            let track = TrackAnalyzer.analyze(pcm)
            guard !Task.isCancelled else { return nil }
            if duration <= window {
                if abs(track.duration - duration) < 1 {
                    memory[id] = track
                    save(track, id: id)
                }
                return BestPart.detect(track, duration: duration)
            }
            let bins = Int((length / TrackAnalysis.envelopeStep).rounded(.up))
            levels.append(contentsOf: track.envelope.prefix(bins))
            if track.envelope.count < bins {
                levels.append(contentsOf: repeatElement(-100, count: bins - track.envelope.count))
            }
            for var grid in track.grids + [track.intro, track.outro].compactMap({ $0 }) {
                grid.anchor += offset
                beats.append(grid)
            }
            offset += length
            if track.duration + 1 < length { break }
        }
        let audible = levels.filter { $0.isFinite && $0 > -65 }.sorted()
        guard !audible.isEmpty else { return nil }
        let body = Double(audible[(audible.count - 1) * 3 / 4])
        var track = TrackAnalysis(duration: offset, musicStart: 0, musicEnd: offset, bodyDb: body,
                                  ending: .hard, outroStart: nil, fadeCue: nil, introEnd: 0,
                                  bpm: nil, tempoConfidence: 0)
        track.envelope = levels
        track.grids = beats
        return BestPart.detect(track, duration: duration)
    }
}
