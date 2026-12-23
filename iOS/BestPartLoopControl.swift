#if os(iOS)
import Foundation
import KodaCore
import SwiftUI

struct BestPartLoopControl: View {
    @Environment(Player.self) private var player
    private var engaged: Bool { player.bestPart != nil || player.findingBestPart }

    private func clock(_ time: Double) -> String {
        let total = Int(time.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private var detail: String {
        if let part = player.bestPart { return clock(part.start) + "–" + clock(part.end) }
        if player.findingBestPart { return "Finding…" }
        if player.bestPartUnavailable { return "Retry" }
        return "Best Part"
    }

    var body: some View {
        Button {
            if engaged { player.stopBestPartLoop() }
            else if player.duration < 4.3 { player.loopFromHere() }
            else { player.startBestPartLoop() }
        } label: {
            VStack(spacing: 2) {
                if player.findingBestPart {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: engaged ? "repeat.circle.fill" : "repeat")
                        .font(.body.weight(.semibold))
                        .contentTransition(.symbolEffect(.replace))
                }
                Text(verbatim: detail).font(.caption2.weight(.medium)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.68)
            }.padding(.horizontal, 4).frame(maxWidth: 90, minHeight: 44)
        }
        .buttonStyle(PlayerToggleStyle(isOn: player.bestPart != nil))
        .disabled(!engaged && !player.canLoopBestPart)
        .accessibilityLabel("Best Part Loop")
        .accessibilityValue(Text(verbatim: detail))
        .accessibilityHint(engaged ? "Tap to stop looping." : "Tap to find the best part. Hold for manual lengths.")
        .sensoryFeedback(.selection, trigger: player.bestPart)
        .contextMenu { BestPartLoopOptions() }
        .alert("Best Part unavailable", isPresented: Binding(
            get: { player.bestPartUnavailable },
            set: { if !$0 && player.bestPartUnavailable { player.stopBestPartLoop() } }
        )) {
            Button("Loop from here") { player.loopFromHere() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Mixer couldn't find a usable section. You can repeat the next 16 seconds instead.")
        }
    }
}

struct BestPartLoopOptions: View {
    @Environment(Player.self) private var player

    var body: some View {
        if player.bestPart != nil || player.findingBestPart {
            Button(player.findingBestPart ? "Cancel analysis" : "Stop loop", systemImage: "stop.fill") {
                player.stopBestPartLoop()
            }
        }
        Button("Find best part", systemImage: "waveform") { player.startBestPartLoop() }
            .disabled(!player.canLoopBestPart || player.duration < 4.3 || player.findingBestPart)
        ForEach([8, 16, 32], id: \.self) { seconds in
            Button("Loop from here · \(seconds)s", systemImage: "repeat") {
                player.loopFromHere(length: Double(seconds))
            }.disabled(!player.canLoopBestPart)
        }
    }
}
#endif
