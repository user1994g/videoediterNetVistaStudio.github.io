import Foundation

@main struct GameDialogueRecipeChecks {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("netvista-dialogue-recipes-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        func actor(_ rule:GameRule)->GameObject { var object=GameObject(name:"Guide",kind:.empty);object.rules=[rule];return object }
        func advance(_ state:inout GamePlayState,frames:Int) { for _ in 0..<frames { state.step(keys:[],seconds:0.05) } }

        let delayed = try GameDialogueRecipe.rule(text:"  Wait for the door. \n",duration:0.1,trigger:.afterDelay,delay:0.2)
        precondition(delayed.event == .once && delayed.interval == 0.2 && delayed.actions[0].text == "Wait for the door.")
        let guide = actor(delayed)
        var state = GamePlayState(objects:[guide]);advance(&state,frames:3)
        precondition(state.dialogues.isEmpty)
        state.step(keys:[],seconds:0.05)
        precondition(state.dialogues[guide.id]?.text == "Wait for the door." && abs(state.dialogues[guide.id]!.expiresAt-0.3)<1e-8)
        advance(&state,frames:8);precondition(state.dialogues.isEmpty)
        advance(&state,frames:20);precondition(state.dialogues.isEmpty,"Once dialogue must not refresh after expiring")
        print("PASS: delay fires at the exact threshold, trims text, expires and never repeats")

        let repeating = actor(try GameDialogueRecipe.rule(text:"The bell rings.",duration:0.1,trigger:.repeating,delay:0.25))
        state = GamePlayState(objects:[repeating]);advance(&state,frames:4);precondition(state.dialogues.isEmpty)
        state.step(keys:[],seconds:0.05);precondition(state.dialogues[repeating.id]?.text == "The bell rings.")
        advance(&state,frames:3);precondition(state.dialogues.isEmpty)
        // Binary floating-point can place a recurring floor-based timer just
        // before its deadline; it must fire no later than the following frame.
        advance(&state,frames:3);precondition(state.dialogues[repeating.id] != nil,"Timer recipe should speak again at its next interval")
        let start = actor(try GameDialogueRecipe.rule(text:"Level starts.",duration:0.1,trigger:.start))
        state = GamePlayState(objects:[start]);state.step(keys:[],seconds:0)
        precondition(state.dialogues[start.id]?.text == "Level starts.")
        advance(&state,frames:8);precondition(state.dialogues.isEmpty)
        print("PASS: repeating and level-start dialogue recipes use ordinary timer/start events")

        var player = GameObject(name:"Player",kind:.block,x:3)
        let area = actor(try GameDialogueRecipe.rule(text:"You entered the forest.",duration:0.1,trigger:.contact,otherID:player.id))
        state = GamePlayState(objects:[area,player]);state.step(keys:[],seconds:0.05);precondition(state.dialogues.isEmpty)
        state.objects[1].x=0;state.step(keys:[],seconds:0.05);precondition(state.dialogues[area.id] != nil)
        advance(&state,frames:5);precondition(state.dialogues.isEmpty,"Standing in an area must not keep refreshing its line")
        state.objects[1].x=3;state.step(keys:[],seconds:0.05)
        state.objects[1].x=0;state.step(keys:[],seconds:0.05);precondition(state.dialogues[area.id] != nil)
        print("PASS: entering an area speaks once per visit and leaving/re-entering triggers again")

        let progressRule = try GameDialogueRecipe.rule(text:"You found all the keys.",duration:0.1,trigger:.progress,variable:" keys ",threshold:3)
        let progress = actor(progressRule), token="dialogue_"+progressRule.id.uuidString
        precondition(progressRule.event == .update && progressRule.actions[0].text == "keys")
        try progressRule.graph!.validate(rule:progressRule)
        state = GamePlayState(objects:[progress]);state.variables["keys"]=2;advance(&state,frames:5);precondition(state.dialogues.isEmpty)
        state.variables["keys"]=3;state.step(keys:[],seconds:0.05)
        precondition(state.dialogues[progress.id]?.text == "You found all the keys." && state.variables[token] == 1)
        advance(&state,frames:10);precondition(state.dialogues.isEmpty,"A sustained threshold must not refresh a progress line")
        state.variables["keys"]=0;advance(&state,frames:2);state.variables["keys"]=10;advance(&state,frames:2)
        precondition(state.dialogues.isEmpty,"A completed progress line must remain latched after progress changes")
        print("PASS: progress threshold speaks once, with no every-frame refresh or repeated threshold retrigger")

        for dimension in [GameDimension.twoD,.threeD] {
            var project = GameProject.starter(dimension);project.objects=[progress];GameLevelEditing.sync(&project)
            let first=project.activeSceneID!, nextID=try GameLevelEditing.duplicate(in:&project,id:first)
            let duplicate=project.objects[0], newToken="dialogue_"+duplicate.rules[0].id.uuidString
            precondition(newToken != token)
            precondition(duplicate.rules[0].actions.filter { $0.kind == .ifVariable || $0.kind == .setVariable }.map(\.text).contains(newToken))
            precondition(!duplicate.rules[0].actions.contains { $0.text == token },"Duplicated events must not share private progress latches")
            var transition=GamePlayState(objects:[progress],dimension:dimension)
            transition.variables["keys"]=3;transition.step(keys:[],seconds:0.05)
            precondition(transition.variables[token] == 1)
            transition.requestedSceneID=nextID
            precondition(transition.consumeSceneRequest(levels:project.scenes!))
            precondition(transition.dialogues.isEmpty && transition.variables[token] == 1 && transition.variables["keys"] == 3)
            transition.step(keys:[],seconds:0.05)
            precondition(transition.dialogues[duplicate.id] != nil && transition.variables[newToken] == 1,"A duplicate level must speak independently even with original progress latched")
            let path=root.appendingPathComponent(dimension.rawValue+".netvistagame")
            try project.save(to:path);let loaded=try GameProject.open(path);precondition(loaded == project)
            var fresh=GamePlayState(objects:loaded.objects,dimension:dimension)
            precondition(fresh.dialogues.isEmpty && fresh.variables.isEmpty,"Saved projects contain authored nodes, not live dialogue/progress state")
            fresh.variables["keys"]=3;fresh.step(keys:[],seconds:0.05);precondition(fresh.dialogues[duplicate.id] != nil)
        }
        print("PASS: 2D/3D saving, new Play reset, level transitions and independent duplicate progress gates")

        func reject(_ make:()throws->GameRule) {
            do { _=try make();preconditionFailure("Invalid dialogue recipe accepted") } catch {}
        }
        reject { try GameDialogueRecipe.rule(text:"  ",duration:1,trigger:.start) }
        reject { try GameDialogueRecipe.rule(text:String(repeating:"x",count:1001),duration:1,trigger:.start) }
        for duration in [0.0,-1,Double.nan,Double.infinity,3601] { reject { try GameDialogueRecipe.rule(text:"Hi",duration:duration,trigger:.start) } }
        for delay in [0.0,-1,Double.nan,Double.infinity,3601] { reject { try GameDialogueRecipe.rule(text:"Hi",duration:1,trigger:.afterDelay,delay:delay) } }
        reject { try GameDialogueRecipe.rule(text:"Hi",duration:1,trigger:.contact) }
        reject { try GameDialogueRecipe.rule(text:"Hi",duration:1,trigger:.progress,variable:"  ") }
        reject { try GameDialogueRecipe.rule(text:"Hi",duration:1,trigger:.progress,variable:String(repeating:"a",count:129)) }
        reject { try GameDialogueRecipe.rule(text:"Hi",duration:1,trigger:.progress,threshold:.nan) }
        reject { try GameDialogueRecipe.rule(text:"Hi",duration:1,trigger:.progress,threshold:10001) }
        let maximal=try GameDialogueRecipe.rule(text:String(repeating:"x",count:1000),duration:3600,trigger:.afterDelay,delay:3600)
        player.rules=[maximal];var valid=GameProject.starter(.twoD);valid.objects=[player];try valid.validate()
        print("PASS: invalid/oversized text, durations, trigger timing, targets and progress values rejected")
    }
}
