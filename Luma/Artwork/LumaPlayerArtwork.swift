// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Luma modifications Copyright (C) 2026 Kyumin
// Adapted for Mixer from ImmersiveNowPlayingBackground.swift and PortraitPlayerSurfaceTransition.swift.
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#if os(iOS)
import Foundation
import KodaCore
import SwiftUI
import UIKit

nonisolated struct LumaSleeveRequest: Equatable, Sendable {
    static let pixels = 2048
    let hero: URL?
    let preview: URL?
    let candidates: [URL]

    init(_ artwork: Artwork?) {
        let original = artwork?.url(pixels: Self.pixels)
        preview = artwork?.url(pixels: 200)
        var urls: [URL] = []
        if let original, let host = original.host(), host == "i.ytimg.com" || host == "i9.ytimg.com",
           original.pathComponents.count == 4, ["vi", "vi_webp"].contains(original.pathComponents[1]) {
            let id = original.pathComponents[2]
            for name in ["maxresdefault", "sddefault", "hqdefault"] {
                if let url = URL(string: "https://i.ytimg.com/vi/\(id)/\(name).jpg") { urls.append(url) }
            }
        }
        if let original, !urls.contains(original) { urls.append(original) }
        candidates = urls
        hero = urls.first
    }

    // YouTube's 4:3 thumbnails contain a letterboxed 16:9 image.
    func cropScale(_ image: UIImage) -> CGFloat {
        guard hero?.host()?.contains("ytimg.com") == true, image.size.height > 0 else { return 1 }
        return abs(image.size.width / image.size.height - 4.0 / 3.0) < 0.02 ? 4.0 / 3.0 : 1
    }
}

extension ImagePipeline {
    func lumaSleeve(_ request: LumaSleeveRequest) async -> UIImage? {
        for (index, url) in request.candidates.enumerated() {
            guard !Task.isCancelled else { return nil }
            if let image = await self.image(url, pixels: LumaSleeveRequest.pixels) {
                let largest = max(image.size.width * image.scale, image.size.height * image.scale)
                // Unavailable video thumbnails sometimes return a tiny placeholder instead of an HTTP error.
                if largest >= 320 || index == request.candidates.count - 1 { return image }
            }
        }
        guard !Task.isCancelled, let preview = request.preview else { return nil }
        return await image(preview, pixels: 200)
    }


}

struct LumaPlayerArtwork: View {
    let artwork: Artwork?
    let playing: Bool
    let expanded: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var resolved: (key: LumaSleeveRequest, image: UIImage)?

    var body: some View {
        let request = LumaSleeveRequest(artwork)
        let current = resolved?.key == request ? resolved?.image : nil
        let radius: CGFloat = expanded ? 0 : 8
        Color.clear
            .overlay {
                if let current {
                    Image(uiImage: current)
                        .resizable()
                        .scaledToFill()
                        .scaleEffect(request.cropScale(current))
                        .id(request.hero)
                        .transition(.opacity)
                } else {
                    Image(systemName: "music.note")
                        .resizable().scaledToFit()
                        .foregroundStyle(.white.opacity(0.4))
                        .scaleEffect(0.32)
                }
            }
            .overlay {
                Color.black.opacity(expanded ? (playing ? 0.10 : 0.14) : 0)
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .modifier(LumaSleeveFade(amount: expanded ? 1 : 0))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(.white.opacity(expanded ? 0 : 0.12), lineWidth: 1)
            }
            .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.86), value: playing)
            .animation(reduceMotion ? .easeInOut(duration: 0.16) :
                        (expanded ? .easeOut(duration: 0.28) : .spring(response: 0.48, dampingFraction: 0.86)),
                       value: expanded)
            .animation(.easeInOut(duration: reduceMotion ? 0.16 : 0.28), value: request)
            .task(id: request) {
                guard !Task.isCancelled else { return }
                guard let url = request.hero else { resolved = nil; return }
                if let cached = ImagePipeline.shared.cached(url, pixels: LumaSleeveRequest.pixels),
                   max(cached.size.width * cached.scale, cached.size.height * cached.scale) >= 320 {
                    resolved = (request, cached)
                    return
                }
                if let preview = request.preview, let cached = ImagePipeline.shared.cached(preview, pixels: 200) {
                    resolved = (request, cached)
                } else {
                    resolved = nil
                }
                guard let image = await ImagePipeline.shared.lumaSleeve(request), !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.20)) { resolved = (request, image) }
            }
            .accessibilityHidden(true)
    }
}

private struct LumaSleeveFade: ViewModifier, Animatable {
    var amount: Double
    var animatableData: Double {
        get { amount }
        set { amount = newValue }
    }

    func body(content: Content) -> some View {
        let strength = min(1, max(0, amount))
        content.mask {
            LinearGradient(stops: [
                .init(color: .black.opacity(1 - strength), location: 0),
                .init(color: .black, location: 0.055),
                .init(color: .black, location: 0.72),
                .init(color: .black.opacity(1 - 0.15 * strength), location: 0.82),
                .init(color: .black.opacity(1 - 0.85 * strength), location: 0.96),
                .init(color: .black.opacity(1 - strength), location: 1)
            ], startPoint: .top, endPoint: .bottom)
        }
    }
}

#endif
