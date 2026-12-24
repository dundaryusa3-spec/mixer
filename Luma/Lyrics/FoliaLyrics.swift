import KodaCore
import SwiftUI
import UIKit
import WebKit

enum FoliaAnimations {
    static let modes = [
        "diorama", "pendolo", "lumiere", "hanabi"
    ]
    static func normalized(_ mode: String) -> String { modes.contains(mode) ? mode : "pendolo" }
}

struct FoliaPlayerScene: View {
    @Environment(Player.self) private var player
    @AppStorage("mx.revision") private var revision = 0
    @AppStorage("mx.oled") private var oled = false
    @AppStorage("luma.lyrics.animation") private var mode = "pendolo"

    var body: some View {
        let _ = revision
        if oled { Color.black.ignoresSafeArea() } else {
        FoliaLyrics(lines: [], offset: 0, mode: MixerChoice.animation(player.current?.id, mode),
                    extra: { _ in nil }, share: { _ in }, backdropOnly: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay { Color.black.opacity(0.18) }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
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
        .onChange(of: mode) { _, _ in MixerChoice.touch() }
    }
}

// Build a stable timeline so Pendolo can scroll through an instrumental like any other row.
private enum FoliaTimeline {
    static func stretch(title: String, duration: Double, last: LyricLine) -> Double {
        let name = title.lowercased()
        let pattern = #"\b(slowed|slow\s*(?:\+|&|and)?\s*reverb|yavaşlatılmış|yavaslatilmis)\b"#
        guard name.range(of: pattern, options: .regularExpression) != nil,
              duration.isFinite, duration > 0 else { return 1 }
        let tail = (last.words + last.background).map(\.end).max() ?? last.end ?? (last.time + 4)
        // Leave already retimed lyrics alone. Reserve a short outro when speed is unknown.
        guard tail > 0, duration - tail >= max(6, duration * 0.055) else { return 1 }
        let normalized = name.replacingOccurrences(of: ",", with: ".")
        if let range = normalized.range(of: #"\b(0\.[5-9][0-9]*\s*[x×]|[5-9][0-9]\s*%)"#, options: .regularExpression) {
            let token = normalized[range]
            if let value = Double(String(token.dropLast()).trimmingCharacters(in: .whitespaces)) {
                let factor = (token.last == "%" ? 100.0 : 1.0) / value
                if tail * factor <= duration + 1 { return factor }
            }
        }
        guard tail >= duration * 0.6, last.time > 20 else { return 1 }
        let ratio = (duration - min(6, duration * 0.03)) / tail
        return ratio >= 1.04 ? ratio : 1
    }

    static func rows(_ input: [LyricLine], title: String, duration: Double, offset: Double) -> [LyricLine] {
        let markers = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "♪♫♬…·.•●"))
        let vocals = input.filter { row in
            if !row.text.trimmingCharacters(in: markers).isEmpty { return true }
            return (row.words + row.background).contains { !$0.text.trimmingCharacters(in: markers).isEmpty }
        }
        guard let last = vocals.last else { return [] }
        let factor = stretch(title: title, duration: duration, last: last)
        func scaled(_ word: LyricWord) -> LyricWord {
            LyricWord(text: word.text, start: word.start * factor, end: word.end * factor, spaceAfter: word.spaceAfter)
        }
        var output: [LyricLine] = []
        var through = -offset
        func insertBreak(until next: Double) {
            let span = next - through
            guard span >= 4, span.isFinite else { return }
            let step = span / 3
            var dots: [LyricWord] = []
            for i in 0..<3 {
                let start = through + Double(i) * step
                dots.append(LyricWord(text: "●", start: start, end: start + step, spaceAfter: i < 2))
            }
            output.append(LyricLine(id: -output.count - 1, time: through, text: "● ● ●", words: dots, end: next))
        }
        for (i, original) in vocals.enumerated() {
            var line = original
            if factor != 1 {
                line.time *= factor
                line.end = original.end.map { $0 * factor }
                line.words = original.words.map(scaled)
                line.background = original.background.map(scaled)
            }
            insertBreak(until: line.time)
            let next = i + 1 < vocals.count ? vocals[i + 1].time * factor : duration - offset
            let end: Double
            if let lastWord = (line.words + line.background).map(\.end).max(), lastWord > line.time {
                end = lastWord
            } else if let stamp = line.end, stamp > line.time, abs(stamp - next) > 0.001 {
                end = stamp
            } else {
                // Plain LRC often supplies only the following line's start.
                let estimate = line.time + factor * min(8, max(4, Double(line.text.count) * 0.14))
                end = next - estimate >= 4 ? estimate : max(line.time, next)
            }
            through = max(through, end)
            // Hold the row across short pauses without stretching its sung words.
            line.end = next > through && next - through < 4 ? next : end
            output.append(line)
        }
        insertBreak(until: duration - offset)
        return output
    }
}

// Feather only the inset WebKit scene. Keep the full-screen scene and buttons intact.
private struct LyricEdgeBlend: ViewModifier {
    let backdrop: Bool

    func body(content: Content) -> some View {
        if backdrop {
            content
        } else {
            content
                .mask {
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.16), location: 0.04),
                        .init(color: .black, location: 0.18),
                        .init(color: .black, location: 0.82),
                        .init(color: .black.opacity(0.16), location: 0.96),
                        .init(color: .clear, location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.04),
                            .init(color: .black, location: 0.96),
                            .init(color: .clear, location: 1)
                        ], startPoint: .leading, endPoint: .trailing)
                    }
                }
        }
    }
}

struct FoliaLyrics: View {
    let lines: [LyricLine]
    let offset: TimeInterval
    let mode: String
    let extra: (LyricLine) -> String?
    let share: (LyricLine) -> Void
    var backdropOnly = false
    @AppStorage("mx.fps") private var fps = 60
    @AppStorage("mx.save") private var saving = false
    @AppStorage("mx.light") private var light = 1.0
    @AppStorage("mx.speed") private var speed = 1.0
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
        let rows = FoliaTimeline.rows(lines, title: song?.title ?? "", duration: player.duration, offset: offset)
        let config = FoliaConfig(fps: saving ? 30 : fps, speed: backdropOnly ? speed : 1, backdropOnly: backdropOnly, mode: mode, title: song?.title ?? "", artist: song?.artistLine ?? "",
                                 album: song?.album?.title ?? "", cover: coverFor == coverURL ? cover : nil,
                                 duration: player.duration, lines: rows, extras: rows.map { $0.id < 0 ? nil : extra($0) },
                                 reduced: reduceMotion || !app.settings.lyricsMotion || saving,
                                 daylight: !backdropOnly && scheme == .light,
                                 scale: Double(LyricsStyle(app.settings).fontSize / 30))
        TimelineView(.periodic(from: .now, by: 0.1)) { context in
            let playback = player.position(at: context.date)
            let now = playback - offset
            let waiting = backdropOnly
            let active = Lyrics.index(of: now, in: rows)
            let ahead = Lyrics.index(of: now + SyncedLyrics.lead, in: rows)
            let cue = active.map { rows[$0].id < 0 } ?? false
            let approachingCue = ahead.map { rows[$0].id < 0 } ?? false
            let time = cue || approachingCue ? now : now + SyncedLyrics.lead
            let current = cue || approachingCue ? active : ahead
            Group {
                if FoliaAnimations.modes.contains(mode) && failed != mode {
                    FoliaScreen(config: config, time: time, index: current ?? -1, waiting: waiting,
                                paused: !player.wantsToPlay || player.isBuffering,
                                bands: player.mixerSpectrum,
                                seek: { player.seek(to: max(0, $0 + offset)) },
                                failure: { failed = mode })
                        .brightness(backdropOnly ? (light - 1) * 0.4 : 0)
                        .modifier(LyricEdgeBlend(backdrop: backdropOnly))
                        .overlay(alignment: .bottomTrailing) {
                            if !waiting, let current, rows.indices.contains(current), rows[current].id >= 0 {
                                Button { share(rows[current]) } label: {
                                    Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                                }.accessibilityLabel("Share lyrics")
                            }
                        }
                } else if !backdropOnly {
                    AuroraLyrics(lines: rows, current: current, waiting: waiting,
                                 interlude: nil,
                                 offset: offset, extra: { $0.id < 0 ? nil : extra($0) },
                                 share: { if $0.id >= 0 { share($0) } })
                        .overlay(alignment: .bottom) {
                            if failed == mode {
                                Button("Animation unavailable · Retry") { failed = nil }
                                    .font(.caption).buttonStyle(.glass)
                            }
                        }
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
    let fps: Int
    let speed: Double
    let backdropOnly: Bool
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
                "fps": fps, "speed": speed, "backdropOnly": backdropOnly, "fontScale": scale, "daylight": daylight, "lines": content]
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
