import Foundation
import UIKit
import SwiftUI
import KodaCore

private struct ChorusWindow: Identifiable {
    let start: Double
    let end: Double
    var id: Double { start }

    static func find(_ input: [LyricLine], offset: Double, duration: Double) -> [ChorusWindow] {
        // Match repeated phrases, not isolated words. Keep times in the player's clock.
        let lines = input.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard lines.count >= 4, lines.count <= 4000 else { return [] }
        let tokens = lines.map { line in
            line.text.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        var pairs: [String:[Int]] = [:]
        for i in 0..<(tokens.count - 1) {
            guard !tokens[i].isEmpty, !tokens[i+1].isEmpty,
                  tokens[i].count + tokens[i+1].count >= 10 else { continue }
            pairs[tokens[i] + "|" + tokens[i+1], default: []].append(i)
        }
        var best = [ChorusWindow]()
        var score = 0
        for starts in pairs.values where starts.count > 1 {
            let first = starts[0]
            var count = 2
            while count < 10, first + count < lines.count,
                  starts.contains(where: { i in
                      i >= first + count + 1 && i + count < lines.count &&
                      tokens[i + count] == tokens[first + count] &&
                      tokens[first..<(first + count)].elementsEqual(tokens[i..<(i + count)])
                  }) { count += 1 }
            var matches = [ChorusWindow]()
            for i in starts where i + count <= lines.count {
                guard tokens[first..<(first+count)].elementsEqual(tokens[i..<(i+count)]) else { continue }
                let start = max(0, lines[i].time + offset)
                if let last = matches.last, start < last.end - 0.1 || start - last.start < 8 { continue }
                let last = lines[i+count-1]
                let next = i + count < lines.count ? lines[i+count].time : duration - offset
                let finish = min(last.end ?? next, next, last.time + 7)
                let end = min(duration - 0.3, finish + offset, start + 48)
                if end - start >= 3 { matches.append(ChorusWindow(start: start, end: end)) }
            }
            let value = min(4, matches.count) * count
            if matches.count >= 2 && (value > score || (value == score && matches[0].start < (best.first?.start ?? .infinity))) {
                score = value
                best = matches
            }
        }
        return best
    }
}

struct MixerChorusMap: View {
    @Environment(AppModel.self) private var app
    @Environment(Player.self) private var player
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var windows = [ChorusWindow]()
    @State private var loading = true
    @State private var failed = false

    private func time(_ t: Double) -> String {
        let s = Int(max(0, t))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(player.current?.title ?? "Mixer").font(.headline)
                    if loading { ProgressView() }
                    else if windows.isEmpty {
                        Text("Senkronize sözlerde tekrarlanan bir nakarat bulunamadı.")
                        Button("Ses analizinden en iyi bölümü bul") {
                            if player.startBestPartLoop() { dismiss() } else { failed = true }
                        }.disabled(!player.canLoopBestPart)
                    } else {
                        GeometryReader { geo in
                            let scale = geo.size.width / CGFloat(max(1, player.duration))
                            ZStack(alignment: .leading) {
                                Capsule().fill(.secondary.opacity(0.18)).frame(height: 8)
                                ForEach(windows) { part in
                                    Capsule().fill(Color.accentColor)
                                        .frame(width: max(2, CGFloat(part.end - part.start) * scale), height: 14)
                                        .offset(x: CGFloat(part.start) * scale)
                                }
                            }.frame(maxHeight: .infinity)
                        }.frame(height: 34)
                    }
                }
                if !windows.isEmpty {
                    Section("Tahmini nakaratlar") {
                        ForEach(windows) { part in
                            HStack {
                                Button {
                                    player.seek(to: part.start)
                                    player.resume()
                                    dismiss()
                                } label: { Label(time(part.start) + " – " + time(part.end), systemImage: "play.fill") }
                                Spacer()
                                Button {
                                    if player.loopChorus(start: part.start, end: part.end) {
                                        player.resume()
                                        dismiss()
                                    } else { failed = true }
                                } label: { Image(systemName: "repeat").frame(width: 44, height: 44) }
                                .accessibilityLabel("Nakaratı döngüye al")
                            }.buttonStyle(.borderless)
                        }
                    }
                }
            }
            .navigationTitle("Nakarat haritası")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Kapat") { dismiss() } }
            .alert("Döngü başlatılamadı", isPresented: $failed) { Button("Tamam") {} }
            .task(id: player.current?.id) {
                loading = true
                windows = []
                guard let song = player.current else { loading = false; return }
                let lyrics = await app.lyrics.lyrics(for: song, sources: app.settings.lyricsSources)
                guard !Task.isCancelled, player.current?.id == song.id else { return }
                if case let .synced(lines)? = lyrics, player.duration.isFinite {
                    windows = ChorusWindow.find(lines, offset: library.lyricsOffset(for: song.id), duration: player.duration)
                }
                loading = false
            }
        }
    }
}

struct MixerMirror: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.scenePhase) private var phase
    @State private var previousIdle = false
    @State private var controls = true
    @State private var timestamp = Date()
    @State private var started = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            FoliaPlayerScene()
            LyricsPanel().padding(.horizontal, 12)
            if !controls {
                Color.clear.contentShape(Rectangle()).onTapGesture {
                    controls = true
                    timestamp = Date()
                }
            } else {
                VStack {
                    HStack {
                        FoliaStyleMenu(compact: true)
                        Spacer()
                        Button { dismiss() } label: {
                            Image(systemName: "xmark").frame(width: 44, height: 44)
                        }.buttonStyle(.glass).accessibilityLabel("Kapat")
                    }
                    Spacer()
                    if !started {
                        VStack(spacing: 8) {
                            Label("Ekran Yansıtma", systemImage: "rectangle.on.rectangle").font(.headline)
                            Text("Park hâlindeyken Denetim Merkezi → Ekran Yansıtma’dan uyumlu AirPlay ekranını seç. CarPlay tek başına yeterli değil. Yansıtma bildirimleri de gösterebilir.")
                                .font(.subheadline).multilineTextAlignment(.center)
                            Button("Kontrolleri gizle") { started = true; controls = voiceOver }
                                .buttonStyle(.borderedProminent)
                        }.padding().frame(maxWidth: 510).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
                    }
                }.padding()
            }
        }
        .environment(\.colorScheme, .dark)
        .statusBarHidden(!controls)
        .persistentSystemOverlays(controls ? .automatic : .hidden)
        .animation(.easeOut(duration: 0.22), value: controls)
        .task(id: timestamp) {
            guard started, !voiceOver else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            controls = false
        }
        .onAppear {
            previousIdle = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
            Orientation.allow(.allButUpsideDown, prefer: .landscapeRight)
        }
        .onChange(of: phase) { _, next in
            UIApplication.shared.isIdleTimerDisabled = next == .active ? true : previousIdle
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = previousIdle
            Orientation.allow(.portrait, prefer: .portrait)
        }
    }
}
