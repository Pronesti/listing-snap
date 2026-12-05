import ListingSnapCore
import SwiftUI

struct MainView: View {
    @Bindable var model: AppModel
    @State private var isAdding = false

    var body: some View {
        NavigationStack {
            Group {
                if model.listings.isEmpty {
                    ContentUnavailableView {
                        Label("No Listings", systemImage: "house")
                    } description: {
                        Text("Add listings from Zonaprop or MercadoLibre to track their changes.")
                    } actions: {
                        Button("Add Listings") { isAdding = true }
                    }
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 20, alignment: .top)], spacing: 20) {
                            ForEach(model.listings) { ListingCard(model: model, tracked: $0) }
                        }
                        .padding(20)
                    }
                }
            }
            .navigationTitle("Listings")
            .toolbar {
                Button("Add Listings", systemImage: "plus") { isAdding = true }
                    .keyboardShortcut("n")
                    .help("Add listings")
            }
            .navigationDestination(item: $model.selection) { id in
                if let tracked = model.listings.first(where: { $0.id == id }) {
                    ListingDetail(model: model, tracked: tracked).id(id)
                }
            }
        }
        .frame(minWidth: 740, minHeight: 480)
        .sheet(isPresented: $isAdding) { AddListings(model: model) }
        .alert("Something went wrong", isPresented: Binding(get: { model.error != nil }, set: { _ in model.error = nil })) {
        } message: {
            Text(model.error ?? "")
        }
    }
}

private struct ListingCard: View {
    let model: AppModel
    let tracked: TrackedListing
    @State private var isHovering = false

    var body: some View {
        Button { model.selection = tracked.id } label: {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear
                    .aspectRatio(3 / 2, contentMode: .fit)
                    .overlay { ListingPhoto(model: model, listing: tracked.listing, photo: tracked.details?.photos.first) }
                    .clipped()
                    .overlay(alignment: .topLeading) { StatusBadge(model: model, tracked: tracked).padding(10) }
                VStack(alignment: .leading, spacing: 6) {
                    PriceText(tracked: tracked).font(.title2.bold())
                    Group {
                        if let change = tracked.priceChange {
                            PriceChangeText(change: change)
                        } else {
                            Text(tracked.checks.isEmpty ? "Not checked yet" : "No price change").foregroundStyle(.secondary)
                        }
                    }
                    .font(.callout)
                    Text(tracked.address)
                        .lineLimit(2, reservesSpace: true)
                        .multilineTextAlignment(.leading)
                        .help(tracked.address)
                }
                .padding(14)
            }
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(.rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(isHovering ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator))
            }
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

struct PriceText: View {
    let tracked: TrackedListing

    var body: some View {
        if let price = tracked.details?.price {
            Text(price.formatted)
        } else {
            Text("No price").foregroundStyle(.secondary)
        }
    }
}

/// E.g. "↓ 3.6% from USD 140.000".
struct PriceChangeText: View {
    let change: PriceChange

    var body: some View {
        Label {
            Text("\(amount)from \(change.old.formatted)")
        } icon: {
            Image(systemName: symbol)
        }
        .labelStyle(.titleAndIcon)
        .foregroundStyle(color)
        .accessibilityLabel("Price \(direction) \(amount)from \(change.old.formatted)")
        .help("Changed on \(change.date.formatted(date: .long, time: .omitted))")
    }

    private var amount: String {
        guard let fraction = change.fraction else { return "" }
        return abs(fraction).formatted(.percent.precision(.fractionLength(0...1))) + " "
    }

    private var direction: String {
        guard let fraction = change.fraction else { return "changed" }
        return fraction < 0 ? "down" : "up"
    }

    private var symbol: String {
        guard let fraction = change.fraction else { return "arrow.left.arrow.right" }
        return fraction < 0 ? "arrow.down" : "arrow.up"
    }

    private var color: Color {
        guard let fraction = change.fraction else { return .primary }
        return fraction < 0 ? .priceDown : .priceUp
    }
}

extension Color {
    // The system green and orange are too pale for text on a light background.
    static let priceDown = Color(light: NSColor(red: 0.05, green: 0.45, blue: 0.2, alpha: 1), dark: .systemGreen)
    static let priceUp = Color(light: NSColor(red: 0.7, green: 0.25, blue: 0, alpha: 1), dark: .systemOrange)

    private init(light: NSColor, dark: NSColor) {
        self.init(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light })
    }
}

/// Shown only when there is something to know beyond "all is well".
struct StatusBadge: View {
    let model: AppModel
    let tracked: TrackedListing

    var body: some View {
        if let status {
            Label(status.text, systemImage: status.symbol)
                .font(.callout.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.thickMaterial, in: .capsule)
        }
    }

    private var status: (text: String, symbol: String)? {
        if model.checker.current?.id == tracked.id { return ("Checking…", "arrow.clockwise") }
        if model.checker.queue.contains(where: { $0.id == tracked.id }) { return ("Waiting to check", "clock") }
        if tracked.isEnded { return ("Ended", "xmark.circle") }
        if tracked.checks.first?.outcome == .failed { return ("Check failed", "exclamationmark.triangle") }
        return nil
    }
}
