import Foundation
import Testing
@testable import KodaCore

@Suite struct LumaCatalogueTests {
    private let query = LyricsClient.Query(title: "Güneş", artist: "Işık", album: "Yeni", duration: 120)

    @Test func independentSourcesKeepTheOriginalOrder() {
        let registered = LyricsSource.allCases.map(\.rawValue)
        #expect(Array(registered.prefix(3)) == ["youLyPlus", "betterLyrics", "lrclib"])
        #expect(Set(registered) == Set(["youLyPlus", "betterLyrics", "lrclib", "netease", "amll", "qq", "kugou"]))
        #expect(Set(registered).count == registered.count)
    }

    @Test func rejectsWrongArtistOrCutAndRanksBothNetEaseShapes() throws {
        let results = try JSON(data: Data("""
        [
          {"id":1,"name":"Güneş","dt":120000,"ar":[{"name":"Other"}]},
          {"id":2,"name":"Güneş (Live)","dt":120000,"ar":[{"name":"Işık"}]},
          {"id":3,"name":"Güneş","dt":240000,"ar":[{"name":"Işık"}]},
          {"id":4,"name":"Gunes (Official Video)","duration":121000,"artists":[{"name":"Isik"}]},
          {"id":5,"name":"Güneş","dt":120000,"ar":[{"name":"Işık"}],"al":{"name":"Yeni"}},
          {"id":5,"name":"Güneş","dt":120000,"ar":[{"name":"Işık"}]}
        ]
        """.utf8))
        #expect(LyricsClient.neteaseMatches(results.array, query: query) == [5, 4])
    }

    @Test func neteaseParsesAbsoluteWordTimesAndFallsBackToLRC() throws {
        let yrc = "[5000,1250](5000,500,0)Gün (5500,750,0)ışığı"
        let response = JSON(["code": 200, "yrc": ["lyric": yrc], "lrc": ["lyric": "[00:05]Different"]] as [String: Any])
        let parsed = try #require(LyricsClient.neteaseLyrics(response))
        guard case let .synced(lines) = parsed else { Issue.record("YRC timing missing"); return }
        let first = try #require(lines.first)
        #expect(first.time == 5)
        #expect(first.end == 6.25)
        #expect(first.text == "Gün ışığı")
        #expect(first.words.map(\.start) == [5.0, 5.5])
        let lrc = JSON(["code": 200, "yrc": ["lyric": "bad"], "lrc": ["lyric": "[00:05]Gün"]] as [String: Any])
        #expect(LyricsClient.neteaseLyrics(lrc)?.quality == 1)
        let instrumental = JSON(["code": 200, "pureMusic": true, "lrc": ["lyric": "[00:00]Music"]] as [String: Any])
        #expect(LyricsClient.neteaseLyrics(instrumental) == nil)
    }

    @Test func rawAndWrappedLyricsAreValidated() throws {
        let lrc = Data("[00:05.00]Gün ışığı".utf8)
        #expect(LyricsClient.decodeCatalogue(lrc, query: query)?.quality == 1)
        let xml = #"<tt><body><div><p begin="5s" end="6s"><span begin="5s" end="5.5s">Gün</span></p></div></body></tt>"#
        let wrapped = try JSONSerialization.data(withJSONObject: ["data": ["ttml": xml]])
        #expect(LyricsClient.decodeCatalogue(wrapped, query: query)?.quality == 2)
        let wrong = try JSONSerialization.data(withJSONObject: ["artist": "Other", "ttml": xml])
        #expect(LyricsClient.decodeCatalogue(wrong, query: query) == nil)
        let failed = try JSONSerialization.data(withJSONObject: ["success": false, "ttml": xml] as [String: Any])
        #expect(LyricsClient.decodeCatalogue(failed, query: query) == nil)
        #expect(LyricsClient.decodeCatalogue(Data("<html>Error</html>".utf8), query: query) == nil)
    }
}
