import ListingSnapCore
import SwiftUI
import UserNotifications

@main
struct ListingSnapApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: delegate.model)
        } label: {
            MenuBarIcon(model: delegate.model)
        }

        Window("ListingSnap", id: "main") {
            MainView(model: delegate.model)
        }
        .defaultSize(width: 980, height: 760)
    }
}

/// The only view that always exists, so it lends the rest of the app the
/// ability to open the window.
private struct MenuBarIcon: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: model.checker.current == nil ? "house" : "house.fill")
            .accessibilityLabel("ListingSnap")
            .onChange(of: model.windowRequests, initial: true) { _, requests in
                guard requests > 0 else { return }
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        if !Self.launchedAtLogin { model.showWindow() }
        model.start()
    }

    /// Opening the app again while it runs, e.g. from Finder or Spotlight.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        model.showWindow()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private static var launchedAtLogin: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    // MARK: - Notifications

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let id = response.notification.request.content.userInfo["listing"] as? Int64
        await MainActor.run { model.showWindow(selecting: id) }
    }
}
