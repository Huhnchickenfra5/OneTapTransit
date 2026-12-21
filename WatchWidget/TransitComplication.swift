import SwiftUI
import WidgetKit

// A watch-face complication (and Smart Stack widget) that opens the app: one tap from the watch face,
// and the app shows the departures near you (and your trip one page down) as soon as it opens.
// It shows no times itself, so it never polls MVG.

struct LauncherEntry: TimelineEntry {
    let date: Date
}

struct LauncherProvider: TimelineProvider {
    func placeholder(in context: Context) -> LauncherEntry {
        LauncherEntry(date: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (LauncherEntry) -> Void) {
        completion(LauncherEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LauncherEntry>) -> Void) {
        completion(Timeline(entries: [LauncherEntry(date: Date())], policy: .never))
    }
}

struct LauncherView: View {
    @Environment(\.widgetFamily) private var family
    let entry: LauncherEntry

    private var stopName: String { AppConfig.destinations.first?.name ?? "Transit" }

    var body: some View {
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Image(systemName: "bus.fill")
                        .widgetAccentable()
                    Text("Transit")
                        .font(.headline)
                        .widgetAccentable()
                }
                Text("Departures near you")
                    .font(.headline)
                    .lineLimit(1)
                Text("Trip to \(stopName)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryInline:
            Label("Departures", systemImage: "bus.fill")
        case .accessoryCorner:
            Image(systemName: "bus.fill")
                .font(.title3)
                .widgetAccentable()
                .widgetLabel {
                    Text("Nearby")
                }
        default:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "bus.fill")
                    .font(.title2)
                    .widgetAccentable()
            }
        }
    }
}

struct TransitLauncher: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "OneTapTransitLauncher", provider: LauncherProvider()) { entry in
            LauncherView(entry: entry)
                .containerBackground(for: .widget) {
                    Color.clear
                }
        }
        .configurationDisplayName("Transit")
        .description("Opens the departures near you and your fastest trip.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

@main
struct TransitWidgets: WidgetBundle {
    var body: some Widget {
        TransitLauncher()
    }
}
