import ActivityKit
struct BuildPulse: ActivityAttributes {
    struct ContentState: Codable, Hashable { var status: String }
    var name: String
}