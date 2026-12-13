import Cocoa

@main struct GameCheckupPanelChecks {
    static func main() throws {
        _ = NSApplication.shared; NSApp.setActivationPolicy(.accessory)
        var project = GameProject.starter(.twoD)
        var speaker = GameObject(name:"Bell",kind:.empty); speaker.speaker = GameSpeaker()
        project.objects = [speaker]; GameLevelEditing.sync(&project)
        let initial = project
        var located:GameCheckupIssue?
        var closed = false
        let panel = GameCheckupPanelViewController(project:project,scriptsReady:false) { issue in
            precondition(closed,"Dismiss the checkup before returning focus to the editor")
            located = issue
        }
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:800,height:500),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentViewController = panel
        panel.onClose = { closed = true; window.orderOut(nil) }
        window.orderFront(nil); window.setContentSize(NSSize(width:800,height:500)); window.layoutIfNeeded()
        panel.view.layoutSubtreeIfNeeded()
        let deadline = Date().addingTimeInterval(3)
        while !panel.checkIsReady,Date() < deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.01)) }
        precondition(panel.checkIssueCount == 1 && panel.checkCanLocate)
        panel.checkFilter(1)
        precondition(panel.checkIssueCount == 0 && !panel.checkCanLocate && panel.checkDetailTitle == "No findings in this filter")
        panel.checkFilter(2)
        precondition(panel.checkIssueCount == 1 && panel.checkDetailTitle == "Speaker has no audio file")
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("netvista-checkup-"+UUID().uuidString+".png")
        if let bitmap = panel.view.bitmapImageRepForCachingDisplay(in:panel.view.bounds) {
            panel.view.cacheDisplay(in:panel.view.bounds,to:bitmap)
            try bitmap.representation(using:.png,properties:[:])?.write(to:output)
        }
        panel.checkLocate()
        precondition(located?.sceneID == project.activeSceneID && located?.objectID == speaker.id && !window.isVisible && initial == project)
        print("PASS: native checkup panel filter, details, close-before-locate, and object/level selection callback")
        print("CHECKUP_SCREENSHOT=\(output.path)")
    }
}
