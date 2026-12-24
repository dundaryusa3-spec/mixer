#if os(iOS)
import ActivityKit

nonisolated struct MixerStatus: ActivityAttributes {
    nonisolated struct ContentState: Codable, Hashable {
        let title: String
        let artist: String
        let looping: Bool
        let eq: Bool
        let playing: Bool
    }
    let session: String
}
#endif
