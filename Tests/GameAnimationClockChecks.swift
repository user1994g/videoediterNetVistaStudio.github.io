import Foundation

@main struct GameAnimationClockChecks {
    static func main() throws {
        var actor = GameObject(name:"Clock test",kind:.block)
        actor.rules = [GameRule(event:.keyHeld,key:"d",actions:[GameAction(kind:.walk,value:1)]),GameRule(event:.keyHeld,key:"space",actions:[GameAction(kind:.stopAnimation)])]
        var state = GamePlayState(objects:[actor])
        for _ in 0..<300 { state.step(keys:[],seconds:0.02) }
        precondition(state.elapsed > 5 && state.animationTimes.isEmpty)
        state.step(keys:["d"],seconds:0.02)
        precondition(abs(state.animationTimes[actor.id]!-0.02) < 0.000001)
        state.step(keys:["d"],seconds:0.02)
        precondition(abs(state.animationTimes[actor.id]!-0.04) < 0.000001,"Held actions must not restart the animation each frame")
        state.step(keys:["space"],seconds:0.02)
        precondition(state.animationTimes[actor.id] == nil && state.animations[actor.id] == nil)
        state.step(keys:["d"],seconds:0.02)
        precondition(abs(state.animationTimes[actor.id]!-0.02) < 0.000001,"Restart must begin at clip-local zero, not global time")
        state.step(keys:["d"],seconds:.infinity)
        precondition(abs(state.animationTimes[actor.id]!-0.02) < 0.000001)
        state.step(keys:["d"],seconds:3)
        precondition(abs(state.animationTimes[actor.id]!-0.07) < 0.000001,"Stalled frames stay bounded")
        print("PASS: clip-local animation clocks, held-key continuity, restart and bounded elapsed times")
    }
}
