// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Full-viewport proportions measured from the supplied Music player reference.
/// Geometry comes from the presenting window, including its actual safe areas.
nonisolated struct ImmersivePlayerMetrics {
    let size: CGSize
    let topInset: CGFloat
    var bottomInset: CGFloat = 0
    var brightArtwork = false
    var immersiveArtworkTop: CGFloat { brightArtwork ? LumaSpacing.l : 0 }
    var immersiveArtworkTopBlend: CGFloat { brightArtwork ? LumaSpacing.s : 0 }
    var infoTop: CGFloat { min(size.height * 0.5465, scrubberTop - 56) }
    var scrubberTop: CGFloat { min(size.height * 0.632, transportCenter - 92) }
    var transportCenter: CGFloat { min(size.height * 0.7465, volumeCenter - 70) }
    var volumeCenter: CGFloat { min(size.height * 0.852, footerCenter - 46) }
    var footerCenter: CGFloat { min(size.height * 0.9105, size.height - bottomInset - 32) }
    var contentWidth: CGFloat { max(0, size.width - 2 * LumaSpacing.xxxl) }
    var infoWidth: CGFloat { max(0, size.width - LumaSpacing.xxxl - 26) }
    var footerWidth: CGFloat { max(0, size.width - 2 * Self.footerInset) }
    /// Reference artwork is square, with the same side insets as the seek bar.
    /// Keep the cover above the title on short phones; never center it in the lyrics slot.
    var standardArtworkFrame: CGRect {
        let top = max(topInset + Self.panelTopGap, size.height * 0.109)
        let side = max(0, min(size.width - 2 * Self.standardArtworkHorizontalInset,
                              infoTop - LumaSpacing.xl - top))
        return CGRect(x: (size.width - side) / 2, y: top, width: side, height: side)
    }

    static func panelLift(for surface: PlayerSurface) -> CGFloat {
        switch surface {
        case .player: 0
        case .queue: panelHeaderLift
        case .lyrics: lyricsPanelHeaderLift
        }
    }

    /// Unclipped artwork slot in full-viewport coordinates, shared by both
    /// the traveling image and the real header/gesture targets.
    func coverFrame(for surface: PlayerSurface, immersive: Bool, playing: Bool,
                    artworkHeightRatio: CGFloat = 1) -> CGRect {
        guard surface == .player else {
            return CGRect(x: LumaSpacing.xxxl, y: topInset + Self.panelTopGap - Self.panelLift(for: surface),
                          width: Self.panelHeaderSide, height: Self.panelHeaderSide)
        }
        if immersive {
            return CGRect(x: 0, y: immersiveArtworkTop, width: size.width, height: size.width * artworkHeightRatio)
        }
        let frame = standardArtworkFrame
        let inset = playing ? 0 : frame.width * (1 - PlayerArtworkPlaybackModifier.pausedScale) / 2
        return frame.insetBy(dx: inset, dy: inset)
    }
    static let standardArtworkHorizontalInset: CGFloat = 32
    static let standardArtworkCornerRadius: CGFloat = 10
    static let footerInset: CGFloat = 30
    static let portraitHandleTopPadding: CGFloat = 3
    static let gripWidth: CGFloat = 60
    /// Glyph sizes sampled from Music on iOS 26 at 402 pt width.
    static let favoriteGlyph: CGFloat = 22
    static let menuGlyph: CGFloat = 22
    static let transportSkipGlyph: CGFloat = 28
    static let transportPlayGlyph: CGFloat = 46
    static let blendStart: CGFloat = 0.72
    /// Height of the bottom strip sampled from the sleeve for the Release player backdrop.
    static let edgeBand: CGFloat = 0.04
    static let footerHeight: CGFloat = 54
    static let footerGlyph: CGFloat = 20
    static let footerSelectionDiameter: CGFloat = 38
    static let flowingFooterReservation: CGFloat = 66
    static let panelTopGap: CGFloat = 34
    /// Raises the lyrics/queue panel a few points so its header sits closer to
    /// the top chrome without changing the player or footer geometry.
    static let panelHeaderLift: CGFloat = 6
    /// Lyrics uses the queue's header position. A separate 15 pt lift put the
    /// cover, title and artist 9 pt higher on lyrics than on the queue, so the
    /// header jumped when switching between the two panels.
    static let lyricsPanelHeaderLift: CGFloat = panelHeaderLift
    static let panelHeaderSide: CGFloat = 72
    static let lyricsTranslationDiameter: CGFloat = 38
    static let lyricsTranslationTapSize: CGFloat = 44
    static let dismissTapWidth: CGFloat = 160
    static let dismissTapHeight: CGFloat = 44
    static let landscapeTranslationGap: CGFloat = 12
}

/// Five stable slots: track info, seek controls, transport, volume, output toolbar.
/// Keeping their coordinates independent prevents title/quality changes moving rows.
struct ImmersivePlayerControlsLayout: Layout {
    var topInset: CGFloat = 0
    var bottomInset: CGFloat = 0
    var expandedPanel = false
    var showsStandardArtwork = false
    var panelBottomSpacing: CGFloat = LumaSpacing.l
    /// Lifts only the lyrics/queue panel; the player and footer stay put.
    var panelTopLift: CGFloat = 0
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let metrics = ImmersivePlayerMetrics(size: bounds.size, topInset: topInset, bottomInset: bottomInset)
        let artwork = metrics.standardArtworkFrame
        let panelTop = (showsStandardArtwork ? artwork.minY : topInset + ImmersivePlayerMetrics.panelTopGap)
            - panelTopLift
        let panelBottom = showsStandardArtwork ? artwork.maxY
            : (expandedPanel ? bounds.height
                : metrics.scrubberTop - panelBottomSpacing)
        let slots: [(CGFloat, CGFloat, CGFloat, UnitPoint)] = [
            (metrics.infoTop, metrics.infoWidth, 48, .top),
            (metrics.scrubberTop, metrics.contentWidth, 40, .top),
            (metrics.transportCenter, bounds.width * 0.73, 88, .center),
            (metrics.volumeCenter, metrics.contentWidth, 36, .center),
            (metrics.footerCenter, metrics.footerWidth, ImmersivePlayerMetrics.footerHeight, .center),
            (panelTop, bounds.width, max(0, panelBottom - panelTop), .top)
        ]
        for (index, subview) in subviews.enumerated() where index < slots.count {
            let (y, width, height, anchor) = slots[index]
            let x = index == 0 ? bounds.minX + LumaSpacing.xxxl + width / 2 : bounds.midX
            subview.place(at: CGPoint(x: x, y: bounds.minY + y), anchor: anchor,
                          proposal: ProposedViewSize(width: width, height: height))
        }
    }
}

enum ImmersivePlayerInk {
    static let primary = Color.white
    static let artist = Color.white.opacity(0.70)
    static let timing = Color.white.opacity(0.62)
    static let quality = Color.white.opacity(0.72)
    static let controls = Color.white.opacity(0.88)
}

/// Identical geometry on every player surface; no shadow or stretched capsule.
struct PlayerDismissHandle: View {
    let contentColor: Color
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Capsule()
                .fill(contentColor.opacity(0.65))
                .frame(width: ImmersivePlayerMetrics.gripWidth, height: LumaSpacing.xs)
                .frame(width: ImmersivePlayerMetrics.dismissTapWidth,
                       height: ImmersivePlayerMetrics.dismissTapHeight, alignment: .top)
                .padding(.top, LumaSpacing.xs)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close player")
    }
}

/// Keep artwork layout stable while transport state animates its visual bounds.
struct PlayerArtworkPlaybackModifier: ViewModifier {
    let isPlaying: Bool
    let reduceMotion: Bool
    /// The standard portrait card sits directly above the track title. Its
    /// bottom shadow edge was visible as a faint horizontal line across that gap;
    /// the artwork border already provides enough separation.
    var showsShadow: Bool = true
    // 378px / 518px in the supplied paused/playing references.
    nonisolated static let pausedScale: CGFloat = 0.73

    func body(content: Content) -> some View {
        content
            .shadow(color: showsShadow ? .black.opacity(isPlaying ? 0.32 : 0.16) : .clear,
                    radius: isPlaying ? 24 : 12, y: isPlaying ? 12 : 6)
            .scaleEffect(isPlaying ? 1 : Self.pausedScale)
            .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.86), value: isPlaying)
    }
}
