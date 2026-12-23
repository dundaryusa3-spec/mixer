import KodaCore
import SwiftUI
import UIKit
import WebKit

enum FoliaAnimations {
    static func backdropRGB(_ mode: String) -> Int {
        switch normalized(mode) {
        case "diorama": 0x102E32
        case "lumiere": 0x292044
        case "hanabi": 0x380F28
        default: 0x010104
        }
    }

    static let modes = [
        "diorama", "pendolo", "lumiere", "hanabi"
    ]
    static func normalized(_ mode: String) -> String { modes.contains(mode) ? mode : "pendolo" }
}

struct FoliaBackdropTint: View {
    @AppStorage("luma.lyrics.animation") private var mode = "pendolo"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let rgb = FoliaAnimations.backdropRGB(mode)
        Color(.sRGB, red: Double(rgb >> 16) / 255,
              green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
            .opacity(0.91)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.32), value: mode)
    }
}

struct FoliaStyleMenu: View {
    var compact = false
    @AppStorage("luma.lyrics.animation") private var mode = "pendolo"

    var body: some View {
        Menu {
            Picker("Lyrics animation", selection: $mode) {
                ForEach(FoliaAnimations.modes, id: \.self) { style in
                    Text(verbatim: style.capitalized).tag(style)
                }
            }.pickerStyle(.inline)
        } label: {
            if compact {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: .circle)
            } else {
                Label("Lyrics animation", systemImage: "square.stack.3d.up")
            }
        }
        .accessibilityLabel("Lyrics animation")
        .accessibilityValue(Text(verbatim: mode.capitalized))
        .sensoryFeedback(.selection, trigger: mode)
    }
}

private func waitingForVocals(_ lines: [LyricLine], at position: Double, duration: Double) -> Bool {
    guard let i = Lyrics.index(of: position, in: lines) else { return true }
    let line = lines[i]
    let next = i + 1 < lines.count ? lines[i + 1].time : duration
    let words = line.words + line.background
    if words.isEmpty {
        if line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        // Plain LRC uses the next start as a synthetic end. Estimate only in long gaps.
        if let end = line.end, end > line.time, (next <= 0 || end < next) {
            return position >= end && (next <= 0 || next - end >= 0.8)
        }
        let length = min(8.0, max(4.0, Double(line.text.count) * 0.14))
        return next - line.time >= length + 4 && position >= line.time + length
    }
    if let first = words.map(\.start).min(), position < first { return true }
    let end = words.map(\.end).max() ?? line.time
    return position >= end && (next <= 0 || next - end >= 0.8)
}

struct FoliaLyrics: View {
    let lines: [LyricLine]
    let offset: TimeInterval
    let mode: String
    let extra: (LyricLine) -> String?
    let share: (LyricLine) -> Void
    @Environment(AppModel.self) private var app
    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var failed: String?
    @State private var cover: String?
    @State private var coverFor: URL?

    var body: some View {
        let song = player.current
        let request = LumaSleeveRequest(song?.artwork)
        let coverURL = request.hero
        let config = FoliaConfig(mode: mode, title: song?.title ?? "", artist: song?.artistLine ?? "",
                                 album: song?.album?.title ?? "", cover: coverFor == coverURL ? cover : nil,
                                 duration: player.duration, lines: lines, extras: lines.map(extra),
                                 reduced: reduceMotion || !app.settings.lyricsMotion,
                                 daylight: scheme == .light,
                                 scale: Double(LyricsStyle(app.settings).fontSize / 30))
        TimelineView(.periodic(from: .now, by: 0.1)) { context in
            let playback = player.position(at: context.date)
            let waiting = waitingForVocals(lines, at: playback - offset, duration: player.duration - offset)
            let time = playback + SyncedLyrics.lead - offset
            let current = Lyrics.index(of: time, in: lines)
            Group {
                if FoliaAnimations.modes.contains(mode) && failed != mode {
                    FoliaScreen(config: config, time: time, index: current ?? -1, waiting: waiting,
                                paused: !player.wantsToPlay || player.isBuffering,
                                bands: player.mixerSpectrum,
                                seek: { player.seek(to: max(0, $0 + offset)) },
                                failure: { failed = mode })
                        .overlay(alignment: .bottomTrailing) {
                            if !waiting, let current, lines.indices.contains(current) {
                                Button { share(lines[current]) } label: {
                                    Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                                }.accessibilityLabel("Share lyrics")
                            }
                        }
                } else {
                    AuroraLyrics(lines: lines, current: current, waiting: waiting,
                                 interlude: Interlude(lines: lines, current: current, time: time),
                                 offset: offset, extra: extra, share: share)
                        .overlay(alignment: .bottom) {
                            if failed == mode {
                                Button("Animation unavailable · Retry") { failed = nil }
                                    .font(.caption).buttonStyle(.glass)
                            }
                        }
                }
            }
            .overlay {
                if waiting {
                    Text(verbatim: "…")
                        .font(.system(size: 40, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.6), radius: 5)
                        .allowsHitTesting(false)
                }
            }
        }
        .onChange(of: mode) { failed = nil }
        .task(id: coverURL) {
            cover = nil
            coverFor = nil
            guard let coverURL else { return }
            let encoded = await ImagePipeline.shared.foliaCover(request)
            guard !Task.isCancelled else { return }
            coverFor = coverURL
            cover = encoded
        }
    }
}

private extension ImagePipeline {
    func foliaCover(_ request: LumaSleeveRequest) async -> String? {
        guard let image = await lumaSleeve(request), !Task.isCancelled,
              let jpeg = image.jpegData(compressionQuality: 0.95) else { return nil }
        return "data:image/jpeg;base64," + jpeg.base64EncodedString()
    }
}

private struct FoliaConfig: Equatable {
    let mode, title, artist, album: String
    let cover: String?
    let duration: TimeInterval
    let lines: [LyricLine]
    let extras: [String?]
    let reduced: Bool
    let daylight: Bool
    let scale: Double

    private func word(_ w: LyricWord) -> [String: Any] {
        ["start": w.start, "end": w.end, "text": w.text, "spaceAfter": w.spaceAfter]
    }

    var message: [String: Any] {
        let content: [[String: Any]] = lines.enumerated().map { i, line in
            let voice: String = switch line.voice {
            case .duet: "duet"
            case .together: "together"
            case .lead: "lead"
            @unknown default: "lead"
            }
            var info: [String: Any] = ["text": line.text, "time": line.time, "voice": voice,
                                       "words": line.words.map(word), "background": line.background.map(word)]
            if let end = line.end { info["end"] = end }
            if let subtitle = extras[i] { info["extra"] = subtitle }
            return info
        }
        return ["title": title, "artist": artist, "album": album, "cover": cover ?? "",
                "duration": duration.isFinite ? duration : 0, "mode": mode, "reduceMotion": reduced,
                "backgroundRGB": FoliaAnimations.backdropRGB(mode), "fontScale": scale, "daylight": daylight, "lines": content]
    }
}

private struct FoliaScreen: UIViewRepresentable {
    let config: FoliaConfig
    let time: Double
    let index: Int
    let waiting: Bool
    let paused: Bool
    let bands: SIMD3<Float>
    let seek: (Double) -> Void
    let failure: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.websiteDataStore = .nonPersistent()
        settings.setURLSchemeHandler(FoliaAssets(), forURLScheme: "mixer-lyrics")
        settings.userContentController.add(context.coordinator, name: "mixer")
        let view = WKWebView(frame: .zero, configuration: settings)
        view.scrollView.isScrollEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.backgroundColor = .clear
        view.isOpaque = false
        view.navigationDelegate = context.coordinator
        context.coordinator.view = view
        view.load(URLRequest(url: URL(string: "mixer-lyrics://view/index.html")!))
        context.coordinator.awaitReady()
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.screen = self
        context.coordinator.send()
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.timer?.cancel()
        coordinator.view = nil
        view.configuration.userContentController.removeScriptMessageHandler(forName: "mixer")
        view.navigationDelegate = nil
        view.stopLoading()
    }

    @MainActor final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        weak var view: WKWebView?
        var screen: FoliaScreen
        var timer: Task<Void, Never>?
        private var loaded: FoliaConfig?
        private var ready = false
        private var pending = false

        init(_ screen: FoliaScreen) { self.screen = screen }

        func awaitReady() {
            timer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(12))
                guard !Task.isCancelled, let self, !ready else { return }
                fail()
            }
        }

        func send() {
            guard let view, ready, !pending, screen.time.isFinite else { return }
            let tick: [String: Any] = ["waiting": screen.waiting, "time": screen.time, "paused": screen.paused, "index": screen.index,
                                       "bass": Double(screen.bands.x), "mid": Double(screen.bands.y),
                                       "high": Double(screen.bands.z)]
            var args: [String: Any] = ["tick": tick]
            let changed = loaded != screen.config
            if changed {
                args["payload"] = screen.config.message
                loaded = screen.config
            }
            pending = true
            let js = changed ? "window.mixerLoad(payload); window.mixerTick(tick)" : "window.mixerTick(tick)"
            view.callAsyncJavaScript(js, arguments: args, in: nil, in: .page) { [weak self] result in
                guard let self else { return }
                self.pending = false
                if case .failure = result { self.fail() }
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, message.frameInfo.request.url?.scheme == "mixer-lyrics",
                  let msg = message.body as? [String: Any] else { return }
            switch msg["type"] as? String {
            case "ready":
                timer?.cancel()
                ready = true
                send()
            case "seek":
                guard let time = msg["time"] as? Double, time.isFinite, time >= 0,
                      screen.config.lines.contains(where: { abs($0.time - time) <= 0.25 }) else { return }
                screen.seek(time)
            case "error": fail()
            default: break
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fail() }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail() }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { fail() }

        private func fail() {
            guard view != nil else { return }
            ready = false
            timer?.cancel()
            screen.failure()
        }
    }
}

// Serve only the embedded visualizer. There is no bridge to the user's account or file system.
@MainActor private final class FoliaAssets: NSObject, WKURLSchemeHandler {
    private var active: [ObjectIdentifier: Task<Void, Never>] = [:]
    private let root = Bundle.main.resourceURL?.appendingPathComponent("FoliaPlayer", isDirectory: true)

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let root, let url = urlSchemeTask.request.url, url.host == "view",
              !url.path.contains(".."), !url.path.contains("\\") else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }
        let path = root.appendingPathComponent(url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
        let key = ObjectIdentifier(urlSchemeTask)
        let mime = ["js":"text/javascript", "mjs":"text/javascript", "css":"text/css", "html":"text/html",
                    "wasm":"application/wasm", "json":"application/json", "woff2":"font/woff2", "woff":"font/woff",
                    "ttf":"font/ttf", "otf":"font/otf", "svg":"image/svg+xml", "png":"image/png", "webp":"image/webp",
                    "jpg":"image/jpeg", "jpeg":"image/jpeg", "avif":"image/avif"][path.pathExtension] ?? "application/octet-stream"
        active[key] = Task { [weak self] in
            let bytes = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: path, options: .mappedIfSafe) }.value
            guard let self, !Task.isCancelled, active.removeValue(forKey: key) != nil else { return }
            guard let bytes, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                     headerFields: ["Content-Type": mime, "Access-Control-Allow-Origin": "*"]) else {
                urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
                return
            }
            urlSchemeTask.didReceive(response)
            urlSchemeTask.didReceive(bytes)
            urlSchemeTask.didFinish()
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        active.removeValue(forKey: ObjectIdentifier(urlSchemeTask))?.cancel()
    }
}
