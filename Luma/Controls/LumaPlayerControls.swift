// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.
// Mixer adaptation of PlayerTransportControls and PlayerBottomControls for KodaCore.

#if os(iOS)
import Foundation
import KodaCore
import MediaPlayer
import SwiftUI
import UIKit

struct LumaTransportRow: View {
    @Environment(Player.self) private var player
    @State private var previousTaps = 0
    @State private var nextTaps = 0

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 80 || geometry.size.width < 216
            let skipSize: CGFloat = compact ? 48 : 64
            let playSize: CGFloat = compact ? 56 : 88
            let space = (geometry.size.width - playSize - 2 * skipSize) / 2
            HStack(spacing: min(LumaSpacing.xxl, max(0, space))) {
                skipButton(goesBack: true, size: skipSize)
                Button {
                    UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                    player.togglePlayPause(from: "Luma player")
                } label: {
                    Image(systemName: player.wantsToPlay ? "pause.fill" : "play.fill")
                        .font(.system(size: ImmersivePlayerMetrics.transportPlayGlyph, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                        .animation(.snappy(duration: 0.22), value: player.wantsToPlay)
                        .frame(width: playSize, height: playSize)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text(player.wantsToPlay ? "Pause" : "Play"))
                .frame(maxWidth: .infinity)
                skipButton(goesBack: false, size: skipSize)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .buttonStyle(PlayerTransportButtonStyle())
            .foregroundStyle(ImmersivePlayerInk.primary)
            .disabled(player.current == nil)
            .opacity(player.current == nil ? 0.38 : 1)
        }
    }

    private func skipButton(goesBack: Bool, size: CGFloat) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            if goesBack {
                previousTaps += 1
                player.previous()
            } else {
                nextTaps += 1
                player.next()
            }
        } label: {
            SkipGlyph(goesBack: goesBack, taps: goesBack ? previousTaps : nextTaps)
                .font(.system(size: ImmersivePlayerMetrics.transportSkipGlyph, weight: .semibold))
                .frame(width: size, height: size)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(goesBack ? "Skip to previous" : "Skip to next"))
        .frame(maxWidth: .infinity)
    }
}

struct LumaSeekRow: View {
    @Environment(Player.self) private var player

    var body: some View {
        let occurrence = player.queue.current?.id
        let duration = player.duration.isFinite && player.duration > 0 ? player.duration : 0
        LumaSeekSurface(occurrence: occurrence, duration: duration)
            .id(occurrence)
            .disabled(player.phase != .ready || duration == 0 || player.current == nil)
    }
}

private struct LumaSeekSurface: View {
    @Environment(Player.self) private var player
    let occurrence: UUID?
    let duration: TimeInterval
    @GestureState private var preview: Double? = nil

    var body: some View {
        TimelineView(.animation(paused: !player.wantsToPlay || player.isBuffering || preview != nil)) { tick in
            let elapsed = player.position(at: tick.date)
            let position = preview.map { $0 * duration } ?? min(duration, max(0, elapsed))
            let fraction = duration > 0 ? position / duration : 0
            VStack(spacing: 4) {
                rail(fraction: fraction, date: tick.date)
                HStack {
                    Text(clock(position))
                    Spacer()
                    Text(duration > 0 ? "−" + clock(duration - position) : "--:--")
                }
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(ImmersivePlayerInk.timing)
                .lineLimit(1)
                .overlay {
                    if let mixing = player.mixing {
                        MixingBadge(mixing: mixing, compact: true, glass: false)
                            .foregroundStyle(ImmersivePlayerInk.controls)
                    } else if let loop = player.bestPart {
                        Label(clock(loop.start) + " – " + clock(loop.end), systemImage: "repeat")
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(ImmersivePlayerInk.controls)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Playback position")
            .accessibilityValue("\(clock(position)) / \(clock(duration))")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: seek(position + duration * 0.05)
                case .decrement: seek(position - duration * 0.05)
                @unknown default: break
                }
            }
        }
        .sensoryFeedback(.selection, trigger: preview != nil) { _, active in active }
    }

    private func rail(fraction: Double, date: Date) -> some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.22))
                if let mixing = player.mixing, preview == nil {
                    Capsule()
                        .fill(.white.opacity(0.45 * (1 - mixing.progress(at: date))))
                        .frame(width: width * min(1, max(0, mixing.outgoingFraction(at: date))))
                }
                Capsule()
                    .fill(.white.opacity(preview == nil ? 0.95 : 1))
                    .frame(width: width * fraction)
                    .animation(nil, value: fraction)
            }
            .frame(height: preview == nil ? 7 : 12)
            .animation(.spring(response: 0.28, dampingFraction: 0.78), value: preview == nil)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($preview) { value, state, _ in
                        state = Double(min(1, max(0, value.location.x / width)))
                    }
                    .onEnded { value in
                        seek(duration * Double(min(1, max(0, value.location.x / width))))
                    }
            )
        }
        .frame(height: 18)
        .opacity(duration > 0 ? 1 : 0.55)
    }

    private func seek(_ seconds: TimeInterval) {
        // The same song can occur twice in a queue. Never commit a drag on its successor.
        guard let occurrence, occurrence == player.queue.current?.id,
              player.phase == .ready, duration > 0 else { return }
        player.seek(to: max(0, min(seconds, duration)))
    }

    private func clock(_ seconds: TimeInterval) -> String {
        guard duration > 0, seconds.isFinite else { return "--:--" }
        return Duration.seconds(max(0, seconds).rounded(.down))
            .formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}

struct LumaVolumeRow: View {
    @State private var volume = SystemVolume()
    @GestureState private var pressed = false
    @State private var anchor: Float?

    var body: some View {
        HStack(spacing: LumaSpacing.s) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 18)
            GeometryReader { geometry in
                let width = max(1, geometry.size.width)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.22))
                    Rectangle()
                        .fill(.white.opacity(pressed ? 1 : 0.95))
                        .frame(width: width * CGFloat(volume.level))
                        .animation(pressed ? nil : .smooth, value: volume.level)
                }
                .clipShape(.capsule)
                .frame(height: pressed ? 14 : 7)
                .animation(.spring(response: 0.28, dampingFraction: 0.78), value: pressed)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($pressed) { _, state, _ in state = true }
                        .onChanged { drag in
                            // Relative movement prevents an accidental tap from jumping to full volume.
                            if anchor == nil { anchor = volume.level }
                            guard let anchor, abs(drag.translation.width) >= 2 else { return }
                            setLevel(anchor + Float(drag.translation.width / width))
                        }
                        .onEnded { _ in anchor = nil }
                )
            }
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 22)
        }
        .frame(height: 36)
        .foregroundStyle(ImmersivePlayerInk.controls)
        .background {
            LumaVolumeBridge(volume: volume)
                .frame(width: 1, height: 1)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
        .onChange(of: pressed) { _, active in
            if !active { anchor = nil }
        }
        .sensoryFeedback(.selection, trigger: pressed) { _, active in active }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int((volume.level * 100).rounded()))%")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: setLevel(volume.level + 0.0625)
            case .decrement: setLevel(volume.level - 0.0625)
            @unknown default: break
            }
        }
    }

    private func setLevel(_ value: Float) {
        volume.set(min(1, max(0, value)))
    }
}

private struct LumaVolumeBridge: UIViewRepresentable {
    let volume: SystemVolume

    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        view.alpha = 0.01
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: MPVolumeView, context: Context) {
        volume.volumeView = view
    }
}
#endif
