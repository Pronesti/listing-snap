import Foundation

/// The sites the spike knows how to read. Each has its own extractor script.
enum Site: String {
    case zonaprop
    case mercadolibre
    case generic

    init(url: URL) {
        let host = url.host?.lowercased() ?? ""
        if host.hasSuffix("zonaprop.com.ar") {
            self = .zonaprop
        } else if host.contains("mercadolibre.") {
            self = .mercadolibre
        } else {
            self = .generic
        }
    }

    /// Folder for one listing, e.g. `zonaprop-60741541`.
    func folderName(for url: URL) -> String {
        let path = url.path
        let id: String?
        switch self {
        case .zonaprop: id = Self.firstMatch(#"-(\d+)\.html$"#, in: path)
        case .mercadolibre: id = Self.firstMatch(#"(MLA-?\d+)"#, in: path)
        case .generic: id = nil
        }
        if let id { return "\(rawValue)-\(id)" }
        let slug = ((url.host ?? "page") + path)
            .replacingOccurrences(of: #"[^A-Za-z0-9]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return String(slug.prefix(80))
    }

    /// JavaScript function body that returns a JSON string of the listing's fields.
    var extractor: String {
        switch self {
        case .zonaprop: return Extractors.common + Extractors.zonaprop
        case .mercadolibre: return Extractors.common + Extractors.mercadolibre
        case .generic: return Extractors.common + Extractors.generic
        }
    }

    /// Floating elements (cookie banners, login and location prompts) hidden
    /// before the snapshot so they don't cover the listing.
    var overlaySelectors: [String] {
        switch self {
        case .zonaprop: return ["#cookies-policy", "#reactQuickLogin"]
        case .mercadolibre: return [".cookie-consent-banner-opt-out", ".onboarding-cp"]
        case .generic: return []
        }
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[range])
    }
}
