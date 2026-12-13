import Foundation

@main struct GamePresentationChecks {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("netvista-presentation-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let sound = GameAsset(path:"audio/door.wav",data:Data([82,73,70,70,0,0,0,0,87,65,86,69]))
        for dimension in [GameDimension.twoD,.threeD] {
            var hud = GameObject(name:"Quest text",kind:.empty)
            hud.screen = GameScreenElement(text:"Find the gate",x:0.1,y:0.1,width:0.7,height:0.15,fontSize:24,textColour:"#EEEEFF",backgroundColour:"#102030",backgroundOpacity:0.8)
            var speaker = GameObject(name:"Door speaker",kind:.empty,x:4,y:2)
            speaker.speaker = GameSpeaker(assetID:sound.id,volume:0.75,radius:9,loop:false,autoplay:true,spatial:true)
            var npc = GameObject(name:"Guide",kind:.block)
            npc.rules = [GameRule(event:.once,interval:1,actions:[GameAction(kind:.dialogue,value:3,text:"Welcome to the valley."),GameAction(kind:.playSound,targetID:speaker.id)])]
            var project = GameProject.starter(dimension); project.assets = [sound]; project.objects = [hud,speaker,npc]
            GameLevelEditing.sync(&project); try project.validate()
            let url = root.appendingPathComponent(dimension.rawValue+".netvistagame")
            try project.save(to:url); let restored = try GameProject.open(url)
            precondition(restored == project && restored.version == 7)
            let copyID = try GameLevelEditing.duplicate(in:&project,id:project.activeSceneID!)
            precondition(project.activeSceneID == copyID && project.objects[0].screen == hud.screen && project.objects[1].speaker == speaker.speaker)
            precondition(project.objects[2].rules[0].actions[1].targetID == project.objects[1].id,"Duplicated levels must remap speaker targets")
            print("PASS: \(dimension.rawValue) native HUD/speaker/dialogue save/reopen and independent level duplication")
        }

        var old = GameProject.starter(.twoD); old.objects = [GameObject(name:"Old actor",kind:.block)]
        var json = try JSONSerialization.jsonObject(with:JSONEncoder().encode(old)) as! [String:Any]; json["version"] = 6
        let oldURL = root.appendingPathComponent("old.netvistagame"); try JSONSerialization.data(withJSONObject:json).write(to:oldURL)
        let migrated = try GameProject.open(oldURL)
        precondition(migrated.version == 7 && migrated.objects == old.objects && migrated.objects[0].screen == nil && migrated.objects[0].speaker == nil)
        print("PASS: version-six saves migrate without changing old scene objects")

        var base = GameProject.starter(.twoD)
        var text = GameObject(name:"Text",kind:.empty); text.screen = GameScreenElement()
        var emitter = GameObject(name:"Speaker",kind:.empty); emitter.speaker = GameSpeaker(assetID:sound.id)
        base.assets = [sound]; base.objects = [text,emitter]; try base.validate()
        func reject(_ change: (inout GameProject)->Void) throws {
            var invalid = base; change(&invalid)
            do { try invalid.validate(); preconditionFailure("Invalid presentation data accepted") } catch {}
        }
        try reject { $0.objects[0].screen!.x = -0.01 }
        try reject { $0.objects[0].screen!.x = 0.9 }
        try reject { $0.objects[0].screen!.width = .nan }
        try reject { $0.objects[0].screen!.fontSize = 0 }
        try reject { $0.objects[0].screen!.textColour = "red<script>" }
        try reject { $0.objects[0].screen!.text = String(repeating:"a",count:2001) }
        try reject { $0.objects[0].kind = .sprite }
        try reject { $0.objects[0].solid = true }
        try reject { $0.objects[0].speaker = GameSpeaker() }
        try reject { $0.objects[1].speaker!.assetID = UUID() }
        try reject { $0.objects[1].speaker!.volume = 1.1 }
        try reject { $0.objects[1].speaker!.radius = 0 }
        try reject { $0.assets[0].path = "audio/not-a-sound.png" }
        try reject { $0.assets[0].data = Data() }
        try reject { $0.objects[1].speaker = GameSpeaker(autoplay:true) }
        try reject { $0.objects[0].rules = [GameRule(actions:[GameAction(kind:.playSound)])] }
        try reject { $0.objects[1].speaker!.assetID = nil; $0.objects[1].rules = [GameRule(actions:[GameAction(kind:.playSound)])] }
        try reject { $0.objects[0].rules = [GameRule(actions:[GameAction(kind:.dialogue,value:0,text:"No duration")])] }
        try reject { $0.objects[0].rules = [GameRule(actions:[GameAction(kind:.dialogue,value:1,text:"   ")])] }
        try reject { $0.objects[0].rules = [GameRule(actions:[GameAction(kind:.dialogue,value:1,text:String(repeating:"a",count:1001))])] }
        var longText = base; longText.objects[0].rules = [GameRule(actions:[GameAction(kind:.dialogue,value:1,text:String(repeating:"a",count:700))])]; try longText.validate()
        print("PASS: bounded screen layout/text/colours, speaker assets/volume/range, exclusive components and action target validation")

        var guide = GameObject(name:"Guide",kind:.block)
        guide.rules = [GameRule(event:.once,interval:0.2,actions:[GameAction(kind:.score,value:1),GameAction(kind:.dialogue,value:0.3,text:"Hello!")])]
        var state = GamePlayState(objects:[guide])
        for _ in 0..<3 { state.step(keys:[],seconds:0.05) }
        precondition(state.score == 0 && state.dialogues.isEmpty)
        state.step(keys:[],seconds:0.05)
        precondition(state.score == 1 && state.dialogues[guide.id]?.text == "Hello!" && abs(state.dialogues[guide.id]!.expiresAt-0.5) < 1e-8)
        for _ in 0..<20 { state.step(keys:[],seconds:0.05) }
        precondition(state.score == 1 && state.dialogues.isEmpty,"Timed dialogue must expire and once must never repeat")
        state = GamePlayState(objects:[guide]); state.objects[0].rules[0].enabled = false
        for _ in 0..<10 { state.step(keys:[],seconds:0.05) }
        state.objects[0].rules[0].enabled = true; state.step(keys:[],seconds:0)
        precondition(state.score == 1,"Enabling a once rule late fires once, not never")
        state.dismissDialogue(guide.id); precondition(state.dialogues.isEmpty)
        print("PASS: exact once timing, late enabling, dialogue expiry and dismissal")

        var player = GameObject(name:"Player",kind:.block,x:3)
        var area = GameObject(name:"Greeting area",kind:.empty)
        area.rules = [GameRule(event:.touch,otherID:player.id,actions:[GameAction(kind:.score,value:1),GameAction(kind:.dialogue,value:0.1,text:"You entered the village.")])]
        state = GamePlayState(objects:[area,player]); state.step(keys:[],seconds:0.05); precondition(state.score == 0)
        state.objects[1].x = 0; state.step(keys:[],seconds:0.05)
        precondition(state.score == 1 && state.dialogues[area.id] != nil)
        for _ in 0..<10 { state.step(keys:[],seconds:0.05) }; precondition(state.score == 1 && state.dialogues.isEmpty)
        state.objects[1].x = 3; state.step(keys:[],seconds:0.05)
        state.objects[1].x = 0; state.step(keys:[],seconds:0.05)
        precondition(state.score == 2 && state.dialogues[area.id] != nil,"Region entry should fire again after leaving and returning")
        print("PASS: area-entry dialogue fires once per visit, not every touching frame")

        emitter.speaker!.autoplay = true
        emitter.rules = [GameRule(event:.keyPressed,key:"e",actions:[GameAction(kind:.playSound)]),GameRule(event:.keyPressed,key:"space",actions:[GameAction(kind:.stopSound)])]
        state = GamePlayState(objects:[emitter]); state.step(keys:[],seconds:0.05)
        precondition(state.sounds[emitter.id] == GameSoundPlayback(generation:1,playing:true))
        state.step(keys:["e"],seconds:0.05); precondition(state.sounds[emitter.id]!.generation == 1)
        state.completeSound(emitter.id,generation:1); precondition(state.sounds[emitter.id]?.playing == false)
        state.step(keys:[],seconds:0.05); state.step(keys:["e"],seconds:0.05)
        precondition(state.sounds[emitter.id] == GameSoundPlayback(generation:2,playing:true))
        state.completeSound(emitter.id,generation:1); precondition(state.sounds[emitter.id]?.playing == true,"Stale completion cannot stop a new playback")
        state.step(keys:["space"],seconds:0.05); precondition(state.sounds[emitter.id]?.playing == false)
        state.step(keys:["e"],seconds:0.05); precondition(state.sounds[emitter.id] == GameSoundPlayback(generation:3,playing:true))
        state.objects[0].rules = [GameRule(event:.update,actions:[GameAction(kind:.dialogue,value:1,text:"Gone soon"),GameAction(kind:.destroy)])]
        state.step(keys:[],seconds:0.05); precondition(state.sounds.isEmpty && state.dialogues.isEmpty)
        state = GamePlayState(objects:[emitter]); state.step(keys:[],seconds:0.05)
        precondition(state.sounds[emitter.id]?.generation == 1,"A new Play session starts fresh")
        state.requestedSceneID = UUID(); let next = GameLevel(id:state.requestedSceneID!,name:"Next",objects:[guide])
        precondition(state.consumeSceneRequest(levels:[next]) && state.sounds.isEmpty && state.dialogues.isEmpty)
        state.step(keys:[],seconds:0.05); precondition(state.elapsed == 0.05 && state.score == 0)
        print("PASS: autoplay, idempotent play, completion/retrigger generations, stop, destroyed cleanup and scene/session reset")

        player.rules = [GameRule(actions:[GameAction(kind:.keyboard,value:4)])]
        for dimension in [GameDimension.twoD,.threeD] {
            for (keys,expectedX,expectedForward) in [(Set(["w"]),0.0,0.2),(Set(["a"]),-0.2,0),(Set(["s"]),0,-0.2),(Set(["d"]),0.2,0),(Set(["up"]),0,0.2)] {
                var origin = player; origin.x = 0
                var movement = GamePlayState(objects:[origin],dimension:dimension); movement.step(keys:keys,seconds:0.05)
                precondition(abs(movement.objects[0].x-expectedX) < 1e-8)
                precondition(abs((dimension == .twoD ? movement.objects[0].y : -movement.objects[0].z)-expectedForward) < 1e-8)
            }
        }
        print("PASS: WASD / arrow movement remains correct in 2D and 3D")
    }
}
