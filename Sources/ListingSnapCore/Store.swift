import Foundation
import SQLite3

public struct Listing: Identifiable, Equatable {
    public let id: Int64
    public let address: ListingAddress
    public let title: String?
    public let addedAt: Date
}

public struct Check: Identifiable, Equatable {
    public enum Outcome: String {
        case first, changed, unchanged, failed
    }

    public let id: Int64
    public let listingID: Int64
    public let date: Date
    public let outcome: Outcome
    /// Set on `first` and `changed`: the version of the listing seen from then on.
    public let fingerprint: String?
    /// JSON of the listing's fields. Nil once the listing has ended.
    public let fields: Data?
    /// Path of the screenshot, relative to the store's folder.
    public let image: String?
    /// Why a `failed` check failed, or where the site redirected an ended listing.
    public let note: String?

    public var isEnded: Bool { fingerprint == PageReading.ended(redirect: nil).fingerprint }
}

public struct StoreError: LocalizedError {
    public let errorDescription: String?
}

/// Listings and their check history in SQLite, with the screenshots as PNG files next to it.
@MainActor
public final class Store {
    public nonisolated static var defaultFolder: URL {
        URL.applicationSupportDirectory.appending(path: "ListingSnap", directoryHint: .isDirectory)
    }

    public let folder: URL
    private var db: OpaquePointer?

    public init(folder: URL = Store.defaultFolder) throws {
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard sqlite3_open(folder.appending(path: "listings.sqlite").path, &db) == SQLITE_OK else { throw error() }
        sqlite3_busy_timeout(db, 5_000)
        try run("PRAGMA foreign_keys = ON")
        try run("""
            CREATE TABLE IF NOT EXISTS listings (
                id INTEGER PRIMARY KEY,
                key TEXT NOT NULL UNIQUE,
                url TEXT NOT NULL,
                title TEXT,
                added_at REAL NOT NULL
            )
            """)
        try run("""
            CREATE TABLE IF NOT EXISTS checks (
                id INTEGER PRIMARY KEY,
                listing_id INTEGER NOT NULL REFERENCES listings(id) ON DELETE CASCADE,
                checked_at REAL NOT NULL,
                outcome TEXT NOT NULL,
                fingerprint TEXT,
                fields TEXT,
                image TEXT,
                note TEXT
            )
            """)
        try run("CREATE INDEX IF NOT EXISTS checks_by_listing ON checks (listing_id, id)")
    }

    deinit { sqlite3_close_v2(db) }

    // MARK: - Listings

    /// Adds a listing, or returns the existing one if it is already tracked.
    @discardableResult
    public func add(_ address: ListingAddress, at date: Date = Date()) throws -> Listing {
        try run(
            "INSERT OR IGNORE INTO listings (key, url, added_at) VALUES (?, ?, ?)",
            [address.key, address.url.absoluteString, date.timeIntervalSince1970]
        )
        guard let listing = try listings().first(where: { $0.address.key == address.key }) else {
            throw StoreError(errorDescription: "Could not save the listing")
        }
        return listing
    }

    public func listings() throws -> [Listing] {
        try query("SELECT id, url, title, added_at FROM listings ORDER BY id").compactMap { row in
            guard let url = row[1] as? String, let address = ListingAddress(url) else { return nil }
            return Listing(
                id: row[0] as! Int64, address: address, title: row[2] as? String,
                addedAt: Date(timeIntervalSince1970: row[3] as! Double)
            )
        }
    }

    public func isTracked(_ listing: Listing) throws -> Bool {
        try !query("SELECT 1 FROM listings WHERE id = ?", [listing.id]).isEmpty
    }

    func setTitle(_ title: String, of listing: Listing) throws {
        try run("UPDATE listings SET title = ? WHERE id = ?", [title, listing.id])
    }

    /// Stops tracking a listing. Its history and photos are deleted, and its
    /// screenshots go to the Trash.
    public func remove(_ listing: Listing) throws {
        let images = imageFolder(of: listing)
        try deletePhotos(in: images)
        if FileManager.default.fileExists(atPath: images.path) {
            try FileManager.default.trashItem(at: images, resultingItemURL: nil)
        }
        try run("DELETE FROM listings WHERE id = ?", [listing.id])
    }

    /// Deletes photos left by listings that are no longer tracked, such as one
    /// that finished downloading as its listing was removed.
    public func deleteUntrackedPhotos() throws {
        let screenshots = folder.appending(path: "Screenshots", directoryHint: .isDirectory)
        let tracked = Set(try listings().map(\.address.key))
        let folders = (try? FileManager.default.contentsOfDirectory(at: screenshots, includingPropertiesForKeys: nil)) ?? []
        for images in folders where !tracked.contains(images.lastPathComponent) {
            try deletePhotos(in: images)
            // Screenshots are only ever trashed with their listing, so this is empty unless one survived.
            if (try? FileManager.default.contentsOfDirectory(atPath: images.path))?.isEmpty == true {
                try FileManager.default.removeItem(at: images)
            }
        }
    }

    private func deletePhotos(in images: URL) throws {
        let photos = images.appending(path: "Photos", directoryHint: .isDirectory)
        if FileManager.default.fileExists(atPath: photos.path) { try FileManager.default.removeItem(at: photos) }
    }

    // MARK: - Checks

    /// Newest first.
    public func checks(of listing: Listing) throws -> [Check] {
        try checks("WHERE listing_id = ? ORDER BY id DESC", [listing.id])
    }

    /// The check that recorded the listing's current version.
    public func currentVersion(of listing: Listing) throws -> Check? {
        try checks("WHERE listing_id = ? AND fingerprint IS NOT NULL ORDER BY id DESC LIMIT 1", [listing.id]).first
    }

    public func imageURL(of check: Check) -> URL? {
        check.image.map { folder.appending(path: $0) }
    }

    func recordVersion(_ reading: PageReading, png: Data?, of listing: Listing, outcome: Check.Outcome, at date: Date) throws {
        var image: String?
        if let png {
            let images = imageFolder(of: listing)
            try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
            let name = "\(Self.fileStamp(date)).png"
            try png.write(to: images.appending(path: name), options: .atomic)
            image = "Screenshots/\(listing.address.key)/\(name)"
        }
        try run(
            "INSERT INTO checks (listing_id, checked_at, outcome, fingerprint, fields, image, note) VALUES (?, ?, ?, ?, ?, ?, ?)",
            [
                listing.id, date.timeIntervalSince1970, outcome.rawValue, reading.fingerprint,
                reading.fields.map { String(decoding: $0, as: UTF8.self) }, image,
                reading.redirect?.absoluteString,
            ]
        )
    }

    func replaceFields(of check: Check, with fields: Data) throws {
        try run("UPDATE checks SET fields = ? WHERE id = ?", [String(decoding: fields, as: UTF8.self), check.id])
    }

    func recordUnchanged(_ listing: Listing, at date: Date) throws {
        try run(
            "INSERT INTO checks (listing_id, checked_at, outcome) VALUES (?, ?, 'unchanged')",
            [listing.id, date.timeIntervalSince1970]
        )
    }

    func recordFailure(_ reason: String, of listing: Listing, at date: Date) throws {
        try run(
            "INSERT INTO checks (listing_id, checked_at, outcome, note) VALUES (?, ?, 'failed', ?)",
            [listing.id, date.timeIntervalSince1970, reason]
        )
    }

    private func checks(_ clause: String, _ values: [Any?]) throws -> [Check] {
        let columns = "id, listing_id, checked_at, outcome, fingerprint, fields, image, note"
        return try query("SELECT \(columns) FROM checks \(clause)", values).compactMap { row in
            guard let outcome = Check.Outcome(rawValue: row[3] as! String) else { return nil }
            return Check(
                id: row[0] as! Int64, listingID: row[1] as! Int64,
                date: Date(timeIntervalSince1970: row[2] as! Double), outcome: outcome,
                fingerprint: row[4] as? String, fields: (row[5] as? String).map { Data($0.utf8) },
                image: row[6] as? String, note: row[7] as? String
            )
        }
    }

    /// Where a listing's photo is kept, so it outlives the listing on the site.
    public func photoFile(for photo: URL, of listing: Listing) -> URL {
        imageFolder(of: listing).appending(path: "Photos/\(photo.lastPathComponent)")
    }

    private func imageFolder(of listing: Listing) -> URL {
        folder.appending(path: "Screenshots/\(listing.address.key)", directoryHint: .isDirectory)
    }

    private static func fileStamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }

    // MARK: - SQLite

    private func run(_ sql: String, _ values: [Any?] = []) throws {
        _ = try query(sql, values)
    }

    private func query(_ sql: String, _ values: [Any?] = []) throws -> [[Any?]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw error() }
        defer { sqlite3_finalize(statement) }

        // Tells SQLite to copy the string, which Swift frees after the call.
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case let text as String: sqlite3_bind_text(statement, index, text, -1, copy)
            case let number as Int64: sqlite3_bind_int64(statement, index, number)
            case let number as Double: sqlite3_bind_double(statement, index, number)
            default: sqlite3_bind_null(statement, index)
            }
        }

        var rows: [[Any?]] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                rows.append((0..<sqlite3_column_count(statement)).map { column in
                    switch sqlite3_column_type(statement, column) {
                    case SQLITE_INTEGER: return sqlite3_column_int64(statement, column)
                    case SQLITE_FLOAT: return sqlite3_column_double(statement, column)
                    case SQLITE_TEXT: return String(cString: sqlite3_column_text(statement, column))
                    default: return nil
                    }
                })
            case SQLITE_DONE: return rows
            default: throw error()
            }
        }
    }

    private func error() -> StoreError {
        StoreError(errorDescription: String(cString: sqlite3_errmsg(db)))
    }
}
