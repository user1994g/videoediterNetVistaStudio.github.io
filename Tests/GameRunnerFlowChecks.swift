import AppKit
import WebKit

/// Exercise the actual buttons but substitute the Steam launcher and import.
/// With --check-valve, also check the public signed-out page in a fresh sheet.
@main
struct GameRunnerFlowChecks {
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        func tree(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(tree) }
        func spin(_ seconds: Double = 3, until done: () -> Bool) {
            let end = Date().addingTimeInterval(seconds)
            while !done() && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.025)) }
            precondition(done(), "Window test timeout")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var clients: [GameRunnerSteamClient] = []
        var calls: [GameRunnerTarget] = []
        var fixture: [GameRunnerSteamGame]? = [GameRunnerSteamGame(appID: 100, name: "Moon Circuit")]
        let controller = GameRunnerWindowController(discover: { _, _ in clients },
            launch: { _, request in calls.append(request) }, sync: { _, done in done(fixture) })
        let window = controller.window!
        window.setFrameAutosaveName("")
        window.setContentSize(window.contentMinSize)
        controller.present()
        let content = window.contentView!
        func click(_ title: String) {
            content.layoutSubtreeIfNeeded()
            guard let button = tree(content).compactMap({ $0 as? NSButton }).first(where: {
                $0.title == title && !$0.isHiddenOrHasHiddenAncestor && $0.isEnabled
            }) else { fatalError("Missing control: " + title) }
            button.performClick(nil)
        }
        let table = tree(content).compactMap { $0 as? NSTableView }.first!
        click("Sync my games…")
        spin { table.numberOfRows == 1 }
        click("Clear list")
        precondition(table.numberOfRows == 0)

        clients = [GameRunnerSteamClient(kind: .mac(root), root: root, title: "Mac test")]
        click("Refresh")
        click("Open Steam / Sign in")
        guard calls.count == 1, case .steam = calls[0] else { fatalError("Wrong client action") }
        click("Sync my games…")
        spin { table.numberOfRows == 1 }
        fixture = nil
        click("Sync my games…")
        precondition(table.numberOfRows == 1)
        click("Refresh")
        spin { table.numberOfRows == 1 }
        if let directory = ProcessInfo.processInfo.environment["NETVISTA_TEST_IMAGES"] {
            content.layoutSubtreeIfNeeded()
            let image = content.bitmapImageRepForCachingDisplay(in: content.bounds)!
            content.cacheDisplay(in: content.bounds, to: image)
            try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: directory).appendingPathComponent("runner.png"))
        }
        window.close()
        precondition(table.numberOfRows == 0)
        controller.present()
        precondition(table.numberOfRows == 0)
        print("PASS: first use, open Steam, sync, cancel, clear, refresh and close on the actual Game Runner controls.")
        if CommandLine.arguments.contains("--check-valve") {
            let sheet = GameRunnerSteamGames()
            var stopped = false
            sheet.present(in: window) { result in
                precondition(result == nil)
                stopped = true
            }
            let web = tree(window.attachedSheet!.contentView!).compactMap { $0 as? WKWebView }.first!
            precondition(!web.configuration.websiteDataStore.isPersistent)
            let end = Date().addingTimeInterval(22)
            while Date() < end && (web.isLoading || web.url?.path.hasPrefix("/login") != true) {
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
            let confirmed = web.url?.host == "steamcommunity.com" && web.url?.path.hasPrefix("/login") == true && !web.isLoading
            let button = tree(window.attachedSheet!.contentView!).compactMap { $0 as? NSButton }.first { $0.title == "Import games" }!
            precondition(!button.isEnabled)
            sheet.stop()
            spin { stopped }
            if !confirmed { print("Could not confirm Valve sign-in page"); exit(2) }
            print("PASS: live Valve sign-in reached in nonpersistent sheet. Import disabled on login screen.")
        }
        window.close()
    }
}
