import Foundation

public struct Price: Equatable {
    public let amount: Double
    public let currency: String?

    public init(amount: Double, currency: String?) {
        self.amount = amount
        self.currency = currency
    }

    /// E.g. `USD 135.000`.
    public var formatted: String {
        let number = amount.formatted(.number.locale(Locale(identifier: "es_AR")))
        return [currency, number].compactMap { $0 }.joined(separator: " ")
    }
}

/// The fields worth showing at a glance, whichever site they came from.
public struct ListingDetails: Equatable {
    public let address: String?
    /// The full gallery when the site has one, otherwise the photos on the listing's page.
    public let photos: [URL]
    public let price: Price?
    public let facts: ListingFacts
    let hasGallery: Bool

    init(fields: Data) {
        let json = (try? JSONSerialization.jsonObject(with: fields)) as? [String: Any] ?? [:]

        // MercadoLibre repeats the city: "Belgrano, Capital Federal, Capital Federal".
        let parts = (json["address"] as? String ?? "").components(separatedBy: ", ").filter { !$0.isEmpty }
        let address = parts.enumerated().filter { $0.offset == 0 || parts[$0.offset - 1] != $0.element }
            .map(\.element).joined(separator: ", ")
        self.address = address.isEmpty ? nil : address

        let gallery = json["gallery"] as? [String] ?? []
        hasGallery = !gallery.isEmpty
        photos = (hasGallery ? gallery : json["photos"] as? [String] ?? []).compactMap(URL.init).filter { $0.scheme == "https" }

        facts = ListingFacts(json: json, address: self.address)

        let source = (json["priceData"] as? [[String: Any]])?.first ?? json
        price = ((source["amount"] ?? source["price"]) as? NSNumber).map {
            Price(amount: $0.doubleValue, currency: source["currency"] as? String)
        }
    }
}

public struct PriceChange: Equatable {
    public let old: Price
    public let new: Price
    /// When the new price was first seen.
    public let date: Date

    /// E.g. -0.1 for a 10% drop. Nil when the currencies differ.
    public var fraction: Double? {
        guard old.currency == new.currency, old.amount > 0 else { return nil }
        return (new.amount - old.amount) / old.amount
    }
}

extension Check {
    public var details: ListingDetails? { fields.map(ListingDetails.init) }
}

extension [Check] {
    /// The latest price change in a history ordered newest first.
    public var priceChange: PriceChange? {
        let prices = compactMap { check in check.details?.price.map { (price: $0, date: check.date) } }
        guard let current = prices.first?.price,
              let previous = prices.firstIndex(where: { $0.price != current })
        else { return nil }
        return PriceChange(old: prices[previous].price, new: current, date: prices[previous - 1].date)
    }
}
