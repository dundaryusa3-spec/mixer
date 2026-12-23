// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import SwiftUI

enum PortraitPlayerSurfaceMotion {
    static let artwork: Animation = .spring(response: 0.48, dampingFraction: 0.86)

    /// Returning to the full cover from lyrics or the queue. A 60 fps recording of
    /// Apple Music (docs/APPLE_RESEARCH_APPLICATION_AUDIT.md) shows this direction
    /// as a quick settle with no overshoot — about 50 % at 60 ms, 90 % at 110 ms and
    /// 99 % at 275 ms — while leaving the cover for a thumbnail is the slower,
    /// continuous move (99 % at about 450 ms) that `artwork` already follows. An
    /// ease-out of 0.28 s reproduces the measured entry curve; these are measured
    /// approximations, not Apple constants.
    static let artworkReturn: Animation = .easeOut(duration: 0.28)

    /// The cover animation for a move to `surface`, chosen by direction.
    static func artwork(toward surface: PlayerSurface) -> Animation {
        surface == .player ? artworkReturn : artwork
    }

    static let queue: Animation = .easeInOut(duration: 0.24)
    static let lyrics: Animation = .easeOut(duration: 0.38)
    static let header: Animation = .easeOut(duration: 0.22)
    static let selection: Animation = .easeInOut(duration: 0.20)
    static let reduced: Animation = .easeInOut(duration: 0.16)
    static let lyricsBlur: CGFloat = 10
    static let lyricsTravel: CGFloat = LumaSpacing.m
}

nonisolated enum PlayerSurface: Equatable { case player, lyrics, queue }
