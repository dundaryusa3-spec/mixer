import Foundation

public nonisolated struct BestPart: Equatable, Sendable {
    public let start: Double
    public let end: Double

    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }

    // Leave room for a boundary seek before AVQueuePlayer advances.
    private static let endMargin = 0.30

    public static func manual(at position: Double, duration: Double, length: Double = 16) -> BestPart? {
        guard position.isFinite, duration.isFinite, length.isFinite, length >= 2 else { return nil }
        let limit = duration - endMargin
        guard limit >= 2 else { return nil }
        let start = min(max(0, position), limit - 2)
        let end = min(start + length, limit)
        guard end > start else { return nil }
        return BestPart(start: start, end: end)
    }

    private struct Candidate {
        let part: BestPart
        let score: Double
        let mean: Double
        let shape: [Double]
        let norm: Double

        // Correlate level contours, not absolute mastering levels. Flat noise is not a refrain.
        func recurrence(with other: Candidate) -> Double {
            guard other.part.end <= part.start || part.end <= other.part.start,
                  norm > 2, other.norm > 2, abs(other.mean - mean) < 6 else { return 0 }
            var dot = 0.0
            for i in shape.indices { dot += shape[i] * other.shape[i] }
            let correlation = dot / (norm * other.norm)
            return max(0, min(1, (correlation - 0.65) / 0.35))
        }
    }

    public static func detect(_ track: TrackAnalysis, duration: Double) -> BestPart? {
        let step = TrackAnalysis.envelopeStep
        guard duration.isFinite, track.duration.isFinite, track.musicStart.isFinite,
              track.musicEnd.isFinite, track.bodyDb.isFinite, !track.envelope.isEmpty else { return nil }
        let lower = max(0, track.musicStart)
        let upper = min(duration - endMargin, track.duration, track.musicEnd, Double(track.envelope.count) * step)
        let span = upper - lower
        guard span >= 4 else { return nil }

        let body = max(-55, min(0, track.bodyDb))
        let gate = max(-65, body - 25)
        let grids = (track.grids + [track.intro, track.outro].compactMap { $0 }).filter {
            $0.period.isFinite && (0.25...1.25).contains($0.period) &&
            $0.anchor.isFinite && $0.strength.isFinite && $0.strength >= 1.35
        }
        var globalPeriod: Double?
        if let bpm = track.bpm, (48...240).contains(bpm),
           track.tempoConfidence.isFinite, track.tempoConfidence >= 0.14 {
            globalPeriod = 60 / bpm
        }

        func level(_ time: Double) -> Double {
            let index = min(track.envelope.count - 1, max(0, Int((time / step).rounded())))
            let db = Double(track.envelope[index])
            return db.isFinite ? max(-100, min(6, db)) : -100
        }

        func window(near time: Double) -> (BestPart, Double)? {
            let nearest = grids.min { abs($0.anchor - time) < abs($1.anchor - time) }
            let grid = nearest.flatMap { abs($0.anchor - time) <= 26 ? $0 : nil }
            let target = min(16, span)
            var start = time
            var length = target
            if let beat = grid?.period ?? globalPeriod {
                if let grid {
                    start = grid.beat(atOrAfter: max(lower, time - beat / 2))
                }
                let options = [8.0, 16.0, 32.0, 64.0].map { $0 * beat }.filter { $0 >= 4 && $0 <= span - beat }
                if let best = options.min(by: { abs($0 - target) < abs($1 - target) }) {
                    length = best
                }
            }
            guard start >= lower, start + length <= upper else { return nil }
            return (BestPart(start: start, end: start + length), min(1, (grid?.strength ?? 1) - 1))
        }

        func measure(_ part: BestPart, pulse: Double) -> Candidate? {
            let length = part.end - part.start
            let count = Int((length / step).rounded(.up))
            var energy = 0.0
            var total = 0.0
            var quiet = 0
            var nearBody = 0
            for i in 0..<count {
                let db = level(part.start + Double(i) * step)
                if db < gate {
                    quiet += 1
                    if i == 0 || i == count - 1 || quiet >= 2 { return nil }
                }
                if db >= body - 5 { nearBody += 1 }
                // Saturating each frame prevents an isolated peak winning over a whole chorus.
                energy += min(1, max(0, (db - body + 12) / 18))
                total += db
            }
            guard nearBody * 2 >= count else { return nil }
            let mean = total / Double(count)
            let onset = level(part.start)
            let seam = min(1, abs(onset - level(part.end - step)) / 12)
            let before = max(lower, part.start - 2)
            let lift = min(1, max(0, (mean - level(before)) / 10))
            let position = (part.start + length / 2 - lower) / span
            let centrality = 1 - abs(2 * position - 1)
            let score = 0.55 * energy / Double(count) + 0.10 * pulse + 0.10 * lift
                + 0.08 * centrality - 0.12 * seam - 0.12 * Double(quiet)
            let shape = (0..<16).map { i in
                level(part.start + (Double(i) + 0.5) * length / 16)
            }
            let center = shape.reduce(0, +) / Double(shape.count)
            let centered = shape.map { $0 - center }
            let norm = centered.reduce(0.0) { $0 + $1 * $1 }.squareRoot()
            return Candidate(part: part, score: score, mean: mean, shape: centered, norm: norm)
        }

        // Bound both the search and the recurrence comparison even on very long recordings.
        let hop = max(step, span / 4096)
        var candidates: [Candidate] = []
        for i in 0...Int(span / hop) {
            if Task.isCancelled { return nil }
            guard let (part, pulse) = window(near: lower + Double(i) * hop),
                  candidates.last?.part != part,
                  let scored = measure(part, pulse: pulse) else { continue }
            candidates.append(scored)
        }
        let ranked = candidates.sorted { $0.score > $1.score }
        var references: [Candidate] = []
        for item in ranked {
            if references.allSatisfy({ abs(item.part.start - $0.part.start) >= 3 }) {
                references.append(item)
                if references.count == 32 { break }
            }
        }
        var result: BestPart?
        var best = -Double.infinity
        for item in ranked {
            if Task.isCancelled { return nil }
            if item.score + 0.22 <= best { break }
            var recurrence = 0.0
            for other in references { recurrence = max(recurrence, item.recurrence(with: other)) }
            let score = item.score + 0.22 * recurrence
            if score > best {
                best = score
                result = item.part
            }
        }
        return result
    }
}
