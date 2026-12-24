import SwiftUI
import KodaCore
import UniformTypeIdentifiers
import UIKit
import ActivityKit

enum MixerChoice {
    static func animation(_ id: String?, _ fallback: String) -> String {
        let d = UserDefaults.standard
        let chosen = id.flatMap { d.string(forKey: "mx.animation." + $0) }
        return FoliaAnimations.normalized(chosen ?? fallback)
    }
    static func touch() {
        let value = UserDefaults.standard.object(forKey: "mx.touch") as? Double ?? 0.55
        if value > 0 { UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: min(1, value)) }
    }
}

struct MixerOptions: View {
    @Environment(Player.self) private var player
    @Environment(AppModel.self) private var app
    @AppStorage("mx.glass") private var glass = true
    @AppStorage("mx.hide") private var hide = false
    @AppStorage("mx.wave") private var wave = false
    @AppStorage("mx.live") private var live = false
    @AppStorage("mx.oled") private var oled = false
    @AppStorage("mx.save") private var save = false
    @AppStorage("mx.fps") private var fps = 60
    @AppStorage("mx.touch") private var touch = 0.55
    @AppStorage("mx.karaoke") private var karaoke = false
    @AppStorage("mx.tr") private var turkish = false
    @AppStorage("mx.font") private var font = 0
    @AppStorage("mx.weight") private var weight = 0
    @AppStorage("mx.align") private var align = 0
    @AppStorage("mx.speed") private var speed = 1.0
    @AppStorage("mx.light") private var light = 1.0
    @AppStorage("mx.bass") private var bass = 0.0
    @AppStorage("mx.vocal") private var vocal = 0.0
    @AppStorage("mx.stereo") private var stereo = 0.0
    @AppStorage("mx.night") private var night = false
    @AppStorage("mx.length") private var length = 16
    @AppStorage("mx.repeat") private var repeats = 0
    @AppStorage("mx.revision") private var revision = 0
    @State private var export: LibraryBackupDocument?
    @State private var writing = false
    @State private var reading = false
    @State private var message = ""
    @State private var confirm = false
    @State private var incoming: [String: Any] = [:]

    var body: some View {
        Form {
            appearance
            lyrics
            sound
            device
            Section("Ayar yedeği") {
                Button("Dosyaya aktar") {
                    let defaults = UserDefaults.standard
                    var values = defaults.dictionaryRepresentation().filter { allowed($0.key) }
                    values["mx.fps"] = fps
                    values["mx.glass"] = glass
                    values["mx.tr"] = turkish
                    values["mx.oled"] = oled
                    values["mx.save"] = save
                    values["mx.live"] = live
                    values["mx.hide"] = hide
                    values["mx.wave"] = wave
                    values["mx.karaoke"] = karaoke
                    values["mx.touch"] = touch
                    values["mx.light"] = light
                    values["mx.speed"] = speed
                    values["mx.bass"] = bass
                    values["mx.vocal"] = vocal
                    values["mx.stereo"] = stereo
                    values["mx.night"] = night
                    values["mx.font"] = font
                    values["mx.weight"] = weight
                    values["mx.align"] = align
                    values["mx.length"] = length
                    values["mx.repeat"] = repeats
                    do {
                        export = LibraryBackupDocument(data: try JSONSerialization.data(withJSONObject: values, options: [.sortedKeys]))
                        writing = true
                    } catch { message = error.localizedDescription }
                }
                Button("Dosyadan geri yükle") { reading = true }
                Text("Mixer tercihleri ve şarkı profilleri. Müzik dosyaları ve hesap verileri dahil edilmez.").font(.caption)
            }
        }
        .navigationTitle("Mixer")
        .fileExporter(isPresented: $writing, document: export, contentType: .json, defaultFilename: "Mixer") { result in
            if case .failure(let error) = result { message = error.localizedDescription }
        }
        .fileImporter(isPresented: $reading, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: url)
                guard data.count <= 4_000_000, let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      !object.isEmpty, object.allSatisfy({ valid($0.key, $0.value) }) else {
                    message = "Geçerli bir Mixer ayar yedeği seç."; return
                }
                incoming = object
                confirm = true
            } catch { message = error.localizedDescription }
        }
        .confirmationDialog("Dosyadaki ayarları uygula?", isPresented: $confirm) {
            Button("Uygula") {
                for (key, value) in incoming { UserDefaults.standard.set(value, forKey: key) }
                revision += 1
                player.refreshMixerProfile()
                message = "Ayarlar yüklendi. Tüm değişiklikler için uygulamayı yeniden aç."
            }
        }
        .alert("Mixer", isPresented: Binding(get: { !message.isEmpty }, set: { if !$0 { message = "" } })) { Button("Tamam") {} } message: { Text(message) }
    }

    private var appearance: some View {
        @Bindable var settings = app.settings
        return Section("Oynatıcı") {
            Toggle("Liquid Glass", isOn: $glass)
            Toggle("Kontrolleri 4 saniyede gizle", isOn: $hide)
            Toggle("Dalga biçimli zaman çubuğu", isOn: $wave)
            Toggle("Dynamic Island ve kilit ekranı", isOn: $live)
            Picker("Hareketli kapaklar", selection: $settings.animatedArt) {
                Text("Kapalı").tag(AppSettings.AnimatedArt.off)
                Text("Wi-Fi").tag(AppSettings.AnimatedArt.wifiOnly)
                Text("Açık").tag(AppSettings.AnimatedArt.on)
            }
            Text("Dalga biçimi cihazdaki ses verisinden çıkarılır. Canlı etkinlikler için iOS izni gerekir.").font(.caption)
        }
    }

    private var lyrics: some View {
        @Bindable var settings = app.settings
        return Section("Şarkı sözleri") {
            FoliaStyleMenu()
            if let id = player.current?.id {
                Picker("Bu şarkının animasyonu", selection: songStyle(id, revision)) {
                    Text("Genel ayar").tag("")
                    ForEach(FoliaAnimations.modes, id: \.self) { Text($0.capitalized).tag($0) }
                }
            }
            Toggle("Karaoke · kelime takibi", isOn: $karaoke)
            Toggle("Türkçe çeviri", isOn: $turkish)
                .onChange(of: turkish) { _, on in settings.lyricsExtra = on ? .translation : .off }
            Picker("Boyut", selection: $settings.lyricsSize) {
                ForEach(AppSettings.LyricsSize.allCases) { Text($0.title).tag($0) }
            }
            Picker("Yazı tipi", selection: $font) {
                Text("Sistem").tag(0); Text("Yuvarlak").tag(1); Text("Serif").tag(2); Text("Mono").tag(3)
            }
            Picker("Kalınlık", selection: $weight) {
                Text("Normal").tag(1); Text("Orta").tag(2); Text("Kalın").tag(0)
            }
            Picker("Hizalama", selection: $align) {
                Text("Otomatik").tag(0); Text("Sol").tag(1); Text("Orta").tag(2); Text("Sağ").tag(3)
            }
            Text("Yazı tipi, kalınlık ve hizalama karaoke görünümüne uygulanır. Çeviri için iOS dil paketi gerekebilir.").font(.caption)
            meter("Arka plan hızı", $speed, 0.5...1.5)
            meter("Efekt parlaklığı", $light, 0.35...1.4)
        }
    }

    private func songStyle(_ id: String, _ version: Int) -> Binding<String> {
        let key = "mx.animation." + id
        return Binding(get: { UserDefaults.standard.string(forKey: key) ?? "" }, set: { value in
            UserDefaults.standard.set(value.isEmpty ? nil : value, forKey: key)
            revision += 1
        })
    }

    private var sound: some View {
        Section("Ses ve döngü") {
            meter("Bas", $bass, 0...1)
            meter("Vokal", $vocal, 0...1)
            meter("Stereo genişliği", $stereo, 0...1)
            Toggle("Gece modu", isOn: $night)
            if let id = player.current?.id {
                Button("Geçerli EQ’yu bu şarkıya kaydet") {
                    player.saveMixerProfile(id)
                    revision += 1
                    message = "Şarkı profili kaydedildi."
                }
                Button("Bu şarkının EQ’sunu sıfırla") {
                    UserDefaults.standard.removeObject(forKey: "mx.eq." + id)
                    player.refreshMixerProfile()
                    revision += 1
                }
            }
            Stepper("Döngü süresi · \(length) sn", value: $length, in: 3...60)
            Stepper(repeats == 0 ? "Sınırsız tekrar" : "\(repeats) tekrar", value: $repeats, in: 0...30)
            Button("Buradan döngü başlat") { _ = player.loopFromHere(length: Double(length)) }
                .disabled(!player.canLoopBestPart)
        }
    }

    private func meter(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        VStack {
            LabeledContent(name, value: value.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
            Slider(value: value, in: range, step: 0.05)
        }
    }

    private var device: some View {
        Section("Ekran ve pil") {
            Toggle("OLED siyah oynatıcı", isOn: $oled)
            Toggle("Pil tasarrufu", isOn: $save)
            Picker("Animasyon üst sınırı", selection: $fps) {
                ForEach([30,60,120], id: \.self) { Text("\($0) FPS").tag($0) }
            }.disabled(save)
            meter("Dokunsal geri bildirim", $touch, 0...1)
                .onChange(of: touch) { _, _ in MixerChoice.touch() }
            if UIApplication.shared.supportsAlternateIcons {
                Menu("Uygulama simgesi") {
                    Button("Orijinal") { icon(nil) }
                    Button("Gece") { icon("MixerNight") }
                    Button("Mercan") { icon("MixerCoral") }
                }
            }
        }
    }
    private func icon(_ name: String?) {
        Task {
            do { try await UIApplication.shared.setAlternateIconName(name) }
            catch { message = error.localizedDescription }
        }
    }
    private func allowed(_ key: String) -> Bool {
        if key.hasPrefix("mx.eq.") || key.hasPrefix("mx.animation.") { return true }
        return ["mx.glass","mx.hide","mx.wave","mx.live","mx.oled","mx.save","mx.fps","mx.touch","mx.karaoke","mx.tr","mx.font","mx.weight","mx.align","mx.speed","mx.light","mx.bass","mx.vocal","mx.stereo","mx.night","mx.length","mx.repeat","luma.lyrics.animation","luma.immersiveArtwork","mixer.eq.gains","mixer.pro","mixer.x","mixer.y","mixer.z","mixer.width","mixer.max.graphic","koda.crossfade","koda.crossfadeDuration","koda.autoMix","koda.lyrics.size","koda.lyrics.motion","koda.lyrics.extra","koda.player.animatedArt"].contains(key)
    }
    private func valid(_ key: String, _ value: Any) -> Bool {
        guard allowed(key), key.count <= 512 else { return false }
        if key.hasPrefix("mx.eq.") || key == "mixer.eq.gains" {
            guard let a = value as? [Double] else { return false }
            return [10,31].contains(a.count) && a.allSatisfy { abs($0) <= 12 }
        }
        if key.contains("animation") { return FoliaAnimations.modes.contains(value as? String ?? "") }
        if ["koda.lyrics.size","koda.lyrics.extra","koda.player.animatedArt"].contains(key), let string = value as? String { return string.count < 48 }
        guard let n = value as? NSNumber else { return false }
        let x = n.doubleValue
        switch key {
        case "mx.fps": return [30.0,60,120].contains(x)
        case "mx.length": return (3...60).contains(x)
        case "mx.repeat": return (0...30).contains(x)
        case "mx.align","mx.weight","mx.font": return (0...3).contains(x)
        case "koda.crossfadeDuration": return (1...12).contains(x)
        case "mx.speed","mx.light": return (0.35...1.5).contains(x)
        default: return (0...1).contains(x)
        }
    }
}

struct MixerSession: ViewModifier {
    let player: Player
    @AppStorage("mx.live") private var live = false
    @AppStorage("mx.revision") private var revision = 0
    @AppStorage("mx.bass") private var bass = 0.0
    @AppStorage("mx.vocal") private var vocal = 0.0
    @AppStorage("mx.stereo") private var stereo = 0.0
    @AppStorage("mx.night") private var night = false
    @AppStorage("mixer.max.graphic") private var graphic = false
    @AppStorage("mixer.x") private var x = 0.5
    @AppStorage("mixer.y") private var y = 0.5
    @Environment(\.scenePhase) private var phase
    @State private var failed = false

    @concurrent
    private nonisolated static func syncActivity(_ state: MixerStatus.ContentState?) async -> Bool {
        guard !Task.isCancelled else { return false }
        guard let state else {
            for item in Activity<MixerStatus>.activities {
                guard !Task.isCancelled else { break }
                await item.end(nil, dismissalPolicy: .immediate)
            }
            return false
        }
        guard let current = Activity<MixerStatus>.activities.first(where: {
            $0.activityState == .active || $0.activityState == .stale
        }) else { return false }
        let info = ActivityContent(state: state, staleDate: Date().addingTimeInterval(1800))
        await current.update(info)
        return true
    }

    func body(content: Content) -> some View {
        let id = player.current?.id
        let saved = id.flatMap { UserDefaults.standard.array(forKey: "mx.eq." + $0) } != nil
        let eq = saved || graphic || x != 0.5 || y != 0.5 || bass > 0 || vocal > 0 || stereo > 0 || night
        let state = MixerStatus.ContentState(title: player.current?.title ?? "", artist: player.current?.artistLine ?? "",
                                             looping: player.bestPart != nil, eq: eq, playing: player.wantsToPlay)
        return content
            .onChange(of: id, initial: true) { _, _ in player.refreshMixerProfile() }
            .onChange(of: revision) { _, _ in player.refreshMixerProfile() }
            .task(id: "\(live)-\(state)-\(revision)-\(phase)") {
                let enabled = live && id != nil && ActivityAuthorizationInfo().areActivitiesEnabled
                let updated = await Self.syncActivity(enabled ? state : nil)
                if !Task.isCancelled, enabled, !updated, phase == .active, state.playing {
                    let info = ActivityContent(state: state, staleDate: Date().addingTimeInterval(1800))
                    do {
                        _ = try Activity.request(attributes: MixerStatus(session: "Mixer"), content: info, pushType: nil)
                    } catch { failed = true; live = false }
                }
            }
            .alert("Canlı etkinlik başlatılamadı. iOS izinlerini ve imzalanan widget’ı kontrol et.", isPresented: $failed) { Button("Tamam") {} }
    }
}

struct MixerTimeline: View {
    @Environment(Player.self) private var player
    @AppStorage("mx.wave") private var enabled = false
    @AppStorage("mx.save") private var saving = false
    @State private var bins: [Float] = []
    @State private var touch: Double?
    var body: some View {
        Group {
            if enabled && !saving && !bins.isEmpty && player.duration > 0 {
                TimelineView(.periodic(from: .now, by: 0.2)) { context in
                    let fraction = touch ?? min(1, max(0, player.position(at: context.date) / player.duration))
                    GeometryReader { proxy in
                        Canvas { drawing, size in
                            let dx = size.width / CGFloat(bins.count)
                            for i in bins.indices {
                                let h = max(2, CGFloat(bins[i]) * min(size.height, 32))
                                let rect = CGRect(x: CGFloat(i) * dx, y: (size.height-h)/2, width: dx * 0.68, height: h)
                                let played = Double(i) < fraction * Double(bins.count)
                                drawing.fill(Path(roundedRect: rect, cornerRadius: 1.6), with: .color(.white.opacity(played ? 1 : 0.32)))
                            }
                        }
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                            touch = min(1, max(0, Double(value.location.x / max(1, proxy.size.width))))
                        }.onEnded { _ in
                            if let touch { player.seek(to: touch * player.duration) }
                            self.touch = nil
                            MixerChoice.touch()
                        })
                    }
                    .accessibilityElement()
                    .accessibilityLabel("Şarkı konumu")
                    .accessibilityValue(fraction.formatted(.percent))
                    .accessibilityAdjustableAction { direction in
                        player.seek(to: min(player.duration, max(0, player.position() + (direction == .increment ? 10 : -10))))
                    }
                }.frame(height: 44)
            } else { LumaSeekRow() }
        }
        .task(id: "\(enabled)-\(saving)-\(player.current?.id ?? "")") {
            bins = []
            touch = nil
            guard enabled && !saving else { return }
            for _ in 0..<12 {
                let result = await player.mixerWave()
                guard !Task.isCancelled else { return }
                if !result.isEmpty { bins = result; return }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
}
