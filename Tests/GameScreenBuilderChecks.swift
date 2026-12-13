import Cocoa

@main struct GameScreenBuilderChecks {
    static func main() throws {
        _ = NSApplication.shared; NSApp.setActivationPolicy(.accessory)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("netvista-screen-builder-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        func show(_ controller:NSViewController,width:CGFloat = 1100,height:CGFloat = 680)->NSWindow {
            let window = NSWindow(contentRect:NSRect(x:30,y:30,width:width,height:height),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
            window.isReleasedWhenClosed = false; window.contentViewController = controller; window.orderFront(nil); window.setContentSize(NSSize(width:width,height:height)); window.layoutIfNeeded(); controller.view.layoutSubtreeIfNeeded(); return window
        }
        func capture(_ controller:NSViewController,_ name:String)throws {
            guard let bitmap = controller.view.bitmapImageRepForCachingDisplay(in:controller.view.bounds) else { preconditionFailure("Native screen designer did not render") }
            controller.view.cacheDisplay(in:controller.view.bounds,to:bitmap)
            try bitmap.representation(using:.png,properties:[:])!.write(to:root.appendingPathComponent(name+".png"))
        }
        var applied = 0
        let initial = GameProject.starter(.twoD)
        let builder = GameScreenBuilderViewController(project:initial) { project in
            precondition(project.objects.count == 2 && project.objects.allSatisfy { $0.screen != nil })
            precondition(project.objects.last!.screen!.text == "<script>not executed</script>\nHello!")
            try project.validate(); applied += 1
        }
        let window = show(builder)
        try capture(builder,"empty")
        builder.checkDraftAndApply(); precondition(applied == 1 && initial.objects.isEmpty,"Apply must isolate the original project value")
        window.orderOut(nil)
        let cancelled = GameScreenBuilderViewController(project:initial) { _ in preconditionFailure("Cancel must not commit screen drafts") }
        let cancelledWindow = show(cancelled); cancelled.checkCancel(); cancelledWindow.orderOut(nil)
        let rejected = GameScreenBuilderViewController(project:initial) { _ in throw GameProjectError.invalid("Expected atomic parent rejection") }
        let rejectedWindow = show(rejected); rejected.checkRejection(); precondition(rejected.checkStatus == "Expected atomic parent rejection" && rejectedWindow.isVisible); rejectedWindow.orderOut(nil)
        let dragging = GameScreenBuilderViewController(project:.starter(.threeD)) { _ in preconditionFailure("Dragging must not commit until Apply") }
        let dragWindow = show(dragging,width:1000,height:600); dragging.checkDrag(); try capture(dragging,"designer-small"); dragging.checkCancel(); dragWindow.orderOut(nil)
        var object = GameObject(name:"NPC",kind:.empty); var screen = GameScreenElement(); screen.text = "<script>literal only</script>"; screen.backgroundOpacity = 0.9; object.screen = screen
        let overlay = GamePresentationOverlay(frame:NSRect(x:0,y:0,width:800,height:450))
        overlay.update(objects:[object],dialogues:[object.id:GameDialogueState(text:"Hello from a timed trigger",expiresAt:4)])
        precondition(overlay.hitTest(NSPoint(x:80,y:80)) == nil,"Screen UI must not eat viewport/WASD clicks")
        precondition(overlay.accessibilityLabel()?.contains("<script>literal only</script>") == true)
        precondition(overlay.accessibilityLabel()?.contains("NPC: Hello") == true)
        overlay.update(objects:[object],destroyed:[object.id]); precondition(overlay.accessibilityLabel() == "")
        let text = GameText("message",limit:1000) { value in precondition(value.count == 1000) }; text.stringValue = String(repeating:"a",count:1500); text.controlTextDidEndEditing(Notification(name:NSControl.textDidEndEditingNotification))
        var acceptedMessage = "Hello"
        let required = GameText("Hello",limit:1000,allowEmpty:false) { acceptedMessage = $0 }
        required.stringValue = " \n "; required.controlTextDidEndEditing(Notification(name:NSControl.textDidEndEditingNotification))
        precondition(required.stringValue == "Hello" && acceptedMessage == "Hello","Clearing dialogue must not make the project unsaveable")
        required.stringValue = "Goodbye"; required.controlTextDidEndEditing(Notification(name:NSControl.textDidEndEditingNotification)); precondition(acceptedMessage == "Goodbye")
        print("PASS: native screen designer isolated draft/apply/cancel, rejected-commit recovery, layer order and undo/redo")
        print("PASS: real normalized mouse dragging, one-gesture undo, 1000×600 responsive layout and literal text")
        print("PASS: pointer-transparent overlay, dialogue speaker labels, destroyed cleanup and extended dialogue text controls")
        print("SCREEN_BUILDER_SCREENSHOTS=\(root.path)")
    }
}
