#if os(iOS)
import Foundation
import KodaCore
import SwiftUI

struct AuroraStars: View {
    var body: some View {
        Canvas(opaque: true) { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.004)))
            // Fixed locations keep the sky still through lyric changes and view updates.
            var seed: UInt64 = 0x4155524F5241
            func unit() -> Double {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return Double(seed >> 32) / 4294967296.0
            }
            let unitSize = max(0.55, min(size.width, size.height) / 740)
            for i in 0..<118 {
                let x = size.width * CGFloat(0.18 + 0.82 * sqrt(unit()))
                let y = size.height * CGFloat(unit())
                let point = CGPoint(x: x, y: y)
                let bright = i.isMultiple(of: 8)
                let radius = unitSize * CGFloat(bright ? 1.1 + unit() * 1.3 : 0.36 + unit() * 0.78)
                let tint = i.isMultiple(of: 3)
                    ? Color(red: 0.69, green: 0.76, blue: 1)
                    : Color(red: 0.78, green: 0.95, blue: 0.94)
                let alpha = bright ? 0.58 + 0.33 * unit() : 0.12 + 0.38 * unit()
                let edge = radius * (bright ? 3.2 : 1.6)
                let bounds = CGRect(x: x - edge, y: y - edge, width: 2 * edge, height: 2 * edge)
                let glow = Gradient(stops: [
                    .init(color: tint.opacity(alpha), location: 0),
                    .init(color: tint.opacity(alpha * 0.68), location: 0.25),
                    .init(color: tint.opacity(alpha * 0.12), location: 0.56),
                    .init(color: .clear, location: 1)
                ])
                context.fill(Path(ellipseIn: bounds), with: .radialGradient(glow, center: point,
                                                                           startRadius: 0, endRadius: edge))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct AuroraDial: View {
    let artwork: Artwork?
    let step: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        GeometryReader { geometry in
            let side = max(0, min(geometry.size.width, geometry.size.height))
            let turn = -15.0 * Double(step)
            ZStack {
                halo(side: side)
                AuroraMechanism(.bezel)
                    .frame(width: side * 1020 / 980, height: side * 1020 / 980)
                AuroraMechanism(.drive)
                    .rotationEffect(.degrees(turn))
                disc(side: side)
                AuroraMechanism(.hands)
                    .rotationEffect(.degrees(turn))
                AuroraMechanism(.hub)
                    .rotationEffect(.degrees(-turn * 1.5))
                satellites(side: side, turn: turn)
            }
            .frame(width: side, height: side)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
            .animation(reduceMotion ? nil : .timingCurve(0.23, 0.83, 0.29, 1, duration: 0.55), value: step)
        }
        .aspectRatio(1, contentMode: .fit)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func halo(side: CGFloat) -> some View {
        let glow = Color(red: 0.32, green: 0.36, blue: 0.46)
        return RadialGradient(stops: [
            .init(color: glow.opacity(0.74), location: 0),
            .init(color: glow.opacity(0.66), location: 0.54),
            .init(color: glow.opacity(0.35), location: 0.69),
            .init(color: glow.opacity(0.09), location: 0.85),
            .init(color: .clear, location: 1)
        ], center: .center, startRadius: 0, endRadius: side * 0.72)
        .frame(width: side * 1.44, height: side * 1.44)
        .overlay {
            Circle()
                .strokeBorder(Color(red: 0.72, green: 0.86, blue: 0.91).opacity(0.18),
                              lineWidth: side * 0.00135)
                .frame(width: side * 1.214, height: side * 1.214)
        }
    }

    private func disc(side: CGFloat) -> some View {
        let diameter = side * 0.74
        return ZStack {
            LinearGradient(colors: [
                Color(red: 0.16, green: 0.22, blue: 0.36),
                Color(red: 0.23, green: 0.34, blue: 0.41),
                Color(red: 0.39, green: 0.47, blue: 0.46)
            ], startPoint: .top, endPoint: .bottom)
            ArtworkView(artwork: artwork, size: 400, cornerRadius: 0, fillsFrame: true)
                .saturation(0.48)
                .contrast(0.94)
                .opacity(reduceTransparency ? 0.84 : 0.57)
                .id(artwork?.url)
                .transition(.opacity)
            LinearGradient(colors: [
                Color(red: 0.09, green: 0.14, blue: 0.27).opacity(0.36),
                Color(red: 0.12, green: 0.26, blue: 0.33).opacity(0.14),
                Color(red: 0.34, green: 0.48, blue: 0.44).opacity(0.20)
            ], startPoint: .top, endPoint: .bottom)
        }
        .frame(width: diameter, height: diameter)
        .clipShape(Circle())
        .overlay {
            Circle().strokeBorder(Color(red: 0.81, green: 0.96, blue: 1).opacity(0.49),
                                  lineWidth: side * 0.0022)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.34), value: artwork?.url)
    }

    @ViewBuilder
    private func satellites(side: CGFloat, turn: Double) -> some View {
        let scale = side / 980
        ForEach(AuroraWheel.allCases, id: \.rawValue) { wheel in
            let size = wheel.radius * 2.08 * scale
            AuroraMechanism(.wheel(wheel))
                .frame(width: size, height: size)
                .rotationEffect(.degrees(-turn * 40 / Double(wheel.teeth)))
                .offset(x: wheel.center.x * scale, y: wheel.center.y * scale)
        }
    }
}

private enum AuroraWheel: Int, CaseIterable {
    case upperLeft, right, lowerLeft, crown, winding, pinion, balance

    var center: CGPoint {
        switch self {
        case .upperLeft: CGPoint(x: -130, y: -179)
        case .right: CGPoint(x: 220, y: -23)
        case .lowerLeft: CGPoint(x: -90, y: 202)
        case .crown: CGPoint(x: 85, y: -319)
        case .winding: CGPoint(x: 136, y: 332)
        case .pinion: CGPoint(x: 216, y: 329)
        case .balance: CGPoint(x: 289, y: 323)
        }
    }

    var radius: CGFloat {
        switch self {
        case .crown: 119
        case .winding: 144
        case .pinion: 22
        default: 68
        }
    }

    var teeth: Int {
        switch self {
        case .crown: 20
        case .winding: 28
        case .pinion: 10
        default: 16
        }
    }
}

// Paths are static in dial coordinates. Each gear rotates as one SwiftUI layer.
private struct AuroraMechanism: View {
    enum Layer {
        case bezel, drive, hands, hub, wheel(AuroraWheel)
    }

    let layer: Layer
    init(_ layer: Layer) { self.layer = layer }

    var body: some View {
        Canvas { context, size in
            let width: CGFloat
            switch layer {
            case .bezel: width = 1020
            case .wheel(let wheel): width = wheel.radius * 2.08
            default: width = 980
            }
            let scale = min(size.width, size.height) / width
            guard scale > 0 else { return }
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: scale, y: scale)
            switch layer {
            case .bezel: drawBezel(&context)
            case .drive: drawDrive(&context)
            case .hands: drawHands(&context)
            case .hub: drawHub(&context)
            case .wheel(let wheel): drawWheel(wheel, &context)
            }
        }
    }

    private let steel = Color(red: 0.70, green: 0.77, blue: 0.92)
    private let ice = Color(red: 0.80, green: 0.91, blue: 0.96)

    private func point(_ angle: CGFloat, _ radius: CGFloat) -> CGPoint {
        let radians = angle * CGFloat.pi / 180
        return CGPoint(x: cos(radians) * radius, y: sin(radians) * radius)
    }

    private func circle(_ radius: CGFloat, center: CGPoint = .zero) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                               width: radius * 2, height: radius * 2))
    }

    private func gear(_ teeth: Int, tip: CGFloat, base: CGFloat) -> Path {
        let pitch = 360 / CGFloat(teeth)
        var path = Path()
        path.move(to: point(0, base))
        for index in 0..<teeth {
            let angle = CGFloat(index) * pitch
            path.addLine(to: point(angle + 0.24 * pitch, base))
            path.addLine(to: point(angle + 0.36 * pitch, tip))
            path.addLine(to: point(angle + 0.64 * pitch, tip))
            path.addLine(to: point(angle + 0.76 * pitch, base))
            path.addLine(to: point(angle + pitch, base))
        }
        path.closeSubpath()
        return path
    }

    private func drawBezel(_ context: inout GraphicsContext) {
        context.stroke(circle(489), with: .color(ice.opacity(0.20)), lineWidth: 1.2)
        var ticks = Path()
        var hours = Path()
        for index in 0..<60 {
            let angle = CGFloat(index) * 6 - 3
            if index.isMultiple(of: 5) {
                hours.move(to: point(angle, 489))
                hours.addLine(to: point(angle, 507))
            } else {
                ticks.move(to: point(angle, 489))
                ticks.addLine(to: point(angle, 497))
            }
        }
        context.stroke(ticks, with: .color(steel.opacity(0.22)), lineWidth: 1.4)
        context.stroke(hours, with: .color(steel.opacity(0.37)), lineWidth: 2)
    }

    private func drawDrive(_ context: inout GraphicsContext) {
        let path = gear(40, tip: 436, base: 422)
        context.fill(path, with: .color(steel.opacity(0.07)))
        context.stroke(path, with: .color(steel.opacity(0.57)), lineWidth: 2.8)
        context.stroke(circle(392), with: .color(ice.opacity(0.24)), lineWidth: 1)
        context.stroke(circle(374), with: .color(ice.opacity(0.21)), lineWidth: 1)
        context.fill(circle(374), with: .color(Color.teal.opacity(0.10)))
        for index in 0..<12 {
            let center = point(15 + CGFloat(index) * 30, 409)
            context.stroke(circle(3.3, center: center), with: .color(steel.opacity(0.33)), lineWidth: 1.3)
        }
    }

    private func drawHands(_ context: inout GraphicsContext) {
        var rays = Path()
        var hands = Path()
        for index in 0..<24 {
            let angle = CGFloat(index) * 15
            rays.move(to: point(angle, 86))
            rays.addLine(to: point(angle, 362))
            if index.isMultiple(of: 4) {
                let center = point(angle + 15, 223)
                context.stroke(circle(61, center: center), with: .color(ice.opacity(0.47)), lineWidth: 2)
                hands.move(to: point(angle - 15, 86))
                hands.addLine(to: point(angle - 15, 362))
            }
        }
        context.stroke(rays, with: .color(ice.opacity(0.07)), lineWidth: 1.1)
        context.stroke(hands, with: .color(ice.opacity(0.47)), lineWidth: 2.2)
        for radius: CGFloat in [128, 256] {
            context.stroke(circle(radius), with: .color(ice.opacity(0.17)), lineWidth: 1.2)
        }
    }

    private func drawHub(_ context: inout GraphicsContext) {
        context.stroke(gear(12, tip: 94, base: 86), with: .color(steel.opacity(0.80)), lineWidth: 2.6)
        context.fill(circle(85), with: .color(Color(red: 0.20, green: 0.30, blue: 0.37).opacity(0.32)))
        context.stroke(circle(86), with: .color(ice.opacity(0.65)), lineWidth: 2.2)
        context.stroke(circle(6.2), with: .color(steel.opacity(0.75)), lineWidth: 1.8)
        context.fill(circle(2.5), with: .color(ice.opacity(0.36)))
    }

    private func drawWheel(_ wheel: AuroraWheel, _ context: inout GraphicsContext) {
        let radius = wheel.radius
        let primary = wheel == .crown || wheel == .balance || wheel == .winding
        let outline = gear(wheel.teeth, tip: radius, base: radius * 0.91)
        context.fill(outline, with: .color(steel.opacity(primary ? 0.075 : 0.03)))
        context.stroke(outline, with: .color(steel.opacity(primary ? 0.62 : 0.35)), lineWidth: 2)
        context.stroke(circle(wheel == .pinion ? 3 : 4.8), with: .color(ice.opacity(0.48)), lineWidth: 1.4)
        if wheel == .crown {
            for r: CGFloat in [62, 74, 86, 99] {
                context.stroke(circle(r), with: .color(ice.opacity(r == 62 ? 0.44 : 0.22)), lineWidth: 1.2)
            }
            var pointer = Path()
            pointer.move(to: point(-75, 30))
            pointer.addLine(to: point(105, 102))
            context.stroke(pointer, with: .color(ice.opacity(0.52)), lineWidth: 2)
        }
        if wheel == .winding || wheel == .balance {
            let holes = wheel == .winding ? 6 : 4
            context.stroke(circle(radius * 0.86), with: .color(ice.opacity(0.36)), lineWidth: 1.7)
            context.stroke(circle(radius * 0.26), with: .color(ice.opacity(0.42)), lineWidth: 1.7)
            var spokes = Path()
            for i in 0..<holes {
                let angle = CGFloat(i) * 360 / CGFloat(holes) - 15
                let hole = point(angle, radius * 0.58)
                context.stroke(circle(radius * 0.13, center: hole), with: .color(ice.opacity(0.45)), lineWidth: 1.7)
                let spoke = angle + 180 / CGFloat(holes)
                spokes.move(to: point(spoke, radius * 0.26))
                spokes.addLine(to: point(spoke, radius * 0.86))
            }
            context.stroke(spokes, with: .color(ice.opacity(0.36)), lineWidth: 1.6)
        }
    }
}
#endif
