#if os(iOS)
import SwiftUI

struct MixerMist: View {
    @Environment(\.colorScheme) private var scheme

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
        ZStack {
            Self.dusk[3]
            MeshGradient(width: 3, height: 3, points: [
                [0, 0], [0.5, 0], [1, 0],
                [0, 0.5], [0.46, 0.54], [1, 0.5],
                [0, 1], [0.42, 1], [1, 1]
            ], colors: Self.dusk)
            .scaleEffect(1.24)
            .blur(radius: 22)
            if !dark { Color.white.opacity(0.86) }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif
