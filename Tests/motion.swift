import Foundation

@main struct MorphMotionTests {
    static func main() throws {
        func point(_ t: Double, _ v: Double) -> MorphPoint {
            MorphPoint(t: t, x: v, y: 1-v, z: v, width: 0.5)
        }
        var lane = MorphLane()
        precondition(lane.sample(1) == MorphPoint(t: 0, x: 0.5, y: 0.5, z: 0, width: 0.5))
        lane.append(point(.nan, 1))
        lane.append(point(-0.1, 0.5))
        precondition(lane.points.isEmpty)
        lane.append(point(0, 0))
        precondition(lane.sample(12) == point(0, 0))
        lane.append(point(0.01, 1))
        precondition(lane.sample(0.005) == point(0.005, 0.5))
        lane.append(point(0.01, 0.6))
        lane.append(point(0.009, 0.4))
        precondition(lane.sample(9) == point(0.01, 0.6))
        lane.append(point(0.02, 1))
        precondition(lane.points.count == 2 && lane.duration == 0.02)
        lane.points = [point(0, 0), point(1, 1), point(2, 0)]
        precondition(lane.sample(0.75) == point(0.75, 0.75))
        precondition(lane.sample(1.25) == point(1.25, 0.75))
        precondition(lane.sample(-1) == point(0, 0))
        precondition(lane.sample(.nan) == point(0, 0))
        precondition(lane.sample(.infinity) == point(2, 0))
        lane.append(MorphPoint(t: 4, x: -1, y: .nan, z: .infinity, width: 100))
        precondition(lane.sample(4) == MorphPoint(t: 4, x: 0, y: 0.5, z: 0, width: 1))
        lane = MorphLane()
        for frame in 0...37_000 {
            let t = Double(frame)/120
            lane.append(point(t, min(1, t / 300)))
        }
        precondition(lane.duration == 300 && (8999...9002).contains(lane.points.count))
        for (a,b) in zip(lane.points, lane.points.dropFirst()) { precondition(a.t < b.t) }
        for frame in 0...30_000 {
            let t = Double(frame)/100
            precondition(abs(lane.sample(t).x - t/300) < 1e-9)
        }
        let bytes = try JSONEncoder().encode(lane)
        let decoded = try JSONDecoder().decode(MorphLane.self, from: bytes)
        precondition(decoded == lane)
        print("PASS motion · 300 s, 120 Hz ingestion, 30 Hz bound, interpolation, limits and Codable")
    }
}
