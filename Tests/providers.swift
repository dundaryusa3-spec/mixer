import Foundation

@main
struct ProviderTests {
    static func main() {
        precondition(LyricsSource.allCases.map(\.rawValue) == ["youLyPlus", "betterLyrics", "lrclib"])
        let lines = Lyrics.parseLRC("[00:05.25]First\n[00:07.00]Second")
        precondition(lines.count == 2)
        precondition(lines[0].time == 5.25 && lines[0].text == "First")
        precondition(Lyrics.index(of: 7.1, in: lines) == 1)
        print("Original lyric providers and timestamp tests passed.")
    }
}
