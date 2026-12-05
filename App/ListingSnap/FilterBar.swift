import ListingSnapCore
import SwiftUI

/// One button per filter. Each opens a list of the values found in the listings.
struct FilterBar: View {
    @Binding var filter: ListingFilter
    let listings: [TrackedListing]
    let shown: Int

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    choice("Type", \.types) { $0.facts?.propertyType }
                    choice("Neighborhood", \.neighborhoods) { $0.facts?.neighborhood }
                    choice("Rooms", \.rooms, label: roomsLabel) { $0.facts?.rooms.map { min($0, ListingFilter.roomsCap) } }
                    choice("Bedrooms", \.bedrooms, label: roomsLabel) { $0.facts?.bedrooms.map { min($0, ListingFilter.roomsCap) } }
                    RangeChip(title: "Price", unit: priceUnit, range: $filter.price)
                    RangeChip(title: "Area", unit: "m²", range: $filter.area)
                    choice("Site", \.sites, label: \.name) { $0.listing.address.site }
                    choice("Status", \.statuses, label: \.rawValue) { $0.status }
                    choice("Price Change", \.priceMoves, label: \.rawValue) { tracked in
                        tracked.priceChange?.fraction.map { $0 < 0 ? .dropped : .rose }
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.never)
            Spacer(minLength: 8)
            Text("\(shown) of \(listings.count)")
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .fixedSize()
            if filter.isActive {
                Button("Clear") { filter = ListingFilter() }.fixedSize()
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var priceUnit: String {
        let currencies = Set(listings.compactMap { $0.details?.price?.currency })
        return currencies.count == 1 ? currencies.first! : "price"
    }

    private func roomsLabel(_ count: Int) -> String {
        count >= ListingFilter.roomsCap ? "\(count) or more" : "\(count)"
    }

    private func choice<Value: Hashable & Comparable>(
        _ title: String,
        _ path: WritableKeyPath<ListingFilter, Set<Value>>,
        label: @escaping (Value) -> String = { "\($0)" },
        value: @escaping (TrackedListing) -> Value?
    ) -> some View {
        let counts = Dictionary(grouping: listings.compactMap(value)) { $0 }.mapValues(\.count)
        return ChoiceChip(
            title: title,
            options: counts.keys.sorted().map { (value: $0, label: label($0), count: counts[$0]!) },
            selection: Binding(get: { filter[keyPath: path] }, set: { filter[keyPath: path] = $0 })
        )
    }
}

extension TrackedListing.Status: Comparable {
    static func < (a: Self, b: Self) -> Bool { allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)! }
}

extension ListingFilter.PriceMove: Comparable {
    static func < (a: Self, b: Self) -> Bool { allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)! }
}

/// A rounded button that shows its title, or what is selected.
private struct Chip<Popover: View>: View {
    let title: String
    let summary: String?
    @ViewBuilder let popover: () -> Popover
    @State private var isOpen = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: 4) {
                Text(summary.map { "\(title): \($0)" } ?? title).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2.bold()).accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(summary == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.white))
            .background(summary == nil ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.tint), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(summary.map { "\(title) filter: \($0)" } ?? "\(title) filter")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) { popover().padding(14) }
    }
}

private struct ChoiceChip<Value: Hashable>: View {
    let title: String
    let options: [(value: Value, label: String, count: Int)]
    @Binding var selection: Set<Value>

    var body: some View {
        Chip(title: title, summary: summary) {
            VStack(alignment: .leading, spacing: 8) {
                if options.isEmpty {
                    Text("None of your listings state this.").foregroundStyle(.secondary)
                }
                ForEach(options, id: \.value) { option in
                    Toggle(isOn: Binding(
                        get: { selection.contains(option.value) },
                        set: { isOn in
                            if isOn { selection.insert(option.value) } else { selection.remove(option.value) }
                        }
                    )) {
                        HStack {
                            Text(option.label)
                            Spacer(minLength: 16)
                            Text("\(option.count)").foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    .toggleStyle(.checkbox)
                }
                if !selection.isEmpty {
                    Divider()
                    Button("Clear") { selection = [] }
                }
            }
            .frame(minWidth: 200, alignment: .leading)
        }
    }

    private var summary: String? {
        let chosen = options.filter { selection.contains($0.value) }.map(\.label)
        guard let first = chosen.first else { return nil }
        return chosen.count == 1 ? first : "\(first) +\(chosen.count - 1)"
    }
}

private struct RangeChip: View {
    let title: String
    let unit: String
    @Binding var range: NumberRange

    var body: some View {
        Chip(title: title, summary: summary) {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(title) (\(unit))").font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                    GridRow {
                        Text("Minimum")
                        TextField("Any", value: $range.min, format: .number).frame(width: 120)
                    }
                    GridRow {
                        Text("Maximum")
                        TextField("Any", value: $range.max, format: .number).frame(width: 120)
                    }
                }
                Text("Listings that don't state it are hidden while this is set.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if range.isSet { Button("Clear") { range = NumberRange() } }
            }
            .frame(width: 240, alignment: .leading)
        }
    }

    private var summary: String? {
        func number(_ value: Double) -> String { value.formatted(.number.locale(Locale(identifier: "es_AR"))) }
        switch (range.min, range.max) {
        case let (min?, max?): return "\(number(min))–\(number(max))"
        case let (min?, nil): return "≥ \(number(min))"
        case let (nil, max?): return "≤ \(number(max))"
        default: return nil
        }
    }
}
