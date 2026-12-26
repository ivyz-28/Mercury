// DeadlinesWidget.swift
// Widget that lists upcoming deadlines from Moodle and/or Canvas calendar links.
// Needs iOS 17+ / macOS 14+ (AppIntentConfiguration).

import WidgetKit
import SwiftUI
import AppIntents

// MARK: - Settings (the user edits these via "Edit Widget")

struct MoodleConfigIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Deadlines"
    static let description = IntentDescription("Uses the calendar links from Mercury's Settings. To show other calendars here, paste their links, separated by spaces.")

    // Name kept as calendarURL so widgets set up before Canvas support keep their link.
    @Parameter(title: "Calendar links (optional)")
    var calendarURL: String?

    @Parameter(title: "Deadlines only", default: true)
    var deadlinesOnly: Bool
}

// MARK: - Timeline

struct Provider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DeadlinesEntry {
        DeadlinesEntry(date: Date.now, events: Deadline.samples, message: nil)
    }

    func snapshot(for configuration: MoodleConfigIntent, in context: Context) async -> DeadlinesEntry {
        if context.isPreview { return placeholder(in: context) }
        let r = await loadDeadlines(urlString: SharedStore.link(configuration.calendarURL, or: SharedStore.calendarKey),
                                    deadlinesOnly: configuration.deadlinesOnly, maxAge: FeedCache.widgetMaxAge)
        return DeadlinesEntry(date: Date.now, events: r.events, message: r.message, line: r.line)
    }

    func timeline(for configuration: MoodleConfigIntent, in context: Context) async -> Timeline<DeadlinesEntry> {
        let r = await loadDeadlines(urlString: SharedStore.link(configuration.calendarURL, or: SharedStore.calendarKey),
                                    deadlinesOnly: configuration.deadlinesOnly, maxAge: FeedCache.widgetMaxAge)
        // One entry now, plus one at each upcoming deadline, so passed items drop off without a refetch.
        let dates = [Date.now] + r.events.prefix(8).map(\.date)
        let entries = dates.map { DeadlinesEntry(date: $0, events: r.events, message: r.message, line: r.line) }
        // Every 30 minutes, also after an error: retrying every 10 used up WidgetKit's daily refresh allowance.
        return Timeline(entries: entries, policy: .after(Date.now.addingTimeInterval(30 * 60)))
    }
}

// MARK: - Widget + bundle

struct DeadlinesWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "MoodleDeadlines", intent: MoodleConfigIntent.self, provider: Provider()) { entry in
            DeadlinesView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Deadlines")
        .description("Your next due dates from Moodle and Canvas.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct MoodleWidgetBundle: WidgetBundle {
    var body: some Widget {
        DeadlinesWidget()
        InternshipsWidget()
    }
}

// MARK: - Sample data for previews

extension Deadline {
    static let samples = [
        Deadline(id: "1", title: "Example assignment is due", course: "Example course A", date: Date.now.addingTimeInterval(5 * 3600)),
        Deadline(id: "2", title: "Example quiz closes", course: "Example course B", date: Date.now.addingTimeInterval(50 * 3600)),
        Deadline(id: "3", title: "Example report is due", course: "Example course C", date: Date.now.addingTimeInterval(6 * 86400)),
    ]
}

#Preview(as: .systemMedium) {
    DeadlinesWidget()
} timeline: {
    DeadlinesEntry(date: Date.now, events: Deadline.samples, message: nil)
}
