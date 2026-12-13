import Foundation

@main struct GamePopupControlsChecks {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("netvista-popup-controls-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        for dimension in [GameDimension.twoD,.threeD] {
            var popup = GameObject(name:"Quest popup",kind:.empty); popup.screen = GameScreenElement()
            let custom = GameRule(event:.timer,interval:4,actions:[GameAction(kind:.score,value:2)])
            popup.rules = [custom]
            precondition(GamePopupControls.settings(for:popup) == nil)
            try GamePopupControls.configure(&popup)
            let first = popup
            precondition(popup.rules.count == 4 && popup.rules[0] == custom && !popup.visible)
            precondition(GamePopupControls.settings(for:popup) == GamePopupControlSettings(openKey:"e",closeKey:"space",startsVisible:false))
            try GamePopupControls.configure(&popup); precondition(popup == first,"Repeated setup must be idempotent")
            popup.rules[2].graph!.positions[1].x = 760
            let ids = popup.rules.map(\.id), actionIDs = popup.rules.flatMap { $0.actions.map(\.id) },positions = popup.rules.map { $0.graph?.positions }
            try GamePopupControls.configure(&popup,openKey:"up",closeKey:"down",startsVisible:true)
            precondition(popup.visible && popup.rules.map(\.id) == ids && popup.rules.flatMap { $0.actions.map(\.id) } == actionIDs)
            precondition(popup.rules.map { $0.graph?.positions } == positions,"Reconfiguration must keep the user's node positions")
            var state = GamePlayState(objects:[popup],dimension:dimension)
            state.step(keys:[],seconds:0.01); precondition(state.objects[0].visible)
            state.step(keys:["down"],seconds:0.01); precondition(!state.objects[0].visible)
            state.step(keys:["up"],seconds:0.01); precondition(state.objects[0].visible)
            state.step(keys:["down"],seconds:0.01); precondition(!state.objects[0].visible)
            state.objects[0].visible = true
            state.step(keys:["down"],seconds:0.01); precondition(state.objects[0].visible,"A held key must not refire a key-press event")
            state.step(keys:[],seconds:0.01); state.step(keys:["down"],seconds:0.01); precondition(!state.objects[0].visible)
            var project = GameProject.starter(dimension); project.objects = [popup]; GameLevelEditing.sync(&project)
            let url = root.appendingPathComponent(dimension.rawValue+".netvistagame"); try project.save(to:url)
            let reopened = try GameProject.open(url); precondition(reopened.objects == project.objects)
            let duplicate = GameLevelEditing.duplicateObjects([popup])[0]
            precondition(duplicate.id != popup.id && GamePopupControls.settings(for:duplicate) == GamePopupControls.settings(for:popup))
            state = GamePlayState(objects:[popup,duplicate],dimension:dimension)
            state.step(keys:[],seconds:0.01); state.step(keys:["down"],seconds:0.01)
            precondition(state.objects.allSatisfy { !$0.visible })
            state.step(keys:["up"],seconds:0.01); precondition(state.objects.allSatisfy(\.visible))
            print("PASS: \(dimension.rawValue) popup key edges, startup visibility, save/reopen, independent duplicate IDs and custom-rule preservation")
        }
        var popup = GameObject(name:"Popup",kind:.empty); popup.screen = GameScreenElement(); try GamePopupControls.configure(&popup)
        let original = popup
        var disabled = original; disabled.rules[1].enabled = false; disabled.rules[2].enabled = false
        try GamePopupControls.configure(&disabled,startsVisible:true,preserveEnabled:true)
        precondition(!disabled.rules[1].enabled && !disabled.rules[2].enabled && disabled.visible,"Visibility-only edits must not re-enable disabled key rules")
        try GamePopupControls.configure(&disabled,startsVisible:false)
        precondition(disabled.rules.allSatisfy(\.enabled),"Explicit popup setup should enable its managed controls")
        for (open,close) in [("e","e"),("escape","space"),("e","x")] {
            do { try GamePopupControls.configure(&popup,openKey:open,closeKey:close); preconditionFailure("Invalid keys accepted") } catch {}
            precondition(popup == original,"Rejected configuration must remain atomic")
        }
        var ordinary = GameObject(name:"Player",kind:.sprite)
        do { try GamePopupControls.configure(&ordinary); preconditionFailure("Non-screen object accepted") } catch {}
        var full = GameObject(name:"Full",kind:.empty); full.screen = GameScreenElement(); full.rules = (0..<62).map { _ in GameRule() }
        let fullBefore = full
        do { try GamePopupControls.configure(&full); preconditionFailure("Rule limit exceeded") } catch {}
        precondition(full == fullBefore)
        full.rules.removeLast(); try GamePopupControls.configure(&full); precondition(full.rules.count == 64)
        try GamePopupControls.configure(&full,openKey:"a",closeKey:"d",startsVisible:true); precondition(full.rules.count == 64)
        var custom = original; custom.rules[1].actions.append(GameAction(kind:.score,value:5))
        let beforeCustom = custom
        do { try GamePopupControls.configure(&custom); preconditionFailure("Custom tagged rules overwritten") } catch {}
        precondition(custom == beforeCustom)
        var disconnected = original; disconnected.rules[0].graph?.wires.removeAll()
        let beforeDisconnected = disconnected
        do { try GamePopupControls.configure(&disconnected); preconditionFailure("Custom graph overwritten") } catch {}
        precondition(disconnected == beforeDisconnected)
        var duplicate = original; var extra = duplicate.rules[0]; extra.id = UUID(); extra.actions[0].id = UUID(); extra.graph = .chain(extra); duplicate.rules.append(extra)
        let beforeDuplicate = duplicate
        do { try GamePopupControls.configure(&duplicate); preconditionFailure("Duplicate setup rules accepted") } catch {}
        precondition(duplicate == beforeDuplicate)
        var explicit = original
        for r in explicit.rules.indices { explicit.rules[r].actions[0].targetID = explicit.id; explicit.rules[r].graph = nil }
        try GamePopupControls.configure(&explicit); precondition(explicit.rules.allSatisfy { $0.graph == nil })
        print("PASS: atomic invalid-input/limit rejection, customised/duplicate rule protection, full-capacity updates and legacy ordered chains")
    }
}
