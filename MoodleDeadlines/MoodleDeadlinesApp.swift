import SwiftUI

@main
struct MoodleDeadlinesApp: App {
    @AppStorage("appearance") private var appearance = "system"   // set in Settings
    /// Stars, hides, applications and submitted ticks: one copy shared by every window (⌘N), so windows never
    /// save over each other.
    @State private var store = RoleStore(moveFrom: .standard)

    init() { SharedStore.moveLinksToGroup() }   // before ContentView reads them

    var body: some Scene {
        #if os(macOS)
        WindowGroup {
            ContentView().environment(store)   // applies the Appearance setting itself
        }
        .defaultSize(width: 1000, height: 650)
        .commands { DeveloperCommands() }
        #if DEBUG
        Window("Widget test gallery", id: "gallery") { WidgetGallery() }
        #endif
        #else
        WindowGroup {
            ContentView().environment(store).preferredColorScheme(scheme)
        }
        #endif
    }

    #if !os(macOS)
    private var scheme: ColorScheme? {
        switch appearance {
        case "light": .light
        case "dark": .dark
        default: nil   // follow the system
        }
    }
    #endif
}

/// Debug builds signed by the developer's own team only: a Developer menu in the menu bar. Students build with their
/// own team (and Xcode's ▶ makes Debug builds), so they never see it.
struct DeveloperCommands: Commands {
    #if DEBUG
    @AppStorage("debug.useTestData") private var useTestData = false
    @Environment(\.openWindow) private var openWindow
    #endif

    var body: some Commands {
        #if DEBUG
        if SharedStore.groupID.hasPrefix("M5ZGJBU6CS.") {
            CommandMenu("Developer") {
                Button("Widget test gallery…") { openWindow(id: "gallery") }
                Toggle("Use test data", isOn: $useTestData)
            }
        }
        #endif
    }
}
