import WidgetKit
import SwiftUI

struct WatchComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WatchComplication", provider: QuickLaunchTimeline()) { _ in
            QuickLaunchView()
                .widgetURL(URL(string: "wristai://dictation"))
        }
        .configurationDisplayName("WristAI")
        .description("打开 WristAI 并进入语音提问")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private struct QuickLaunchEntry: TimelineEntry {
    let date: Date
}

private struct QuickLaunchTimeline: TimelineProvider {
    func placeholder(in context: Context) -> QuickLaunchEntry {
        QuickLaunchEntry(date: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (QuickLaunchEntry) -> Void) {
        completion(QuickLaunchEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickLaunchEntry>) -> Void) {
        completion(Timeline(entries: [QuickLaunchEntry(date: Date())], policy: .never))
    }
}

private struct QuickLaunchView: View {
    @Environment(\.widgetFamily) var family

    var body: some View {
        Group {
            switch family {
            case .accessoryRectangular:
                Label {
                    VStack(alignment: .leading) {
                        Text("WristAI").font(.headline)
                        Text("语音提问").font(.caption)
                    }
                } icon: {
                    Image(systemName: "mic.fill")
                }
            case .accessoryInline:
                Label("WristAI 语音提问", systemImage: "mic.fill")
            default:
                Image(systemName: "mic.fill")
                    .font(.title3)
                    .accessibilityLabel("WristAI 语音提问")
            }
        }
        .containerBackground(for: .widget) { AccessoryWidgetBackground() }
    }
}

@main
struct WristAIWidgetBundle: WidgetBundle {
    var body: some Widget { WatchComplication() }
}
