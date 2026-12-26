// InternshipsWidget.swift
// Lists open internships / spring weeks from a JSON feed URL (see openings.json for the format).

import WidgetKit
import SwiftUI
import AppIntents

// MARK: - Settings (the user edits these via "Edit Widget")

struct InternshipsConfigIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Internship openings"
    static let description = IntentDescription("Uses the openings feed link from Mercury's Settings. To show a different feed here, paste its link.")

    @Parameter(title: "Feed link (optional)")
    var feedURL: String?

    @Parameter(title: "Keyword filter (optional)")
    var keyword: String?
}

// MARK: - Timeline

struct OpeningsProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> OpeningsEntry {
        OpeningsEntry(date: Date.now, openings: Opening.samples, message: nil)
    }

    func snapshot(for configuration: InternshipsConfigIntent, in context: Context) async -> OpeningsEntry {
        if context.isPreview { return placeholder(in: context) }
        let r = await loadOpenings(urlString: SharedStore.link(configuration.feedURL, or: SharedStore.feedKey),
                                   keyword: configuration.keyword, maxAge: FeedCache.widgetMaxAge)
        return OpeningsEntry(date: Date.now, openings: r.openings, message: r.message, line: r.line, keyword: configuration.keyword)
    }

    func timeline(for configuration: InternshipsConfigIntent, in context: Context) async -> Timeline<OpeningsEntry> {
        let r = await loadOpenings(urlString: SharedStore.link(configuration.feedURL, or: SharedStore.feedKey),
                                   keyword: configuration.keyword, maxAge: FeedCache.widgetMaxAge)
        let retry: TimeInterval = r.message == nil ? 3 * 3600 : 30 * 60
        return Timeline(entries: [OpeningsEntry(date: Date.now, openings: r.openings, message: r.message, line: r.line, keyword: configuration.keyword)],
                        policy: .after(Date.now.addingTimeInterval(retry)))
    }
}

// MARK: - Widget

struct InternshipsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "InternshipOpenings", intent: InternshipsConfigIntent.self, provider: OpeningsProvider()) { entry in
            OpeningsView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Internship openings")
        .description("Open spring weeks, and internships posted in the last week, newest first.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: - Sample data for previews

extension Opening {
    static let samples = [
        Opening(firm: "Example Bank", role: "Spring Insight Week", type: "Spring week", closes: Date.now.addingTimeInterval(1 * 86400), posted: nil),
        Opening(firm: "Example Trading", role: "Summer Software Internship", type: "Internship", closes: Date.now.addingTimeInterval(5 * 86400), posted: nil),
        Opening(firm: "Example Tech", role: "First-year Explore Programme", type: "Spring week", closes: nil, posted: nil),
    ]
}

#Preview(as: .systemMedium) {
    InternshipsWidget()
} timeline: {
    OpeningsEntry(date: Date.now, openings: Opening.samples, message: nil)
}
