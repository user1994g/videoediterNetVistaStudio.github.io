import Foundation

@main struct GameRuntimePlanChecks {
    static func main() {
        // Depth-first wire order and join-once semantics are part of the game
        // format, not implementation details of the editor's graph view.
        let multiplyFirst = GameAction(kind:.ifVariable,value:1,text:"path")
        let first = GameAction(kind:.setVariable,value:1,text:"path")
        let yes = GameAction(kind:.score,value:5)
        let no = GameAction(kind:.score,value:100)
        let join = GameAction(kind:.score,value:1)
        var rule = GameRule(event:.start,actions:[multiplyFirst,first,yes,no,join])
        rule.graph = GameGraph(wires:[
            .init(from:rule.id,to:first.id),.init(from:rule.id,to:multiplyFirst.id),
            .init(from:first.id,to:join.id),.init(from:multiplyFirst.id,port:.yes,to:yes.id),
            .init(from:multiplyFirst.id,port:.no,to:no.id),.init(from:yes.id,to:join.id)
        ])
        var owner = GameObject(name:"Graph",kind:.empty); owner.rules = [rule]
        var state = GamePlayState(objects:[owner]); state.step(keys:[],seconds:0.01)
        precondition(state.score == 6 && state.variables["path"] == 1)
        print("PASS: prepared graph preserves ordered branches and executes joined nodes once")

        for dimension in [GameDimension.twoD,.threeD] {
            var player = GameObject(name:"Player",kind:.block)
            player.rules = [GameRule(actions:[GameAction(kind:.keyboard,value:4)])]
            var wall = GameObject(name:"Wall",kind:.block,x:1.2); wall.solid = true
            var speaker = GameObject(name:"Speaker",kind:.empty); speaker.speaker = GameSpeaker(assetID:UUID(),autoplay:true)
            var state = GamePlayState(objects:[player,wall,speaker],dimension:dimension)
            for _ in 0..<15 { state.step(keys:["d"],seconds:0.05) }
            precondition(state.objects[0].x <= 0.20001 && state.sounds[speaker.id]?.playing == true)
            // Moving a planned live actor is cheap; external replacement or
            // reordering must regenerate indices and the solid-object list.
            state.objects[1].solid = false; state.objects.swapAt(0,2)
            state.step(keys:["d"],seconds:0.05)
            precondition(state.objects[2].id == player.id && state.objects[2].x > 0.20001)
            var clone = state
            clone.objects[2].rules[0].actions[0].value = 10
            clone.step(keys:["d"],seconds:0.05)
            let before = state.objects[2].x; state.step(keys:["d"],seconds:0.05)
            precondition(abs(state.objects[2].x-before-0.2) < 1e-9)
            precondition(abs(clone.objects[2].x-before-0.5) < 1e-9)
            print("PASS: \(dimension.rawValue) live collisions, scene edits, playback requests and value-copy isolation")
        }

        let objects = (0..<1500).map { i -> GameObject in
            var actor = GameObject(name:"Actor \(i)",kind:.block)
            var rule = GameRule(actions:[GameAction(kind:.move,x:1),GameAction(kind:.rotate,value:30),GameAction(kind:.opacity,value:0.5),GameAction(kind:.score,value:1)])
            rule.graph = .chain(rule); actor.rules = [rule]; return actor
        }
        var crowded = GamePlayState(objects:objects)
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<120 { crowded.step(keys:[],seconds:1.0/60) }
        let time = ProcessInfo.processInfo.systemUptime-start
        precondition(crowded.score == 180000 && crowded.objects.allSatisfy { abs($0.x-2)<1e-9 && abs($0.rotation-60)<1e-9 && $0.opacity == 0.5 })
        print("PASS: 1,500 actors / 6,000 wired actions per frame; 120 simulation frames in \(String(format:"%.3f",time))s (no rendering)")
    }
}
