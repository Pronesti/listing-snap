import CryptoKit
import Foundation

/// What a listing page said when it was loaded.
public enum PageReading: Equatable {
    /// The listing is online. `fields` is the JSON of its `listing` fields.
    case listing(title: String, fields: Data)
    /// The site says the listing has ended, either with a notice on its page or
    /// by redirecting to some other page.
    case ended(redirect: URL?)

    /// Two readings are the same version of the listing when their fingerprints match.
    var fingerprint: String {
        switch self {
        case .listing(_, let fields):
            return SHA256.hash(data: fields).map { String(format: "%02x", $0) }.joined()
        case .ended:
            return "ended"
        }
    }

    var fields: Data? {
        if case .listing(_, let fields) = self { return fields }
        return nil
    }

    var redirect: URL? {
        if case .ended(let redirect) = self { return redirect }
        return nil
    }

    /// Decodes an extractor's result. Returns nil unless it describes a listing,
    /// so error pages and changed markup never pass for one.
    static func listing(fromExtractor json: String) -> PageReading? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let listing = object["listing"] as? [String: Any],
              let title = listing["title"] as? String, !title.isEmpty,
              let fields = try? JSONSerialization.data(withJSONObject: listing, options: [.sortedKeys])
        else { return nil }
        return .listing(title: title, fields: fields)
    }
}

/// Why a check could not tell whether the listing changed.
public enum CheckFailure: LocalizedError, Equatable {
    case botCheck
    case siteSkipped
    case timedOut
    case navigation(String)
    case httpStatus(Int)
    case unexpectedPage(String)
    case unreadable
    case unstable
    case screenshot

    public var errorDescription: String? {
        switch self {
        case .botCheck: return "The site asked for a bot check that was not completed"
        case .siteSkipped: return "Skipped because the site asked for a bot check earlier in this run"
        case .timedOut: return "The page took too long to load"
        case .navigation(let reason): return reason
        case .httpStatus(let status): return "The site answered with HTTP \(status)"
        case .unexpectedPage(let url): return "The site showed a different page: \(url)"
        case .unreadable: return "No listing details found on the page"
        case .unstable: return "The listing details kept changing while the page was open"
        case .screenshot: return "Could not create the screenshot"
        }
    }
}
