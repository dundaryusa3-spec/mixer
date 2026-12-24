#if os(iOS)
import ActivityKit
import SwiftUI
import WidgetKit

struct MixerIslandWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MixerStatus.self) { context in
            HStack {
                Image(systemName: context.state.looping ? "repeat.1" : "waveform")
                VStack(alignment: .leading) {
                    Text(context.state.title).bold().lineLimit(1)
                    Text(context.state.artist).font(.caption).lineLimit(1)
                }
                Spacer()
                if context.state.eq { Text("EQ").bold() }
                Image(systemName: context.state.playing ? "play.fill" : "pause.fill")
            }.padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Image(systemName: context.state.looping ? "repeat.1" : "waveform") }
                DynamicIslandExpandedRegion(.trailing) { Text(context.state.eq ? "EQ" : "Mixer") }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack {
                        Text(context.state.title).bold().lineLimit(1)
                        Text(context.state.artist).font(.caption).lineLimit(1)
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.looping ? "repeat.1" : "waveform")
            } compactTrailing: {
                Text(context.state.playing ? (context.state.eq ? "EQ" : context.state.title) : "Ⅱ").lineLimit(1).frame(maxWidth: 52)
            } minimal: {
                Image(systemName: context.state.looping ? "repeat.1" : "waveform")
            }
        }
    }
}
#endif
