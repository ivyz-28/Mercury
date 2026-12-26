#if os(macOS)
import ServiceManagement
#endif
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications
import WidgetKit

// MARK: - Toolbar pieces

struct FilterMenu: View {
    @Binding var filter: ItemKind?
    var kinds = ItemKind.allCases
    var names: [ItemKind: String] = [:]   // same labels as the colour key
    let filtersOn: Bool   // any of RoleFilters
    let options: [RoleFilters.Facet: [String]]

    var body: some View {
        Menu {
            RoleFilterItems(options: options)
            Divider()
            // A Picker inside a Menu shows a checkmark next to the active choice.
            Picker("Show", selection: $filter) {
                Text("Everything").tag(ItemKind?.none)
                ForEach(kinds) { k in Text(names[k] ?? k.rawValue).tag(Optional(k)) }
            }
            .pickerStyle(.inline)
        } label: {
            Label((filter.map { names[$0] ?? $0.rawValue } ?? (filtersOn ? "Filters on" : "Everything")),
                  systemImage: filter == nil && !filtersOn ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                .foregroundStyle(filter.map(\.color) ?? (filtersOn ? Color.accentColor : .secondary))
        }
        .help("Show one type, or filter roles by location, season, degree and visa sponsorship")
    }
}

/// The filter menu's lists of places, seasons and so on. Its own view, reading the filters itself, so starring or typing
/// doesn't make its 70 or so entries again.
private struct RoleFilterItems: View {
    let options: [RoleFilters.Facet: [String]]
    @AppStorage(RoleFilters.key, store: SharedStore.defaults) private var raw = ""

    var body: some View {
        let roleFilters = RoleFilters(raw)
        ForEach(RoleFilters.Facet.allCases) { f in
            let ticked = roleFilters.values(f)
            // Ticked values the list no longer has stay here, so they can be unticked.
            let values = ticked.filter { !(options[f] ?? []).contains($0) } + (options[f] ?? [])
            Menu(ticked.isEmpty ? f.rawValue : "\(f.rawValue): \(ticked.joined(separator: ", "))") {
                if values.isEmpty { Text("No role in the list says") }
                ForEach(values, id: \.self) { v in
                    Toggle(v, isOn: Binding(get: { ticked.contains(v) }, set: { _ in change { $0.toggle(v, in: f) } }))
                }
            }
        }
        Toggle("Keep roles that don't say", isOn: Binding(get: { !roleFilters.hideUnknown }, set: { keep in change { $0.hideUnknown = !keep } }))
        Button("Clear filters") { raw = "" }.disabled(!roleFilters.isActive)
    }

    private func change(_ edit: (inout RoleFilters) -> Void) {
        var f = RoleFilters(raw)
        edit(&f)
        raw = f.raw
    }
}

/// A backup on its way to the system's save panel.
struct BackupFile: FileDocument {
    static let readableContentTypes = [UTType.json]
    let data: Data

    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct SettingsView: View {
    // All course calendar links, one per line, and the feed link. In the shared store so widgets left blank use them.
    @AppStorage(SharedStore.calendarKey, store: SharedStore.defaults) private var moodleURL = ""
    @AppStorage(SharedStore.feedKey, store: SharedStore.defaults) private var feedURL = ""
    @AppStorage(Interests.key, store: SharedStore.defaults) private var interestsRaw = Interests.defaultRaw
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage(Reminders.key, store: SharedStore.defaults) private var reminderLead = 0
    @Environment(\.dismiss) private var dismiss
    @AppStorage(NewRoles.key, store: SharedStore.defaults) private var tellNewRoles = false
    @State private var notificationsBlocked = false
    @Environment(Loader.self) private var loader
    private var store: RoleStore { loader.store }
    @State private var backupFile: BackupFile?
    @State private var savingBackup = false
    @State private var choosingBackup = false
    @State private var restoring: Backup?          // checked, waiting for you to confirm
    @State private var backupNote: (title: String, text: String)?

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
                    Toggle("Tell me about new roles", isOn: $tellNewRoles)
                } header: { Text("Notifications") } footer: {
                    if notificationsBlocked && (reminderLead > 0 || tellNewRoles) {
                        Text("Notifications are turned off for Mercury, so none will show. Turn them on in "
                             + "System Settings → Notifications → Mercury.").foregroundStyle(weekColor)
                    } else {
                        Text("A notification before each Moodle or Canvas deadline you haven't ticked as submitted, and before "
                             + "each interview and online test you've added under Applied. New roles come together in one "
                             + "notification, leaving out types and places you filter out. "
                             + "The first time, your Mac asks whether Mercury may send notifications: click Allow.")
                    }
                }
                .task(id: "\(reminderLead) \(tellNewRoles)") {
                    // Ask now, while you're here, not when the first new role turns up.
                    if tellNewRoles { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
                    notificationsBlocked = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
                }
                #if os(macOS)
                LoginItemSection()
                #endif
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
                Section {
                    HStack {
                        Button("Back up…") {
                            do {
                                backupFile = BackupFile(try store.backup.fileData())
                                savingBackup = true
                            } catch { failed("Couldn't make the backup", error) }
                        }
                        Button("Restore…") { choosingBackup = true }
                    }
                    .glassButton()
                } header: { Text("Backup") } footer: {
                    Text("Saves your starred, hidden and applied roles, their stages, dates and notes, and your submitted ticks to a file. "
                         + "Your calendar links are never in it. Restoring replaces what Mercury has now.")
                }
            }
            .formStyle(.grouped)
            // On the form and the window, not the buttons: dialogs attached to a form's row never show on macOS.
            .fileExporter(isPresented: $savingBackup, document: backupFile, contentType: .json,
                          defaultFilename: "Mercury backup \(Opening.dayFormat.string(from: .now))") { result in
                if case .failure(let error) = result { failed("Couldn't save the backup", error) }
            }
            .alert(backupNote?.title ?? "", isPresented: Binding(get: { backupNote != nil }, set: { if !$0 { backupNote = nil } })) {
            } message: { Text(backupNote?.text ?? "") }
            .navigationTitle("Settings")
            #if !os(macOS)   // a window on the Mac, with its own close button
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.glassButton(prominent: true) } }
            #endif
        }
        #if os(macOS)
        .frame(width: 520, height: 640)
        .onChange(of: appearance) { _, value in fadeAppearance(to: value) }
        #endif
        // Here, not in the main window, which may be closed.
        .onChange(of: "\(moodleURL)\n\(feedURL)") { loader.linksChanged() }
        .onChange(of: interestsRaw) { WidgetCenter.shared.reloadTimelines(ofKind: "InternshipOpenings") }
        .onChange(of: reminderLead) { Task { await loader.scheduleReminders() } }
        .fileImporter(isPresented: $choosingBackup, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let allowed = url.startAccessingSecurityScopedResource()
                defer { if allowed { url.stopAccessingSecurityScopedResource() } }
                restoring = try Backup(reading: Data(contentsOf: url))
            } catch { failed("Nothing was restored", error) }
        }
        .confirmationDialog("Replace your saved roles and ticks?", isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }),
                            presenting: restoring) { backup in
            Button("Replace", role: .destructive) {
                do {
                    try store.restore(backup)
                    backupNote = ("Backup restored", "Mercury now has \(backup.summary).")
                } catch { failed("Nothing was restored", error) }
            }
        } message: { backup in
            Text("The backup from \(backup.savedOn.formatted(date: .abbreviated, time: .shortened)) has \(backup.summary). "
                 + "It replaces what Mercury has now: \(store.backup.summary). You can't undo this.")
        }
    }

    #if os(macOS)
    private func fadeAppearance(to value: String) {
        // Let the picker's pill finish sliding (0.4 s), then cross-fade every window into the new look.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            guard value == appearance else { return }   // a newer choice replaced this one
            for window in NSApp.windows {
                guard let layer = window.contentView?.superview?.layer ?? window.contentView?.layer else { continue }
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.45
                fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                layer.add(fade, forKey: "appearance")
            }
            AppDelegate.applyAppearance(value)
        }
    }
    #endif

    private func failed(_ title: String, _ error: Error) {
        backupNote = (title, "\(error.localizedDescription) Your saved roles and ticks haven't changed.")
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

#if os(macOS)
/// "Open Mercury at login". macOS keeps this setting and you can change it in System Settings too, so it's always
/// read from there, never saved.
struct LoginItemSection: View {
    @State private var status = SMAppService.mainApp.status
    @State private var problem: String?

    var body: some View {
        Section {
            Toggle("Open Mercury at login", isOn: Binding(get: { status == .enabled }, set: change))
            if status == .requiresApproval {
                Button("Open Login Items in System Settings…") { SMAppService.openSystemSettingsLoginItems() }
            }
        } header: { Text("Menu bar") } footer: {
            if status == .requiresApproval {
                Text("macOS is blocking this. Turn Mercury on in System Settings → General → Login Items.").foregroundStyle(weekColor)
            } else if let problem {
                Text("macOS didn't change this: \(problem)").foregroundStyle(weekColor)
            } else {
                Text("Close the window and Mercury stays in the menu bar, checking your calendars every 30 minutes so new "
                     + "deadlines get reminders too. If you quit it, only the reminders already set will show. "
                     + "Opened at login, it starts in the menu bar without a window.")
            }
        }
        // Coming back from System Settings, where it may have changed.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = SMAppService.mainApp.status
        }
    }

    private func change(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            problem = nil
        } catch { problem = error.localizedDescription }
        status = SMAppService.mainApp.status   // what macOS says, not what was asked for
    }
}
#endif
