import Foundation
#if GAME_CHARACTER_NATIVE_CHECKS
import AppKit
import SceneKit
#endif

@main struct GameCharacterChecks {
    static func near(_ a: Double, _ b: Double, _ message: String = "", tolerance: Double = 0.00001) {
        precondition(a.isFinite && b.isFinite && abs(a-b) < tolerance,"\(message): \(a) != \(b)")
    }
    static func rejects(_ body: () throws -> Void) {
        do { try body(); preconditionFailure("Invalid character data was accepted") } catch {}
    }
    static func main() throws {
        let legacy = GameCharacterRig.humanoid()
        let oldJSON = try JSONEncoder().encode(legacy)
        let reopened = try JSONDecoder().decode(GameCharacterRig.self,from:oldJSON)
        precondition(reopened == legacy && reopened.clips == nil && reopened.activeClipID == nil)
        try reopened.validate()
        var rig = reopened; rig.ensureAnimationLibrary()
        precondition(rig.clips?.map(\.name) == ["Idle","Walk","Run","Wave"])
        precondition(rig.selectedClip?.name == "Walk")
        let preserved = rig; rig.ensureAnimationLibrary(); precondition(rig == preserved)
        try rig.validate()
        for clip in rig.clips! {
            near(clip.sample(time:0,jointCount:16)[4].z,clip.sample(time:clip.duration,jointCount:16)[4].z)
            for time in [-1.0,0,0.125,0.99,10,Double.nan] {
                precondition(clip.sample(time:time,jointCount:16).allSatisfy { [$0.x,$0.y,$0.z].allSatisfy(\.isFinite) })
            }
        }
        near(rig.samplePose(time:0.25)[10].x,28)
        precondition(rig.clips![2].sample(time:0.65/4,jointCount:16)[10].x > 40)
        print("PASS: legacy rig decode, non-destructive preset library, walking/running and finite looping samples")

        var clip = GameAnimationClip(name:"My animation",duration:2,loop:false)
        clip.setKeyframe(joint:0,time:0,rotation:GameJointRotation())
        clip.setKeyframe(joint:0,time:2,rotation:GameJointRotation(x:360,y:90,z:-90))
        try clip.validate(jointCount:16)
        near(clip.sample(time:1,jointCount:16)[0].x,180,"Full-turn animation must not be shortest-path collapsed")
        near(clip.sample(time:1,jointCount:16)[0].y,45)
        near(clip.sample(time:5,jointCount:16)[0].z,-90)
        near(clip.sample(time:-2,jointCount:16)[0].x,0)
        precondition(clip.sample(time:1,jointCount:16)[1] == GameJointRotation())
        let oldID = clip.keyframes[1].id
        clip.setKeyframe(joint:0,time:2,rotation:GameJointRotation(x:180))
        precondition(clip.keyframes.count == 2 && clip.keyframes[1].id == oldID)
        clip.removeKeyframe(joint:0,time:2); precondition(clip.keyframes.count == 1)
        clip = GameAnimationClip(name:"Wrapped",duration:2,loop:true,keyframes:[GameJointKeyframe(joint:0,time:0.5,x:0),GameJointKeyframe(joint:0,time:1.5,x:100)])
        near(clip.sample(time:0,jointCount:16)[0].x,50)
        near(clip.sample(time:2,jointCount:16)[0].x,50)
        near(clip.sample(time:-0.5,jointCount:16)[0].x,100)
        near(clip.sample(time:1,jointCount:16)[0].x,50)
        print("PASS: editable keys, replacement/removal, linear interpolation, full turns, hold and loop seam")

        var invalid = clip; invalid.duration = .infinity; rejects { try invalid.validate(jointCount:16) }
        invalid = clip; invalid.keyframes[0].joint = 16; rejects { try invalid.validate(jointCount:16) }
        invalid = clip; invalid.keyframes[0].time = -1; rejects { try invalid.validate(jointCount:16) }
        invalid = clip; invalid.keyframes[0].x = .nan; rejects { try invalid.validate(jointCount:16) }
        invalid = clip; var duplicate = invalid.keyframes[0]; duplicate.id = UUID(); invalid.keyframes.append(duplicate); rejects { try invalid.validate(jointCount:16) }
        invalid = clip; invalid.keyframes += invalid.keyframes; rejects { try invalid.validate(jointCount:16) }
        invalid = clip; invalid.keyframes = (0...8192).map { GameJointKeyframe(joint:0,time:Double($0)/8193) }; rejects { try invalid.validate(jointCount:16) }
        var badRig = rig; badRig.clips = (0...32).map { _ in GameAnimationClip() }; badRig.activeClipID = nil; rejects { try badRig.validate() }
        badRig = rig; badRig.activeClipID = UUID(); rejects { try badRig.validate() }
        badRig = rig; badRig.joints[4].parent = 4; rejects { try badRig.validate() }
        badRig = rig; badRig.joints[4].name = badRig.joints[5].name; rejects { try badRig.validate() }
        var badSettings = GameCharacterSettings(); badSettings.height = .nan; rejects { try badSettings.validate() }
        badSettings = GameCharacterSettings(); badSettings.skinColour = "red"; rejects { try badSettings.validate() }
        print("PASS: key/clip count limits, malformed values, duplicate IDs/times, joint hierarchy and settings validation")

        let standard = try GameCharacterBuilder.build(settings:GameCharacterSettings())
        var settings = [GameCharacterSettings()]
        settings.append(GameCharacterSettings(height:0.5,build:0.6,headSize:0.6,armLength:0.7,legLength:0.7))
        settings.append(GameCharacterSettings(height:3,build:1.6,headSize:1.6,armLength:1.3,legLength:1.3))
        settings.append(GameCharacterSettings(height:1.8,build:1.6,headSize:0.6,armLength:0.7,legLength:1.3))
        for recipe in settings {
            let person = try GameCharacterBuilder.build(settings:recipe), mesh = person.mesh
            try person.rig.validate()
            let asset = GameAsset(path:"person.nvmesh",data:try JSONEncoder().encode(mesh))
            let loadedMesh = try GameMesh.read(asset)
            precondition(mesh.positions == loadedMesh.positions && mesh.uv == loadedMesh.uv && mesh.jointIndices == loadedMesh.jointIndices)
            precondition(mesh.positions.count > 1000 && mesh.positions.count < 900000 && mesh.jointIndices?.count == mesh.positions.count/3)
            precondition(Set(mesh.jointIndices!) == Set(0..<16),"All 16 bones must carry geometry")
            precondition(Set(stride(from:0,to:mesh.uv.count,by:2).map { mesh.uv[$0] }) == Set([0.125,0.375,0.625,0.875]))
            let ys = stride(from:1,to:mesh.positions.count,by:3).map { Double(mesh.positions[$0]) }
            near(ys.min()!,-0.5,"Normalized floor"); near(ys.max()!,0.5,"Normalized top")
            let binding = GameSkinBinding.make(mesh:mesh,rig:person.rig)
            precondition(binding.indices.count == mesh.positions.count/3*4 && binding.weights.count == binding.indices.count)
            for vertex in 0..<mesh.positions.count/3 {
                precondition(Int(binding.indices[vertex*4]) == mesh.jointIndices![vertex])
                near(Double(binding.weights[vertex*4]),1)
            }
            let rest = binding.deformedPositions(mesh:mesh,rig:person.rig,rotations:[GameJointRotation](repeating:GameJointRotation(),count:16))
            for (a,b) in zip(rest,mesh.positions) { near(Double(a),Double(b),"Rest-pose bind") }
            let pose = person.rig.samplePose(time:0.25)
            let moved = binding.deformedPositions(mesh:mesh,rig:person.rig,rotations:pose)
            precondition(zip(moved,mesh.positions).contains { abs($0-$1) > 0.05 },"Animated bones must move vertex positions, not only guides")
            precondition(moved.allSatisfy(\.isFinite))
        }
        print("PASS: four character proportion recipes, full-height normalization, four material swatches, 16 bound body parts and mesh deformation")

        var imported = standard.mesh; imported.jointIndices = nil
        let smooth = GameSkinBinding.make(mesh:imported,rig:standard.rig)
        for vertex in 0..<imported.positions.count/3 {
            let row = vertex*4..<vertex*4+4
            near(Double(smooth.weights[row].reduce(0,+)),1,"Normalized auto weights")
            precondition(smooth.indices[row].allSatisfy { $0 < 16 })
        }
        let again = GameSkinBinding.make(mesh:imported,rig:standard.rig)
        precondition(smooth.indices == again.indices && smooth.weights == again.weights)
        var malformed = standard.mesh; malformed.jointIndices = [0]
        rejects { _ = try GameMesh.read(GameAsset(path:"bad.nvmesh",data:JSONEncoder().encode(malformed))) }
        malformed = standard.mesh; malformed.jointIndices![0] = 64
        rejects { _ = try GameMesh.read(GameAsset(path:"bad.nvmesh",data:JSONEncoder().encode(malformed))) }
        print("PASS: deterministic four-influence imported binding and malformed skin data rejection")

        let fm = FileManager.default, folder = fm.temporaryDirectory.appendingPathComponent("netvista-character-check-"+UUID().uuidString)
        try fm.createDirectory(at:folder,withIntermediateDirectories:false); defer { try? fm.removeItem(at:folder) }
        let modelAsset = GameAsset(path:"person.nvmesh",data:try JSONEncoder().encode(standard.mesh))
        var person = GameObject(name:"Person",kind:.model,size:1.8); person.modelID = modelAsset.id; person.rig = standard.rig; person.characterSettings = GameCharacterSettings()
        var project = GameProject.starter(.threeD); project.objects = [person]; project.assets = [modelAsset]
        let url = folder.appendingPathComponent("Person.netvistagame"); try project.save(to:url)
        let loaded = try GameProject.open(url)
        precondition(loaded == project,"Native project must retain generated geometry, recipe, rig, clips and keys")
        print("PASS: full character save/load round trip in native game format")

        #if GAME_CHARACTER_NATIVE_CHECKS
        try nativeChecks(mesh:standard.mesh,rig:standard.rig)
        #endif
    }

    #if GAME_CHARACTER_NATIVE_CHECKS
    static func nativeChecks(mesh: GameMesh, rig: GameCharacterRig) throws {
        let renderer = GameRigRenderer(mesh:mesh,rig:rig,material:SCNMaterial())
        var body: SCNNode?
        renderer.root.enumerateChildNodes { node,_ in if node.skinner != nil { body = node } }
        let skin = body!.skinner!
        precondition(skin.bones.count == 16)
        precondition(skin.boneWeights.vectorCount == mesh.positions.count/3 && skin.boneIndices.vectorCount == mesh.positions.count/3)
        let binding = GameSkinBinding.make(mesh:mesh,rig:rig)
        var poses = rig.samplePose(time:0.25)
        // Include all three Euler axes and multiple parent levels; simple walks
        // alone would not catch a different Euler order in an exported runtime.
        poses[0] = GameJointRotation(x:17,y:33,z:-11)
        poses[4] = GameJointRotation(x:31,y:27,z:-82)
        poses[5] = GameJointRotation(x:-21,y:63,z:7)
        renderer.poseRotations(poses)
        let cpu = binding.deformedPositions(mesh:mesh,rig:rig,rotations:poses)
        for vertex in stride(from:0,to:mesh.positions.count/3,by:13) {
            let bone = mesh.jointIndices![vertex], joint = rig.joints[bone], i = vertex*3
            let p = SCNVector3(Double(mesh.positions[i])-joint.x,Double(mesh.positions[i+1])-joint.y,Double(mesh.positions[i+2])-joint.z)
            let actual = skin.bones[bone].convertPosition(p,to:renderer.root)
            near(Double(actual.x),Double(cpu[i]),"SceneKit/CPU X",tolerance:0.00005)
            near(Double(actual.y),Double(cpu[i+1]),"SceneKit/CPU Y",tolerance:0.00005)
            near(Double(actual.z),Double(cpu[i+2]),"SceneKit/CPU Z",tolerance:0.00005)
        }
        renderer.pose(time:0.25,walking:true)
        near(Double(skin.bones[10].eulerAngles.x),28 * .pi/180)
        renderer.pose(time:0.25,walking:false)
        near(Double(skin.bones[10].eulerAngles.x),0)
        near(Double(skin.bones[4].eulerAngles.z),-78 * .pi/180,"Generated idle relaxes arms")
        renderer.guides(selected:5)
        precondition(renderer.root.childNode(withName:"rig-joint-5",recursively:true) != nil,"Joint markers must be selectable")
        let oldRenderer = GameRigRenderer(mesh:mesh,rig:.humanoid(),material:SCNMaterial())
        oldRenderer.pose(time:0.13,walking:true)
        precondition(oldRenderer.root.childNode(withName:"Left thigh",recursively:true)!.eulerAngles.x != 0)
        oldRenderer.pose(time:0.13,walking:false)
        near(Double(oldRenderer.root.childNode(withName:"Left arm",recursively:true)!.eulerAngles.z),0,"Legacy rig remains T-pose at rest")
        print("PASS: real SCNSkinner bones/weights, SceneKit vs CPU Euler/deformation parity, relaxed idle, legacy walk and pickable rig dots")
    }
    #endif
}
