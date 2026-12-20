import SwiftUI

@main
struct MoodleDeadlinesApp: App {
    @AppStorage("appearance") private var appearance = "system"   // set in Settings

    var body: some Scene {
        #if os(macOS)
        WindowGroup {
            ContentView()   // applies the Appearance setting itself
        }
        .defaultSize(width: 1000, height: 650)
        #else
        WindowGroup {
            ContentView().preferredColorScheme(scheme)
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
