#if os(iOS) && canImport(KodaCore)
import Foundation
import KodaCore
import SwiftUI

extension Notification.Name {
    static let mixerResetTabPaths = Notification.Name("io.sosy.mixer.resetTabPaths")
}

struct RageMaxButton: View {
    @Environment(AppModel.self) private var app
    @AppStorage("mixer.rage.max") private var maxMode = false
    @State private var open = false
    @State private var pending: MixerDestination?
    let section: String

    var body: some View {
        Button { open = true } label: {
            Image(systemName: "sparkles")
                .foregroundStyle(LinearGradient(colors: maxMode ? [.red, .blue] : [.teal, .blue],
                                                startPoint: .topLeading, endPoint: .bottomTrailing))
                .accessibilityLabel("Mixer AI")
        }
        .fullScreenCover(isPresented: $open, onDismiss: navigate) {
            MixerAIChat(section: section) { target in
                pending = target
                open = false
            }.appEnvironment(app)
        }
    }

    // Wait for the conversation to close before presenting a player or profile.
    private func navigate() {
        guard let target = pending else { return }
        pending = nil
        switch target {
        case .player: app.showNowPlaying(.artwork)
        case .lyrics: app.showNowPlaying(.lyrics)
        case .queue: app.showNowPlaying(.queue)
        case .profile: app.isProfilePresented = true
        case .settings, .equalizer: break
        default:
            let tab: AppTab
            switch target {
            case .home: tab = .home
            case .discover: tab = .discover
            case .radio: tab = .radio
            case .search: tab = .search
            default: tab = .library
            }
            app.go(to: tab)
            NotificationCenter.default.post(name: .mixerResetTabPaths, object: tab)
            switch target {
            case .liked: app.open(.songs(title: "Liked Songs", source: .liked))
            case .downloads: app.open(.songs(title: "Downloads", source: .downloaded))
            case .recent: app.open(.songs(title: "Recently Played", source: .recent))
            case .history: app.open(.history)
            case .stats: app.open(.stats)
            default: break
            }
        }
    }
}

struct MixerEQPanel: View {
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var selected = 6
    @State private var levels = MixerEQPanel.readLevels()
    private let bands = ["20","25","31.5","40","50","63","80","100","125","160","200","250","315","400","500","630","800","1k","1.25k","1.6k","2k","2.5k","3.15k","4k","5k","6.3k","8k","10k","12.5k","16k","20k"]

    static func readLevels() -> [Double] {
        let gains = UserDefaults.standard.array(forKey: "mixer.eq.gains") as? [Double] ?? []
        if gains.count == 31 { return gains.map { min(12, max(-12, $0)) } }
        guard gains.count == 10 else { return Array(repeating: 0, count: 31) }
        return (0..<31).map { band in
            let index = min(9.0, max(0.0, (Double(band) - 2) / 3))
            let left = Int(index)
            let delta = gains[min(9,left+1)] - gains[left]
            return min(12, max(-12, gains[left] + delta * (index - Double(left))))
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                Text(bands[selected] + " Hz").font(.title2.bold())
                Text(String(format: "%+.1f dB", levels[selected])).font(.title.monospacedDigit())
                GeometryReader { proxy in
                    HStack(alignment: .center, spacing: 3) {
                        ForEach(levels.indices, id: \.self) { i in
                            Capsule().fill(i == selected ? Color.accentColor : Color.primary.opacity(0.35))
                                .frame(height: 6)
                                .offset(y: -CGFloat(levels[i]) * (proxy.size.height - 6) / 24)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                        let x = drag.location.x / max(1,proxy.size.width)
                        let y = drag.location.y / max(1,proxy.size.height)
                        selected = min(30, max(0, Int(x * 31)))
                        levels[selected] = min(12,max(-12,(24 - 48 * Double(y)).rounded() / 2))
                    })
                }.frame(height: 200)
                Picker("Frequency",selection: $selected) {
                    ForEach(bands.indices, id: \.self) { i in Text(bands[i] + " Hz").tag(i) }
                }
                Stepper("Gain", value: $levels[selected], in: -12...12, step: 0.5)
                    .onChange(of: levels) { _, gains in player.setMixerGraphicEQ(gains) }
                Button("Reset EQ") { levels = Array(repeating: 0, count: 31); player.setMixerGraphicEQ(levels) }
                    .buttonStyle(.glass)
                Button("Auto EQ") {
                    let d = UserDefaults.standard
                    func v(_ key: String, _ fallback: Double) -> Double {
                        d.object(forKey:key) == nil ? fallback : d.double(forKey:key)
                    }
                    player.setMixerMorphEQ(x:v("mixer.x",0.5),y:v("mixer.y",0.5),z:v("mixer.z",0),width:v("mixer.width",0.5))
                    dismiss()
                }
                Spacer()
            }.padding(24)
            .navigationTitle("Equalizer")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
#endif
