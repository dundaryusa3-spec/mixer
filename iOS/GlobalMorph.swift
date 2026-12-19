#if os(iOS)
import Foundation
import KodaCore
import SwiftUI

private struct MixerLook: DynamicProperty {
    @AppStorage("mixer.rage") var rage = false
    @AppStorage("mixer.look") var enabled = false
    @AppStorage("mixer.x") var x = 0.5
    @AppStorage("mixer.y") var y = 0.5
    @AppStorage("mixer.z") var z = 0.0
    @AppStorage("mixer.width") var width = 0.5
    @AppStorage("mixer.bpm") var bpm = 135.0
    @AppStorage("mixer.haptic") var haptics = false

    var active: Bool { rage || enabled }
    var tempo: Double { bpm.isFinite && bpm > 0 ? min(260, max(30, bpm)) : 120 }
    var glow: Double { y.isFinite ? min(1, max(0, y)) : 0.5 }
    var force: Double { z.isFinite ? min(1, max(0, z)) : 0 }
    var spread: Double { width.isFinite ? min(1, max(0, width)) : 0.5 }
    var accent: Color {
        if rage { return Color(red: 1, green: 0.16, blue: 0.22) }
        return Color(hue: x.isFinite ? min(1, max(0, x)) : 0.5,
                     saturation: 0.72, brightness: 0.84 + 0.16 * glow)
    }
}

private struct MixerPlayback: DynamicProperty {
    @Environment(Player.self) var player
    var audible: Bool {
        player.current != nil && player.wantsToPlay && !player.isBuffering && player.phase == .ready
    }
}

struct MixerRootLook: ViewModifier {
    let suspended: Bool
    private var look = MixerLook()
    init(suspended: Bool) { self.suspended = suspended }

    func body(content: Content) -> some View {
        content
            .tint(look.active ? look.accent : nil)
            .preferredColorScheme(look.rage ? .dark : nil)
            .overlay {
                // A full-screen player owns the beat while the tab view is covered.
                if !suspended { MixerPlayerAtmosphere(overlay: true) }
            }
    }
}

struct MixerPlayerAtmosphere: View {
    let overlay: Bool
    private var look = MixerLook()
    private var playback = MixerPlayback()
    init(overlay: Bool) { self.overlay = overlay }

    var body: some View {
        if look.active {
            MorphAtmosphere(rage: look.rage, active: look.enabled,
                            x: look.x, y: look.y, z: look.z, width: look.width,
                            bpm: look.tempo, playing: playback.audible,
                            haptics: look.haptics, overlay: overlay)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }
}

struct MixerMeshVisibility: ViewModifier {
    private var look = MixerLook()
    init() {}

    func body(content: Content) -> some View {
        if !look.active { content }
    }
}

struct MixerCoverLook: ViewModifier {
    let expanded: Bool
    private var look = MixerLook()
    private var playback = MixerPlayback()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene
    @State private var start = Date()
    init(expanded: Bool) { self.expanded = expanded }

    func body(content: Content) -> some View {
        let lit = expanded && look.active
        let running = lit && scene == .active && !reduceMotion && playback.audible
        let color = look.accent
        let strength = 0.009 + 0.012 * look.force + (look.rage ? 0.01 : 0)
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !running)) { tick in
            let cycles = max(0, tick.date.timeIntervalSince(start)) * look.tempo / 60
            let phase = cycles.truncatingRemainder(dividingBy: 1)
            let beat = running ? exp(-6.5 * phase) * (1 - exp(-75 * phase)) : 0
            let drift = running ? sin(.pi * cycles / 4) : 0
            let alpha = lit ? 0.15 + 0.33 * look.glow + 0.24 * beat : 0
            content
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(color.opacity(alpha), lineWidth: 1 + beat)
                        .allowsHitTesting(false)
                }
                .shadow(color: color.opacity(alpha), radius: lit ? 9 + 18 * look.spread + 8 * beat : 0)
                .scaleEffect(1 + strength * beat)
                .rotation3DEffect(.degrees(drift * look.spread * 2.4), axis: (x: 0.35, y: 1, z: 0))
        }
        .onChange(of: running) { _, _ in start = Date() }
        .onChange(of: look.tempo) { _, _ in start = Date() }
    }
}
#endif
