import Foundation
import Testing
@testable import ListingSnapCore

private let zonaprop = ListingAddress("https://www.zonaprop.com.ar/propiedades/clasificado/casa-60741541.html")!
private let mercadolibre = ListingAddress("https://casa.mercadolibre.com.ar/MLA-1807316377-venta-casa-_JM")!

private func reading(price: Int) -> PageReading {
    .listing(title: "Casa", fields: Data(#"{"price":\#(price),"title":"Casa"}"#.utf8))
}

@Suite struct AddressTests {
    @Test func dropsTrackingAndIdentifiesTheListing() {
        let address = ListingAddress(" https://casa.mercadolibre.com.ar/MLA-1807316377-x-_JM?a=1#polycard ")
        #expect(address?.url.absoluteString == "https://casa.mercadolibre.com.ar/MLA-1807316377-x-_JM")
        #expect(address?.key == mercadolibre.key)
    }

    @Test(arguments: [
        "https://www.zonaprop.com.ar/casas-venta.html",
        "https://inmuebles.mercadolibre.com.ar/casas/venta/",
        "https://evilzonaprop.com.ar/casa-60741541.html",
        "ftp://www.zonaprop.com.ar/casa-60741541.html",
        "hello",
    ])
    func rejectsOtherPages(_ text: String) {
        #expect(ListingAddress(text) == nil)
    }

    /// URLs seen on 2026-12-04 when opening ended MercadoLibre listings.
    @Test func recognizesEndedRedirectsAndBotChecks() {
        let site = Site.mercadolibre
        let search = URL(string: "https://inmuebles.mercadolibre.com.ar/casas/venta/la-plata/#redirectedFromVip=https%3A%2F%2Fcasa")!
        let wall = URL(string: "https://www.mercadolibre.com.ar/captcha/wall/web-risk-verification?go_url=x#redirectedFromSimilar")!
        #expect(site.isEndedRedirect(search) && !site.isBotCheck(search))
        #expect(site.isEndedRedirect(wall) && site.isBotCheck(wall))
        #expect(!site.isEndedRedirect(mercadolibre.url) && !site.isBotCheck(mercadolibre.url))
    }
}

@Suite struct ReadingTests {
    @Test func pageWithoutATitleIsNotAListing() {
        #expect(PageReading.listing(fromExtractor: #"{"listing":{"title":null,"price":null}}"#) == nil)
        #expect(PageReading.listing(fromExtractor: #"{"listing":{"title":"Casa"}}"#) != nil)
    }

    @Test func readsAddressAndPhotos() {
        let details = ListingDetails(fields: Data(
            #"{"address":"Migueletes 2284, Belgrano, Capital Federal, Capital Federal","photos":["https://a/1.jpg","data:x"]}"#.utf8
        ))
        #expect(details.address == "Migueletes 2284, Belgrano, Capital Federal")
        #expect(details.photos == [URL(string: "https://a/1.jpg")!])
        #expect(details.price == nil)
    }

    @Test func galleryIsKeptButNotCompared() throws {
        func reading(_ listing: String) throws -> PageReading {
            try #require(PageReading.listing(fromExtractor: #"{"listing":{"title":"Casa",\#(listing)}}"#))
        }
        let page = try reading(#""photos":["https://a/1.jpg"]"#)
        let withGallery = try reading(#""photos":["https://a/1.jpg"],"gallery":["https://a/1.jpg","https://a/2.jpg"]"#)
        #expect(page.fingerprint == withGallery.fingerprint)
        // Same fingerprint as a reading recorded before galleries existed.
        #expect(page.fingerprint == PageReading.listing(title: "Casa", fields: try #require(page.fields)).fingerprint)
        #expect(ListingDetails(fields: try #require(withGallery.fields)).photos.count == 2)
    }

    /// Field shapes as extracted on 2026-12-05.
    @Test func readsTheSameFactsFromBothSites() {
        let mercadolibre = ListingDetails(fields: Data(#"""
            {"subtitle":"Departamento en Venta","address":"Larrazabal Al 100, Liniers, Capital Federal, Capital Federal",
             "specs":{"Ambientes":"2","Dormitorios":"1","Baños":"1","Cocheras":"0",
                      "Superficie total":"1.043,5 m²","Superficie cubierta":"37 m²"}}
            """#.utf8)).facts
        let zonaprop = ListingDetails(fields: Data(#"""
            {"summary":"Casa · 138m² · 4 ambientes · 1 cochera","address":"Bernaldes 1413, Monte Castro, Capital Federal",
             "priceData":[{"amount":120000,"currency":"USD","operation":"venta"}],
             "features":["208 m² tot.","138 m² cub.","4 amb.","2 baños","3 dorm."],
             "structured":{"rooms":4,"bedrooms":3,"floorSize":208}}
            """#.utf8)).facts
        #expect(mercadolibre == ListingFacts(
            propertyType: "Departamento", operation: "Venta", neighborhood: "Liniers", rooms: 2, bedrooms: 1,
            bathrooms: 1, parking: 0, totalArea: 1043.5, coveredArea: 37
        ))
        #expect(zonaprop == ListingFacts(
            propertyType: "Casa", operation: "Venta", neighborhood: "Monte Castro", rooms: 4, bedrooms: 3,
            bathrooms: 2, parking: 0, totalArea: 208, coveredArea: 138
        ))
    }

    @Test func reportsChangedFields() {
        let changes = FieldChange.between(
            Data(#"{"price":140,"specs":{"Baños":"1"},"features":["a"]}"#.utf8),
            Data(#"{"price":135,"specs":{"Baños":"1"},"features":["a","b"]}"#.utf8)
        )
        #expect(changes == [
            FieldChange(field: "features", old: "a", new: "a, b"),
            FieldChange(field: "price", old: "140", new: "135"),
        ])
    }
}

@MainActor @Suite final class HistoryTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let store: Store
    let checker: Checker

    init() throws {
        store = try Store(folder: folder)
        checker = Checker(store: store)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func savesAScreenshotOnlyWhenTheListingChanges() async throws {
        let listing = try store.add(zonaprop)
        var shots = 0
        let steps: [PageReading] = [
            reading(price: 1), reading(price: 1), reading(price: 2), reading(price: 2),
            .ended(redirect: nil), .ended(redirect: nil), reading(price: 2),
        ]
        for (day, step) in steps.enumerated() {
            try await checker.record(step, of: listing, at: Date(timeIntervalSince1970: Double(day) * 86_400)) {
                shots += 1
                return Data("png".utf8)
            }
        }
        let checks = try store.checks(of: listing).reversed()
        #expect(checks.map(\.outcome) == [.first, .unchanged, .changed, .unchanged, .changed, .unchanged, .changed])
        #expect(shots == 4)
        #expect(checks.map { $0.image != nil } == [true, false, true, false, true, false, true])
        #expect(try checks.compactMap(store.imageURL).allSatisfy { try Data(contentsOf: $0) == Data("png".utf8) })
        #expect(try store.listings().first?.title == "Casa")
    }

    @Test func failureKeepsTheLastKnownVersion() async throws {
        let listing = try store.add(zonaprop)
        try await checker.record(reading(price: 1), of: listing) { Data() }
        try store.recordFailure("offline", of: listing, at: Date())
        try await checker.record(reading(price: 1), of: listing) { Data() }
        #expect(try store.checks(of: listing).map(\.outcome) == [.unchanged, .failed, .first])
    }

    @Test func redirectedListingEndsWithoutAScreenshot() async throws {
        let listing = try store.add(mercadolibre)
        try await checker.record(reading(price: 1), of: listing) { Data() }
        try await checker.record(.ended(redirect: mercadolibre.url), of: listing) { Issue.record("screenshot taken"); return Data() }
        let last = try #require(try store.checks(of: listing).first)
        #expect(last.outcome == .changed && last.isEnded && last.image == nil)
        #expect(last.note == mercadolibre.url.absoluteString)
    }

    @Test func readsThePriceOfBothSites() async throws {
        for (address, fields) in [
            (zonaprop, #"{"priceData":[{"amount":135000,"currency":"USD"}]}"#),
            (mercadolibre, #"{"price":135000,"currency":"USD"}"#),
        ] {
            let listing = try store.add(address)
            try await checker.record(.listing(title: "Casa", fields: Data(fields.utf8)), of: listing) { Data() }
            #expect(try store.checks(of: listing).first?.details?.price?.formatted == "USD 135.000")
        }
    }

    @Test func comparesWithTheLastDifferentPrice() async throws {
        let listing = try store.add(mercadolibre)
        func day(_ number: Double) -> Date { Date(timeIntervalSince1970: number * 86_400) }
        // Days 3 and 4 change something else, so the price change is still day 2's.
        for (number, fields) in [
            #"{"price":150,"currency":"USD"}"#, #"{"price":140,"currency":"USD"}"#,
            #"{"price":140,"currency":"USD","a":1}"#, #"{"currency":"USD"}"#,
        ].enumerated() {
            #expect(try store.checks(of: listing).priceChange == nil || number > 1)
            try await checker.record(
                .listing(title: "Casa", fields: Data(fields.utf8)), of: listing, at: day(Double(number + 1))
            ) { Data() }
        }
        let change = try #require(try store.checks(of: listing).priceChange)
        #expect(change.old.amount == 150 && change.new.amount == 140 && change.date == day(2))
        #expect(change.fraction == -10.0 / 150)
    }

    @Test func unchangedCheckSavesANewGalleryButNeverDropsOne() async throws {
        let listing = try store.add(mercadolibre)
        func reading(_ gallery: String) -> PageReading {
            PageReading.listing(fromExtractor: #"{"listing":{"title":"Casa","price":1\#(gallery)}}"#)!
        }
        func photos() throws -> Int { try store.currentVersion(of: listing)?.details?.photos.count ?? -1 }
        try await checker.record(reading(""), of: listing) { Data() }
        try await checker.record(reading(#","gallery":["https://a/1.jpg","https://a/2.jpg"]"#), of: listing) { Data() }
        #expect(try photos() == 2)
        try await checker.record(reading(""), of: listing) { Data() }
        #expect(try photos() == 2)
        #expect(try store.checks(of: listing).map(\.outcome) == [.unchanged, .unchanged, .first])
    }

    @Test func removingAListingDuringItsCheckLeavesNothingBehind() async throws {
        let listing = try store.add(zonaprop)
        try await checker.record(reading(price: 1), of: listing) {
            try self.store.remove(listing)
            return Data()
        }
        #expect(try store.checks(of: listing).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "Screenshots").path))
    }

    @Test func removingAListingDeletesItsPhotos() throws {
        let listing = try store.add(zonaprop)
        let photo = store.photoFile(for: URL(string: "https://img.example/1.jpg")!, of: listing)
        try FileManager.default.createDirectory(at: photo.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("jpg".utf8).write(to: photo)
        try store.remove(listing)
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "Screenshots/\(listing.address.key)").path))
    }

    @Test func deletesPhotosOfListingsNoLongerTracked() throws {
        let kept = try store.add(zonaprop)
        let gone = Listing(id: 99, address: mercadolibre, title: nil, addedAt: Date())
        let photos = [kept, gone].map { store.photoFile(for: URL(string: "https://img.example/1.jpg")!, of: $0) }
        for photo in photos {
            try FileManager.default.createDirectory(at: photo.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("jpg".utf8).write(to: photo)
        }
        try store.deleteUntrackedPhotos()
        #expect(FileManager.default.fileExists(atPath: photos[0].path))
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "Screenshots/\(gone.address.key)").path))
    }

    @Test func requestedListingsGoFirstWithoutDuplicates() throws {
        let a = try store.add(zonaprop), b = try store.add(mercadolibre)
        checker.enqueue([a, b])
        checker.enqueue([b], first: true)
        checker.enqueue([a, b])
        #expect(checker.queue == [b, a])
    }

    @Test func addingTwiceKeepsOneListing() throws {
        #expect(try store.add(zonaprop) == store.add(zonaprop))
        #expect(try store.listings().count == 1)
    }

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    /// Day 1000 at the given hour, UTC.
    private func at(_ hours: Double) -> Date { Date(timeIntervalSince1970: 1_000 * 86_400 + hours * 3600) }

    @Test func dueAtTheScheduledTimeAndRetriesFailuresLater() throws {
        func isDue(_ hours: Double) throws -> Bool {
            try !checker.due(on: .dailyAt9, at: at(hours), calendar: utc).isEmpty
        }
        let listing = try store.add(zonaprop)
        #expect(try isDue(8), "never checked")
        try store.recordUnchanged(listing, at: at(8))
        #expect(try !isDue(8.5))
        #expect(try isDue(9), "9 AM came after the last check")
        try store.recordFailure("offline", of: listing, at: at(9))
        #expect(try !isDue(10))
        #expect(try isDue(13))
        try store.recordUnchanged(listing, at: at(13))
        #expect(try !isDue(23) && !isDue(24 + 8.9))
        #expect(try isDue(24 + 9))
        #expect(try isDue(24 * 3), "catches up after days asleep")
    }

    @Test func twiceADayAndManualSchedules() throws {
        let listing = try store.add(zonaprop)
        try store.recordUnchanged(listing, at: at(10))
        #expect(try checker.due(on: .twiceDailyAt9, at: at(20.9), calendar: utc).isEmpty)
        #expect(try !checker.due(on: .twiceDailyAt9, at: at(21), calendar: utc).isEmpty)
        #expect(try checker.due(on: .manual, at: at(24 * 5), calendar: utc).isEmpty)
        #expect(CheckSchedule.twiceDailyAt9.nextTime(after: at(21), calendar: utc) == at(24 + 9))
        #expect(CheckSchedule.dailyAt6.nextTime(after: at(5), calendar: utc) == at(6))
        #expect(CheckSchedule.manual.nextTime(after: at(5), calendar: utc) == nil)
    }
}
