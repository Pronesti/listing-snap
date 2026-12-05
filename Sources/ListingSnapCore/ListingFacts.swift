import Foundation

/// The same facts from either site, for filtering and grouping. Any of them
/// can be missing when a listing doesn't state it.
public struct ListingFacts: Equatable {
    /// E.g. `Departamento`, `Casa`.
    public let propertyType: String?
    /// E.g. `Venta`, `Alquiler`.
    public let operation: String?
    public let neighborhood: String?
    /// Ambientes: rooms other than kitchen and bathrooms.
    public let rooms: Int?
    public let bedrooms: Int?
    public let bathrooms: Int?
    public let parking: Int?
    /// Square metres.
    public let totalArea: Double?
    public let coveredArea: Double?

    init(
        propertyType: String?, operation: String?, neighborhood: String?, rooms: Int?, bedrooms: Int?,
        bathrooms: Int?, parking: Int?, totalArea: Double?, coveredArea: Double?
    ) {
        (self.propertyType, self.operation, self.neighborhood) = (propertyType, operation, neighborhood)
        (self.rooms, self.bedrooms, self.bathrooms, self.parking) = (rooms, bedrooms, bathrooms, parking)
        (self.totalArea, self.coveredArea) = (totalArea, coveredArea)
    }

    init(json: [String: Any], address: String?) {
        let addressParts = address?.components(separatedBy: ", ") ?? []
        // "Street, Neighborhood, City"
        neighborhood = addressParts.count >= 3 ? addressParts[addressParts.count - 2] : nil

        if let specs = json["specs"] as? [String: String] {
            // MercadoLibre: "Departamento en Venta" and a table of characteristics.
            let subtitle = (json["subtitle"] as? String ?? "").components(separatedBy: " | ")[0]
            let kind = subtitle.components(separatedBy: " en ")
            propertyType = kind.count == 2 ? kind[0] : nil
            operation = kind.count == 2 ? kind[1] : nil
            rooms = specs["Ambientes"].flatMap(Self.number).map { Int($0) }
            bedrooms = specs["Dormitorios"].flatMap(Self.number).map { Int($0) }
            bathrooms = specs["Baños"].flatMap(Self.number).map { Int($0) }
            parking = specs["Cocheras"].flatMap(Self.number).map { Int($0) }
            totalArea = specs["Superficie total"].flatMap(Self.number)
            coveredArea = specs["Superficie cubierta"].flatMap(Self.number)
        } else {
            // Zonaprop: "Casa · 138m² · 4 ambientes", a feature list and structured data.
            let summary = json["summary"] as? String ?? ""
            let type = summary.components(separatedBy: " · ")[0]
            propertyType = type.isEmpty ? nil : type
            operation = ((json["priceData"] as? [[String: Any]])?.first?["operation"] as? String)?.capitalized
            let features = json["features"] as? [String] ?? []
            let structured = json["structured"] as? [String: Any] ?? [:]
            func feature(_ suffix: String) -> Double? {
                features.first { $0.hasSuffix(suffix) }.flatMap(Self.number)
            }
            rooms = (structured["rooms"] as? Int) ?? feature(" amb.").map { Int($0) }
            bedrooms = (structured["bedrooms"] as? Int) ?? feature(" dorm.").map { Int($0) }
            bathrooms = (structured["bathrooms"] as? Int) ?? feature(" baños").map { Int($0) } ?? feature(" baño").map { Int($0) }
            // Zonaprop leaves out "coch." when there is none.
            parking = feature(" coch.").map { Int($0) } ?? (features.isEmpty ? nil : 0)
            totalArea = feature(" m² tot.") ?? (structured["floorSize"] as? NSNumber)?.doubleValue
            coveredArea = feature(" m² cub.")
        }
    }

    /// The number at the start of e.g. `1.200 m²` or `43,5 m²`.
    static func number(_ text: String) -> Double? {
        let leading = text.trimmingCharacters(in: .whitespaces).prefix { $0.isNumber || $0 == "." || $0 == "," }
        let digits = leading.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        return Double(digits)
    }
}
