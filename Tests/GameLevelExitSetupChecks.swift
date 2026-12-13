import Cocoa

@main struct GameLevelExitSetupChecks {
    static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        var project = GameProject.starter(.twoD)
        GameLevelEditing.sync(&project)
        let origin = project.activeSceneID!
        let destination = try GameLevelEditing.add(to: &project, name: "Destination")
        try GameLevelEditing.switchLevel(in: &project, to: origin)
        var player = GameObject(name: "Player", kind: .block); try GamePlayerSetup.configure(&player)
        project.objects = [player]
        GameLevelEditing.sync(&project)
        let untouched = project
        var applied: GameProject?, dismissals = 0
        let controller = GameLevelExitSetupViewController(project: project, object: player) { draft, id in
            precondition(GameLevelExit.settings(for: draft.objects.first(where: { $0.id == id })!)?.destinationID == destination)
            precondition(draft.objects.count == 2, "Selected player should not be reused as the default marker")
            applied = draft
        }
        controller.onClose = { dismissals += 1 }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 570), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 800, height: 570)); window.layoutIfNeeded(); controller.view.layoutSubtreeIfNeeded()
        controller.checkApply(minimum: "not a number")
        precondition(applied == nil && dismissals == 0 && controller.checkStatus.contains("Minimum score"))
        controller.checkApply(minimum: "3")
        precondition(applied?.objects[1].rules[0].event == .update && dismissals == 1 && project == untouched)
        controller.checkCancel(); precondition(dismissals == 2 && project == untouched)
        let rejected = GameLevelExitSetupViewController(project: project, object: nil) { _, _ in throw GameProjectError.invalid("Destination changed") }
        rejected.onClose = { preconditionFailure("Rejected commit must leave setup open") }
        _ = rejected.view
        rejected.checkApply(); precondition(rejected.checkStatus == "Destination changed")
        let empty = GameLevelExitSetupViewController(project: .starter(.twoD), object: nil) { _, _ in preconditionFailure("Incomplete setup must not commit") }
        _ = empty.view
        empty.checkApply(); precondition(empty.checkStatus.contains("player") && empty.checkStatus.contains("another level"))
        window.orderOut(nil)
        print("PASS: native level-exit form, valid Apply, invalid score, missing levels/player, Cancel and rejected parent commit")
    }
}
