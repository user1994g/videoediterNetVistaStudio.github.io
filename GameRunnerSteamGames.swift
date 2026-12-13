import AppKit
import WebKit

/// Import only the titles and game IDs that Steam displays. This is a snapshot,
/// never a licence check. The selected Steam desktop client authorises each launch.
enum SteamGamesPage {
    static let url = URL(string: "https://steamcommunity.com/my/games/?tab=all")!

    static func permits(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return false }
        return ["steamcommunity.com", "store.steampowered.com", "login.steampowered.com",
                "help.steampowered.com"].contains(host)
    }

    static func isGames(_ url: URL?) -> Bool {
        guard permits(url), let url, url.host?.lowercased() == "steamcommunity.com",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        let path = url.path.split(separator: "/")
        let tabs = (components.queryItems ?? []).filter { $0.name == "tab" }
        guard tabs.count == 1, tabs.first?.value == "all" else { return false }
        return path == ["my", "games"] ||
            (path.count == 3 && ["profiles", "id"].contains(path[0]) && path[2] == "games")
    }

    static func titles(_ rows: [[String]]) -> [GameRunnerSteamGame] {
        guard rows.count <= 100_000 else { return [] }
        var names = [UInt32: String]()
        for row in rows where row.count == 2 && row[0].hasPrefix("https://") && row[0].utf8.count <= 2048 {
            guard let id = GameRunnerRuntime.steamAppID(from: row[0]), names[id] == nil else { continue }
            let title = row[1].components(separatedBy: .controlCharacters).joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { names[id] = String(title.prefix(160)) }
        }
        return names.map { GameRunnerSteamGame(appID: $0.key, name: $0.value) }.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.appID < $1.appID : order == .orderedAscending
        }
    }

    // Runs in WebKit's isolated client world only after Import on All Games.
    // Steam virtualises long lists, so advance by less than one screen at a
    // time. Never inspect inputs, authentication state, cookies or page scripts.
    static let collect = #"""
    const page = new URL(location.href);
    if (page.origin !== "https://steamcommunity.com" ||
        !/^\/(my|(?:profiles|id)\/[^/]+)\/games\/?$/.test(page.pathname) ||
        page.searchParams.getAll("tab").length !== 1 || page.searchParams.get("tab") !== "all") return [];
    const selector = 'a[href^="https://store.steampowered.com/app/"]';
    const links = new Map();
    const pause = ms => new Promise(resolve => setTimeout(resolve, ms));
    let root = document.querySelector(selector)?.parentElement;
    while (root && !(root.scrollHeight > root.clientHeight + 2 &&
           /^(auto|scroll)$/.test(getComputedStyle(root).overflowY))) root = root.parentElement;
    root = root || document.scrollingElement;
    const previous = root.scrollTop;
    try {
        root.scrollTop = 0;
        let bottom = 0;
        for (let step = 0; step < 1500 && links.size < 100000; ++step) {
            await pause(bottom ? 240 : 70);
            if (location.href !== page.href) return [];
            for (const a of document.querySelectorAll(selector)) {
                const name = a.textContent.trim();
                if (name && name.length <= 512 && a.href.length <= 2048) links.set(a.href, name);
            }
            const position = root.scrollTop;
            root.scrollTop += Math.max(200, Math.floor(root.clientHeight * 0.8));
            if (root.scrollTop <= position + 1) {
                if (++bottom === 2) return Array.from(links);
            } else { bottom = 0; }
        }
        throw Error("List too long");
    } finally { root.scrollTop = previous; }
    """#
}

/// One short-lived WebKit session per import. No shared browser session, API
/// key, local Steam login files or connection to the NetVista account.
final class GameRunnerSteamGames: NSObject, WKNavigationDelegate {
    private let sheet = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 900, height: 620),
                                styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let web: WKWebView
    private let action = NSButton()
    private let origin = NSTextField(labelWithString: "Opening Steam…")
    private let status = NSTextField(wrappingLabelWithString: "")
    private var completion: (([GameRunnerSteamGame]?) -> Void)?
    private var collecting = false
    private var pageObservation: NSKeyValueObservation?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        web = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        web.navigationDelegate = self
        // Steam can switch tabs in place, without a navigation completion.
        pageObservation = web.observe(\.url, options: [.new]) { [weak self] view, _ in
            guard let self, !view.isLoading, !self.collecting else { return }
            self.updatePage()
        }
        sheet.title = "Sync my games — Steam Community"
        sheet.appearance = NSAppearance(named: .darkAqua)
        sheet.contentMinSize = NSSize(width: 610, height: 410)
        sheet.isReleasedWhenClosed = false
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(stop))
        cancel.keyEquivalent = "\u{1b}"
        let games = NSButton(title: "All Games", target: self, action: #selector(loadGames))
        action.title = "Import games"
        action.bezelStyle = .rounded
        action.target = self
        action.action = #selector(readGames)
        action.isEnabled = false
        let top = NSStackView(views: [origin, NSView(), games, cancel, action])
        origin.font = .systemFont(ofSize: 13, weight: .semibold)
        status.font = .systemFont(ofSize: 12)
        status.maximumNumberOfLines = 3
        let content = sheet.contentView!
        for item in [top, web, status] {
            content.addSubview(item)
            item.translatesAutoresizingMaskIntoConstraints = false
            item.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14).isActive = true
            item.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14).isActive = true
        }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            web.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 10),
            web.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -10),
            status.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12)
        ])
    }

    func present(in window: NSWindow, completion: @escaping ([GameRunnerSteamGame]?) -> Void) {
        self.completion = completion
        if let frame = window.screen?.visibleFrame {
            sheet.setContentSize(NSSize(width: min(940, frame.width - 52), height: min(710, frame.height - 135)))
        }
        window.beginSheet(sheet)
        loadGames()
    }

    @objc private func loadGames() {
        guard !collecting else { return }
        status.stringValue = "Sign in on Steam’s page using Steam Guard or QR. Only titles and game IDs are imported, for this window only."
        action.isEnabled = false
        web.load(URLRequest(url: SteamGamesPage.url))
    }

    @objc func stop() { finish(nil) }

    private func finish(_ games: [GameRunnerSteamGame]?) {
        guard let done = completion else { return }
        completion = nil
        pageObservation = nil
        web.navigationDelegate = nil
        web.stopLoading()
        sheet.sheetParent?.endSheet(sheet)
        done(games)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let target = navigationAction.targetFrame else { return decisionHandler(.cancel) }
        let url = navigationAction.request.url
        if target.isMainFrame {
            guard SteamGamesPage.permits(url), !collecting else {
                status.stringValue = "That link is outside this Steam import. Choose All Games to return."
                return decisionHandler(.cancel)
            }
            action.isEnabled = false
            origin.stringValue = "Opening Steam…"
        } else if url?.scheme != "https" && url?.absoluteString != "about:blank" {
            return decisionHandler(.cancel)
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard !response.isForMainFrame || (SteamGamesPage.permits(response.response.url) && response.canShowMIMEType) else {
            loadFailed(URLError(.unsupportedURL))
            return decisionHandler(.cancel)
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { updatePage() }

    private func updatePage() {
        guard !collecting, SteamGamesPage.permits(web.url), let host = web.url?.host else { return }
        origin.stringValue = "https://" + host
        action.isEnabled = SteamGamesPage.isGames(web.url)
        status.stringValue = action.isEnabled
            ? "Check this is your profile. Clear any filters, then import the titles and IDs shown in All Games. Steam checks licences when you play."
            : "Sign in on Steam’s page. If the list doesn’t appear, select All Games. This won’t sign in the desktop client."
    }

    private func loadFailed(_ error: Error) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        origin.stringValue = "Steam didn’t load"
        action.isEnabled = false
        status.stringValue = "Check your connection and retry All Games, or cancel and use Open Steam / Sign in."
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { loadFailed(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { loadFailed(error) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { loadFailed(URLError(.cannotLoadFromNetwork)) }

    @objc private func readGames() {
        guard !collecting, SteamGamesPage.isGames(web.url), let url = web.url else { return }
        action.isEnabled = false
        collecting = true
        status.stringValue = "Reading your Steam list… Leave this page open. Large libraries can take a minute."
        web.callAsyncJavaScript(SteamGamesPage.collect, arguments: [:], in: nil, in: .defaultClient) { [weak self] result in
            guard let self, self.completion != nil else { return }
            self.collecting = false
            self.action.isEnabled = SteamGamesPage.isGames(self.web.url)
            guard self.web.url == url, case .success(let value) = result, let rows = value as? [[String]],
                  !rows.isEmpty else { return self.noGames() }
            let titles = SteamGamesPage.titles(rows)
            guard !titles.isEmpty else { return self.noGames() }
            self.finish(titles)
        }
    }

    private func noGames() {
        status.stringValue = "No titles found. Let All Games load and clear filters. Retry, or cancel and use Open Steam / Sign in."
    }
}
