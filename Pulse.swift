import SwiftUI
import ActivityKit
import WidgetKit
@main struct Pulse: Widget {
 var body: some WidgetConfiguration {
  ActivityConfiguration(for: BuildPulse.self) { context in
    HStack {
      Image(systemName:"waveform.path").font(.title).foregroundStyle(.cyan)
      VStack(alignment:.leading) { Text("GlassFlow").font(.caption); Text(context.attributes.name).bold().lineLimit(1) }
      Spacer()
      Text(context.state.status).font(.caption.monospaced())
    }.padding()
  } dynamicIsland: { context in
    DynamicIsland {
      DynamicIslandExpandedRegion(.leading) { Label("GlassFlow",systemImage:"waveform.path").foregroundStyle(.cyan) }
      DynamicIslandExpandedRegion(.trailing) { Text(context.state.status).font(.caption) }
      DynamicIslandExpandedRegion(.bottom) { Text(context.attributes.name).lineLimit(1) }
    } compactLeading: { Image(systemName:"waveform.path").foregroundStyle(.cyan) }
      compactTrailing: { Text(String(context.state.status.prefix(6))).font(.caption2) }
      minimal: { Image(systemName:"waveform.path") }
  }
 }
}