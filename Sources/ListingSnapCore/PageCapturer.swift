import AppKit
import WebKit

/// A container whose origin is top-left, so a web view taller than the window
/// keeps the top of the page visible.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Loads one listing page in a web view, reads its fields and takes its screenshot.
/// Use a new instance per page, so a failed load can never show the previous one.
///
/// The window stays hidden unless the site asks for a bot check, which only the
/// user can complete.
@MainActor
final class PageCapturer: NSObject, WKNavigationDelegate {
    private static let width: CGFloat = 1280
    private static let viewportHeight: CGFloat = 900
    private static let maxPageHeight: CGFloat = 30_000
    private static let loadTimeout: Double = 45
    /// Time for a bot check to finish by itself before the user is asked.
    private static let botCheckGrace: Double = 25
    /// Fixed identifier so cookies (including a passed bot check) persist between runs.
    private static let dataStoreID = UUID(uuidString: "6F0C7B1E-5E0B-4C55-9B7A-2D0B5C1A9E11")!

    private let address: ListingAddress
    private let userWait: Double
    private let window: NSWindow
    private let webView: WKWebView

    private var mainFrameStatus: Int?
    private var navigationError: String?

    /// `userWait` is how many seconds the user gets to complete a bot check; 0 never asks.
    init(address: ListingAddress, userWait: Double) {
        self.address = address
        self.userWait = userWait

        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore(forIdentifier: Self.dataStoreID)
        let frame = NSRect(x: 0, y: 0, width: Self.width, height: Self.viewportHeight)
        webView = WKWebView(frame: frame, configuration: config)

        window = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = "ListingSnap: complete the site's check to continue"
        let container = FlippedView(frame: frame)
        container.addSubview(webView)
        window.contentView = container

        super.init()
        webView.navigationDelegate = self
    }

    func close() {
        webView.stopLoading()
        webView.navigationDelegate = nil
        window.close()
    }

    // MARK: - Reading

    func read() async throws -> PageReading {
        webView.load(URLRequest(url: address.url))
        try await waitForPage()

        // MercadoLibre says the listing ended before any bot check on the page it redirects to.
        if let url = endedRedirect { return .ended(redirect: url) }
        try await passBotCheck()

        if let url = endedRedirect { return .ended(redirect: url) }
        if let status = mainFrameStatus {
            if status == 404 || status == 410 {
                await loadWholePage()
                return .ended(redirect: nil)
            }
            guard (200..<300).contains(status) else { throw CheckFailure.httpStatus(status) }
        }
        guard isOnListing else { throw CheckFailure.unexpectedPage(webView.url?.absoluteString ?? "") }

        await loadWholePage()
        return try await readFieldsWhenSettled()
    }

    /// True while the page is still the requested listing, whatever its title or parameters.
    private var isOnListing: Bool {
        webView.url.flatMap { ListingAddress($0.absoluteString) }?.key == address.key
    }

    private var endedRedirect: URL? {
        guard !isOnListing, let url = webView.url, address.site.isEndedRedirect(url) else { return nil }
        return url
    }

    private func waitForPage() async throws {
        let ready = await waitUntil(timeout: Self.loadTimeout) {
            if self.navigationError != nil { return true }
            guard !self.webView.isLoading, self.webView.url != nil else { return false }
            return await self.js("return document.readyState") as? String == "complete"
        }
        if let navigationError { throw CheckFailure.navigation(navigationError) }
        if !ready { throw CheckFailure.timedOut }
    }

    /// Returns once the page is not a bot check. Never tries to complete one:
    /// it waits, then shows the window so the user can.
    private func passBotCheck() async throws {
        guard await isBotCheck() else { return }
        var passed = await waitUntil(timeout: Self.botCheckGrace, interval: 1) { await !self.isBotCheck() }
        if !passed, userWait > 0 {
            window.center()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            // Closing the window means the user doesn't want to.
            _ = await waitUntil(timeout: userWait, interval: 1) {
                let stillThere = await self.isBotCheck()
                return !stillThere || !self.window.isVisible
            }
            passed = await !isBotCheck()
            window.orderOut(nil)
        }
        guard passed else { throw CheckFailure.botCheck }
        try await waitForPage()
    }

    private func isBotCheck() async -> Bool {
        if let url = webView.url, address.site.isBotCheck(url) { return true }
        // No answer means the page is navigating, so it is too early to say the check is over.
        return await js(Scripts.isChallenge) as? Bool ?? true
    }

    /// Triggers lazy content, then grows the web view to the page height.
    private func loadWholePage() async {
        _ = await js(Scripts.scrollThroughPage)
        _ = await js(Scripts.hideOverlays, args: ["selectors": address.site.overlaySelectors])
        await fitToPage(imageWait: 12_000)
        await fitToPage(imageWait: 5_000)
    }

    /// Parts of these pages render late, so the fields count only once two
    /// consecutive reads agree.
    private func readFieldsWhenSettled() async throws -> PageReading {
        // Fetched once: the extractor runs several times below.
        let gallery = address.site == .mercadolibre ? await js(Extractors.mercadolibreGallery) as? [String] : nil
        var previous = await readFields(gallery: gallery)
        for _ in 0..<10 {
            try await Task.sleep(for: .seconds(0.7))
            let current = await readFields(gallery: gallery)
            if let current, current == previous { return current }
            previous = current
        }
        throw previous == nil ? CheckFailure.unreadable : CheckFailure.unstable
    }

    private func readFields(gallery: [String]?) async -> PageReading? {
        let args: [String: Any] = ["gallery": gallery ?? NSNull()]
        guard let json = await js(address.site.extractor, args: args) as? String else { return nil }
        return PageReading.listing(fromExtractor: json)
    }

    // MARK: - Screenshot

    /// Full-page PNG of the page `read()` loaded, with the description expanded.
    func screenshot() async throws -> Data {
        if await js(Scripts.click, args: ["selector": address.site.expandDescriptionSelector]) as? Bool == true {
            try await Task.sleep(for: .seconds(1))
        }
        _ = await js(Scripts.finishAnimations)
        let height = await fitToPage(imageWait: 5_000)
        _ = await js(Scripts.finishAnimations)

        let config = WKSnapshotConfiguration()
        config.rect = CGRect(x: 0, y: 0, width: Self.width, height: height)
        config.snapshotWidth = NSNumber(value: Double(Self.width))
        config.afterScreenUpdates = true
        let image = try await webView.takeSnapshot(configuration: config)
        guard let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        else { throw CheckFailure.screenshot }
        return png
    }

    /// Makes the web view as tall as the page and waits for its images.
    @discardableResult
    private func fitToPage(imageWait: Int) async -> CGFloat {
        let before = webView.frame.height
        let height = await pageHeight()
        guard abs(height - before) > 1 else { return before }
        webView.setFrameSize(NSSize(width: Self.width, height: height))
        _ = await js(Scripts.waitForImages, args: ["ms": imageWait])
        return height
    }

    private func pageHeight() async -> CGFloat {
        let raw = await js(Scripts.pageHeight) as? Double ?? Double(Self.viewportHeight)
        return min(max(CGFloat(raw), Self.viewportHeight), Self.maxPageHeight)
    }

    // MARK: - Helpers

    /// Runs a JavaScript function body in an isolated world and returns its result.
    private func js(_ body: String, args: [String: Any] = [:]) async -> Any? {
        try? await webView.callAsyncJavaScript(body, arguments: args, in: nil, contentWorld: .defaultClient)
    }

    private func waitUntil(
        timeout: Double,
        interval: Double = 0.25,
        _ condition: () async -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, !Task.isCancelled {
            if await condition() { return true }
            try? await Task.sleep(for: .seconds(interval))
        }
        return false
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
        record(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        record(error)
    }

    private func record(_ error: Error) {
        // "Cancelled" only means another navigation, such as a redirect, took over.
        guard (error as? URLError)?.code != .cancelled else { return }
        navigationError = error.localizedDescription
    }
}
