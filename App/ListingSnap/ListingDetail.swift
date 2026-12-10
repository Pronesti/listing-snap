import ListingSnapCore
import SwiftUI

struct ListingDetail: View {
    let model: AppModel
    let tracked: TrackedListing
    @State private var isConfirmingRemoval = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack(alignment: .top, spacing: 24) {
                    PhotoGallery(model: model, listing: tracked.listing, photos: tracked.details?.photos ?? [])
                    summary.frame(width: 260, alignment: .leading)
                }
                history
            }
            .padding(20)
        }
        .navigationTitle(tracked.address)
        .toolbar {
            Button("Check Now", systemImage: "arrow.clockwise") { model.checkNow([tracked.listing]) }
                .disabled(model.checker.current?.id == tracked.id)
            Button("Remove", systemImage: "trash") { isConfirmingRemoval = true }
        }
        .confirmationDialog("Stop tracking this listing?", isPresented: $isConfirmingRemoval) {
            Button("Remove", role: .destructive) { model.remove(tracked.listing) }
        } message: {
            Text("Its photos and check history will be deleted, and its screenshots moved to the Trash.")
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 14) {
            StatusBadge(model: model, tracked: tracked)
            VStack(alignment: .leading, spacing: 4) {
                PriceText(tracked: tracked).font(.largeTitle.bold())
                if let change = tracked.priceChange {
                    PriceChangeText(change: change).font(.title3)
                    Text("Changed on \(change.date.formatted(date: .long, time: .omitted))").foregroundStyle(.secondary)
                }
            }
            Text(tracked.address).font(.title3).textSelection(.enabled)
            if tracked.title != tracked.address { Text(tracked.title).foregroundStyle(.secondary) }
            Link("View on \(tracked.listing.address.site.name)", destination: tracked.listing.address.url)
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("History").font(.title2.bold())
            if tracked.checks.isEmpty { Text("Not checked yet.").foregroundStyle(.secondary) }
            // Not lazy: with a tall screenshot row at the bottom edge, a LazyVStack kept
            // creating and discarding that row, and each new one decoded the screenshot again.
            VStack(spacing: 8) {
                ForEach(tracked.checks) { check in
                    Divider()
                    CheckRow(check: check, changes: changes(in: check), image: model.store.imageURL(of: check))
                }
            }
        }
    }

    private func changes(in check: Check) -> [VersionChange] {
        check.outcome == .changed ? VersionChange.list(for: check, in: tracked) : []
    }
}

private struct CheckRow: View {
    let check: Check
    let changes: [VersionChange]
    let image: URL?

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Text(check.date.formatted(date: .abbreviated, time: .shortened))
                .foregroundStyle(.secondary)
                .frame(width: 160, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Text(outcome).fontWeight(check.fingerprint == nil ? .regular : .semibold)
                ForEach(changes) { change in
                    Text(change.summary).font(.callout).lineLimit(3).help(change.summary)
                }
                if let note = check.note {
                    Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
                }
            }
            Spacer()
            if let image { ScreenshotButton(url: image) }
        }
        .padding(.vertical, 4)
    }

    private var outcome: String {
        if check.isEnded { return "Listing ended" }
        switch check.outcome {
        case .first: return "First check"
        case .changed: return "Changed"
        case .unchanged: return "No changes"
        case .failed: return "Check failed"
        }
    }
}

/// The top of a screenshot. Opens the whole image in the default viewer.
private struct ScreenshotButton: View {
    let url: URL
    @State private var thumbnail: CGImage?

    var body: some View {
        Button { NSWorkspace.shared.open(url) } label: {
            Group {
                if let thumbnail {
                    Image(decorative: thumbnail, scale: 2).resizable().scaledToFill()
                } else {
                    Color.secondary.opacity(0.15)
                }
            }
            .frame(width: 150, height: 110, alignment: .top)
            .clipShape(.rect(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open screenshot")
        .help("Open screenshot")
        .task(id: url) { thumbnail = await PhotoFile.thumbnail(of: url, maxPixels: 1400) }
    }
}
