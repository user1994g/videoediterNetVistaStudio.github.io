import Foundation

@main struct GameProjectLimitChecks {
    static func main() throws {
        func objects(actions count:Int) -> [GameObject] {
            var remaining = count, result:[GameObject] = []
            while remaining > 0 {
                let batch = min(60,remaining)
                var object = GameObject(name:"Logic \(result.count)",kind:.empty)
                object.rules = [GameRule(actions:(0..<batch).map { _ in GameAction(kind:.score,value:0) })]
                result.append(object); remaining -= batch
            }
            return result
        }
        func project(first:Int, second:Int) -> GameProject {
            let firstLevel = GameLevel(name:"First",objects:objects(actions:first))
            let secondLevel = GameLevel(name:"Second",objects:objects(actions:second))
            var project = GameProject.starter(.twoD)
            project.scenes = [firstLevel,secondLevel]; project.activeSceneID = firstLevel.id; project.objects = firstLevel.objects
            return project
        }
        func reject(_ project:GameProject) throws {
            do { try project.validate(); preconditionFailure("A project above the global action cap was accepted") }
            catch let error as GameProjectError {
                precondition(error.localizedDescription.contains("10,000"),"Expected the action-limit diagnostic")
            }
        }
        let exact = project(first:6000,second:4000)
        try exact.validate()
        try reject(project(first:6000,second:4001))
        try reject(project(first:6000,second:6000))
        print("PASS: 10,000 global actions accepted; 10,001 and 12,000 across two individually valid levels rejected")

        var liveGrowth = project(first:4000,second:4000)
        liveGrowth.objects = objects(actions:6001)
        try reject(liveGrowth)
        var liveShrink = project(first:6000,second:6000)
        liveShrink.objects = objects(actions:4000)
        try liveShrink.validate()
        print("PASS: global counting uses live editor objects instead of stale active-level snapshots")

        var multiRule = GameProject.starter(.threeD)
        var owner = GameObject(name:"Multiple event rules",kind:.empty)
        owner.rules = [GameRule(actions:(0..<64).map { _ in GameAction(kind:.score,value:0) }),GameRule(actions:(0..<64).map { _ in GameAction(kind:.score,value:0) })]
        multiRule.objects = [owner]; try multiRule.validate()
        var legacyStyle = GameProject.starter(.twoD); legacyStyle.objects = objects(actions:10000)
        try legacyStyle.validate(); legacyStyle.objects += objects(actions:1); try reject(legacyStyle)
        print("PASS: multiple rules and single-scene projects retain their existing per-event and global limits")
    }
}
