#if os(iOS)
import Foundation
import KodaCore
import SwiftUI

struct MixerSurface: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        (scheme == .dark ? Color(red: 28.0/255, green: 28.0/255, blue: 30.0/255) : Color.white)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct MixerLook: DynamicProperty {
    @AppStorage("mixer.rage") var rage = false
    @AppStorage("mixer.rage.max") var rageMax = false
    @AppStorage("mixer.look") var enabled = false
    @AppStorage("mixer.x") var x = 0.5
    @AppStorage("mixer.y") var y = 0.5
    @AppStorage("mixer.z") var z = 0.0
    @AppStorage("mixer.width") var width = 0.5
    @AppStorage("mixer.bpm") var bpm = 135.0
    @AppStorage("mixer.haptic") var haptics = false

    var active: Bool { true }
    var tempo: Double { bpm.isFinite && bpm > 0 ? min(260, max(30, bpm)) : 120 }
    var glow: Double { y.isFinite ? min(1, max(0, y)) : 0.5 }
    var force: Double { z.isFinite ? min(1, max(0, z)) : 0 }
    var spread: Double { width.isFinite ? min(1, max(0, width)) : 0.5 }
    var accent: Color {
        if rageMax && rage { return Color(red: 0.20, green: 0.38, blue: 1) }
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
            .animation(.easeInOut(duration:0.95),value:look.rage)
            .animation(.easeInOut(duration:0.95),value:look.rageMax)

    }
}

struct MixerPlainPlayer: View {
    @Environment(\.scenePhase) private var scene
    @State private var pulse = 0
    private var look = MixerLook()
    private var playback = MixerPlayback()
    private var tempo: Double {
        scene == .active && look.haptics && playback.audible ? look.tempo : 0
    }

    var body: some View {
        MixerSurface()
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .task(id: tempo) {
                let rate = tempo
                guard rate > 0 else { return }
                let clock = ContinuousClock()
                var next = clock.now
                while !Task.isCancelled {
                    repeat { next = next.advanced(by: .seconds(60 / rate)) } while next <= clock.now
                    do { try await clock.sleep(until: next, tolerance: .milliseconds(3)) }
                    catch { return }
                    if !Task.isCancelled && next.duration(to: clock.now) < .milliseconds(45) { pulse &+= 1 }
                }
            }
            .sensoryFeedback(.impact(weight: .light, intensity: look.rage ? 0.59 : 0.31), trigger: pulse)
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
        if expanded {
            MixerLiveCover()
                .clipShape(RoundedRectangle(cornerRadius:18))
        } else { content }
    }
}
#endif


