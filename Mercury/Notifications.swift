import SwiftUI
import UserNotifications

/// Clicks on Mercury's notifications and their buttons. Set up while the app starts, so a click that has to open
/// Mercury first still arrives.
@MainActor
final class NotificationClicks: NSObject, UNUserNotificationCenterDelegate {
    private let store: RoleStore   // your real one: reminders are never about test data

    init(store: RoleStore) {
        self.store = store
        super.init()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories(Reminders.categories)
    }

    /// Without this, a reminder that comes while Mercury is in front isn't shown at all.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        switch Reminders.action(response.actionIdentifier, userInfo: response.notification.request.content.userInfo) {
        case .markSubmitted(let id):
            store.markSubmitted(id)
            await Reminders.cancel(id)   // directly: there may be no deadlines loaded yet to reschedule from
        case .open(let page):
            #if os(macOS)
            NSWorkspace.shared.open(page)
            #else
            await UIApplication.shared.open(page)
            #endif
        case .showApp:
            #if os(macOS)
            if !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) { showMercury() }
            #endif
        case nil: break
        }
    }
}

#if os(macOS)
/// The same as clicking the Dock icon: shows the open window, or makes one if there's none.
/// (openWindow would add a second window each time.)
@MainActor func showMercury() {
    NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: .init())
}
#endif
