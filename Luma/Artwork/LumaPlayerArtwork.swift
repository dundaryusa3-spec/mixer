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

private nonisolated struct LumaSleeveRequest: Equatable, Sendable {
    static let pixels = 1200
    let hero: URL?
    let preview: URL?

    init(_ artwork: Artwork?) {
        hero = artwork?.url(pixels: Self.pixels)
        preview = artwork?.url(pixels: 200)
    }

    // YouTube's 4:3 thumbnails contain a letterboxed 16:9 image.
    func cropScale(_ image: UIImage) -> CGFloat {
        guard hero?.host()?.contains("ytimg.com") == true, image.size.height > 0 else { return 1 }
        return abs(image.size.width / image.size.height - 4.0 / 3.0) < 0.02 ? 4.0 / 3.0 : 1
    }
}

private extension ImagePipeline {
    func lumaSleeve(_ request: LumaSleeveRequest) async -> UIImage? {
        guard let url = request.hero, !Task.isCancelled else { return nil }
        if let image = await self.image(url, pixels: LumaSleeveRequest.pixels) { return image }
        guard !Task.isCancelled, let preview = request.preview else { return nil }
        return await image(preview, pixels: 200)
    }

    func lumaSleeveEdges(_ request: LumaSleeveRequest) async -> LumaSleeveEdges? {
        guard let image = await lumaSleeve(request), !Task.isCancelled, let cg = image.cgImage else { return nil }
        return LumaSleeveEdges(cg, scale: request.cropScale(image))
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
                if let cached = ImagePipeline.shared.cached(url, pixels: LumaSleeveRequest.pixels) {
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

// Sample only the outer 4% of the square crop. The stretched lower edge is constant
// along y, so the 0.09-width blur can be computed once on the image actor in one dimension.
private nonisolated struct LumaSleeveEdges: Sendable {
    typealias RGB = SIMD3<Double>
    let top: [RGB]
    let bottom: [RGB]
    let exposure: Double

    init?(_ cg: CGImage, scale: CGFloat) {
        let width = CGFloat(cg.width)
        let height = CGFloat(cg.height)
        let side = min(width, height) / scale
        let x = (width - side) / 2
        let y = (height - side) / 2
        let band = max(1, side * 0.04)
        guard side >= 1,
              let topStrip = cg.cropping(to: CGRect(x: x, y: y, width: side, height: band).integral),
              let bottomStrip = cg.cropping(to: CGRect(x: x, y: y + side - band, width: side, height: band).integral),
              let upper = Self.strip(topStrip), let lower = Self.strip(bottomStrip) else { return nil }
        top = upper
        bottom = lower
        let peak = lower.reduce(0.0) { max($0, $1.x, $1.y, $1.z) }
        exposure = min(1, 0.60 / max(peak, 0.01))
    }

    private static func strip(_ image: CGImage) -> [RGB]? {
        let n = 24
        var bytes = [UInt8](repeating: 0, count: n * 4)
        let drawn = bytes.withUnsafeMutableBytes { pixels -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: pixels.baseAddress, width: n, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: n * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                              CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(n), height: 1))
            return true
        }
        guard drawn else { return nil }
        let row: [RGB] = stride(from: 0, to: bytes.count, by: 4).map { i in
            RGB(Double(bytes[i]), Double(bytes[i + 1]), Double(bytes[i + 2])) / 255.0
        }
        let sigma = Double(n) * 0.09
        let radius = Int(ceil(3 * sigma))
        let weights = (-radius...radius).map { exp(-0.5 * Double($0 * $0) / (sigma * sigma)) }
        let total = weights.reduce(0, +)
        return row.indices.map { i in
            var color = RGB.zero
            for (j, weight) in weights.enumerated() {
                color += row[min(n - 1, max(0, i + j - radius))] * weight
            }
            return color / total
        }
    }
}

struct LumaPlayerBackground: View {
    let artwork: Artwork?
    let playing: Bool

    @State private var samples: (key: LumaSleeveRequest, edges: LumaSleeveEdges)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let request = LumaSleeveRequest(artwork)
        let edges = samples?.key == request ? samples?.edges : nil
        GeometryReader { proxy in
            let end = min(1, proxy.size.width / max(proxy.size.height, 1) + 0.08)
            let start = max(0, end - 0.16)
            let exposure = edges?.exposure ?? 0.60
            ZStack {
                LinearGradient(colors: [Color(white: 0.26), Color(white: 0.12)],
                               startPoint: .top, endPoint: .bottom)
                if let edges {
                    strip(edges.top)
                    strip(edges.bottom)
                        .overlay {
                            LinearGradient(stops: [
                                .init(color: .clear, location: end),
                                .init(color: .black.opacity(1 - exposure), location: min(1, end + 0.12))
                            ], startPoint: .top, endPoint: .bottom)
                        }
                        .mask {
                            LinearGradient(stops: [
                                .init(color: .clear, location: start),
                                .init(color: .white, location: min(1, start + 0.12))
                            ], startPoint: .top, endPoint: .bottom)
                        }
                }
                controlShade(exposure: exposure)
                if opaque || contrast == .increased { Color.black.opacity(0.22) }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .animation(.easeInOut(duration: reduceMotion ? 0.16 : 0.24), value: request)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.28), value: playing)
        .task(id: request) {
            guard let edges = await ImagePipeline.shared.lumaSleeveEdges(request), !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: reduceMotion ? 0.16 : 0.28)) { samples = (request, edges) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func strip(_ pixels: [LumaSleeveEdges.RGB]) -> LinearGradient {
        LinearGradient(colors: pixels.map { Color(red: $0.x, green: $0.y, blue: $0.z) },
                       startPoint: .leading, endPoint: .trailing)
    }

    private func controlShade(exposure: Double) -> LinearGradient {
        let wash = 1 - 0.70 * exposure
        let header = playing ? 0.10 : 0.14
        return LinearGradient(stops: [
            .init(color: .black.opacity(header), location: 0),
            .init(color: .black.opacity(header), location: 0.45),
            .init(color: .black.opacity(wash), location: 0.568),
            .init(color: .black.opacity(max(0.34, wash)), location: 0.62),
            .init(color: .black.opacity(0.64), location: 1)
        ], startPoint: .top, endPoint: .bottom)
    }
}
#endif
