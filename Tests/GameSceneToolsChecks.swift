import Foundation
import Cocoa

@main struct GameSceneToolsChecks {
    static func main() throws {
        for dimension in [GameDimension.twoD,.threeD] {
            var project = GameProject.starter(dimension)
            var actor = GameObject(name:"Actor",kind:.block)
            let contact = GameObject(name:"Target",kind:.coin,x:3)
            let move = GameAction(kind:.move,targetID:contact.id,x:1)
            let variable = GameAction(kind:.setVariable,value:1,text:"patrol_"+actor.id.uuidString)
            var rule = GameRule(event:.touch,otherID:contact.id,actions:[move,variable]); rule.graph = .chain(rule); actor.rules = [rule]
            project.objects = [actor,contact]
            GameLevelEditing.sync(&project)
            let first = project.activeSceneID!
            let empty = try GameLevelEditing.add(to:&project,name:"Second level")
            precondition(project.objects.isEmpty && project.scenes!.count == 2)
            try GameLevelEditing.switchLevel(in:&project,to:first)
            precondition(project.objects == [actor,contact])
            project.objects[0].x = 7
            // Switching must capture live edits without requiring a save first.
            try GameLevelEditing.switchLevel(in:&project,to:empty)
            try GameLevelEditing.switchLevel(in:&project,to:first)
            precondition(project.objects[0].x == 7)
            let copy = try GameLevelEditing.duplicate(in:&project,id:first)
            precondition(project.activeSceneID == copy && project.objects[0].id != actor.id)
            let copied = project.objects[0], copiedContact = project.objects[1]
            precondition(copied.rules[0].otherID == copiedContact.id)
            precondition(copied.rules[0].actions[0].targetID == copiedContact.id)
            precondition(copied.rules[0].actions[1].text == "patrol_"+copied.id.uuidString)
            precondition(copied.rules[0].id != rule.id && copied.rules[0].actions[0].id != move.id)
            try copied.rules[0].graph!.validate(rule:copied.rules[0]); try project.validate()
            try GameLevelEditing.rename(in:&project,id:copy,name:"  Copied level  ")
            precondition(project.scenes!.last!.name == "Copied level")
            let before = project
            do { try GameLevelEditing.rename(in:&project,id:copy,name:""); preconditionFailure("Empty level name accepted") } catch {}
            precondition(project == before)
            do { try GameLevelEditing.switchLevel(in:&project,to:UUID()); preconditionFailure("Missing level opened") } catch {}
            precondition(project == before)
            try GameLevelEditing.remove(in:&project,id:copy)
            precondition(project.scenes!.count == 2 && project.activeSceneID == first && project.objects[0].x == 7)
            try GameLevelEditing.remove(in:&project,id:empty)
            do { try GameLevelEditing.remove(in:&project,id:first); preconditionFailure("Last level removed") } catch {}
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("scene-tools-"+UUID().uuidString+".netvistagame")
            defer { try? FileManager.default.removeItem(at:url) }
            try project.save(to:url); let restored = try GameProject.open(url); precondition(restored == project)
            print("PASS: \(dimension.rawValue) level switch/live-edit capture, independent graph duplication, atomic invalid changes, rename/delete and save/reopen")
        }
        var project = GameProject.starter(.twoD); GameLevelEditing.sync(&project)
        for i in 1..<32 { try GameLevelEditing.add(to:&project,name:"Level \(i)") }
        let beforeLimit = project
        do { try GameLevelEditing.add(to:&project,name:"Overflow"); preconditionFailure("Level limit ignored") } catch {}
        precondition(project == beforeLimit)

        var linked = GameProject.starter(.twoD); GameLevelEditing.sync(&linked)
        let origin = linked.activeSceneID!
        var door = GameObject(name:"Door",kind:.block)
        door.rules = [GameRule(event:.keyPressed,key:"e",actions:[GameAction(kind:.loadScene,text:origin.uuidString)])]
        linked.objects = [door]; GameLevelEditing.sync(&linked)
        let duplicateID = try GameLevelEditing.duplicate(in:&linked,id:origin)
        precondition(linked.objects[0].rules[0].actions[0].text == duplicateID.uuidString,"Duplicated self-transitions must point to the new level")
        try GameLevelEditing.switchLevel(in:&linked,to:origin)
        linked.objects[0].rules[0].actions[0].text = duplicateID.uuidString
        GameLevelEditing.sync(&linked)
        try GameLevelEditing.remove(in:&linked,id:duplicateID)
        precondition(linked.objects[0].rules[0].actions.isEmpty && !linked.objects[0].rules[0].enabled,"Removing a destination must clean up incoming scene nodes")
        try linked.validate()
        print("PASS: duplicated self-transitions and deletion of referenced scene destinations")

        for kind in GameBuiltInSprite.allCases {
            let raster = GameSpriteLibrary.raster(kind), pair = try GameSpriteLibrary.make(kind,dimension:.twoD)
            precondition(raster.bytes.count == raster.width*raster.height*4)
            let image = NSImage(data:pair.asset.data)!
            precondition(image.size.width == Double(raster.width) && image.size.height == Double(raster.height))
            precondition(pair.object.imageID == pair.asset.id)
            let placed3D = try GameSpriteLibrary.make(kind,dimension:.threeD)
            precondition(abs(placed3D.object.y-placed3D.object.size*placed3D.object.scaleY/2 - (-0.5)) < 0.000001,"3D sprites must rest on the floor, not be half buried")
            precondition(pair.object.y == 0,"2D artwork must retain its existing scene origin")
            var game = GameProject.starter(.twoD); game.assets = [pair.asset]; game.objects = [pair.object]; try game.validate()
            if kind == .player {
                precondition(pair.object.spriteSheet?.frames == 4)
                var runtime = GamePlayState(objects:[pair.object]); runtime.step(keys:["d"],seconds:0.05)
                precondition(runtime.objects[0].x > 0 && runtime.animations[pair.object.id] == "sprite")
                runtime.step(keys:[],seconds:0.05); precondition(runtime.animations[pair.object.id] == nil)
            }
        }
        let sheet = GameSpriteLibrary.raster(.player)
        for index in 0..<4 {
            let frame = GameSpriteLibrary.preview(.player,frame:index)
            precondition(frame.width == 32 && frame.height == 32)
            for row in 0..<32 {
                precondition(Array(frame.bytes[row*32*4..<(row+1)*32*4]) == Array(sheet.bytes[(row*128+index*32)*4..<(row*128+index*32+32)*4]))
            }
        }
        precondition(GameSpriteLibrary.preview(.player,frame:0) != GameSpriteLibrary.preview(.player,frame:1),"Animated preview must use real distinct frames")
        precondition(GameSpriteLibrary.preview(.tree) == GameSpriteLibrary.raster(.tree),"Static sprite previews must not be cropped")
        var raster = GamePixelRaster(width:16,height:16)
        raster.pixel(3,4,"#FF0080"); precondition(Array(raster.bytes[(4*16+3)*4..<(4*16+3)*4+4]) == [255,0,128,255])
        raster.pixel(3,4,nil); precondition(raster.bytes.allSatisfy { $0 == 0 })
        raster.pixel(-1,100,"#FF0000"); precondition(raster.bytes.allSatisfy { $0 == 0 })
        raster.rect(30,30,5,5,"#FF0000"); raster.ellipse(30,30,5,5,"#FF0000"); raster.rect(0,0,-1,0,"#FF0000")
        precondition(raster.bytes.allSatisfy { $0 == 0 },"Drawing completely outside the canvas must be a safe no-op")
        precondition(raster.cropped(x:-1,y:0,width:1,height:1) == nil && raster.cropped(x:15,y:0,width:2,height:1) == nil)
        print("PASS: 32-level limit, seven sprite PNGs, correct 3D ground placement, runtime-sized frame previews, player nodes and safe pixel painting")
    }
}
