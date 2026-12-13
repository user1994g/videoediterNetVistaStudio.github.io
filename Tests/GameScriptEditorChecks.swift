import Cocoa

@main struct GameScriptEditorChecks {
    static func main() throws {
        _ = NSApplication.shared
        var saved: [GameScript] = [], builds = 0
        let controller = GameScriptEditorViewController(script:GameScript(),onSave:{ saved.append($0) },onBuildEnabled:{ _,completion in builds += 1; completion(.success(())) })
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1020,height:720),styleMask:[.titled,.resizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentViewController = controller
        try controller.checkDraftUI()
        precondition(saved.count == 1 && builds == 0,"Editing/saving must not execute or authorize code")
        for size in [NSSize(width:940,height:650),NSSize(width:1200,height:800)] {
            window.setContentSize(size); window.layoutIfNeeded(); controller.view.layoutSubtreeIfNeeded()
            precondition(!controller.view.hasAmbiguousLayout)
        }
        window.orderOut(nil)
        print("PASS: native C++ editor, source saving without enabling and two layout sizes")
    }
}
