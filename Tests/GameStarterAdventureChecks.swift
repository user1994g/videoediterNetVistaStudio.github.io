import Cocoa

@main struct GameStarterAdventureChecks {
    static func main() throws {
        let root = CommandLine.arguments.count > 1
            ? URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
            : FileManager.default.temporaryDirectory.appendingPathComponent("netvista-starter-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        for dimension in [GameDimension.twoD,.threeD] {
            let game = try GameStarterAdventure.make(dimension)
            let levels = GameLevelEditing.canonicalLevels(game)
            precondition(levels.count == 2 && game.activeSceneID == levels[0].id)
            precondition(game.scripts == nil && game.assets.allSatisfy { !$0.data.isEmpty })
            let other = try GameStarterAdventure.make(dimension)
            precondition(Set(levels.map(\.id)).isDisjoint(with:Set(GameLevelEditing.canonicalLevels(other).map(\.id))))
            let allIDs = Set(levels.flatMap { $0.objects.map(\.id) })
            precondition(allIDs.isDisjoint(with:Set(GameLevelEditing.canonicalLevels(other).flatMap { $0.objects.map(\.id) })))
            let walk = levels[0].objects.first { $0.name == "Trail walker" }!
            let nextWalk = levels[1].objects.first { $0.name == "Trail walker" }!
            precondition(walk.id != nextWalk.id && walk.rules[0].id != nextWalk.rules[0].id)
            if dimension == .threeD { precondition(walk.rig != nil && walk.modelID != nil && walk.characterSettings != nil) }
            else { precondition(walk.spriteSheet?.frames == 4) }
            var state = GamePlayState(objects:game.objects,dimension:dimension)
            state.activeSceneID = game.activeSceneID
            var transitions = 0
            func steps(_ key:String,_ frames:Int) {
                for _ in 0..<frames {
                    state.step(keys:key.isEmpty ? [] : [key],seconds:0.05)
                    if state.consumeSceneRequest(levels:levels) {
                        transitions += 1
                        precondition(state.elapsed == 0 && state.destroyed.isEmpty && state.dialogues.isEmpty,"New level must reset scene-local state")
                    }
                }
            }
            func obj(_ name:String) -> GameObject { state.objects.first { $0.name == name }! }
            func move(to value:Double, north:Bool = false) {
                let pos = obj("Trail walker")
                let origin = north ? (dimension == .twoD ? pos.y : -pos.z) : pos.x
                let delta = value-origin
                steps(north ? (delta > 0 ? "w" : "s") : (delta > 0 ? "d" : "a"),Int((abs(delta)/0.2).rounded()))
            }
            steps("",10)
            precondition(state.dialogues[obj("Trail guide").id] != nil,"First level tutorial should speak after half a second")
            precondition(!obj("Keyboard help").visible)
            steps("e",1); precondition(obj("Keyboard help").visible)
            steps("space",1); precondition(!obj("Keyboard help").visible)

            // Try to walk straight through the fallen stone; collision must
            // stop the player, but it must not prevent taking the upper route.
            steps("d",40)
            precondition(obj("Trail walker").x < -1.8 && state.score == 1)
            precondition(obj("Marker count 1").visible && !obj("Marker count 0").visible)
            move(to:-3.9,north:true); move(to:7.2); move(to:0,north:true)
            precondition(state.activeSceneID == levels[0].id && state.score == 1,"Gate must not open before all markers")
            let gate = obj("Teal gate").id
            precondition(state.dialogues[gate]?.text.contains("needs all 3") == true)
            let unqualified = state
            state.score = 3
            steps("",1)
            precondition(state.activeSceneID == levels[1].id,"Gate must re-check score without a second contact edge")
            state = unqualified

            // Complete the intended route with real player input. The lower
            // marker lies off the straight path, as does the upper marked turn.
            move(to:2.6,north:true); move(to:1)
            precondition(state.score == 2 && obj("Marker count 2").visible)
            move(to:4); move(to:-1.6,north:true)
            precondition(state.score == 3 && obj("Marker count 3").visible)
            precondition(state.destroyed.count == 3)
            move(to:7.15); move(to:0,north:true)
            precondition(state.activeSceneID == levels[1].id && state.score == 3,"Walking the route must load level two and retain score")
            precondition(transitions == 2 && state.destroyed.isEmpty)
            precondition(!obj("Signal complete").visible && state.variables["signal_restored"] == nil)
            move(to:3,north:true); move(to:6.25); move(to:1.8,north:true)
            precondition(state.variables["signal_restored"] == 1 && obj("Signal complete").visible,"Touching the beacon must show a persistent completion screen")
            steps("",100); precondition(obj("Signal complete").visible)
            precondition(game.objects == levels[0].objects && game.objects.allSatisfy { $0.name != "Signal complete" })

            let prefix = dimension.rawValue
            let url = root.appendingPathComponent(prefix+".netvistagame")
            try game.save(to:url)
            let reopened = try GameProject.open(url)
            precondition(reopened == game)
            let web = root.appendingPathComponent(prefix+"-web",isDirectory:true)
            let python = root.appendingPathComponent(prefix+"-python",isDirectory:true)
            let native = root.appendingPathComponent(prefix+"-native",isDirectory:true)
            try GameExporter.export(reopened,to:web,target:.threeJS)
            try GameExporter.export(reopened,to:python,target:.python)
            try GameNativeExporter.export(reopened,to:native)
            for export in [web,python] {
                let json = try JSONSerialization.jsonObject(with:Data(contentsOf:export.appendingPathComponent("game.json"))) as! [String:Any]
                precondition((json["scenes"] as! [[String:Any]]).count == 2 && json["activeSceneID"] as? String == levels[0].id.uuidString)
            }
            precondition(FileManager.default.fileExists(atPath:native.appendingPathComponent("project_data.cpp").path))
            print("PASS: \(prefix) distinct editable adventure, WASD and collision, hints and scoring, locked/rechecking gate, actual level transition and beacon finish, save/reopen and all three exports")
        }
        print("STARTER_ADVENTURE_FIXTURES=\(root.path)")
    }
}
