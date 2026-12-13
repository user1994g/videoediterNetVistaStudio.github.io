import Foundation
import AppKit

@main struct GameCharacterExportChecks {
    static func main() throws {
        let fm = FileManager.default
        let root = CommandLine.arguments.count > 1 ? URL(fileURLWithPath:CommandLine.arguments[1]) : fm.temporaryDirectory.appendingPathComponent("netvista-character-export-"+UUID().uuidString)
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        var generated = try GameCharacterBuilder.build(settings:GameCharacterSettings())
        var custom = GameAnimationClip(name:"Custom three-axis",duration:1.2,loop:true)
        custom.keyframes = [GameJointKeyframe(joint:0,time:0.1,x:12,y:-16,z:7),GameJointKeyframe(joint:0,time:0.8,x:-9,y:11,z:18),
                            GameJointKeyframe(joint:4,time:0.2,x:15,y:20,z:-70),GameJointKeyframe(joint:4,time:1.0,x:-28,y:-9,z:-90),
                            GameJointKeyframe(joint:5,time:0.1,x:7,y:12,z:15),GameJointKeyframe(joint:5,time:0.9,x:20,y:39,z:48)]
        generated.rig.clips?.append(custom)
        let model = GameAsset(path:"character/person.nvmesh",data:try JSONEncoder().encode(generated.mesh))
        // A real four-colour sprite sheet checks independent UV frame selection.
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:2,pixelsHigh:2,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:8,bitsPerPixel:32)!
        let rgba: [UInt8] = [255,0,0,255,0,255,0,255,0,0,255,255,255,255,0,255]
        for (i,value) in rgba.enumerated() { bitmap.bitmapData![i] = value }
        let image = GameAsset(path:"sprites/sheet.png",data:bitmap.representation(using:.png,properties:[:])!)
        var person = GameObject(name:"Animated person",kind:.model,size:6); person.modelID = model.id; person.rig = generated.rig
        let condition = GameAction(kind:.ifKey,text:"movement"), walk = GameAction(kind:.walk,value:1.25), stop = GameAction(kind:.stopAnimation)
        var rule = GameRule(actions:[condition,walk,stop])
        rule.graph = GameGraph(wires:[GameWire(from:rule.id,to:condition.id),GameWire(from:condition.id,port:.yes,to:walk.id),GameWire(from:condition.id,port:.no,to:stop.id)])
        person.rules = [rule]
        var sprite = GameObject(name:"Sheet",kind:.sprite,x:-4,y:2,size:2,imageID:image.id)
        sprite.spriteSheet = GameSpriteSheet(columns:2,rows:2,frames:4,fps:10)
        sprite.rules = [GameRule(event:.keyHeld,key:"d",actions:[GameAction(kind:.spriteAnimation,value:1.5)]),GameRule(event:.keyHeld,key:"space",actions:[GameAction(kind:.stopAnimation)])]
        var game = GameProject.starter(.threeD); game.name = "Character export regression"; game.assets = [model,image]; game.objects = [person,sprite]
        try game.validate()
        let binding = GameSkinBinding.make(mesh:generated.mesh,rig:generated.rig)
        var samples: [[String:Any]] = []
        for clip in generated.rig.clips ?? [] {
            var rig = generated.rig; rig.activeClipID = clip.id
            for time in [-0.2,0,0.125,0.31,0.75,1,1.4] {
                let pose = rig.samplePose(time:time), positions = binding.deformedPositions(mesh:generated.mesh,rig:rig,rotations:pose)
                samples.append(["rig":try json(rig),"time":time,"walking":true,"pose":pose.map { [$0.x,$0.y,$0.z] },"positions":positions])
            }
        }
        var held = custom; held.loop = false; held.name = "Held"
        var holdRig = generated.rig; holdRig.clips = [held]; holdRig.activeClipID = held.id
        for time in [-0.2,0,0.45,2.0] {
            let pose = holdRig.samplePose(time:time)
            samples.append(["rig":try json(holdRig),"time":time,"walking":true,"pose":pose.map { [$0.x,$0.y,$0.z] },"positions":binding.deformedPositions(mesh:generated.mesh,rig:holdRig,rotations:pose)])
        }
        let idle = generated.rig.clips!.first { $0.name == "Idle" }!
        let idlePose = idle.sample(time:0.3,jointCount:generated.rig.joints.count)
        samples.append(["rig":try json(generated.rig),"time":0.3,"walking":false,"pose":idlePose.map { [$0.x,$0.y,$0.z] },"positions":binding.deformedPositions(mesh:generated.mesh,rig:generated.rig,rotations:idlePose)])
        var legacy = generated.rig; legacy.clips = nil; legacy.activeClipID = nil
        for walking in [false,true] {
            let time = 0.13, swing = walking ? sin(time*legacy.speed * .pi*2)*legacy.stride : 0
            let pose = legacy.joints.map { j -> GameJointRotation in
                let sign = j.name.hasPrefix("Left") ? 1.0 : -1.0
                return GameJointRotation(x:j.name.contains("thigh") ? swing*sign : j.name.contains("knee") ? max(0,-swing*sign)*0.7 : j.name.contains("arm") ? -swing*sign : 0,z:walking && j.name.contains("arm") ? -sign*90 : 0)
            }
            samples.append(["rig":try json(legacy),"time":time,"walking":walking,"pose":pose.map { [$0.x,$0.y,$0.z] },"positions":binding.deformedPositions(mesh:generated.mesh,rig:legacy,rotations:pose)])
        }
        var runtime = GamePlayState(objects:game.objects,dimension:.threeD)
        var trace: [[String:Any]] = []
        for frame in 0..<100 {
            let keys: Set<String> = frame < 10 ? [] : frame < 35 ? ["d"] : frame < 55 ? ["space"] : ["d"]
            runtime.step(keys:keys,seconds:0.05)
            trace.append(["keys":Array(keys),"times":Dictionary(uniqueKeysWithValues:runtime.animationTimes.map { ($0.key.uuidString,$0.value) }),"animations":Dictionary(uniqueKeysWithValues:runtime.animations.map { ($0.key.uuidString,$0.value) })])
        }
        let expected: [String:Any] = ["samples":samples,"trace":trace]
        for target in [GameExportTarget.threeJS,.python] {
            let destination = root.appendingPathComponent(target == .threeJS ? "character-js" : "character-python")
            try GameExporter.export(game,to:destination,target:target)
            try JSONSerialization.data(withJSONObject:expected).write(to:destination.appendingPathComponent("expected.json"))
        }
        print("PASS: generated person and sprite animations export to both source targets; \(samples.count) pose and 100-frame timing fixtures")
        print("EXPORT_FIXTURES=\(root.path)")
    }
    static func json<T:Encodable>(_ value:T) throws -> Any { try JSONSerialization.jsonObject(with:JSONEncoder().encode(value)) }
}
