import Foundation
import AppKit

@main struct GameNativeExportChecks {
    static func main() throws {
        let root=URL(fileURLWithPath:CommandLine.arguments.count>1 ? CommandLine.arguments[1] : "/private/tmp/netvista-native-fixtures-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:4,pixelsHigh:1,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:16,bitsPerPixel:32)!
        let colours:[UInt8]=[240,70,30,255,30,220,100,255,40,100,240,255,240,210,30,255]
        colours.withUnsafeBytes { bitmap.bitmapData!.update(from:$0.bindMemory(to:UInt8.self).baseAddress!,count:16) }
        let png=bitmap.representation(using:.png,properties:[:])!
        for dimension in [GameDimension.twoD,.threeD] {
            var game=GameProject.starter(dimension);game.name="NetVista \(dimension.rawValue) — \"native\" test";GameLevelEditing.sync(&game)
            let first=game.activeSceneID!, image=GameAsset(path:"textures/colours.png",data:png);game.assets=[image]
            var actor=GameObject(name:"Node player",kind:.sprite,x:-2,y:dimension == .threeD ? 1.5 : 0,size:4,imageID:image.id)
            actor.spriteSheet=GameSpriteSheet(columns:4,rows:1,frames:4,fps:8)
            let keyboard=GameAction(kind:.keyboard,value:4),condition=GameAction(kind:.ifKey,text:"movement"),animation=GameAction(kind:.spriteAnimation,value:1),stop=GameAction(kind:.stopAnimation)
            var rule=GameRule(actions:[keyboard,condition,animation,stop]);rule.graph=GameGraph(wires:[.init(from:rule.id,to:keyboard.id),.init(from:keyboard.id,to:condition.id),.init(from:condition.id,port:.yes,to:animation.id),.init(from:condition.id,port:.no,to:stop.id)])
            actor.rules=[rule]
            let source="""
            #include "netvista.hpp"
            #include <any>
            #include <vector>
            #include <iostream>
            int counter = 0;
            void on_start(const nv::Input&, nv::Commands& out) { counter=0; std::any n=3; out.score(std::any_cast<int>(n)); }
            void on_update(const nv::Input&, nv::Commands& out) { std::vector<int> a{2}; ++counter; out.move(a[0],0,0); out.opacity(counter<=60 ? 1 : 0); }
            """
            let script=GameScript(name:"My source",source:source)
            var coded=GameObject(name:"C++ object",kind:.block,x:3,y:2);coded.scriptID=script.id
            var other=coded;other.id=UUID();other.name="Same source independent globals";other.y=4
            game.scripts=[script];game.objects=[actor,coded,other]
            if dimension == .threeD {
                let person=try GameCharacterBuilder.build(settings:GameCharacterSettings())
                let mesh=GameAsset(path:"person.nvmesh",data:try JSONEncoder().encode(person.mesh));game.assets.append(mesh)
                var body=GameObject(name:"Rigged person",kind:.model,x:1,y:1.5,size:4,imageID:image.id);body.modelID=mesh.id;body.rig=person.rig
                body.rules=[GameRule(event:.start,actions:[GameAction(kind:.walk,value:1)])];game.objects.append(body)
            }
            GameLevelEditing.sync(&game)
            let second=try GameLevelEditing.add(to:&game,name:"Second level")
            var next=GameObject(name:"Next level",kind:.sprite,x:0,y:2,size:4,imageID:image.id)
            next.rules=[GameRule(event:.start,actions:[GameAction(kind:.score,value:7)])];game.objects=[next];GameLevelEditing.sync(&game)
            try GameLevelEditing.switchLevel(in:&game,to:first)
            game.objects[0].rules.append(GameRule(event:.keyPressed,key:"e",actions:[GameAction(kind:.loadScene,text:second.uuidString),GameAction(kind:.score,value:1000)]))
            GameLevelEditing.sync(&game)
            let folder=root.appendingPathComponent(dimension.rawValue)
            try GameNativeExporter.export(game,to:folder)
            precondition(FileManager.default.fileExists(atPath:folder.appendingPathComponent("scripts/script_1.cpp").path),"Shared scripts need isolated wrappers per object")
            precondition(FileManager.default.fileExists(atPath:folder.appendingPathComponent("licenses/raylib-LICENSE.txt").path))
            let before=try Data(contentsOf:folder.appendingPathComponent("project_data.cpp"))
            do{try GameNativeExporter.export(game,to:folder);preconditionFailure("Existing export overwritten")}catch{}
            let after=try Data(contentsOf:folder.appendingPathComponent("project_data.cpp"));precondition(after==before)
            var state=GamePlayState(objects:game.objects,dimension:dimension)
            for _ in 0..<60 { state.step(keys:["d"],seconds:1.0/60) }
            // Keep native expected state to compare node interpretation separately
            // from the explicitly synchronous C++ export callbacks.
            try JSONEncoder().encode(state.objects).write(to:folder.appendingPathComponent("native-expected.json"))
            var expectedHeader="#pragma once\n#include <vector>\nstatic const std::vector<double> expectedNodeX={"+state.objects.map{String($0.x)}.joined(separator:",")+"};\n"
            if dimension == .threeD {
                let body=game.objects.last!,mesh=try GameMesh.read(game.assets.first{$0.id==body.modelID}!),rig=body.rig!,pose=rig.samplePose(time:0.31)
                let binding=GameSkinBinding.make(mesh:mesh,rig:rig)
                let expected:[String:Any]=["rotations":pose.map{[$0.x,$0.y,$0.z]},"positions":binding.deformedPositions(mesh:mesh,rig:rig,rotations:pose)]
                try JSONSerialization.data(withJSONObject:expected).write(to:folder.appendingPathComponent("skin-expected.json"))
                expectedHeader += "static const std::vector<float> expectedSkin={"+binding.deformedPositions(mesh:mesh,rig:rig,rotations:pose).map{String(Double($0))+"f"}.joined(separator:",")+"};\n"
            } else {
                expectedHeader += "static const std::vector<float> expectedSkin={};\n"
            }
            try Data(expectedHeader.utf8).write(to:folder.appendingPathComponent("expected.hpp"))
            print("PASS: \(dimension.rawValue) real native export source, C++ attachments, scenes/assets, escaping and no-overwrite")
        }
        precondition(GameNativeExporter.cpp("\"; exit(1); //\n💚").contains("\\\""))
        print("NATIVE_EXPORT_FIXTURES=\(root.path)")
    }
}
