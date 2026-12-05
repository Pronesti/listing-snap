import Foundation

/// The sites the app can track. Everything site-specific hangs off this type
/// and `Extractors`.
public enum Site: String, CaseIterable, Comparable {
    case zonaprop
    case mercadolibre

    public var name: String {
        switch self {
        case .zonaprop: return "Zonaprop"
        case .mercadolibre: return "MercadoLibre"
        }
    }

    public static func < (a: Site, b: Site) -> Bool { a.name < b.name }

    public init?(url: URL) {
        guard let host = url.host?.lowercased(),
              let site = Site.allCases.first(where: { host == $0.domain || host.hasSuffix("." + $0.domain) })
        else { return nil }
        self = site
    }

    private var domain: String {
        switch self {
        case .zonaprop: return "zonaprop.com.ar"
        case .mercadolibre: return "mercadolibre.com.ar"
        }
    }

    /// The site's own ID for the listing, or nil when the URL is not a listing page.
    func listingID(in url: URL) -> String? {
        let pattern: String
        switch self {
        case .zonaprop: pattern = #"-(\d{5,})\.html$"#
        case .mercadolibre: pattern = #"^/MLA-?(\d{6,})"#
        }
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: url.path, range: NSRange(url.path.startIndex..., in: url.path)),
              let range = Range(match.range(at: 1), in: url.path)
        else { return nil }
        return String(url.path[range])
    }

    /// True for pages that ask the visitor to prove they are human.
    func isBotCheck(_ url: URL) -> Bool {
        self == .mercadolibre && url.path.hasPrefix("/captcha/")
    }

    /// MercadoLibre sends visitors of an ended listing to a search page or to
    /// another listing, and says so in the URL fragment.
    func isEndedRedirect(_ url: URL) -> Bool {
        guard self == .mercadolibre, let fragment = url.fragment else { return false }
        return fragment.hasPrefix("redirectedFromVip") || fragment.hasPrefix("redirectedFromSimilar")
    }

    /// JavaScript function body that returns a JSON string of the listing's fields.
    var extractor: String {
        switch self {
        case .zonaprop: return Extractors.common + Extractors.zonaprop
        case .mercadolibre: return Extractors.common + Extractors.mercadolibre
        }
    }

    /// Floating elements (cookie banners, login and location prompts) hidden
    /// before the screenshot so they don't cover the listing.
    var overlaySelectors: String {
        switch self {
        case .zonaprop: return "#cookies-policy, #reactQuickLogin"
        case .mercadolibre: return ".cookie-consent-banner-opt-out, .onboarding-cp"
        }
    }

    /// The button that expands the collapsed description.
    var expandDescriptionSelector: String {
        switch self {
        case .zonaprop: return "#reactDescription button"
        case .mercadolibre: return "button.ui-pdp-description-collapse"
        }
    }
}

/// A listing URL the app can track, without tracking parameters.
public struct ListingAddress: Equatable {
    public let site: Site
    public let url: URL
    /// Identifies the listing even if its title, and so its URL, changes. E.g. `zonaprop-60741541`.
    public let key: String

    /// Returns nil when `text` is not a listing page on a supported site.
    public init?(_ text: String) {
        guard var parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme == "https" || parts.scheme == "http"
        else { return nil }
        parts.scheme = "https"
        parts.query = nil
        parts.fragment = nil
        guard let url = parts.url, let site = Site(url: url), let id = site.listingID(in: url) else { return nil }
        self.site = site
        self.url = url
        self.key = "\(site.rawValue)-\(id)"
    }
}
