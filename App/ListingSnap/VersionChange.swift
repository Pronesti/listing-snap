import ListingSnapCore

/// A field change worded for people.
struct VersionChange: Identifiable {
    let label: String
    let old: String?
    let new: String?

    var id: String { label }
    var summary: String { "\(label): \(old ?? "none") → \(new ?? "none")" }

    /// What changed in `check` compared with the version before it, price first.
    static func list(for check: Check, in tracked: TrackedListing) -> [VersionChange] {
        guard let fields = check.fields,
              let previous = tracked.checks.first(where: { $0.id < check.id && $0.fields != nil }),
              let previousFields = previous.fields
        else { return [] }

        var changes: [VersionChange] = []
        let oldPrice = previous.details?.price, newPrice = check.details?.price
        if oldPrice != newPrice {
            changes.append(VersionChange(label: "Price", old: oldPrice?.formatted, new: newPrice?.formatted))
        }
        for change in FieldChange.between(previousFields, fields) {
            let parts = change.field.split(separator: ".", maxSplits: 1).map(String.init)
            // Covered by the price above, or a repeat of another field.
            if ["price", "currency", "prices", "priceData", "structured"].contains(parts[0]), !changes.isEmpty { continue }
            // Never compared, so it can differ without the listing changing.
            if parts[0] == "gallery" { continue }
            // Lists of image addresses mean nothing to a reader.
            let isPhotos = parts[0] == "photos"
            changes.append(VersionChange(
                label: labels[parts[0]] ?? parts.last!,
                old: isPhotos ? "previous set" : change.old,
                new: isPhotos ? "new set" : change.new
            ))
        }
        return changes
    }

    private static let labels = [
        "title": "Title", "summary": "Summary", "subtitle": "Subtitle", "status": "Status",
        "statusNotice": "Notice", "reserved": "Reserved", "availability": "Availability",
        "expenses": "Expenses", "address": "Address", "features": "Features", "highlights": "Highlights",
        "description": "Description", "publisher": "Publisher", "codes": "Codes",
        "photoCount": "Number of photos", "photos": "Photos", "priceLabel": "Price label",
    ]
}
