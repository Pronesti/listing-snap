import Foundation

/// JavaScript function bodies run inside the page. Each one ends with `return`.
enum Scripts {
    /// Cloudflare's interstitial: a "Just a moment..." title, or a near-empty
    /// page that carries the challenge bootstrap.
    static let isChallenge = """
        const title = document.title || '';
        if (/just a moment|un momento|attention required|verif(y|ying) you are human/i.test(title)) return true;
        const text = document.body ? document.body.innerText.trim() : '';
        const html = document.documentElement.innerHTML;
        return text.length < 600 && /_cf_chl_opt|cf-chl-|challenge-error-text/.test(html);
        """

    static let pageHeight = """
        const body = document.body;
        return Math.max(
            document.documentElement.scrollHeight,
            body ? body.scrollHeight : 0
        );
        """

    /// Scrolls top to bottom so scroll-triggered lazy content starts loading.
    static let scrollThroughPage = """
        const pause = ms => new Promise(resolve => setTimeout(resolve, ms));
        const step = Math.max(400, Math.round(window.innerHeight * 0.8));
        let y = 0;
        for (let i = 0; i < 200 && y < document.documentElement.scrollHeight; i++) {
            window.scrollTo(0, y);
            await pause(120);
            y += step;
        }
        window.scrollTo(0, 0);
        await pause(250);
        return document.documentElement.scrollHeight;
        """

    /// Hides the elements matching `selectors` (a comma-joined CSS selector list).
    static let hideOverlays = """
        if (!selectors) return 0;
        const style = document.createElement('style');
        style.textContent = selectors + ' { display: none !important; }';
        document.head.appendChild(style);
        return document.querySelectorAll(selectors).length;
        """

    /// Waits until every <img> has finished (or `ms` elapses). Returns how many are still pending.
    static let waitForImages = """
        const pause = t => new Promise(resolve => setTimeout(resolve, t));
        const deadline = Date.now() + ms;
        let pending = 0;
        do {
            pending = [...document.images].filter(img => !img.complete).length;
            if (pending === 0) break;
            await pause(200);
        } while (Date.now() < deadline);
        return pending;
        """

    /// Clicks the button matching `selector`, if there is one.
    static let click = """
        const button = document.querySelector(selector);
        if (button) button.click();
        return Boolean(button);
        """

    /// Jumps CSS animations and transitions to their end. They never advance
    /// while the window is hidden, which would leave fading-in text invisible.
    static let finishAnimations = """
        for (const animation of document.getAnimations()) {
            try { animation.finish(); } catch { animation.cancel(); }
        }
        return true;
        """
}
