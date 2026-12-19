#if os(iOS)
import SwiftUI

struct MixerMist: View {
    @Environment(\.colorScheme) private var scheme

    var warmth: Double = 0.5

    #if canImport(KodaCore)
    @Environment(AppModel.self) private var app
    private var colors: [Color] {
        let palette = app.nowPlayingPalette.palette
        guard palette != .fallback, palette.mesh.count == 9 else { return Self.dusk }
        return zip(Self.dusk, palette.mesh).map { base, cover in
            base.mix(with: cover, by: 0.70)
        }
    }
    #else
    private var colors: [Color] { Self.dusk }
    #endif

    private static let dusk: [Color] = [
        Color(red: 0.12, green: 0.17, blue: 0.35),
        Color(red: 0.37, green: 0.31, blue: 0.34),
        Color(red: 0.16, green: 0.23, blue: 0.40),
        Color(red: 0.18, green: 0.20, blue: 0.31),
        Color(red: 0.43, green: 0.26, blue: 0.20),
        Color(red: 0.24, green: 0.26, blue: 0.33),
        Color(red: 0.22, green: 0.19, blue: 0.24),
        Color(red: 0.35, green: 0.15, blue: 0.06),
        Color(red: 0.25, green: 0.25, blue: 0.29)
    ]

    var body: some View {
        let dark = scheme == .dark
        let mesh = colors
        let bias = min(1, max(-1, warmth * 2 - 1))
        ZStack {
            Self.dusk[3]
            MeshGradient(width: 3, height: 3, points: [
                [0, 0], [0.5, 0], [1, 0],
                [0, 0.5], [0.46, 0.54], [1, 0.5],
                [0, 1], [0.42, 1], [1, 1]
            ], colors: mesh)
            .scaleEffect(1.24)
            .blur(radius: 22)
            .animation(.easeInOut(duration: 1.65), value: mesh)
            if !dark { Color.white.opacity(0.82) }
            Color(red: 0.14, green: 0.37, blue: 0.95)
                .opacity(max(0, -bias) * (dark ? 0.26 : 0.14))
            Color(red: 0.94, green: 0.39, blue: 0.15)
                .opacity(max(0, bias) * (dark ? 0.23 : 0.14))
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif
