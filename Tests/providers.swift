import Foundation

@main
struct ProviderTests {
    static let query = LyricsClient.Query(title: "Güneş", artist: "Işık", album: "Yeni", duration: 120)

    static func json(_ text: String) throws -> JSON {
        try JSON(data: Data(text.utf8))
    }

    static func synced(_ lyrics: Lyrics?, file: StaticString = #fileID, line: UInt = #line) -> [LyricLine] {
        guard case .synced(let lines)? = lyrics, !lines.isEmpty else {
            fatalError("Expected timed lyrics", file: file, line: line)
        }
        return lines
    }

    static func testAMLL() throws {
        let response = try json("""
        {"status":200,"data":{"items":[
            {"id":3,"musicNames":["Güneş"],"artistNames":["Işık"]},
            {"id":5,"musicNames":["Güneş"],"artistNames":["Other"],"albumNames":["Yeni"]},
            {"id":2,"musicNames":["Güneş"],"artistNames":["Işık"]},
            {"id":8,"musicNames":["別名","Güneş"],"artistNames":["Işık"],"albumNames":["Yeni"]},
            {"id":8,"musicNames":["Güneş"],"artistNames":["Işık"]},
            {"id":9,"musicNames":["Güneş (Live)"],"artistNames":["Işık"]},
            {"id":0,"musicNames":["Güneş"],"artistNames":["Işık"]}
        ]}}
        """)
        precondition(LyricsClient.rankedAMLL(response, query: query) == [8, 2, 3])
        let denied = try json(#"{"status":429,"data":{"items":[{"id":1,"musicNames":["Güneş"],"artistNames":["Işık"]}]}}"#)
        precondition(LyricsClient.rankedAMLL(denied, query: query).isEmpty)
        precondition(LyricsClient.rankedAMLL(.null, query: query).isEmpty)
    }

    static func testNetEase() throws {
        let songs = try json("""
        [
            {"id":1,"name":"Güneş","dt":120000,"ar":[{"name":"Other"}]},
            {"id":2,"name":"Güneş (Remix)","dt":120000,"ar":[{"name":"Işık"}]},
            {"id":3,"name":"Güneş","dt":180000,"ar":[{"name":"Işık"}]},
            {"id":4,"name":"Gunes (Official Video)","duration":121000,"artists":[{"name":"Isik"}]},
            {"id":5,"name":"Güneş","dt":120000,"ar":[{"name":"Işık"}],"al":{"name":"Yeni"}},
            {"id":5,"name":"Güneş","dt":120000,"ar":[{"name":"Işık"}]}
        ]
        """)
        precondition(LyricsClient.neteaseMatches(songs.array, query: query) == [5, 4])
        let yrc = try json("""
        {"code":200,"yrc":{"lyric":"[5000,1250](5000,500,0)Gün (5500,750,0)ışığı"},"lrc":{"lyric":"[00:05]Other"}}
        """)
        let y = synced(LyricsClient.neteaseLyrics(yrc))
        precondition(y[0].time == 5 && y[0].end == 6.25 && y[0].text == "Gün ışığı")
        precondition(y[0].words.map(\.start) == [5, 5.5])
        precondition(y[0].words.map(\.end) == [5.5, 6.25])
        let fallback = try json(#"{"code":200,"yrc":{"lyric":"bad"},"lrc":{"lyric":"[00:05.25]Gün"}}"#)
        let line = synced(LyricsClient.neteaseLyrics(fallback))[0]
        precondition(line.time == 5.25 && line.text == "Gün" && line.words.isEmpty)
        for bad in [#"{"code":200,"pureMusic":true,"lrc":{"lyric":"[00:00]Music"}}"#,
                    #"{"code":403,"lrc":{"lyric":"[00:05]Error"}}"#,
                    #"{"code":200,"nolyric":true,"lrc":{"lyric":"[00:00]No lyrics"}}"#] {
            let result = try json(bad)
            precondition(LyricsClient.neteaseLyrics(result) == nil)
        }
    }

    static func testCatalogues() throws {
        let xml = """
        <tt xmlns="http://www.w3.org/ns/ttml"><body><div>
        <p begin="5s" end="6.25s"><span begin="5s" dur="500ms">Gün</span> <span begin="5.5s" end="6.25s">ışığı</span></p>
        </div></body></tt>
        """
        let wrapped = try JSONSerialization.data(withJSONObject: ["data": ["ttml": xml]])
        let ttml = synced(LyricsClient.decodeCatalogue(wrapped, query: query))[0]
        precondition(ttml.text == "Gün ışığı" && ttml.time == 5 && ttml.end == 6.25)
        precondition(ttml.words.map(\.start) == [5, 5.5] && ttml.words.map(\.end) == [5.5, 6.25])
        precondition(LyricsClient.decodeWrapped(Data(xml.utf8))?.quality == 2)
        let lrc = Data("[00:05.25]<00:05.25>Gün <00:05.75>ışığı\n[00:07.00]Son".utf8)
        let lines = synced(LyricsClient.decodeCatalogue(lrc, query: query))
        precondition(lines.count == 2 && lines[0].words.map(\.start) == [5.25, 5.75])
        precondition(lines[0].words.map(\.end) == [5.75, 7] && lines[1].text == "Son")
        precondition(Lyrics.index(of: 7, in: lines) == 1)
        precondition(LyricsClient.decodeWrapped(lrc)?.quality == 2)
        let mismatched = try JSONSerialization.data(withJSONObject: ["artist": "Unknown", "ttml": xml])
        precondition(LyricsClient.decodeCatalogue(mismatched, query: query) == nil)
        let failed = try JSONSerialization.data(withJSONObject: ["success": false, "ttml": xml] as [String: Any])
        precondition(LyricsClient.decodeCatalogue(failed, query: query) == nil)
        for bad in ["", "<html>Denied</html>", "<!DOCTYPE tt>" + xml, "[00:05]", "not lyrics"] {
            precondition(LyricsClient.decodeCatalogue(Data(bad.utf8), query: query) == nil)
        }
    }

    static func main() async throws {
        let expected = ["youLyPlus", "betterLyrics", "lrclib", "netease", "amll", "qq", "kugou"]
        precondition(LyricsSource.allCases.map(\.rawValue) == expected)
        precondition(LyricsSource.allCases.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty })
        try testAMLL()
        try testNetEase()
        try testCatalogues()
        let client = LyricsClient()
        let noArtist = Song(id: "anonymous", title: "Title", artistLine: "")
        let noMatch = await client.lyrics(for: noArtist, sources: [.qq, .kugou, .netease, .amll, .betterLyrics])
        precondition(noMatch == nil)
        print("Lyrics providers passed. Source order, AMLL, NetEase, QQ/KuGou decoding, TTML/LRC/YRC timing and rejection checks.")
    }
}
