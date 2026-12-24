import SwiftUI
import ActivityKit
import WidgetKit
@main struct Pulse: Widget {
 var body: some WidgetConfiguration {
  ActivityConfiguration(for: BuildPulse.self) { context in
    HStack {
      Image(systemName:"film").font(.title).foregroundStyle(.pink)
      VStack(alignment:.leading) { Text("AnimeFlow").font(.caption); Text(context.attributes.name).bold().lineLimit(1) }
      Spacer()
      Text(context.state.status).font(.caption.monospaced())
    }.padding()
  } dynamicIsland: { context in
    DynamicIsland {
      DynamicIslandExpandedRegion(.leading) { Label("AnimeFlow",systemImage:"film").foregroundStyle(.pink) }
      DynamicIslandExpandedRegion(.trailing) { Text(context.state.status).font(.caption) }
      DynamicIslandExpandedRegion(.bottom) { Text(context.attributes.name).lineLimit(1) }
    } compactLeading: { Image(systemName:"film").foregroundStyle(.pink) }
      compactTrailing: { Text(String(context.state.status.prefix(6))).font(.caption2) }
      minimal: { Image(systemName:"film") }
  }
 }
}