import Cocoa

@main struct GameSceneToolsUIChecks {
    static func main() throws {
        _ = NSApplication.shared; NSApp.setActivationPolicy(.accessory)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("netvista-scene-tools-ui-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        func show(_ controller:NSViewController,width:Int,height:Int)->NSWindow {
            let window = NSWindow(contentRect:NSRect(x:20,y:20,width:width,height:height),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
            window.isReleasedWhenClosed = false; window.contentViewController = controller; window.orderFront(nil)
            window.setContentSize(NSSize(width:width,height:height)); window.layoutIfNeeded(); controller.view.layoutSubtreeIfNeeded()
            precondition(controller.view.bounds.width >= Double(width)-1 && controller.view.bounds.height >= Double(height)-1,"A tool must not collapse to its fitting size")
            return window
        }
        func capture(_ controller:NSViewController,_ name:String)throws {
            if let bitmap = controller.view.bitmapImageRepForCachingDisplay(in:controller.view.bounds) {
                controller.view.cacheDisplay(in:controller.view.bounds,to:bitmap)
                if let data = bitmap.representation(using:.png,properties:[:]) { try data.write(to:directory.appendingPathComponent(name+".png")) }
            }
        }
        var sprites = 0
        let studio = GameSpriteLibraryViewController(dimension:.twoD) { asset,object in
            precondition(!asset.data.isEmpty && object.name == "Painted fixture")
            var game = GameProject.starter(.twoD); game.assets = [asset]; game.objects = [object]; try game.validate(); sprites += 1
        }
        let window = show(studio,width:860,height:650)
        try capture(studio,"sprite-library")
        studio.checkPixelPainting(); precondition(sprites == 0,"Draft edits must not commit")
        try capture(studio,"sprite-paint")
        studio.checkApply(); precondition(sprites == 1)
        window.orderOut(nil)
        let rejected = GameSpriteLibraryViewController(dimension:.threeD) { _,_ in throw GameProjectError.invalid("Expected commit rejection") }
        let rejectedWindow = show(rejected,width:860,height:650)
        rejected.checkApply(); precondition(rejected.checkStatus == "Expected commit rejection" && rejectedWindow.isVisible)
        rejected.checkCancel(); precondition(sprites == 1)
        let preview = GameSpriteLibraryViewController(dimension:.threeD) { _,_ in preconditionFailure("A preview/cancel must not commit") }
        let previewWindow = show(preview,width:860,height:650)
        preview.checkFramePreview(); preview.checkCancel(); previewWindow.orderOut(nil)
        let drawing3D = GameSpriteLibraryViewController(dimension:.threeD) { _,object in
            precondition(abs(object.y-object.size*object.scaleY/2 - (-0.5)) < 0.000001,"Custom 3D drawings must also stand on the floor")
            sprites += 1
        }
        let drawingWindow = show(drawing3D,width:860,height:650); drawing3D.checkPixelPainting(); drawing3D.checkApply(); drawingWindow.orderOut(nil)
        precondition(sprites == 2)
        var scenes = 0
        let manager = GameLevelManagerViewController(project:.starter(.threeD)) { project in
            precondition(project.scenes!.count == 3 && project.scenes!.last!.name == "Second level copy")
            try project.validate(); scenes += 1
        }
        let managerWindow = show(manager,width:820,height:540)
        try capture(manager,"level-manager")
        try manager.checkLevelDraft(); precondition(scenes == 1)
        managerWindow.orderOut(nil)
        let cancelled = GameLevelManagerViewController(project:.starter(.twoD)) { _ in scenes += 1 }
        let cancelledWindow = show(cancelled,width:820,height:540); cancelled.checkCancel(); precondition(scenes == 1); cancelledWindow.orderOut(nil)
        let pending = GameLevelManagerViewController(project:.starter(.twoD)) { _ in preconditionFailure("Name drafts must remain isolated until Apply") }
        let pendingWindow = show(pending,width:820,height:540); try pending.checkPendingLevelNames(); pending.checkCancel(); pendingWindow.orderOut(nil)
        print("PASS: real mouse pixel painting, continuous stroke/eraser/undo/redo, isolated sprite draft and failed-commit recovery")
        print("PASS: runtime-sized animated frame preview, bounded undo, 3D sprite placement and no preview commits")
        print("PASS: scene manager pending-name preservation, invalid-name recovery, add/duplicate/apply and isolated cancel")
        print("SCENE_TOOLS_SCREENSHOTS=\(directory.path)")
    }
}
