import AppKit
import ListingSnapCore
import Network
import Observation
import ServiceManagement
import UserNotifications

/// A listing with its check history, newest first.
struct TrackedListing: Identifiable {
    let listing: Listing
    let checks: [Check]
    /// The last known details, also after the listing has ended.
    let details: ListingDetails?
    let priceChange: PriceChange?

    init(listing: Listing, checks: [Check]) {
        self.listing = listing
        self.checks = checks
        details = checks.first { $0.fields != nil }?.details
        priceChange = checks.priceChange
    }

    var id: Listing.ID { listing.id }
    var title: String { listing.title ?? listing.address.key }
    /// The check that recorded the listing's current version.
    var currentVersion: Check? { checks.first { $0.fingerprint != nil } }
    var isEnded: Bool { currentVersion?.isEnded ?? false }
    var address: String { details?.address ?? title }
}

/// The app's state, shared by the menu and the window.
@MainActor @Observable
final class AppModel {
    /// How often to look for listings that are due. Also how soon a check missed
    /// while the Mac slept is caught up.
    private static let dueInterval: Duration = .seconds(60)

    let store: Store
    let checker: Checker
    private(set) var listings: [TrackedListing] = []
    /// Goes up each time something asks for the window to open.
    private(set) var windowRequests = 0
    /// True when the user, or macOS, has turned this app's notifications off.
    private(set) var notificationsAreOff = false
    var selection: Listing.ID?
    /// When listings are checked automatically.
    var schedule = CheckSchedule(rawValue: UserDefaults.standard.string(forKey: "schedule") ?? "") ?? .dailyAt9 {
        didSet {
            UserDefaults.standard.set(schedule.rawValue, forKey: "schedule")
            checkDue()
        }
    }

    /// Listings checked or waiting to be, in the current run.
    var checksLeft: Int { checker.queue.count + (checker.current == nil ? 0 : 1) }
    var error: String?

    @ObservationIgnored private let network = NWPathMonitor()

    init() {
        do {
            // `open ListingSnap.app --args -dataFolder /some/path` uses separate data, for testing.
            let folder = UserDefaults.standard.string(forKey: "dataFolder").map { URL(filePath: $0) }
            store = try Store(folder: folder ?? Store.defaultFolder)
        } catch {
            let alert = NSAlert()
            alert.messageText = "ListingSnap can't open its data"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            exit(1)
        }
        checker = Checker(store: store)
        attempt { try store.deleteUntrackedPhotos() }
        reload()
    }

    func start() {
        network.start(queue: .main)
        _ = Task {
            // Gives the network monitor time for its first answer.
            try await Task.sleep(for: .seconds(2))
            while true {
                refreshTrackedListings()
                checkDue()
                await refreshNotificationStatus()
                try await Task.sleep(for: Self.dueInterval)
            }
        }
    }

    func showWindow(selecting id: Listing.ID? = nil) {
        if let id { selection = id }
        windowRequests += 1
    }

    // MARK: - Listings

    func add(_ addresses: [ListingAddress]) {
        attempt {
            let added = try addresses.map { try store.add($0) }
            reload()
            // Ones that were already tracked keep their daily schedule.
            checkNow(added.filter { listing in listings.contains { $0.id == listing.id && $0.checks.isEmpty } })
        }
        // Asked here, when it's clear what the notifications are for.
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
            await refreshNotificationStatus()
        }
    }

    /// Adds every listing address on the clipboard, e.g. one copied from the browser.
    func addFromClipboard() {
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        let addresses = text.components(separatedBy: .whitespacesAndNewlines).compactMap(ListingAddress.init)
        guard !addresses.isEmpty else {
            announce("No listing on the clipboard",
                     "Copy the address of a Zonaprop or MercadoLibre listing's page, then try again.")
            return
        }
        let tracked = Set(listings.map(\.listing.address.key))
        let newCount = Set(addresses.map(\.key)).subtracting(tracked).count
        add(addresses)
        // Clicking the notification opens the listing when there's just one.
        let only = addresses.count == 1 ? listings.first { $0.listing.address.key == addresses[0].key }?.id : nil
        switch newCount {
        case 0:
            announce(addresses.count == 1 ? "Already tracked" : "All already tracked",
                     addresses.count == 1 ? "You're already tracking this listing." : "You're already tracking these listings.",
                     listing: only)
        case 1:
            announce("Listing added", "It's being checked now.", listing: only)
        default:
            announce("\(newCount) listings added", "They're being checked now.")
        }
    }

    /// Shows the result of an action taken from the menu, where the window, which shows
    /// errors, may be closed. Falls back to an alert when notifications are off.
    private func announce(_ title: String, _ body: String, listing: Listing.ID? = nil) {
        Task {
            let center = UNUserNotificationCenter.current()
            let allowed = (try? await center.requestAuthorization(options: [.alert])) ?? false
            guard allowed else {
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = title
                alert.informativeText = body
                alert.runModal()
                return
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            if let listing { content.userInfo = ["listing": listing] }
            try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    func remove(_ listing: Listing) {
        attempt { try store.remove(listing) }
        if selection == listing.id { selection = nil }
        reload()
    }

    private func refreshTrackedListings() {
        attempt {
            if try store.listings() != listings.map(\.listing) { reload() }
        }
    }

    private func reload() {
        attempt {
            listings = try store.listings().map { TrackedListing(listing: $0, checks: try store.checks(of: $0)) }
        }
    }

    // MARK: - Checking

    func checkNow(_ listings: [Listing]) {
        checker.enqueue(listings, first: true)
        run()
    }

    private func checkDue() {
        // Offline, every listing would fail and wait hours for its next try.
        guard network.currentPath.status == .satisfied else { return }
        attempt { checker.enqueue(try checker.due(on: schedule)) }
        run()
    }

    private func run() {
        Task {
            do {
                try await checker.run { listing, check in
                    reload()
                    if check.outcome != .failed { savePhotos(of: listing) }
                    if check.outcome == .changed { notify(listing) }
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// Keeps the photos for when the listing is gone from the site.
    private func savePhotos(of listing: Listing) {
        let photos = listings.first { $0.id == listing.id }?.details?.photos ?? []
        Task {
            for photo in photos { _ = await PhotoFile.get(photo, of: listing, in: store) }
        }
    }

    private func notify(_ listing: Listing) {
        guard let tracked = listings.first(where: { $0.id == listing.id }) else { return }
        let content = UNMutableNotificationContent()
        content.title = tracked.title
        content.body = tracked.isEnded
            ? "This listing has ended."
            : VersionChange.list(for: tracked.checks[0], in: tracked).first?.summary ?? "This listing changed."
        content.userInfo = ["listing": listing.id]
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        )
    }

    private func refreshNotificationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationsAreOff = settings.authorizationStatus == .denied
    }

    func openNotificationSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
    }

    // MARK: - Start at login

    var startsAtLogin: Bool {
        get {
            access(keyPath: \.startsAtLogin)
            return SMAppService.mainApp.status == .enabled
        }
        set {
            withMutation(keyPath: \.startsAtLogin) {
                attempt {
                    if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                }
            }
            if newValue, SMAppService.mainApp.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            }
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { self.error = error.localizedDescription }
    }
}
