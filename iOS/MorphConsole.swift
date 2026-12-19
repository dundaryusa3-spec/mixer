#if os(iOS)
import Foundation
import SwiftUI

@MainActor
struct MorphConsole: View {
    @Binding var lane: MorphLane
    @Binding var x: Double
    @Binding var y: Double
    @Binding var z: Double
    @Binding var width: Double
    @Binding var recording: Bool
    @Binding var replaying: Bool
    let rage: Bool
    let canExport: Bool
    let onExport: () -> Void
    let onStart: () -> Void

    @Environment(\.scenePhase) private var phase
    @State private var origin = ContinuousClock().now
    @State private var offset = 0.0
    @State private var cursor = 0.0
    @State private var pausedTake = false
    @State private var confirmingClear = false
    @State private var confirmingReplace = false

    init(lane: Binding<MorphLane>, x: Binding<Double>, y: Binding<Double>,
         z: Binding<Double>, width: Binding<Double>, recording: Binding<Bool>,
         replaying: Binding<Bool>, rage: Bool, canExport: Bool,
         onExport: @escaping () -> Void, onStart: @escaping () -> Void) {
        _lane = lane
        _x = x
        _y = y
        _z = z
        _width = width
        _recording = recording
        _replaying = replaying
        self.rage = rage
        self.canExport = canExport
        self.onExport = onExport
        self.onStart = onStart
    }

    private var tint: Color { rage ? Color(red: 1, green: 0.38, blue: 0.24) : .mint }
    private var mode: Int { recording ? 1 : (replaying ? 2 : 0) }
    private var elapsed: Double {
        let parts = origin.duration(to: ContinuousClock().now).components
        return offset + Double(parts.seconds) + Double(parts.attoseconds) * 1e-18
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 7) {
                Circle().fill(recording ? Color.red : tint).frame(width: 7, height: 7)
                Text(recording ? "RECORDING" : replaying ? "REPLAY" : pausedTake ? "TAKE PAUSED" : "MOTION")
                    .tracking(1.3)
                Spacer(minLength: 2)
                Text(verbatim: String(format: "%06.2f / %06.2f s", min(cursor, lane.duration),
                                      recording ? 300 : lane.duration))
                    .foregroundStyle(.white.opacity(0.78))
            }
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .lineLimit(1).minimumScaleFactor(0.78)
            MorphTimeline(lane: lane, cursor: cursor, rage: rage, onSeek: seek)
                .allowsHitTesting(!recording && lane.duration > 0)
            HStack(spacing: 6) {
                key(recording ? "Pause" : pausedTake ? "Resume" : "Record",
                    recording ? "pause.fill" : "record.circle.fill", color: .red, active: recording,
                    enabled: !replaying) {
                    if recording { pause() }
                    else if pausedTake && lane.duration < 300 { startTake(resume: true) }
                    else if lane.points.isEmpty { startTake(resume: false) }
                    else { confirmingReplace = true }
                }
                key(replaying ? "Pause" : "Replay", replaying ? "pause.fill" : "play.fill",
                    color: tint, active: replaying, enabled: !recording && lane.duration > 0) {
                    if replaying { pause() } else { play() }
                }
                key("Clear", "trash", color: .white, enabled: mode == 0 && !lane.points.isEmpty) {
                    confirmingClear = true
                }
                key("Export", "waveform.badge.plus", color: tint,
                    enabled: mode == 0 && lane.duration > 0 && canExport, action: onExport)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(tint.opacity(0.21)).allowsHitTesting(false))
        .sensoryFeedback(.selection, trigger: mode)
        .confirmationDialog("Clear recorded motion?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Clear motion", role: .destructive) {
                lane = MorphLane()
                cursor = 0
                pausedTake = false
            }
        }
        .confirmationDialog("Replace the current motion?", isPresented: $confirmingReplace, titleVisibility: .visible) {
            Button("Start a new take", role: .destructive) { startTake(resume: false) }
        }
        .task(id: mode) {
            let transport = mode
            guard transport != 0 else { return }
            let clock = ContinuousClock()
            var deadline = clock.now
            while !Task.isCancelled && mode == transport {
                deadline = deadline.advanced(by: .nanoseconds(33_333_334))
                if deadline <= clock.now { deadline = clock.now.advanced(by: .nanoseconds(33_333_334)) }
                do { try await clock.sleep(until: deadline, tolerance: .milliseconds(1)) }
                catch { return }
                guard !Task.isCancelled, mode == transport else { return }
                tick()
            }
        }
        .onChange(of: phase) { _, next in if next != .active { pause() } }
        .onDisappear { pause() }
    }

    private func key(_ name: String, _ icon: String, color: Color, active: Bool = false,
                     enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold))
                Text(name).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(active ? Color.black : color)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(color.opacity(active ? 0.94 : 0.09), in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(color.opacity(0.23)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
    }

    private func anchor(at seconds: Double) {
        offset = seconds
        cursor = seconds
        origin = ContinuousClock().now
    }

    private func startTake(resume: Bool) {
        replaying = false
        pausedTake = false
        if !resume {
            lane = MorphLane()
            onStart()
        }
        anchor(at: lane.duration)
        recording = true
        if !resume { capture(0) }
    }

    private func play() {
        guard lane.duration > 0 else { return }
        pausedTake = false
        let start = cursor >= lane.duration ? 0 : cursor
        if start == 0 { onStart() }
        replaying = true
        seek(start)
    }

    private func seek(_ seconds: Double) {
        guard !recording, lane.duration > 0 else { return }
        let time = min(lane.duration, max(0, seconds))
        anchor(at: time)
        apply(time)
    }

    private func apply(_ time: Double) {
        let point = lane.sample(time)
        x = point.x
        y = point.y
        z = point.z
        width = point.width
    }

    private func capture(_ time: Double) {
        lane.append(MorphPoint(t: time, x: x, y: y, z: z, width: width))
    }

    private func tick() {
        if recording {
            cursor = min(300, elapsed)
            capture(cursor)
            if cursor >= 300 { recording = false }
        } else if replaying {
            cursor = min(lane.duration, elapsed)
            apply(cursor)
            if cursor >= lane.duration { replaying = false }
        }
    }

    private func pause() {
        if recording || replaying {
            tick()
            pausedTake = recording && lane.duration < 300
        }
        recording = false
        replaying = false
    }
}
#endif
