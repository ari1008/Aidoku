import SwiftUI
import WidgetKit

private struct ShortcutEntry: TimelineEntry {
    let date = Date()
}

private struct ShortcutProvider: TimelineProvider {
    func placeholder(in context: Context) -> ShortcutEntry { ShortcutEntry() }
    func getSnapshot(in context: Context, completion: @escaping (ShortcutEntry) -> Void) {
        completion(ShortcutEntry())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ShortcutEntry>) -> Void) {
        completion(Timeline(entries: [ShortcutEntry()], policy: .never))
    }
}

@MainActor private struct ShortcutWidget {
    let route: String
    let label: LocalizedStringKey
    let symbol: String

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Liseron." + route, provider: ShortcutProvider()) { _ in
            let color = Color(red: 0.04, green: 0.20, blue: 0.23)
            let content = VStack(alignment: .leading, spacing: 6) {
                Image(systemName: symbol)
                    .font(.largeTitle)
                    .foregroundColor(Color(red: 0.49, green: 0.89, blue: 0.73))
                Spacer()
                Text("Liseron").font(.caption).foregroundColor(.white.opacity(0.8))
                Text(label).font(.headline).foregroundColor(.white).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .widgetURL(URL(string: "liseron://shortcut/" + route))
            if #available(iOS 17, *) {
                content.containerBackground(color, for: .widget)
            } else {
                content.padding().background(color)
            }
        }
        .configurationDisplayName(Text(label))
        .description(Text("SHORTCUT_INFO"))
        .supportedFamilies([.systemSmall])
    }
}

private struct LibraryWidget: Widget {
    var body: some WidgetConfiguration {
        ShortcutWidget(route: "library", label: "LIBRARY", symbol: "books.vertical.fill").body
    }
}

private struct SearchWidget: Widget {
    var body: some WidgetConfiguration {
        ShortcutWidget(route: "search", label: "SEARCH", symbol: "magnifyingglass").body
    }
}

private struct HistoryWidget: Widget {
    var body: some WidgetConfiguration {
        ShortcutWidget(route: "history", label: "HISTORY", symbol: "clock.fill").body
    }
}

@main
struct LiseronWidgets: WidgetBundle {
    var body: some Widget {
        LibraryWidget()
        SearchWidget()
        HistoryWidget()
    }
}
