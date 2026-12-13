import Foundation

@main struct GamePlayerSetupChecks {
    static func main() throws {
        for dimension in [GameDimension.twoD,.threeD] {
            var actor = GameObject(name:"Player",kind:dimension == .twoD ? .sprite : .model)
            if dimension == .twoD { actor.spriteSheet = GameSpriteSheet(columns:4,rows:1,frames:4,fps:8) }
            else { actor.rig = .humanoid() }
            precondition(GamePlayerSetup.settings(for:actor) == nil)
            try GamePlayerSetup.configure(&actor)
            let first = actor
            try GamePlayerSetup.configure(&actor)
            precondition(first == actor,"Clicking Make Player twice must not add rules, new IDs or duplicate movement")
            precondition(actor.rules.count == 1 && actor.rules[0].actions.count == 4)
            let settings = GamePlayerSetup.settings(for:actor)!
            precondition(settings.enabled && settings.speed == 4 && settings.keyboardCount == 1 && !settings.hasCustomController)
            var state = GamePlayState(objects:[actor],dimension:dimension)
            state.step(keys:["w"],seconds:0.05)
            precondition(abs(state.objects[0].x) < 1e-8)
            precondition(dimension == .twoD ? abs(state.objects[0].y-0.2) < 1e-8 : abs(state.objects[0].z+0.2) < 1e-8)
            precondition(state.animations[actor.id] == (dimension == .twoD ? "sprite" : "walk"))
            state.step(keys:[],seconds:0.05); precondition(state.animations[actor.id] == nil)
            state = GamePlayState(objects:[actor],dimension:dimension)
            state.step(keys:["d","w"],seconds:0.05)
            let p = state.objects[0]
            precondition(abs(hypot(p.x,dimension == .twoD ? p.y : p.z)-0.2) < 1e-8,"Diagonal movement must not be faster")
            state = GamePlayState(objects:[actor],dimension:dimension); state.step(keys:["s"],seconds:0.05)
            precondition(dimension == .twoD ? state.objects[0].y < 0 : state.objects[0].z > 0)
            let nodes = actor.rules[0].actions.map(\.id)
            actor.rules[0].graph!.positions[1].x = 471
            try GamePlayerSetup.configure(&actor,speed:8)
            precondition(actor.rules[0].actions.map(\.id) == nodes && actor.rules[0].graph!.positions[1].x == 471)
            state = GamePlayState(objects:[actor],dimension:dimension); state.step(keys:["right"],seconds:0.05)
            precondition(abs(state.objects[0].x-0.4) < 1e-8)
            var wall = GameObject(name:"Wall",kind:.block,x:1.1); wall.solid = true
            state = GamePlayState(objects:[actor,wall],dimension:dimension)
            for _ in 0..<30 { state.step(keys:["d"],seconds:0.01) }
            precondition(state.objects[0].x <= 0.101,"WASD movement must use the existing box collision system")
            print("PASS: \(dimension.rawValue) one-click/idempotent controller, speed updates, WASD/arrows/diagonal normalization, animation/stop and collisions")
        }
        var plain = GameObject(name:"Shape",kind:.block)
        let spin = GameRule(event:.update,actions:[GameAction(kind:.rotate,value:70)])
        plain.rules = [spin,GameRule(actions:[GameAction(kind:.keyboard,value:2)])]
        let existingID = plain.rules[1].actions[0].id
        try GamePlayerSetup.configure(&plain,speed:3)
        precondition(plain.rules.count == 2 && plain.rules[0] == spin && plain.rules[1].actions[0].id == existingID)
        plain.rules.append(GameRule(actions:[GameAction(kind:.keyboard,value:5)]))
        try GamePlayerSetup.configure(&plain,speed:6)
        precondition(plain.rules.filter { $0.enabled && $0.actions.contains { $0.kind == .keyboard } }.count == 1,"Duplicate starter movement rules must not stack")
        let configured = plain
        try GamePlayerSetup.configure(&plain,speed:6); precondition(plain == configured)

        var custom = GameObject(name:"Custom",kind:.block)
        let keyboard = GameAction(kind:.keyboard,value:2), condition = GameAction(kind:.ifVariable,value:1,text:"canMove")
        var rule = GameRule(actions:[condition,keyboard,GameAction(kind:.score,value:1)])
        rule.graph = GameGraph(wires:[GameWire(from:rule.id,to:condition.id),GameWire(from:condition.id,port:.yes,to:keyboard.id)],positions:[GameNodePosition(id:keyboard.id,x:700,y:200)])
        var disabled = GameRule(actions:[GameAction(kind:.keyboard,value:17)]); disabled.enabled = false
        custom.scriptID = UUID(); custom.rules = [rule,disabled]
        let scriptID = custom.scriptID, graph = custom.rules[0].graph
        try GamePlayerSetup.configure(&custom,speed:7)
        precondition(custom.rules.count == 2 && custom.rules[0].graph == graph && custom.rules[1] == disabled && custom.scriptID == scriptID)
        precondition(GamePlayerSetup.settings(for:custom)!.hasCustomController)
        var state = GamePlayState(objects:[custom]); state.step(keys:["d"],seconds:0.05); precondition(state.objects[0].x == 0,"Custom gates must be retained")
        state.variables["canMove"] = 1; state.step(keys:["d"],seconds:0.05); precondition(abs(state.objects[0].x-0.35) < 1e-8)
        print("PASS: ordinary starter reuse, duplicate prevention, custom graph gates/positions, disabled rules and C++ attachments preserved")

        var disconnected = GameObject(name:"Unwired",kind:.block)
        var unwired = GameRule(actions:[GameAction(kind:.keyboard)]); unwired.graph = GameGraph()
        disconnected.rules = [unwired]
        try GamePlayerSetup.configure(&disconnected)
        precondition(disconnected.rules.count == 2 && disconnected.rules[0] == unwired)
        state = GamePlayState(objects:[disconnected]); state.step(keys:["d"],seconds:0.05); precondition(abs(state.objects[0].x-0.2) < 1e-8)
        let before = disconnected
        for speed in [Double.nan,Double.infinity,0,-1,101] {
            do { try GamePlayerSetup.configure(&disconnected,speed:speed); preconditionFailure("Invalid speed accepted") } catch {}
            precondition(disconnected == before,"Failed setup must be atomic")
        }
        var full = GameObject(name:"Full",kind:.block); full.rules = (0..<64).map { _ in GameRule() }
        do { try GamePlayerSetup.configure(&full); preconditionFailure("Event limit ignored") } catch {}
        precondition(full.rules.count == 64)
        var empty = GameObject(name:"Logic",kind:.empty)
        do { try GamePlayerSetup.configure(&empty); preconditionFailure("Invisible logic object offered as a player") } catch {}
        print("PASS: disconnected custom node preservation with working starter, invalid inputs, limits and atomic rejection")
    }
}
