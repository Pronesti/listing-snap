import Foundation
import Observation

/// Checks queued listings one at a time and records what it finds.
@MainActor @Observable
public final class Checker {
    /// A failed check is tried again after this long, rather than waiting for the next day.
    static let retryAfter: TimeInterval = 4 * 3600

    /// Listings waiting to be checked.
    public private(set) var queue: [Listing] = []
    /// The listing being checked right now.
    public private(set) var current: Listing?

    @ObservationIgnored private let store: Store
    @ObservationIgnored private let userWait: Double
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var lastLoad = Date.distantPast
    /// Sites whose bot check wasn't completed. Their queued listings are skipped.
    @ObservationIgnored private var blockedSites: Set<Site> = []

    /// `userWait` is how many seconds the user gets to complete a site's bot check; 0 never asks.
    public init(store: Store, userWait: Double = 300) {
        self.store = store
        self.userWait = userWait
    }

    /// Adds listings to the queue. `first` is for ones the user asked for: they go
    /// ahead of the rest, and their site is tried even if it was being skipped.
    public func enqueue(_ listings: [Listing], first: Bool = false) {
        let new = listings.filter { $0.id != current?.id }
        if first {
            let ids = Set(new.map(\.id))
            queue = new + queue.filter { !ids.contains($0.id) }
            blockedSites.subtract(new.map(\.address.site))
        } else {
            let ids = Set(queue.map(\.id))
            queue += new.filter { !ids.contains($0.id) }
        }
    }

    /// Checks until the queue is empty, with a random pause between page loads.
    /// Returns at once if a run is already doing so.
    public func run(
        pause: ClosedRange<Double> = 20...60,
        onResult: (Listing, Check) -> Void = { _, _ in }
    ) async throws {
        guard !isRunning else { return }
        isRunning = true
        // Keeps macOS from slowing the app down while it works in the background.
        let activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Checking listings"
        )
        defer {
            ProcessInfo.processInfo.endActivity(activity)
            current = nil
            blockedSites = []
            isRunning = false
        }

        while !queue.isEmpty {
            let wait = Double.random(in: pause) - Date().timeIntervalSince(lastLoad)
            if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
            guard !queue.isEmpty else { break }
            let listing = queue.removeFirst()
            guard try store.isTracked(listing) else { continue }

            current = listing
            do {
                if blockedSites.contains(listing.address.site) { throw CheckFailure.siteSkipped }
                defer { lastLoad = Date() }
                try await check(listing)
            } catch {
                try Task.checkCancellation()
                if error as? CheckFailure == .botCheck { blockedSites.insert(listing.address.site) }
                if try store.isTracked(listing) {
                    try store.recordFailure(error.localizedDescription, of: listing, at: Date())
                }
            }
            current = nil
            if let result = try store.checks(of: listing).first { onResult(listing, result) }
        }
    }

    private func check(_ listing: Listing) async throws {
        let page = PageCapturer(address: listing.address, userWait: userWait)
        defer { page.close() }
        let reading = try await page.read()
        try await record(reading, of: listing) { try await page.screenshot() }
    }

    /// Saves a screenshot only when the listing differs from its last recorded version.
    func record(
        _ reading: PageReading, of listing: Listing, at date: Date = Date(),
        screenshot: () async throws -> Data
    ) async throws {
        guard try store.isTracked(listing) else { return }
        let current = try store.currentVersion(of: listing)
        if let current, current.fingerprint == reading.fingerprint {
            // Same version, but its photo gallery may be new or newly available.
            if let fields = reading.fields, fields != current.fields, ListingDetails(fields: fields).hasGallery {
                try store.replaceFields(of: current, with: fields)
            }
            try store.recordUnchanged(listing, at: date)
            return
        }
        // A page the site redirected to is not the listing, so it gets no screenshot.
        let png = reading.redirect == nil ? try await screenshot() : nil
        // The user may have removed the listing while the screenshot was being taken.
        guard try store.isTracked(listing) else { return }
        try store.recordVersion(reading, png: png, of: listing, outcome: current == nil ? .first : .changed, at: date)
        if case .listing(let title, _, _) = reading { try store.setTitle(title, of: listing) }
    }

    /// Listings with no successful check since the last scheduled time, leaving
    /// out those that failed recently. A time missed while the Mac slept or the
    /// app was closed is caught up as soon as this is asked again.
    public func due(
        on schedule: CheckSchedule, at now: Date = Date(), calendar: Calendar = .current
    ) throws -> [Listing] {
        guard let scheduled = schedule.previousTime(before: now, calendar: calendar) else { return [] }
        return try store.listings().filter { listing in
            let checks = try store.checks(of: listing)
            if let success = checks.first(where: { $0.outcome != .failed }), success.date >= scheduled { return false }
            if let last = checks.first, last.outcome == .failed,
               now.timeIntervalSince(last.date) < Self.retryAfter { return false }
            return true
        }
    }
}
