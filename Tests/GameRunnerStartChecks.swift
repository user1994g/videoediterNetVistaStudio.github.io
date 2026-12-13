import AppKit

/// No client, no credentials, no downloads. Exercise setup actions in AppKit
/// with test callbacks in place of the installer.
@main
struct GameRunnerStartChecks {
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let controller = GameRunnerWindowController(discover: { _, _ in [] })
        let window = controller.window!
        window.setFrameAutosaveName("")
        controller.present()
        window.setContentSize(window.contentMinSize)
        let root = window.contentView!
        func tree(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(tree) }
        func render(_ title: String) throws {
            root.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            root.layoutSubtreeIfNeeded()
            if CommandLine.arguments.count == 2 {
                let url = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(title + ".png")
                let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds)!
                root.cacheDisplay(in: root.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])!.write(to: url)
            }
        }
        let start = tree(root).compactMap { $0 as? GameRunnerStartView }.first!
        let choice = tree(start).compactMap { $0 as? NSSegmentedControl }.first!
        let action = tree(start).compactMap { $0 as? NSButton }.first { $0.title == "Download & open Steam" }!
        var requested: [GameRunnerSetup.Mode] = []
        var cancellations = 0
        start.onStart = { requested.append($0) }
        start.onCancel = { cancellations += 1 }
        try render("welcome")
        precondition(!start.isHidden && choice.selectedSegment == 0)
        action.performClick(nil)
        precondition(requested == [.windows])
        start.showProgress("Downloading Windows support… 48%", fraction: 0.48, canCancel: true)
        try render("progress")
        action.performClick(nil)
        precondition(cancellations == 1 && requested.count == 1)
        start.finish(error: URLError(.cancelled))
        choice.selectedSegment = 1
        _ = choice.sendAction(choice.action, to: choice.target)
        action.performClick(nil)
        precondition(requested == [.windows, .mac])
        start.showProgress("Installing Steam for Mac…", fraction: nil, canCancel: false)
        precondition(!action.isEnabled)
        start.finish(error: GameRunnerNativeSteam.Failure.archive)
        try render("failure")
        precondition(action.isEnabled && action.title == "Retry download")
        window.close()
        print("Game Runner first launch controls passed.")
    }
}
