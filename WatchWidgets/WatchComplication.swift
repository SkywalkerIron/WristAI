import Foundation
import WidgetKit
import SwiftUI

/// Watch complication / Smart Stack widget. Shows current model and opens the
/// app with a quick-start intent.
struct WatchComplication: Widget {
    let kind: String = "WatchComplication"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            WatchComplicationView(entry: entry)
        }
        .configurationDisplayName("WristAI")
        .description("快速启动 AI 对话")
    }
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> SimpleEntry {
        SimpleEntry(date: Date(), modelName: "WristAI")
    }

    func getSnapshot(in context: Context, completion: @escaping (SimpleEntry) -> Void) {
        completion(placeholder(in: context))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SimpleEntry>) -> Void) {
        let entry = SimpleEntry(date: Date(), modelName: "WristAI")
        completion(Timeline(entries: [entry], policy: .atEnd))
    }
}

struct SimpleEntry: TimelineEntry {
    let date: Date
    let modelName: String
}

struct WatchComplicationView: View {
    @Environment(\.widgetFamily) var family
    var entry: SimpleEntry

    var body: some View {
        switch family {
        case .accessoryCircular:
            Image(systemName: "mic.fill")
                .font(.system(size: 16))
                .foregroundStyle(.blue)
        case .accessoryRectangular:
            HStack {
                Image(systemName: "mic.fill")
                    .foregroundStyle(.blue)
                VStack(alignment: .leading) {
                    Text("WristAI")
                        .font(.headline)
                    Text(entry.modelName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        default:
            Image(systemName: "mic.fill")
        }
    }
}
