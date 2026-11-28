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
                // Tapping the complication opens the app on a fresh chat; the
                // URL is registered by the watch app's Info.plist.
                .widgetURL(URL(string: "wristai://new-chat"))
        }
        .configurationDisplayName("WristAI")
        .description("快速启动 AI 对话")
        // watchOS only offers the accessory families; declaring them keeps the
        // widget out of galleries it cannot render in.
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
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
        // The extension runs in its own process and has no shared container, so
        // there is nothing to poll. `.atEnd` with a single entry asks for a new
        // timeline immediately and burns battery; refresh hourly instead.
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(3600))))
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
        content
            // Required since watchOS 10: without a container background the
            // complication renders without the system's accessory material.
            .containerBackground(for: .widget) { AccessoryWidgetBackground() }
    }

    @ViewBuilder
    private var content: some View {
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
        case .accessoryInline:
            // Inline widgets only render a single label.
            Label("WristAI", systemImage: "mic.fill")
        default:
            Image(systemName: "mic.fill")
        }
    }
}


/// WidgetKit extensions need exactly one entry point. Without this the
/// extension links with no main symbol and never loads.
@main
struct WristAIWidgetBundle: WidgetBundle {
    var body: some Widget {
        WatchComplication()
    }
}
