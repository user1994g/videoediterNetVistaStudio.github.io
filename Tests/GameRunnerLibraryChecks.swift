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
        var syncs = 0
        view.onSync = { syncs += 1 }
        let client = GameRunnerSteamClient(kind: .mac(root), root: root, title: "Test")
        func tree(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(tree) }
        let table = tree(view).compactMap { $0 as? NSTableView }.first!
        let search = tree(view).compactMap { $0 as? NSSearchField }.first!
        let scope = tree(view).compactMap { $0 as? NSSegmentedControl }.first!
        func select(_ index: Int) {
            scope.selectedSegment = index
            _ = scope.sendAction(scope.action, to: scope.target)
            view.layoutSubtreeIfNeeded()
        }
        func waitFor(_ condition: () -> Bool) {
            let limit = Date().addingTimeInterval(4)
            while !condition(), Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
            precondition(condition(), "Timed out waiting for library reload")
            view.layoutSubtreeIfNeeded()
        }
        func button(_ title: String) -> NSButton? {
            tree(view).compactMap { $0 as? NSButton }.first { $0.title == title && !$0.isHiddenOrHasHiddenAncestor }
        }
        func action(_ index: Int) -> NSButton {
            let row = table.view(atColumn: 0, row: index, makeIfNecessary: true)!
            return tree(row).compactMap { $0 as? NSButton }.first!
        }
        func filter(_ text: String) {
            search.stringValue = text
            _ = search.sendAction(search.action, to: search.target)
            view.layoutSubtreeIfNeeded()
        }
        view.reload(client)
        waitFor { table.numberOfRows == 1 }
        precondition(scope.selectedSegment == 1 && scope.label(forSegment: 1) == "Installed")
        select(0)
        precondition(table.numberOfRows == 0 && scope.label(forSegment: 0) == "My games")
        button("Sync my games")!.performClick(nil)
        precondition(syncs == 1)
        select(1)
        filter("missing")
        precondition(table.numberOfRows == 0)
        filter("circuit")
        precondition(table.numberOfRows == 1)
        let play = action(0)
        precondition(play.title == "Play")
        play.performClick(nil)
        guard calls.count == 1, case .steamGame(101) = calls[0] else { fatalError("Play did not send the installed ID") }
        filter("https://store.steampowered.com/app/620/Example")
        let install = tree(view).compactMap { $0 as? NSButton }.first { $0.title == "Install ID…" }!
        install.performClick(nil)
        guard calls.count == 2, case .steamInstall(620) = calls[1] else { fatalError("Steam store link not routed") }
        filter("https://example.org/app/620")
        precondition(install.isHidden)

        // A device can have another user's installation. Only the synced IDs
        // belong on My games; synced games need neither manifests nor artwork.
        let first = GameRunnerSteamGame(appID: 101, name: "Moon Circuit")
        let second = GameRunnerSteamGame(appID: 202, name: "Summer Sky")
        view.reload(client, games: [second, second], showGames: true)
        waitFor { table.numberOfRows == 1 }
        precondition(scope.selectedSegment == 0 && search.stringValue.isEmpty)
        precondition(action(0).title == "Install…")
        action(0).performClick(nil)
        guard calls.count == 3, case .steamInstall(202) = calls[2] else { fatalError("Missing game not sent for install") }
        filter("101")
        precondition(table.numberOfRows == 0 && button("Install ID…") == nil)
        select(1)
        precondition(table.numberOfRows == 1 && action(0).title == "Play")
        view.reload(client, games: [first, second], showGames: true)
        waitFor { table.numberOfRows == 2 }
        precondition(action(0).title == "Play" && action(1).title == "Install…")
        select(1)
        precondition(table.numberOfRows == 1)
        select(0)
        view.reload(client, games: [], showGames: true)
        precondition(table.numberOfRows == 0)
        waitFor { button("Sync my games") != nil }
        precondition(scope.selectedSegment == 0 && table.numberOfRows == 0)

        // A late scan must never put the previous account's games back.
        let otherRoot = root.appendingPathComponent("another-install")
        let other = GameRunnerSteamClient(kind: .mac(otherRoot), root: otherRoot, title: "Another")
        view.reload(client, games: [first, second], showGames: true)
        view.reload(other, games: [first])
        waitFor { table.numberOfRows == 1 }
        precondition(action(0).title == "Install…")
        select(1)
        precondition(table.numberOfRows == 0)
        view.reload(nil, games: [second], showGames: true)
        waitFor { table.numberOfRows == 1 }
        precondition(scope.selectedSegment == 0 && !scope.isEnabled && search.isEnabled)
        filter("Summer")
        precondition(action(0).title == "Set up Steam")
        action(0).performClick(nil)
        guard calls.count == 4, case .steamInstall(202) = calls[3] else { fatalError("Missing client not routed to setup") }
        view.reload(nil)
        precondition(table.numberOfRows == 0 && !search.isEnabled && !scope.isEnabled)
        window.close()
        print("Game Runner AppKit library checks passed.")
    }
}
