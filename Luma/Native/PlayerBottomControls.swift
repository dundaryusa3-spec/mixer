// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

// MARK: - Bottom toolbar

struct PlayerPanelButton<Glyph: View>: View {
    enum Panel {
        case lyrics, queue

        var title: String.LocalizationValue { self == .lyrics ? "Lyrics" : "Queue" }

        func symbol(isSelected: Bool) -> String {
            switch self {
            case .lyrics: isSelected ? "quote.bubble.fill" : "quote.bubble"
            case .queue: "list.bullet"
            }
        }
    }

    let panel: Panel
    var isSelected = false
    var isEnabled = true
    let action: () -> Void
    @ViewBuilder let glyph: (String) -> Glyph

    var body: some View {
        Button {
            action()
        } label: {
            glyph(panel.symbol(isSelected: isSelected))
        }
        .buttonStyle(.borderless)
        .disabled(!isEnabled)
        .accessibilityLabel(String(localized: panel.title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
