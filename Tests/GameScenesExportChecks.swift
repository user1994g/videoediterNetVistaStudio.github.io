import Foundation

@main struct GameScenesExportChecks {
    static func main() throws {
        let root = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        for dimension in [GameDimension.twoD,.threeD] {
            var first = GameObject(name:"Current level edit",kind:.block)
            var second = GameObject(name:"Other level",kind:.coin,x:4)
            let firstID = UUID(), secondID = UUID()
            first.rules = [GameRule(event:.start,actions:[GameAction(kind:.score,value:3),GameAction(kind:.setVariable,value:10,text:"health")]),
                           GameRule(event:.keyPressed,key:"e",actions:[GameAction(kind:.loadScene,text:secondID.uuidString),GameAction(kind:.score,value:999)])]
            second.rules = [GameRule(event:.start,actions:[GameAction(kind:.score,value:7)]),GameRule(event:.keyPressed,key:"space",actions:[GameAction(kind:.loadScene,text:firstID.uuidString)])]
            var stale = first; stale.name = "Stale scene copy"
            var project = GameProject.starter(dimension)
            project.name = "Multi-level \(dimension.rawValue)"
            project.objects = [first]
            project.scenes = [GameLevel(id:firstID,name:"First level",objects:[stale]),GameLevel(id:secondID,name:"Second level",objects:[second])]
            project.activeSceneID = firstID
            if dimension == .threeD {
                let person = try GameCharacterBuilder.build(settings:GameCharacterSettings())
                let mesh = GameAsset(path:"second/person.nvmesh",data:try JSONEncoder().encode(person.mesh))
                project.assets = [mesh]
                var object = GameObject(name:"Second level character",kind:.model,x:-3)
                object.modelID = mesh.id; object.rig = person.rig
                project.scenes![1].objects.append(object)
            }
            for target in [GameExportTarget.threeJS,.python] {
                let destination = root.appendingPathComponent(dimension.rawValue + (target == .threeJS ? "-js" : "-python"))
                try GameExporter.export(project,to:destination,target:target)
                let data = try JSONSerialization.jsonObject(with:Data(contentsOf:destination.appendingPathComponent("game.json"))) as! [String:Any]
                let levels = data["scenes"] as! [[String:Any]]
                let objects = levels[0]["objects"] as! [[String:Any]]
                precondition(objects[0]["name"] as? String == first.name,"Active edits must override the stale level snapshot")
                if dimension == .threeD {
                    precondition((data["meshes"] as! [String:Any]).count == 1,"Inactive level models must export")
                    precondition((data["skinBindings"] as! [String:Any]).count == 1,"Inactive level rig binding must export")
                }
                var scripted = project
                let script = GameScript()
                scripted.scripts = [script]; scripted.scenes![1].objects[0].scriptID = script.id
                let blocked = root.appendingPathComponent(dimension.rawValue + "-blocked-" + (target == .threeJS ? "js" : "python"))
                do { try GameExporter.export(scripted,to:blocked,target:target); preconditionFailure("Attached C++ code must not silently disappear during source export") }
                catch let error as GameProjectError { precondition(error.localizedDescription.contains("C++")) }
                precondition(!FileManager.default.fileExists(atPath:blocked.path),"Unsupported script export must fail before creating output")
            }
            print("PASS: \(dimension.rawValue) all-level export, active edits and inactive model/rig inclusion")
        }
        print("SCENE_EXPORT_FIXTURES=\(root.path)")
    }
}
