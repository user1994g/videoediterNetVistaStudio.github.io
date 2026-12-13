import AppKit
import WebKit

@main
struct GameRunnerSyncChecks {
    static func main() throws {
        _ = NSApplication.shared
        func permitted(_ link: String) -> Bool { SteamGamesPage.permits(URL(string: link)) }
        func canImport(_ link: String) -> Bool { SteamGamesPage.isGames(URL(string: link)) }
        for link in ["http://steamcommunity.com/my/games/?tab=all", "https://steamcommunity.com.evil.test/my/games/?tab=all",
                     "https://fake@steamcommunity.com/my/games/?tab=all", "https://steamcommunity.com:8080/", "file:///tmp/demo"] {
            precondition(!permitted(link) && !canImport(link))
        }
        precondition(permitted("https://steamcommunity.com/login/home/"))
        precondition(!canImport("https://steamcommunity.com/login/home/?tab=all"))
        precondition(!canImport("https://steamcommunity.com/id/demo/games/?tab=recent"))
        precondition(!canImport("https://steamcommunity.com/id/demo/games/?tab=all&tab=recent"))
        precondition(canImport("https://steamcommunity.com/id/demo/games/?tab=all"))
        precondition(canImport("https://steamcommunity.com/profiles/123/games/?tab=all"))
        precondition(SteamGamesPage.isGames(SteamGamesPage.url))
        let parsed = SteamGamesPage.titles([
            ["https://store.steampowered.com/app/12/a/", "  Example  "],
            ["https://store.steampowered.com/app/12/", "Duplicate"],
            ["https://store.steampowered.com/app/13/", ""],
            ["https://store.steampowered.com/app/0/", "No"],
            ["https://fake.example/app/42", "No"], ["21", "No"],
            ["https://store.steampowered.com/app/15/", "Birds"]
        ])
        precondition(parsed.map(\.appID) == [15,12] && parsed.last?.name == "Example")

        // No network requests or accounts. Test the exact isolated-world code
        // on synthetic pages served from in-memory strings, including long lists.
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: NSRect(x:0,y:0,width:640,height:440), configuration: config)
        func spin(until done: () -> Bool) {
            let limit = Date().addingTimeInterval(10)
            while !done() && Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.025)) }
            precondition(done(), "WebKit fixture timed out")
        }
        let links = (1...25).map { id in
            "<div style='height:46px'><a href='https://store.steampowered.com/app/\(id)'></a><a href='https://store.steampowered.com/app/\(id)'>Item \(id)</a></div>"
        }.joined()
        func check(_ url: URL, count: Int) {
            var received: [[String]]?
            web.loadHTMLString("<html><body>\(links)<a href='https://other.test/app/26'>Not a game</a></body></html>", baseURL: url)
            spin { web.url == url && !web.isLoading }
            web.callAsyncJavaScript(SteamGamesPage.collect, arguments: [:], in: nil, in: .defaultClient) { result in
                switch result {
                case .success(let answer): received = answer as? [[String]]
                case .failure(let error): fatalError(error.localizedDescription)
                }
            }
            spin { received != nil }
            precondition(SteamGamesPage.titles(received!).count == count)
        }
        check(URL(string:"https://steamcommunity.com/login/home/")!,count:0)
        check(SteamGamesPage.url,count:25)
        print("PASS: Steam navigation, import boundaries, title parsing and multi-screen WebKit fixture.")
    }
}
