import SwiftUI
import UserNotifications

@main
struct MercuryApp: App {
    @AppStorage("appearance") private var appearance = "system"   // set in Settings
    @State private var loader: Loader
    #if os(macOS)
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    #endif

    init() {
        SharedStore.moveLinksToGroup()   // before anything reads them
        let loader = Loader(RoleStore(moveFrom: .standard))
        _loader = State(initialValue: loader)
        loader.keepUpToDate()
    }

    var body: some Scene {
        #if os(macOS)
        WindowGroup {
            ContentView().environment(loader)   // applies the Appearance setting itself
        }
        .defaultSize(width: 1000, height: 650)
        .commands {
            MercuryCommands(loader: loader)
            DeveloperCommands()
        }
        Settings { SettingsView().environment(loader) }
        // Closing the window leaves Mercury here, still loading new deadlines and setting their reminders.
        MenuBarExtra("Mercury", systemImage: "graduationcap") {
            Button("Open Mercury") { showMercury() }
            MenuBarSettings()
            Divider()
            Button("Quit Mercury") { NSApp.terminate(nil) }
        }
        #if DEBUG
        Window("Widget test gallery", id: "gallery") { WidgetGallery() }
        #endif
        #else
        WindowGroup {
            ContentView().environment(loader).preferredColorScheme(scheme)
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

#if os(macOS)
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Opened by macOS at login (Settings → Open Mercury at login), or by a button on a reminder: start in the menu bar,
    /// without a window.
    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.applyAppearance(UserDefaults.standard.string(forKey: "appearance") ?? "")
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        let click = notification.userInfo?[NSApplication.launchUserNotificationUserInfoKey] as? UNNotificationResponse
        let byButton = [Reminders.submitButton, Reminders.openButton].contains(click?.actionIdentifier)
        guard atLogin || byButton else { return }
        for window in NSApp.windows where window.canBecomeMain { window.close() }
    }

    /// Settings' choice for the whole app ("Match system" reliably switches back).
    static func applyAppearance(_ value: String) {
        NSApp.appearance = switch value {
        case "light": NSAppearance(named: .aqua)
        case "dark": NSAppearance(named: .darkAqua)
        default: nil   // follow the system
        }
    }
}
#endif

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
