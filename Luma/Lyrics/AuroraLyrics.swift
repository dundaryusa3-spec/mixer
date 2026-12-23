import Foundation
import SwiftUI
import KodaCore

// SyncedLyrics owns the clock, translation requests, sharing and per-song offsets.
struct AuroraLyrics: View {
    let lines: [LyricLine]
    let current: Int?
    var waiting: Bool = false
    let interlude: Interlude?
    let offset: TimeInterval
    let extra: (LyricLine) -> String?
    let share: (LyricLine) -> Void
    @Environment(Player.self) private var player
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var index: Int { current ?? 0 }
    private var motion: Bool { app.settings.lyricsMotion && !reduceMotion }

    var body: some View {
        GeometryReader { proxy in
            let geometry = Orbit(size: proxy.size)
            ZStack(alignment: .topLeading) {
                AuroraDial(artwork: player.current?.artwork, step: motion ? (current ?? -1) : 0)
                    .frame(width: geometry.side, height: geometry.side)
                    .position(geometry.center)
                    .id(player.current?.id)
                pointer(geometry)
                ForEach(waiting ? [] : Array(visible), id: \.self) { i in
                    orbitLine(i, geometry: geometry)
                }
                if !waiting, let interlude {
                    InterludeDots(interlude: interlude)
                        .frame(width: geometry.textWidth, alignment: .leading)
                        .position(x: geometry.start + geometry.textWidth / 2, y: geometry.center.y)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 24).onEnded { drag in
                let y = drag.translation.height
                guard abs(y) > abs(drag.translation.width) else { return }
                let distance = max(1, Int((abs(y) / max(geometry.pitch, 1)).rounded()))
                jump(min(max(0, index + (y < 0 ? distance : -distance)), lines.count - 1))
            })
            .environment(\.colorScheme, .dark)
        }
    }

    private var visible: Range<Int> {
        max(0, index - 4)..<min(lines.count, index + 5)
    }

    private func jump(_ i: Int) {
        guard lines.indices.contains(i) else { return }
        player.seek(to: max(0, lines[i].time + offset))
    }

    private func pointer(_ g: Orbit) -> some View {
        Path { path in
            let y = g.center.y
            let end = g.start - 5
            path.move(to: CGPoint(x: g.center.x + g.side * 0.347, y: y))
            path.addLine(to: CGPoint(x: end, y: y))
            path.move(to: CGPoint(x: end - 4, y: y - 2))
            path.addLine(to: CGPoint(x: end, y: y))
            path.addLine(to: CGPoint(x: end - 4, y: y + 2))
        }
        .stroke(Color(red: 0.70, green: 0.78, blue: 0.96).opacity(0.72), lineWidth: max(1, g.side / 475))
        .allowsHitTesting(false)
    }

    private func orbitLine(_ i: Int, geometry g: Orbit) -> some View {
        let line = lines[i]
        let d = i - index
        let active = i == current && interlude == nil
        let theta = CGFloat(d) * g.step
        let size = g.font * min(1.2, max(0.82, LyricsStyle(app.settings).fontSize / 30))
        let height = g.pitch * (d == 0 ? 1.24 : 0.69)
        let x = g.center.x + cos(theta) * (g.start - g.center.x)
        let y = g.center.y + sin(theta) * (g.start - g.center.x)
        return VStack(alignment: .leading, spacing: 3) {
            if active && line.isWordTimed {
                KaraokeLine(line: line, offset: offset, alignment: .leading, style: wheelStyle(size), player: player)
                    .transition(.identity)
            } else {
                Text(line.text.isEmpty ? "♪" : line.text)
                    .font(.system(size: size, weight: .light))
                    .lineLimit(d == 0 ? 4 : 2)
                    .minimumScaleFactor(0.7)
            }
            if let subtitle = extra(line) {
                Text(subtitle).font(.system(size: max(12, size * 0.55), weight: .light))
                    .foregroundStyle(Color(red: 0.63, green: 0.72, blue: 0.9).opacity(0.78))
                    .lineLimit(2).minimumScaleFactor(0.72)
            }
        }
        .frame(width: g.textWidth, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(height: height)
        .foregroundStyle(Color(red: 0.85, green: 0.95, blue: 0.98))
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(extra(line).map { "\(line.text), \($0)" } ?? line.text)
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { jump(i) }
        .onTapGesture { jump(i) }
        .contextMenu {
            Button("Play from Here", systemImage: "play") { jump(i) }
            if !line.text.isEmpty {
                Button("Share Lyrics…", systemImage: "square.and.arrow.up") { share(line) }
            }
        }
        .scaleEffect(d == 0 ? 1 : 0.64, anchor: .leading)
        .rotationEffect(.radians(Double(theta) * 0.69), anchor: .leading)
        .opacity(active ? 1 : d == 0 ? (interlude == nil ? 0.52 : 0) : max(0.08, 0.68 - Double(abs(d)) * 0.16))
        .position(x: x + g.textWidth / 2, y: y)
        .animation(motion ? .easeInOut(duration: 0.48) : nil, value: index)
    }

    private func wheelStyle(_ size: CGFloat) -> LyricsStyle {
        var style = LyricsStyle(app.settings)
        style.fontSize = size
        style.clockwork = true
        return style
    }

    private struct Orbit {
        let side: CGFloat
        let center: CGPoint
        let start: CGFloat
        let textWidth: CGFloat
        let pitch: CGFloat
        let step: CGFloat
        let font: CGFloat

        init(size: CGSize) {
            let wide = size.width > size.height * 1.16
            side = min(size.height * 0.96, size.width * (wide ? 0.64 : 0.95))
            start = size.width * (wide ? 0.527 : 0.375)
            center = CGPoint(x: start - 0.5 * side, y: size.height / 2)
            textWidth = max(1, size.width - start - max(12, size.width * 0.038))
            step = wide ? 0.45 : 0.53
            pitch = side * 0.5 * sin(step)
            font = min(max(16, textWidth * 0.091), max(16, pitch * 0.255))
        }
    }
}
