import AppKit
import CryptoKit
import WebKit

struct Options {
    var urls: [URL] = []
    var outDir = URL(fileURLWithPath: "output")
    var width: CGFloat = 1280
    var loadTimeout: Double = 45
    var challengeWait: Double = 25
    var manualWait: Double = 120
}

/// A container whose origin is top-left, so a web view taller than the window
/// keeps the top of the page visible.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class Snapper: NSObject, WKNavigationDelegate {
    private static let viewportHeight: CGFloat = 900
    private static let maxPageHeight: CGFloat = 30_000
    /// Fixed identifier so cookies (including a passed bot check) persist between runs.
    private static let dataStoreID = UUID(uuidString: "6F0C7B1E-5E0B-4C55-9B7A-2D0B5C1A9E11")!

    private let options: Options
    private let window: NSWindow
    private let webView: WKWebView

    private var mainFrameStatus: Int?
    private var navigationError: String?

    init(options: Options) {
        self.options = options

        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore(forIdentifier: Self.dataStoreID)

        let frame = NSRect(x: 0, y: 0, width: options.width, height: Self.viewportHeight)
        webView = WKWebView(frame: frame, configuration: config)

        window = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "ListingSnap"
        let container = FlippedView(frame: frame)
        container.addSubview(webView)
        window.contentView = container

        super.init()
        webView.navigationDelegate = self
    }

    /// Returns true when every URL was captured without an unresolved challenge.
    func run() async -> Bool {
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        var allCaptured = true
        for url in options.urls {
            print("\n=== \(url.absoluteString)")
            do {
                let captured = try await capture(url)
                allCaptured = allCaptured && captured
            } catch {
                print("FAILED: \(error.localizedDescription)")
                allCaptured = false
            }
        }
        return allCaptured
    }

    // MARK: - One URL

    private func capture(_ url: URL) async throws -> Bool {
        let site = Site(url: url)
        resizeWebView(height: Self.viewportHeight)
        mainFrameStatus = nil
        navigationError = nil

        webView.load(URLRequest(url: url))
        let loaded = await waitUntil(timeout: options.loadTimeout) {
            await self.pageIsReady()
        }
        if let navigationError {
            print("Navigation error: \(navigationError)")
        }
        print("Loaded: \(loaded)  HTTP \(mainFrameStatus.map(String.init) ?? "?")  title: \(webView.title ?? "")")

        // Bot challenge: first let it clear by itself, then give the user a chance.
        var challenged = await isChallenge()
        let sawChallenge = challenged
        if challenged {
            print("Bot challenge detected, waiting up to \(Int(options.challengeWait))s for it to clear...")
            challenged = !(await waitUntil(timeout: options.challengeWait, interval: 1) {
                let stillChallenged = await self.isChallenge()
                return !stillChallenged
            })
        }
        if challenged, options.manualWait > 0 {
            print("Still challenged. Solve it in the ListingSnap window (waiting up to \(Int(options.manualWait))s)...")
            challenged = !(await waitUntil(timeout: options.manualWait, interval: 1) {
                let stillChallenged = await self.isChallenge()
                return !stillChallenged
            })
        }
        if sawChallenge, !challenged {
            print("Challenge cleared.")
            _ = await waitUntil(timeout: options.loadTimeout) { await self.pageIsReady() }
        }

        // Full-page capture: trigger lazy content, then grow the web view to the page height.
        _ = await js(Scripts.scrollThroughPage)
        _ = await js(Scripts.hideOverlays, args: ["selectors": site.overlaySelectors.joined(separator: ", ")])
        var height = await pageHeight()
        resizeWebView(height: height)
        let pendingImages = await js(Scripts.waitForImages, args: ["ms": 12_000]) as? Int ?? -1
        let settledHeight = await pageHeight()
        if abs(settledHeight - height) > 1 {
            height = settledHeight
            resizeWebView(height: height)
            _ = await js(Scripts.waitForImages, args: ["ms": 5_000])
        }

        // Parts of these pages render late, so read the fields only once they stop changing.
        let (fields, listingHash) = await extractWhenSettled(site)

        let image = try await snapshot(height: height)
        let html = await js("return document.documentElement.outerHTML") as? String ?? ""

        // Write the three files.
        let stamp = Self.timestamp()
        let folder = options.outDir.appendingPathComponent(site.folderName(for: url), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = folder.appendingPathComponent(stamp)

        let png = try Self.pngData(from: image)
        try png.write(to: base.appendingPathExtension("png"))
        try html.write(to: base.appendingPathExtension("html"), atomically: true, encoding: .utf8)

        let record: [String: Any] = [
            "url": url.absoluteString,
            "finalURL": webView.url?.absoluteString ?? "",
            "site": site.rawValue,
            "capturedAt": ISO8601DateFormatter().string(from: Date()),
            "httpStatus": mainFrameStatus ?? NSNull(),
            "title": webView.title ?? "",
            "sawChallenge": sawChallenge,
            "challengeUnresolved": challenged,
            "viewportWidth": Int(options.width),
            "pageHeight": Int(height),
            "imagesStillLoading": pendingImages,
            "pngBytes": png.count,
            "htmlBytes": html.utf8.count,
            "userAgent": await js("return navigator.userAgent") as? String ?? "",
            "listingHash": listingHash ?? NSNull(),
            "fields": fields,
        ]
        let json = try JSONSerialization.data(
            withJSONObject: record,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        try json.write(to: base.appendingPathExtension("json"))

        print("Page height: \(Int(height))px, images still loading: \(pendingImages)")
        print("Listing hash: \(listingHash ?? "none (no listing fields extracted)")")
        print("Saved: \(base.path).{png,html,json}")
        if challenged {
            print("RESULT: challenge NOT resolved, the capture is of the challenge page.")
        }
        return !challenged
    }

    // MARK: - Page helpers

    private func pageIsReady() async -> Bool {
        guard !webView.isLoading, webView.url != nil else { return false }
        return (await js("return document.readyState") as? String) == "complete"
    }

    private func isChallenge() async -> Bool {
        await js(Scripts.isChallenge) as? Bool ?? false
    }

    private func pageHeight() async -> CGFloat {
        let raw = await js(Scripts.pageHeight) as? Double ?? Double(Self.viewportHeight)
        return min(max(CGFloat(raw), Self.viewportHeight), Self.maxPageHeight)
    }

    private func extract(_ site: Site) async -> Any {
        guard let raw = await js(site.extractor) as? String,
              let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data)
        else {
            return NSNull()
        }
        return object
    }

    /// Re-reads the fields until two consecutive reads agree (or a few seconds pass).
    private func extractWhenSettled(_ site: Site) async -> (fields: Any, hash: String?) {
        var fields = await extract(site)
        var hash = Self.listingHash(of: fields)
        for _ in 0..<10 {
            try? await sleep(0.7)
            let nextFields = await extract(site)
            let nextHash = Self.listingHash(of: nextFields)
            let settled = nextHash == hash
            fields = nextFields
            hash = nextHash
            if settled { break }
        }
        return (fields, hash)
    }

    private func resizeWebView(height: CGFloat) {
        webView.frame = NSRect(x: 0, y: 0, width: options.width, height: height)
    }

    private func snapshot(height: CGFloat) async throws -> NSImage {
        let config = WKSnapshotConfiguration()
        config.rect = CGRect(x: 0, y: 0, width: options.width, height: height)
        config.snapshotWidth = NSNumber(value: Double(options.width))
        config.afterScreenUpdates = true
        return try await webView.takeSnapshot(configuration: config)
    }

    /// Runs a JavaScript function body in an isolated world and returns its result.
    private func js(_ body: String, args: [String: Any] = [:]) async -> Any? {
        do {
            return try await webView.callAsyncJavaScript(
                body, arguments: args, in: nil, contentWorld: .defaultClient
            )
        } catch {
            print("JS error: \(error.localizedDescription)")
            return nil
        }
    }

    private func waitUntil(
        timeout: Double,
        interval: Double = 0.25,
        _ condition: () async -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return true }
            try? await sleep(interval)
        }
        return false
    }

    private func sleep(_ seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    // MARK: - Output helpers

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }

    /// SHA-256 of the `listing` fields, the value to compare between checks.
    /// Returns nil when the extractor found no listing.
    private static func listingHash(of fields: Any) -> String? {
        guard let listing = (fields as? [String: Any])?["listing"] as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: listing, options: [.sortedKeys])
        else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func pngData(from image: NSImage) throws -> Data {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:])
        else {
            throw NSError(
                domain: "ListingSnap", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Could not encode the snapshot as PNG"]
            )
        }
        return png
    }

    // MARK: - WKNavigationDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        if navigationResponse.isForMainFrame,
           let response = navigationResponse.response as? HTTPURLResponse {
            mainFrameStatus = response.statusCode
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        navigationError = error.localizedDescription
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        navigationError = error.localizedDescription
    }
}
