import Foundation

nonisolated struct MorphPoint: Codable, Sendable, Equatable {
    var t: Double
    var x: Double
    var y: Double
    var z: Double
    var width: Double

    init(t: Double, x: Double, y: Double, z: Double, width: Double) {
        self.t = t
        self.x = x
        self.y = y
        self.z = z
        self.width = width
    }

    fileprivate static let neutral = MorphPoint(t: 0, x: 0.5, y: 0.5, z: 0, width: 0.5)

    fileprivate func normalized() -> Self {
        func clamp(_ v: Double, _ fallback: Double) -> Double {
            v.isFinite ? min(1, max(0, v)) : fallback
        }
        return Self(t: min(300, max(0, t)), x: clamp(x, 0.5), y: clamp(y, 0.5),
                    z: clamp(z, 0), width: clamp(width, 0.5))
    }
}

nonisolated struct MorphLane: Codable, Sendable, Equatable {
    private var samples = [MorphPoint]()
    var points: [MorphPoint] {
        get { samples }
        set {
            samples.removeAll(keepingCapacity: true)
            for point in newValue { append(point) }
        }
    }
    var duration: Double { samples.last?.t ?? 0 }

    init() {}

    // Preserve the two endpoints of a sub-frame gesture. Later events in the
    // same 1/30 second bucket replace its latest event without quantizing time.
    mutating func append(_ point: MorphPoint) {
        guard point.t.isFinite, point.t >= 0 else { return }
        let p = point.normalized()
        if let last = samples.last {
            guard point.t >= last.t else { return }
            if last.t == 300, point.t > 300 { return }
            if last.t == p.t || (samples.count > 1 && Int(p.t * 30) == Int(last.t * 30)) {
                samples[samples.count - 1] = p
                return
            }
        }
        samples.append(p)
    }

    func sample(_ time: Double) -> MorphPoint {
        guard let first = samples.first, let last = samples.last else { return .neutral }
        if time.isNaN || time <= first.t { return first }
        if time >= last.t { return last }
        var lo = 0
        var hi = samples.count - 1
        while hi - lo > 1 {
            let mid = lo + (hi - lo) / 2
            if samples[mid].t <= time { lo = mid } else { hi = mid }
        }
        let a = samples[lo]
        let b = samples[hi]
        let f = (time - a.t) / (b.t - a.t)
        func lerp(_ u: Double, _ v: Double) -> Double { u + f * (v - u) }
        return MorphPoint(t: time, x: lerp(a.x, b.x), y: lerp(a.y, b.y),
                          z: lerp(a.z, b.z), width: lerp(a.width, b.width))
    }

    private enum Keys: String, CodingKey { case points }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        var events = try c.nestedUnkeyedContainer(forKey: .points)
        while !events.isAtEnd {
            try append(events.decode(MorphPoint.self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(samples, forKey: .points)
    }
}

#if os(iOS)
import SwiftUI

private enum TracePalette {
    static let cool: [Color] = [
        Color(red: 0.42, green: 1, blue: 0.89), Color(red: 0.37, green: 0.71, blue: 1),
        Color(red: 0.81, green: 0.62, blue: 1), Color(red: 1, green: 0.51, blue: 0.78)
    ]
    static let hot: [Color] = [
        Color(red: 1, green: 0.37, blue: 0.27), Color(red: 1, green: 0.66, blue: 0.29),
        Color(red: 1, green: 0.29, blue: 0.56), Color(red: 0.94, green: 0.61, blue: 1)
    ]
    static func values(_ p: MorphPoint) -> [Double] { [p.x, p.y, p.z, p.width] }
    static let leading: CGFloat = 37
    static let trailing: CGFloat = 13
    static let top: CGFloat = 9
    static let pitch: CGFloat = 27
    static func y(_ row: Int, _ amount: Double) -> CGFloat {
        top + CGFloat(row) * pitch + 22 - CGFloat(amount) * 19
    }
}

private struct MorphTrace: View, Equatable {
    let lane: MorphLane
    let rage: Bool

    var body: some View {
        Canvas { ctx, size in
            let left = TracePalette.leading
            let span = max(1, size.width - left - TracePalette.trailing)
            let end = lane.duration
            let colors = rage ? TracePalette.hot : TracePalette.cool
            let captions = ["X", "Y", "Z", "W"]
            let count = max(1, min(384, Int(span.rounded(.up))))
            let gridTop = TracePalette.top
            let gridBottom = gridTop + TracePalette.pitch * 4
            var lines = Array(repeating: Path(), count: 4)
            for i in 0...count {
                let f = Double(i) / Double(count)
                let values = TracePalette.values(lane.sample(end * f))
                for k in 0..<4 {
                    let p = CGPoint(x: left + span * CGFloat(f), y: TracePalette.y(k, values[k]))
                    if i == 0 { lines[k].move(to: p) } else { lines[k].addLine(to: p) }
                }
            }
            for i in 0...16 {
                let x = left + CGFloat(i) * span / 16
                let r = CGRect(x: x, y: gridTop, width: 0.75, height: gridBottom - gridTop)
                ctx.fill(Path(r), with: .color(.white.opacity(i % 4 == 0 ? 0.13 : 0.04)))
            }
            for k in 0..<4 {
                let base = gridTop + CGFloat(k + 1) * TracePalette.pitch - 1
                let tint = colors[k]
                let text = Text(captions[k]).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundColor(tint)
                ctx.draw(text, at: CGPoint(x: 19, y: base - 13))
                var area = lines[k]
                area.addLine(to: CGPoint(x: left + span, y: base))
                area.addLine(to: CGPoint(x: left, y: base))
                area.closeSubpath()
                ctx.fill(area, with: .linearGradient(Gradient(colors: [tint.opacity(0.34), tint.opacity(0.015)]),
                    startPoint: CGPoint(x: left, y: base - 24), endPoint: CGPoint(x: left, y: base)))
                ctx.stroke(lines[k], with: .color(tint.opacity(0.12)), lineWidth: 5)
                ctx.stroke(lines[k], with: .color(tint), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            for i in 0...2 {
                let label = String(format: "%.2f s", end * Double(i) / 2)
                let text = Text(label).font(.system(size: 10, design: .monospaced)).foregroundColor(.white.opacity(0.6))
                let anchor: UnitPoint = i == 0 ? .leading : (i == 2 ? .trailing : .center)
                ctx.draw(text, at: CGPoint(x: left + span * CGFloat(i) / 2, y: gridBottom + 11), anchor: anchor)
            }
        }
    }
}

struct MorphTimeline: View {
    let lane: MorphLane
    let cursor: Double
    let rage: Bool
    let onSeek: (Double) -> Void
    @GestureState private var scrubbing = false

    init(lane: MorphLane, cursor: Double, rage: Bool, onSeek: @escaping (Double) -> Void) {
        self.lane = lane
        self.cursor = cursor
        self.rage = rage
        self.onSeek = onSeek
    }

    private var position: Double {
        cursor.isFinite ? min(lane.duration, max(0, cursor)) : 0
    }

    var body: some View {
        GeometryReader { proxy in
            let left = TracePalette.leading
            let span = max(1, proxy.size.width - left - TracePalette.trailing)
            let fraction = lane.duration > 0 ? position / lane.duration : 0
            let x = left + span * CGFloat(fraction)
            let colors = rage ? TracePalette.hot : TracePalette.cool
            ZStack(alignment: .topLeading) {
                MorphTrace(lane: lane, rage: rage).equatable()
                Canvas { ctx, _ in
                    let values = TracePalette.values(lane.sample(position))
                    let height = TracePalette.pitch * 4
                    let rect = CGRect(x: x - 0.7, y: TracePalette.top, width: 1.4, height: height)
                    ctx.fill(Path(rect), with: .color(.white.opacity(0.85)))
                    for k in 0..<4 {
                        let y = TracePalette.y(k, values[k])
                        let ring = CGRect(x: x - 4, y: y - 4, width: 8, height: 8)
                        let spread: CGFloat = scrubbing ? -6 : -3
                        ctx.fill(Path(ellipseIn: ring.insetBy(dx: spread, dy: spread)), with: .color(colors[k].opacity(0.22)))
                        ctx.fill(Path(ellipseIn: ring), with: .color(colors[k]))
                        ctx.fill(Path(ellipseIn: ring.insetBy(dx: 2, dy: 2)), with: .color(.white))
                    }
                }
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($scrubbing) { _, active, _ in active = true }
                .onChanged { event in
                    guard lane.duration > 0 else { return }
                    let f = min(1, max(0, (event.location.x - left) / span))
                    onSeek(Double(f) * lane.duration)
                })
        }
        .frame(height: 144)
        .background(.black.opacity(rage ? 0.38 : 0.27), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.1)).allowsHitTesting(false))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("X, Y, depth and stereo width automation")
        .accessibilityValue(String(format: "%.2f of %.2f seconds", position, lane.duration))
        .accessibilityAdjustableAction { action in
            let delta = max(1.0 / 30.0, lane.duration / 100)
            onSeek(min(lane.duration, max(0, position + (action == .increment ? delta : -delta))))
        }
    }
}
#endif
