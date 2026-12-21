import SwiftUI
import UserNotifications

// MARK: - Toolbar pieces

struct FilterMenu: View {
    @Binding var filter: ItemKind?
    var kinds = ItemKind.allCases
    var names: [ItemKind: String] = [:]   // same labels as the colour key

    var body: some View {
        Menu {
            // A Picker inside a Menu shows a checkmark next to the active choice.
            Picker("Show", selection: $filter) {
                Text("Everything").tag(ItemKind?.none)
                ForEach(kinds) { k in Text(names[k] ?? k.rawValue).tag(Optional(k)) }
            }
            .pickerStyle(.inline)
        } label: {
            Label(filter.map { names[$0] ?? $0.rawValue } ?? "Everything",
                  systemImage: filter == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                .foregroundStyle(filter.map(\.color) ?? .secondary)
        }
        .help(filter.map { "Showing only \(names[$0] ?? $0.rawValue)" } ?? "Show everything")
    }
}

struct SettingsView: View {
    @Binding var moodleURL: String
    @Binding var feedURL: String
    @Binding var interestsRaw: String
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage(Reminders.key, store: SharedStore.defaults) private var reminderLead = 0
    @Environment(\.dismiss) private var dismiss
    @State private var notificationsBlocked = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    // Label hidden: the macOS form otherwise shows the example link beside the real one.
                    TextField("Course calendar links", text: $moodleURL, prompt: Text("https://…/calendar/export_execute.php?…"), axis: .vertical)
                        .lineLimit(2...6)
                        .labelsHidden()
                } header: { Text("Course calendar links") } footer: {
                    Text("One link per line (or separated by spaces), from Moodle, Canvas or both. Keep them private.\n"
                         + "Moodle: Calendar → Export calendar → All courses → Get calendar URL.\n"
                         + "Canvas: Calendar → Calendar Feed → copy the link.")
                }
                Section {
                    Picker("Remind me", selection: $reminderLead) {
                        ForEach(Reminders.choices, id: \.seconds) { Text($0.name).tag($0.seconds) }
                    }
                } header: { Text("Coursework reminders") } footer: {
                    if notificationsBlocked && reminderLead > 0 {
                        Text("Notifications are turned off for Mercury, so no reminders will show. Turn them on in "
                             + "System Settings → Notifications → Mercury.").foregroundStyle(.orange)
                    } else {
                        Text("A notification before each Moodle or Canvas deadline you haven't ticked as submitted. "
                             + "The first time, your Mac asks whether Mercury may send notifications: click Allow.")
                    }
                }
                .task(id: reminderLead) {
                    notificationsBlocked = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
                }
                Section {
                    TextField("Internships list link", text: $feedURL, prompt: Text("https://gist.githubusercontent.com/…/raw/openings.json"))
                        .labelsHidden()
                } header: { Text("Internships list link") } footer: { Text("Paste the link from Mercury's README (\"Add internships\"). It's a shared list of UK roles that updates itself.") }
                Section {
                    kindToggles([.spring, .other])
                } header: { Text("Roles to show") } footer: {
                    Text("Only these types appear in your lists, the colour key and the internships widget. Roles you've applied for always stay under Applied; hidden or starred roles of a type you switch off come back when you switch it on again.")
                }
                Section { kindToggles(ItemKind.stem) } header: { allNone("STEM", ItemKind.stem) }
                Section { kindToggles(ItemKind.nonSTEM) } header: { allNone("Non-STEM", ItemKind.nonSTEM) }
                Section {
                    GlassTabBar(options: [.init(value: "system", title: "Match system", icon: "circle.lefthalf.filled"),
                                          .init(value: "light", title: "Light", icon: "sun.max"),
                                          .init(value: "dark", title: "Dark", icon: "moon")],
                                selection: $appearance)
                } header: { Text("Appearance") }
            }
            .formStyle(.grouped)
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.glassButton(prominent: true) } }
        }
        .frame(minWidth: 460, minHeight: 560)
    }

    private var interests: Set<ItemKind> { Interests.decode(interestsRaw) }

    private func binding(_ k: ItemKind) -> Binding<Bool> {
        Binding(get: { interests.contains(k) }, set: { on in
            var s = interests
            if on { s.insert(k) } else { s.remove(k) }
            interestsRaw = Interests.encode(s)
        })
    }

    /// Two columns of checkboxes, each with its colour dot.
    private func kindToggles(_ kinds: [ItemKind]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 8) {
            ForEach(kinds) { k in
                Toggle(isOn: binding(k)) {
                    Label { Text(k.rawValue) } icon: { Circle().fill(k.color).frame(width: 8, height: 8) }
                }
                #if os(macOS)
                .toggleStyle(.checkbox)
                #endif
            }
        }
    }

    /// Section title with a quick "All" / "None" switch for the whole group.
    private func allNone(_ title: String, _ kinds: [ItemKind]) -> some View {
        let all = Set(kinds).isSubset(of: interests)
        return HStack {
            Text(title)
            Spacer()
            Button(all ? "None" : "All") {
                interestsRaw = Interests.encode(all ? interests.subtracting(kinds) : interests.union(kinds))
            }
            .glassButton()
            .controlSize(.small)
        }
    }
}
