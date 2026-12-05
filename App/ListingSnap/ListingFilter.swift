import Foundation
import ListingSnapCore

extension TrackedListing {
    var facts: ListingFacts? { details?.facts }

    enum Status: String, CaseIterable, Identifiable {
        case online = "Online", ended = "Ended", failed = "Check failed"
        var id: Self { self }
    }

    var status: Status {
        if isEnded { return .ended }
        if checks.first?.outcome == .failed { return .failed }
        return .online
    }

    /// E.g. "2 amb. · 1 dorm. · 43 m²".
    var factsLine: String? {
        guard let facts else { return nil }
        let parts = [
            facts.rooms.map { "\($0) amb." },
            facts.bedrooms.map { "\($0) dorm." },
            facts.totalArea.map { "\($0.formatted(.number.locale(Locale(identifier: "es_AR")))) m²" },
            facts.parking.flatMap { $0 > 0 ? "\($0) coch." : nil },
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Which listings to show. An empty choice means "any".
struct ListingFilter: Equatable {
    enum PriceMove: String, CaseIterable, Identifiable {
        case dropped = "Price dropped", rose = "Price went up"
        var id: Self { self }
    }

    var search = ""
    var types: Set<String> = []
    var neighborhoods: Set<String> = []
    /// 4 stands for 4 or more.
    var rooms: Set<Int> = []
    var bedrooms: Set<Int> = []
    var sites: Set<Site> = []
    var statuses: Set<TrackedListing.Status> = []
    var priceMoves: Set<PriceMove> = []
    var price = NumberRange()
    var area = NumberRange()

    static let roomsCap = 4

    var isActive: Bool { self != ListingFilter(search: search) || !search.isEmpty }

    func matches(_ tracked: TrackedListing) -> Bool {
        let facts = tracked.facts
        func pick<Value: Hashable>(_ choice: Set<Value>, _ value: Value?) -> Bool {
            choice.isEmpty || value.map(choice.contains) == true
        }
        return matchesSearch(tracked)
            && pick(types, facts?.propertyType)
            && pick(neighborhoods, facts?.neighborhood)
            && pick(rooms, facts?.rooms.map { min($0, Self.roomsCap) })
            && pick(bedrooms, facts?.bedrooms.map { min($0, Self.roomsCap) })
            && pick(sites, tracked.listing.address.site)
            && pick(statuses, tracked.status)
            && pick(priceMoves, tracked.priceChange?.fraction.map { $0 < 0 ? .dropped : .rose })
            && price.contains(tracked.details?.price?.amount)
            && area.contains(facts?.totalArea)
    }

    private func matchesSearch(_ tracked: TrackedListing) -> Bool {
        let words = search.split(separator: " ")
        guard !words.isEmpty else { return true }
        let text = [tracked.title, tracked.address].joined(separator: " ")
        return words.allSatisfy { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}

/// An optional minimum and maximum. A listing without the value doesn't match once either is set.
struct NumberRange: Equatable {
    var min: Double?
    var max: Double?

    var isSet: Bool { min != nil || max != nil }

    func contains(_ value: Double?) -> Bool {
        guard isSet else { return true }
        guard let value else { return false }
        return value >= (min ?? -.infinity) && value <= (max ?? .infinity)
    }
}

enum Grouping: String, CaseIterable, Identifiable {
    case none = "None", neighborhood = "Neighborhood", type = "Type", rooms = "Rooms", site = "Site", status = "Status"
    var id: Self { self }

    struct Group: Identifiable {
        let name: String
        let listings: [TrackedListing]
        var id: String { name }
    }

    func groups(of listings: [TrackedListing]) -> [Group] {
        guard self != .none else { return [Group(name: "", listings: listings)] }
        let unknown = "Not stated"
        let keyed = Dictionary(grouping: listings) { tracked -> String in
            let facts = tracked.facts
            switch self {
            case .none: return ""
            case .neighborhood: return facts?.neighborhood ?? unknown
            case .type: return facts?.propertyType ?? unknown
            case .rooms: return facts?.rooms.map { $0 == 1 ? "1 room" : "\($0) rooms" } ?? unknown
            case .site: return tracked.listing.address.site.name
            case .status: return tracked.status.rawValue
            }
        }
        return keyed.map { Group(name: $0.key, listings: $0.value) }.sorted { a, b in
            if (a.name == unknown) != (b.name == unknown) { return b.name == unknown }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
}
