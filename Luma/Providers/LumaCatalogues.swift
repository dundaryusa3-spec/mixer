import Foundation

extension LyricsClient {
    private static func normalized(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                  locale: Locale(identifier: "en_US_POSIX"))
        return folded.replacingOccurrences(of: "ı", with: "i").filter { $0.isLetter || $0.isNumber }
    }

    private static func trackKey(_ value: String) -> String {
        // Keep edition labels (live, remix, acoustic), which usually imply different timing.
        let clean = value.replacingOccurrences(
            of: #"(?i)\s*[\(\[]\s*(?:(?:feat\.?|ft\.?|featuring)\s+[^\]\)]+|(?:official\s+)?(?:audio|music video|lyric video|lyrics|video))\s*[\)\]]"#,
            with: "", options: .regularExpression)
        return normalized(clean)
    }

    private static func artistKeys(_ values: [String]) -> Set<String> {
        var keys = Set<String>()
        for value in values {
            keys.insert(normalized(value))
            let names = value.replacingOccurrences(
                of: #"(?i)\s+(?:feat\.?|ft\.?|featuring|&|x)\s+|[,;、，]"#,
                with: "\n", options: .regularExpression)
            for name in names.split(separator: "\n") {
                keys.insert(normalized(String(name)))
            }
        }
        keys.remove("")
        return keys
    }

    /// Returns nil for a different recording. Exact spellings and close durations break ties.
    static func matchScore(_ query: Query, titles: [String], artists: [String], duration: TimeInterval?) -> Double? {
        let title = trackKey(query.title)
        let requested = artistKeys([query.artist])
        guard !title.isEmpty, titles.contains(where: { trackKey($0) == title }),
              !requested.isEmpty, !requested.isDisjoint(with: artistKeys(artists)) else { return nil }
        var score = titles.contains(where: { normalized($0) == normalized(query.title) }) ? 0.8 : 0.75
        if let target = query.duration, target.isFinite, target > 0, let duration, duration > 0 {
            let delta = abs(target - duration)
            let tolerance = min(9.0, max(3.0, target * 0.04))
            guard delta <= tolerance else { return nil }
            score += 0.2 - 0.15 * (delta / tolerance)
        }
        return score
    }

    /// The three catalogues share a transport. A disabled catalogue is never retried as a mirror.
    func catalogue(_ query: Query, source: LyricsSource) async -> Lyrics? {
        let path: String
        switch source {
        case .betterLyrics: path = "getLyrics"
        case .qq: path = "qq/getLyrics"
        case .kugou: path = "kugou/getLyrics"
        default: return nil
        }
        guard !query.artist.isEmpty, !query.title.isEmpty else { return nil }
        var params = ["s": query.title, "a": query.artist]
        if let album = query.album, !album.isEmpty { params["al"] = album }
        if let duration = query.duration, duration.isFinite, duration > 0, duration < 86400 {
            params["d"] = String(Int(duration.rounded()))
        }
        guard let data = await fetch("https://lyrics-api.boidu.dev/" + path, params) else { return nil }
        return Self.decodeCatalogue(data, query: query)
    }

    static func timedText(_ text: String) -> Lyrics? {
        guard !text.localizedCaseInsensitiveContains("<!DOCTYPE"),
              case .synced(let lines)? = Lyrics.parseAny(text),
              lines.contains(where: { !$0.text.isEmpty }),
              lines.allSatisfy({ $0.time.isFinite && $0.time >= 0 && $0.time < 86400 }) else { return nil }
        return .synced(lines)
    }

    static func decodeCatalogue(_ data: Data, query: Query) -> Lyrics? {
        guard let body = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}"))),
              !body.isEmpty else { return nil }
        if body.first == "<" || body.first == "[" { return timedText(body) }
        guard let root = try? JSON(data: data), root.isObject,
              root["success"].bool != false, root["error"].nonEmpty == nil,
              !root["error"].isObject, root["error"].bool != true else { return nil }
        for payload in [root, root["data"]] where payload.isObject {
            let title = payload["songName"].nonEmpty ?? payload["trackName"].nonEmpty ?? payload["title"].nonEmpty
            let artist = payload["artistName"].nonEmpty ?? payload["artist"].nonEmpty
            if title != nil || artist != nil {
                let seconds = payload["durationMs"].double.map { $0 / 1000 } ?? payload["duration"].double
                let duration = seconds.map { $0 > 86400 ? $0 / 1000 : $0 }
                guard matchScore(query, titles: [title ?? query.title], artists: [artist ?? query.artist],
                                 duration: duration) != nil else { return nil }
            }
        }
        var fallback: Lyrics?
        for payload in [root, root["data"], root["lyrics"], root["lrc"]] {
            for key in ["ttml", "lyrics", "lrc", "lyric", "syncedLyrics", "content", "text", "data"] {
                guard let text = payload[key].nonEmpty else { continue }
                if let parsed = timedText(text) {
                    if parsed.quality == 2 { return parsed }
                    fallback = parsed
                } else if fallback == nil, ["lyrics", "lyric", "text"].contains(key),
                          text.contains("\n"), !text.hasPrefix("["), !text.hasPrefix("<"),
                          !text.hasPrefix("{") {
                    fallback = .plain(text)
                }
            }
        }
        return fallback
    }

    func netease(_ query: Query) async -> Lyrics? {
        guard !query.title.isEmpty, !query.artist.isEmpty else { return nil }
        let search = ["s": query.title + " " + query.artist, "type": "1", "limit": "12", "offset": "0"]
        guard let data = await fetch("https://music.163.com/api/cloudsearch/pc", search),
              let response = try? JSON(data: data), response["code"].int == 200 else { return nil }
        for id in Self.neteaseMatches(response["result"]["songs"].array, query: query).prefix(2) {
            if Task.isCancelled { return nil }
            let params = ["id": String(id), "lv": "-1", "kv": "-1", "tv": "-1", "rv": "-1", "yv": "1"]
            guard let data = await fetch("https://music.163.com/api/song/lyric/v1", params),
                  let json = try? JSON(data: data), let lyrics = Self.neteaseLyrics(json) else { continue }
            return lyrics
        }
        return nil
    }

    static func neteaseMatches(_ songs: [JSON], query: Query) -> [Int] {
        var scored: [(id: Int, score: Double)] = []
        for song in songs {
            guard let id = song["id"].int, id > 0, let title = song["name"].nonEmpty else { continue }
            var titles = [title]
            for key in ["alia", "alias", "tns", "transNames"] {
                titles += song[key].array.compactMap(\.nonEmpty)
            }
            var artists: [String] = []
            for artist in song["ar"].array + song["artists"].array {
                if let name = artist["name"].nonEmpty { artists.append(name) }
                artists += artist["alias"].array.compactMap(\.nonEmpty)
            }
            let seconds = (song["dt"].double ?? song["duration"].double).map { $0 / 1000 }
            guard var score = matchScore(query, titles: titles, artists: artists, duration: seconds) else { continue }
            if let album = query.album, !album.isEmpty,
               let record = song["al"]["name"].nonEmpty ?? song["album"]["name"].nonEmpty,
               normalized(record) == normalized(album) { score += 0.03 }
            scored.append((id, score))
        }
        var seen = Set<Int>()
        return scored.sorted { $0.score > $1.score }.compactMap { seen.insert($0.id).inserted ? $0.id : nil }
    }

    static func neteaseLyrics(_ response: JSON) -> Lyrics? {
        guard response["code"].int == 200, response["nolyric"].bool != true,
              response["pureMusic"].bool != true, response["uncollected"].bool != true else { return nil }
        if let text = response["yrc"]["lyric"].nonEmpty, let lyrics = parseYRC(text) { return lyrics }
        guard let text = response["lrc"]["lyric"].nonEmpty else { return nil }
        return timedText(text)
    }

    /// NetEase YRC uses absolute millisecond time for both the line and each syllable.
    static func parseYRC(_ text: String) -> Lyrics? {
        let header = /^\[(\d{1,8}),(\d{1,8})\]/
        let token = /\((\d{1,8}),(\d{1,8}),-?\d+\)/
        var lines: [LyricLine] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            guard let line = raw.firstMatch(of: header), let start = Double(line.output.1),
                  let span = Double(line.output.2), span > 0 else { continue }
            let content = raw[line.range.upperBound...]
            let matches = content.matches(of: token)
            var words: [LyricWord] = []
            for (index, match) in matches.enumerated() {
                let end = index + 1 < matches.count ? matches[index + 1].range.lowerBound : content.endIndex
                let segment = content[match.range.upperBound..<end]
                let trimmed = segment.trimmingCharacters(in: .whitespaces)
                if segment.first?.isWhitespace == true, !words.isEmpty { words[words.count - 1].spaceAfter = true }
                guard !trimmed.isEmpty, let time = Double(match.output.1), let length = Double(match.output.2),
                      time >= start, time < start + span, length > 0 else { continue }
                words.append(LyricWord(text: trimmed, start: time / 1000, end: (time + length) / 1000,
                                       spaceAfter: segment.last?.isWhitespace == true))
            }
            guard !words.isEmpty else { continue }
            let end = max((start + span) / 1000, words.last?.end ?? 0)
            lines.append(LyricLine(id: lines.count, time: start / 1000, text: Lyrics.joined(words), words: words, end: end))
        }
        return lines.isEmpty ? nil : .synced(Lyrics.finish(lines))
    }
}
