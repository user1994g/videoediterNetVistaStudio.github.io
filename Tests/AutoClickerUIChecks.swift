import Cocoa

@main struct AutoClickerUIChecks {
    static func main() throws {
        _ = NSApplication.shared
        let controller = AutoClickerViewController(); controller.showsStudioHome = true
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:820,height:620),styleMask:[.titled,.resizable],backing:.buffered,defer:false)
        window.contentViewController = controller
        try controller.checkConfigurationControls()
        var homeOpened = 0
        controller.onShowStudioHome = { homeOpened += 1 }
        func allButtons(_ view: NSView) -> [NSButton] {
            let own = (view as? NSButton).map { [$0] } ?? []
            return own + view.subviews.flatMap { allButtons($0) }
        }
        let home = allButtons(controller.view).first { $0.title == "Studio Home" }
        precondition(home != nil && home?.isHidden == false, "Integrated utility must keep Studio Home accessible")
        home?.performClick(nil)
        precondition(homeOpened == 1, "Studio Home must route within the existing app")
        for (width,height) in [(820,620),(820,650),(920,830),(1200,900)] {
            window.setContentSize(NSSize(width:width,height:height)); window.layoutIfNeeded(); controller.view.layoutSubtreeIfNeeded()
            RunLoop.current.run(until:Date().addingTimeInterval(0.1))
            controller.checkFixedControls(macro:false); controller.checkFixedControls(macro:true)
            print("PASS: fixed Start/Stop/status, inset settings and distinct modes at \(width)×\(height); no automation started")
        }
    }
}
