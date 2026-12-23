import Foundation

extension LyricsClient {
    private static let amllBase = "https://api.amll.dev/v1/lyrics/"

    static func rankedAMLL(_ response: JSON, query: Query) -> [Int] {
        guard response["status"].int == 200 else { return [] }
        var scores: [Int: Double] = [:]
        for song in response["data"]["items"].array {
            let titles = song["musicNames"].array.compactMap(\.nonEmpty)
            let artists = song["artistNames"].array.compactMap(\.nonEmpty)
            guard let id = song["id"].int, id > 0,
                  let quality = Self.matchScore(query, titles: titles, artists: artists, duration: nil) else { continue }
            let albums = song["albumNames"].array.compactMap(\.nonEmpty)
            let albumMatches = query.album.map { target in
                albums.contains { $0.localizedCaseInsensitiveCompare(target) == .orderedSame }
            } ?? false
            scores[id] = max(scores[id] ?? 0, quality + (albumMatches ? 0.06 : 0))
        }
        return scores.keys.sorted {
            let left = scores[$0, default: 0], right = scores[$1, default: 0]
            return left == right ? $0 < $1 : left > right
        }
    }

    func amll(_ query: Query) async -> Lyrics? {
        guard !query.title.isEmpty, !query.artist.isEmpty else { return nil }
        let params = ["musicName": query.title, "artistName": query.artist, "pageSize": "20"]
        guard let data = await fetch(Self.amllBase + "search", params),
              let result = try? JSON(data: data) else { return nil }
        // The DB's own ID resolves Apple, Spotify, QQ and NetEase entries without a platform session.
        for id in Self.rankedAMLL(result, query: query).prefix(3) {
            guard !Task.isCancelled,
                  let body = await fetch(Self.amllBase + "get", ["id": String(id)]),
                  let item = try? JSON(data: body), item["status"].int == 200 else { return nil }
            guard item["data"]["id"].int == id, let ttml = item["data"]["lyrics"].nonEmpty,
                  !ttml.localizedCaseInsensitiveContains("<!DOCTYPE"),
                  let lines = Lyrics.parseTTML(ttml), !lines.isEmpty else { continue }
            if let duration = query.duration, duration > 0, let end = lines.last?.time, end > duration + 3 { continue }
            return .synced(lines)
        }
        return nil
    }
}
