import Cocoa

@main struct GamePopupSetupChecks {
    static func main() throws {
        _ = NSApplication.shared; NSApp.setActivationPolicy(.accessory)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("netvista-popup-setup-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        var original = GameObject(name:"Quest journal",kind:.empty); original.screen = GameScreenElement(); original.screen?.text = "Quest journal\nFind the old forest gate."
        func show(_ controller:NSViewController)->NSWindow {
            let window = NSWindow(contentRect:NSRect(x:30,y:30,width:800,height:600),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
            window.isReleasedWhenClosed = false; window.contentViewController = controller; window.orderFront(nil); window.setContentSize(NSSize(width:800,height:600)); RunLoop.current.run(until:Date().addingTimeInterval(0.1)); window.layoutIfNeeded(); controller.view.layoutSubtreeIfNeeded(); return window
        }
        var accepted:GameObject?
        let setup = GamePopupSetupViewController(object:original) { accepted = $0 }
        let window = show(setup); setup.checkConfigure(open:"e",close:"space",visible:false)
        if let bitmap = setup.view.bitmapImageRepForCachingDisplay(in:setup.view.bounds) { setup.view.cacheDisplay(in:setup.view.bounds,to:bitmap); try bitmap.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("popup-controls.png")) }
        setup.checkApply(); precondition(!window.isVisible && accepted?.visible == false && original.rules.isEmpty)
        precondition(GamePopupControls.settings(for:accepted!) == GamePopupControlSettings(openKey:"e",closeKey:"space",startsVisible:false))
        let cancelled = GamePopupSetupViewController(object:original) { _ in preconditionFailure("Cancel committed the draft") }
        let cancelWindow = show(cancelled); cancelled.checkConfigure(open:"a",close:"d",visible:true); cancelled.checkCancel(); precondition(!cancelWindow.isVisible && original.rules.isEmpty)
        let invalid = GamePopupSetupViewController(object:original) { _ in preconditionFailure("Invalid keys committed") }
        let invalidWindow = show(invalid); invalid.checkConfigure(open:"e",close:"e",visible:false); invalid.checkApply(); precondition(invalidWindow.isVisible && !invalid.checkStatus.isEmpty); invalid.checkCancel()
        let rejected = GamePopupSetupViewController(object:original) { _ in throw GameProjectError.invalid("Expected parent rejection") }
        let rejectedWindow = show(rejected); rejected.checkApply(); precondition(rejectedWindow.isVisible && rejected.checkStatus == "Expected parent rejection"); rejected.checkCancel()
        var customised = accepted!; customised.rules[0].actions.append(GameAction(kind:.score))
        let guarded = GamePopupSetupViewController(object:customised) { _ in preconditionFailure("Custom rules overwritten") }
        let guardedWindow = show(guarded); guarded.checkApply(); precondition(guardedWindow.isVisible && guarded.checkStatus.contains("customised")); guarded.checkCancel()
        var closeRequested = false
        let external = GamePopupSetupViewController(object:original) { _ in }
        external.onClose = { closeRequested = true }
        let externalWindow = show(external); external.checkApply(); precondition(closeRequested); externalWindow.orderOut(nil)
        print("PASS: native popup form Apply/Cancel draft isolation, key validation, custom-node protection, parent rejection and close callback")
        print("POPUP_SETUP_SCREENSHOTS=\(output.path)")
    }
}
