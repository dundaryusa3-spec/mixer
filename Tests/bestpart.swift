import Foundation

@main
struct BestPartTests {
    static func track(_ db: [Float], body: Double = -14) -> TrackAnalysis {
        let length = Double(db.count) * TrackAnalysis.envelopeStep
        var result = TrackAnalysis(duration: length, musicStart: 0, musicEnd: length,
                                   bodyDb: body, ending: .hard, outroStart: nil, fadeCue: nil,
                                   introEnd: 0, bpm: nil, tempoConfidence: 0)
        result.envelope = db
        return result
    }

    static func main() {
        precondition(BestPart.manual(at: 12, duration: 80) == BestPart(start: 12, end: 28))
        precondition(BestPart.manual(at: -5, duration: 40, length: 8) == BestPart(start: 0, end: 8))
        precondition(BestPart.manual(at: 39, duration: 40) == BestPart(start: 37.7, end: 39.7))
        precondition(BestPart.manual(at: 12, duration: .nan) == nil)
        precondition(BestPart.manual(at: .infinity, duration: 60) == nil)
        precondition(BestPart.manual(at: 1, duration: 2) == nil)
        precondition(BestPart.manual(at: 1, duration: 10, length: -3) == nil)

        var levels = [Float](repeating: -40, count: 240)
        let hook: [Float] = [-10, -10, -15, -15, -11, -11, -10, -10]
        for start in [48, 168] {
            for i in 0..<32 { levels[start + i] = hook[i % hook.count] }
        }
        // A louder, sustained non-repeating section and a single transient.
        for i in 104..<136 { levels[i] = -9 }
        levels[20] = -1
        var song = track(levels)
        song.grids = [24.125, 52.125, 84.125].map { BeatGrid(period: 0.5, anchor: $0, strength: 2.5) }
        guard let hookLoop = BestPart.detect(song, duration: 120) else { fatalError("No hook selected") }
        precondition(abs(hookLoop.start - 24.125) < 0.01 || abs(hookLoop.start - 84.125) < 0.01)
        precondition(abs(hookLoop.end - hookLoop.start - 16) < 0.001)
        precondition(BestPart.detect(song, duration: 120) == hookLoop)

        song.musicStart = 68
        song.musicEnd = 105
        guard let bounded = BestPart.detect(song, duration: 120) else { fatalError("No bounded hook") }
        precondition(bounded.start >= 68 && bounded.end <= 105)
        precondition(BestPart.detect(song, duration: 79) == nil)
        song.duration = .nan
        precondition(BestPart.detect(song, duration: 120) == nil)

        var flat = track([Float](repeating: -14, count: 240))
        flat.grids = [BeatGrid(period: .nan, anchor: .infinity, strength: .nan)]
        flat.bpm = 150
        flat.tempoConfidence = 0.7
        guard let regular = BestPart.detect(flat, duration: 99) else { fatalError("Missing BPM fallback") }
        precondition(abs(regular.end - regular.start - 12.8) < 0.001)
        precondition(regular.start >= 0 && regular.end <= 98.7)
        precondition(BestPart.detect(flat, duration: .infinity) == nil)
        precondition(BestPart.detect(flat, duration: 4) == nil)
        precondition(BestPart.detect(track([]), duration: 60) == nil)
        precondition(BestPart.detect(track([Float](repeating: -100, count: 300)), duration: 150) == nil)
        precondition(BestPart.detect(track([Float](repeating: .nan, count: 160)), duration: 80) == nil)
        let short = track([Float](repeating: -11, count: 18))
        guard let small = BestPart.detect(short, duration: 9) else { fatalError("No short clip") }
        precondition(small.start >= 0 && small.end <= 8.7)
        print("Best Part loop detection, repeated hooks, beat alignment and range checks passed.")
    }
}
