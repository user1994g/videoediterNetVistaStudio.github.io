import Foundation

@main struct GameCheckupChecks {
    static func main() throws {
        for dimension in [GameDimension.twoD,.threeD] {
            var fresh = GameProject.starter(dimension)
            var result = GameCheckup.inspect(fresh,scriptsReady:false)
            precondition(result.issues.count == 1 && result.issues[0].severity == .tip && result.levelCount == 1 && result.objectCount == 0)
            let label = GameObject(name:"Decorative prop",kind:.block)
            fresh.objects = [label]
            result = GameCheckup.inspect(fresh,scriptsReady:true)
            precondition(result.issues.count == 1 && result.issues[0].title == "No player movement found" && result.issues[0].severity == .tip)

            let code = GameScript()
            var custom = GameObject(name:"Script controller",kind:.empty); custom.scriptID = code.id
            fresh.objects.append(custom); fresh.scripts = [code]
            result = GameCheckup.inspect(fresh,scriptsReady:false)
            precondition(result.issues.count == 1 && result.issues[0].objectID == custom.id && result.issues[0].title == "C++ isn't enabled for preview")
            precondition(GameCheckup.inspect(fresh,scriptsReady:true).issues.isEmpty,"Script-only games must not be told to add duplicate controls")

            let destination = GameLevel(name:"Garden",objects:[label])
            let starter = GameLevel(name:"Trailhead")
            var player = GameObject(name:"Player",kind:.sprite)
            try GamePlayerSetup.configure(&player)
            var door = GameObject(name:"Door",kind:.block)
            door.rules = [GameRule(event:.touch,actions:[GameAction(kind:.loadScene),GameAction(kind:.loadScene,text:destination.id.uuidString)])]
            var spare = GameObject(name:"Spare nodes",kind:.empty)
            spare.rules = [GameRule(actions:[GameAction(kind:.keyboard),GameAction(kind:.loadScene)],graph:GameGraph())]
            var speaker = GameObject(name:"Speaker",kind:.empty)
            speaker.speaker = GameSpeaker()
            fresh.scenes = [starter,destination]; fresh.activeSceneID = starter.id
            fresh.objects = [player,door,spare,speaker]; fresh.scripts = nil
            try fresh.validate()
            let snapshot = fresh
            result = GameCheckup.inspect(fresh,scriptsReady:false)
            assert(result.levelCount == 2 && result.objectCount == 5)
            assert(result.issues.contains { $0.title == "Contact event has no usable target" && $0.objectID == door.id })
            assert(result.issues.contains { $0.title == "Level exit needs a destination" && $0.objectID == door.id })
            assert(result.issues.contains { $0.title == "Some nodes are disconnected" && $0.objectID == spare.id })
            assert(result.issues.contains { $0.title == "Speaker has no audio file" && $0.objectID == speaker.id })
            assert(result.issues.contains { $0.title == "No player movement found" && $0.sceneID == destination.id })
            assert(!result.issues.contains { $0.title == "No player movement found" && $0.sceneID == starter.id })
            assert(!result.issues.contains { $0.severity == .error })
            precondition(fresh == snapshot && GameCheckup.inspect(fresh,scriptsReady:false) == result,"Report must be deterministic and read-only")

            fresh.objects[0].visible = false
            fresh.objects[1].rules[0].actions[0].text = UUID().uuidString
            fresh.objects[1].rules[0].otherID = player.id
            let bad = GameCheckup.inspect(fresh,scriptsReady:true).issues
            precondition(bad.first?.title == "Project validation failed" && bad.first?.severity == .error)
            precondition(bad.contains { $0.title == "Level exit needs a destination" && $0.severity == .error })
            precondition(bad.contains { $0.title == "Contact starts with a hidden object" })
            precondition(bad.contains { $0.title == "WASD has no visible movement at start" })
            print("PASS: \(dimension.rawValue) checkup uses live level, detects missing settings/hidden controls, and keeps drafts unchanged")
        }

        // Check that a connected Play action counts as a trigger, while a
        // disconnected action can't suppress the speaker guidance.
        var audio = GameProject.starter(.twoD)
        let sound = GameAsset(path:"sounds/bell.wav",data:Data([0x52])) // No decode in this static check.
        var speaker = GameObject(name:"Bell",kind:.empty)
        speaker.speaker = GameSpeaker(assetID:sound.id)
        var trigger = GameObject(name:"Doorbell",kind:.empty)
        trigger.rules = [GameRule(event:.keyPressed,key:"e",actions:[GameAction(kind:.playSound,targetID:speaker.id)])]
        audio.assets = [sound]; audio.objects = [speaker,trigger]
        precondition(GameCheckup.inspect(audio,scriptsReady:true).issues.isEmpty)
        audio.objects[1].rules[0].graph = GameGraph()
        let soundIssues = GameCheckup.inspect(audio,scriptsReady:true).issues
        precondition(soundIssues.contains { $0.title == "Speaker has no playback trigger" })

        var dense = GameProject.starter(.twoD)
        dense.objects = (0..<150).map { index in
            var object = GameObject(name:"Speaker \(index)",kind:.empty); object.speaker = GameSpeaker(); return object
        }
        let limited = GameCheckup.inspect(dense,scriptsReady:true)
        precondition(limited.issues.count == GameCheckup.issueLimit && limited.omittedCount == 30)
        precondition(limited.issues.allSatisfy { $0.severity == .warning })
        print("PASS: audio triggers are checked without decoding; reports are capped and prioritized")
    }
}
