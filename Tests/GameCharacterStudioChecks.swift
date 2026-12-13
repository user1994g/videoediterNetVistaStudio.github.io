import Cocoa

@main struct GameCharacterStudioChecks {
    static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("netvista-character-studio-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var commits = 0
        let studio = GameCharacterStudioViewController(mesh: nil, rig: nil, settings: nil, texture: nil) { mesh, rig, settings, texture in
            precondition(!mesh.positions.isEmpty && settings != nil && texture != nil)
            try rig.validate(); commits += 1
        }
        func window(_ controller: NSViewController) -> NSWindow {
            let window = NSWindow(contentRect: NSRect(x: 30, y: 30, width: 1080, height: 740), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentViewController = controller; window.orderFront(nil)
            return window
        }
        let editorWindow = window(studio)
        try studio.checkStudioWorkflow()
        precondition(commits == 0, "Editing a draft must not mutate the game")
        for width in [950, 1200] {
            for page in 0...2 { try studio.checkLayoutAndSnapshot(pageIndex: page, width: width, height: width == 950 ? 650 : 800, directory: output) }
        }
        studio.checkCommitDraft(); precondition(commits == 1)
        editorWindow.orderOut(nil)

        let generated = try GameCharacterBuilder.build(settings: GameCharacterSettings())
        let imported = GameCharacterStudioViewController(mesh: generated.mesh, rig: generated.rig, settings: nil, texture: nil) { _, _, _, _ in commits += 1 }
        let importedWindow = window(imported)
        imported.checkImportedDraft(); precondition(commits == 1, "Cancel must not commit imported model edits")
        importedWindow.orderOut(nil)

        let failing = GameCharacterStudioViewController(mesh: nil, rig: nil, settings: nil, texture: nil) { _, _, _, _ in throw GameProjectError.invalid("Expected commit rejection") }
        let failureWindow = window(failing)
        failing.checkCommitDraft()
        precondition(failing.checkErrorMessage == "Expected commit rejection" && failureWindow.isVisible, "Rejected commits must leave the draft open")
        failing.checkCancelDraft(); failureWindow.orderOut(nil)
        print("PASS: minimum and large layouts, isolated draft/cancel, successful apply and rejected-commit recovery")
        print("CHARACTER_STUDIO_SCREENSHOTS=\(output.path)")
    }
}
