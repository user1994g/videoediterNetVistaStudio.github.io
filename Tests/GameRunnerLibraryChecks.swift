import AppKit

/// Exercise the actual AppKit controls with an isolated installation. No Steam
/// client or game is launched; every outgoing request ends in the test closure.
@main
struct GameRunnerLibraryChecks {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("runner-view-\(UUID())", isDirectory: true)
        let apps = root.appendingPathComponent("steamapps")
        try fm.createDirectory(at: apps, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let manifest = """
        "AppState"
        {
            "appid" "101"
            "name" "Moon Circuit"
            "StateFlags" "4"
        }
        """
        try manifest.write(to: apps.appendingPathComponent("appmanifest_101.acf"), atomically: true, encoding: .utf8)
        _ = NSApplication.shared
        let view = GameRunnerLibraryView(frame: NSRect(x: 0, y: 0, width: 762, height: 295))
        let window = NSWindow(contentRect: view.bounds, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        window.isReleasedWhenClosed = false
        var calls: [GameRunnerTarget] = []
        view.onRequest = { request, _ in calls.append(request) }
        let client = GameRunnerSteamClient(kind: .mac(root), root: root, title: "Test")
        func tree(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(tree) }
        let table = tree(view).compactMap { $0 as? NSTableView }.first!
        let search = tree(view).compactMap { $0 as? NSSearchField }.first!
        func filter(_ text: String) {
            search.stringValue = text
            _ = search.sendAction(search.action, to: search.target)
            view.layoutSubtreeIfNeeded()
        }
        view.reload(client)
        let limit = Date().addingTimeInterval(4)
        while table.numberOfRows == 0, Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        precondition(table.numberOfRows == 1)
        filter("missing")
        precondition(table.numberOfRows == 0)
        filter("circuit")
        precondition(table.numberOfRows == 1)
        let row = table.view(atColumn: 0, row: 0, makeIfNecessary: true)!
        let play = tree(row).compactMap { $0 as? NSButton }.first!
        precondition(play.title == "Play")
        play.performClick(nil)
        guard calls.count == 1, case .steamGame(101) = calls[0] else { fatalError("Play did not send the installed ID") }
        filter("https://store.steampowered.com/app/620/Example")
        let install = tree(view).compactMap { $0 as? NSButton }.first { $0.title == "Install ID…" }!
        install.performClick(nil)
        guard calls.count == 2, case .steamInstall(620) = calls[1] else { fatalError("Steam store link not routed") }
        filter("https://example.org/app/620")
        precondition(install.isHidden)
        view.reload(nil)
        precondition(table.numberOfRows == 0 && !search.isEnabled)
        window.close()
        print("Game Runner AppKit library checks passed.")
    }
}
