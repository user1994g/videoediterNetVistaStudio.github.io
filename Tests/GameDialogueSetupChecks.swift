import Cocoa

@main struct GameDialogueSetupChecks {
    static func main() throws {
        _ = NSApplication.shared; NSApp.setActivationPolicy(.accessory)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("netvista-dialogue-setup-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        let owner = GameObject(name:"Guide",kind:.empty),player = GameObject(name:"Player",kind:.sprite),logic = GameObject(name:"Logic",kind:.empty)
        func show(_ controller:NSViewController)->NSWindow {
            let window = NSWindow(contentRect:NSRect(x:30,y:30,width:800,height:650),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
            window.isReleasedWhenClosed = false; window.contentViewController = controller; window.orderFront(nil); window.setContentSize(NSSize(width:800,height:650)); window.layoutIfNeeded(); controller.view.layoutSubtreeIfNeeded(); return window
        }
        var applied = 0
        for choice in GameDialogueTrigger.allCases {
            let form = GameDialogueSetupViewController(owner:owner,objects:[owner,player,logic]) { rule in
                let say = rule.actions.first(where:{ $0.kind == .dialogue })!
                precondition(say.text == "<b>Literal dialogue</b>\nSecond line" && say.value == 2.5)
                switch choice {
                case .start: precondition(rule.event == .start)
                case .afterDelay: precondition(rule.event == .once && rule.interval == 1.5)
                case .repeating: precondition(rule.event == .timer && rule.interval == 1.5)
                case .contact: precondition(rule.event == .touch && rule.otherID == player.id)
                case .progress: precondition(rule.actions.contains(where:{ $0.kind == .ifVariable && $0.text == "quests" && $0.value == 3 }))
                }
                applied += 1
            }
            let window = show(form); form.checkTrigger(choice); window.layoutIfNeeded(); form.view.layoutSubtreeIfNeeded()
            if let bitmap = form.view.bitmapImageRepForCachingDisplay(in:form.view.bounds) { form.view.cacheDisplay(in:form.view.bounds,to:bitmap); try bitmap.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(String(applied)+".png")) }
            form.checkApply(); precondition(!window.isVisible,"A successful commit must close the sheet"); window.orderOut(nil)
        }
        precondition(applied == GameDialogueTrigger.allCases.count)
        let invalid = GameDialogueSetupViewController(owner:owner,objects:[owner]) { _ in preconditionFailure("Invalid fields must not commit") }
        let invalidWindow = show(invalid); invalid.checkInvalid(); precondition(invalidWindow.isVisible); invalid.checkInvalidContact(); precondition(invalidWindow.isVisible); invalid.checkCancel()
        let cancelled = GameDialogueSetupViewController(owner:nil,objects:[]) { _ in preconditionFailure("Cancel must not commit") }
        let cancelledWindow = show(cancelled); cancelled.checkCancel(); precondition(!cancelledWindow.isVisible)
        let rejected = GameDialogueSetupViewController(owner:owner,objects:[owner,player]) { _ in throw GameProjectError.invalid("Expected parent rejection") }
        let rejectedWindow = show(rejected); rejected.checkApply(); precondition(rejected.checkStatus == "Expected parent rejection" && rejectedWindow.isVisible); rejected.checkCancel()
        var hiddenApplied = false
        let hidden = GameDialogueSetupViewController(owner:owner,objects:[]) { rule in precondition(rule.event == .start); hiddenApplied = true }
        let hiddenWindow = show(hidden); hidden.checkHiddenInputs(); precondition(hiddenApplied && !hiddenWindow.isVisible,"Inactive trigger fields must not block a valid active trigger")
        print("PASS: native dialogue setup form, all five trigger layouts, multiline literal text and validated recipe commit")
        print("PASS: empty message/contact rejection, isolated Cancel, parent-commit rejection recovery and sheet close")
        print("DIALOGUE_SETUP_SCREENSHOTS=\(output.path)")
    }
}
