import Cocoa

/// A complete small, editable reference game. Its scenes, gates and even its
/// help card are standard project objects/rules; no hidden runtime behavior.
enum GameStarterAdventure {
    static let title = "Mosswood Signal"

    static func make(_ dimension:GameDimension) throws -> GameProject {
        let is3D = dimension == .threeD
        let trailID = UUID(), lookoutID = UUID()
        var assets:[GameAsset] = []
        var artwork:[GameBuiltInSprite:GameObject] = [:]
        for kind in [GameBuiltInSprite.coin,.tree,.leaves,.crate] {
            let built = try GameSpriteLibrary.make(kind,dimension:dimension)
            assets.append(built.asset); artwork[kind] = built.object
        }
        var actor:GameObject
        if is3D {
            var appearance = GameCharacterSettings()
            appearance.shirtColour = "#25B8B0"
            appearance.trousersColour = "#233447"
            let built = try GameCharacterBuilder.build(settings:appearance)
            let mesh = GameAsset(path:"starter/walker.nvmesh",data:try JSONEncoder().encode(built.mesh))
            guard let image = GameCharacterStudioViewController.paletteTexture(appearance),
                  let bitmap = image.representations.first as? NSBitmapImageRep,
                  let png = bitmap.representation(using:.png,properties:[:]) else {
                throw GameProjectError.invalid("Could not create the starter character palette.")
            }
            let palette = GameAsset(path:"starter/walker-palette.png",data:png)
            assets += [mesh,palette]
            actor = GameObject(name:"Trail walker",kind:.model,size:appearance.height,imageID:palette.id)
            actor.modelID = mesh.id; actor.rig = built.rig; actor.characterSettings = appearance
        } else {
            let built = try GameSpriteLibrary.make(.player,dimension:dimension)
            assets.append(built.asset); actor = built.object; actor.name = "Trail walker"; actor.size = 1.55
        }
        place(&actor,x:-7,north:0,is3D:is3D)
        try GamePlayerSetup.configure(&actor,speed:4)
        var beaconActor = GameLevelEditing.duplicateObjects([actor])[0]
        place(&beaconActor,x:-6,north:0,is3D:is3D)

        func sprite(_ kind:GameBuiltInSprite,_ name:String,x:Double,north:Double,size:Double) -> GameObject {
            // Only the texture is shared. IDs and edits belong to each level.
            var object = artwork[kind]!
            object.id = UUID(); object.name = name; object.size = size
            place(&object,x:x,north:north,is3D:is3D)
            return object
        }
        func block(_ name:String,x:Double,north:Double,width:Double,depth:Double,height:Double = 1,
                   colour:String,solid:Bool = false) -> GameObject {
            var object = GameObject(name:name,kind:.block)
            object.scaleX = width; object.scaleY = is3D ? height : depth; object.scaleZ = is3D ? depth : 1
            place(&object,x:x,north:north,is3D:is3D)
            object.colour = colour; object.solid = solid
            return object
        }
        func terrain(_ name:String,ground:String,edge:String) -> [GameObject] {
            var floor = block(name,x:0,north:0,width:19,depth:11,height:0.4,colour:ground)
            if is3D { floor.y = -0.7 } // top is -0.5; walker rests on that plane
            return [
                floor,
                block("North boundary",x:0,north:5.4,width:19,depth:0.45,height:0.72,colour:edge,solid:true),
                block("South boundary",x:0,north:-5.4,width:19,depth:0.45,height:0.72,colour:edge,solid:true),
                block("West boundary",x:-9.45,north:0,width:0.45,depth:10.8,height:0.72,colour:edge,solid:true),
                block("East boundary",x:9.45,north:0,width:0.45,depth:10.8,height:0.72,colour:edge,solid:true)
            ]
        }
        var trail = terrain("Mossy clearing",ground:"#1F3B37",edge:"#34574B")
        trail += [
            block("Worn footpath",x:0,north:0,width:16,depth:2.6,height:0.02,colour:"#38574D"),
            sprite(.tree,"North cedar",x:-6.3,north:3.85,size:3),
            sprite(.tree,"Gate cedar",x:6.3,north:3.9,size:3.3),
            sprite(.tree,"South cedar",x:0,north:-4,size:3),
            sprite(.leaves,"Ferns near entry",x:-7,north:1.65,size:1.1),
            sprite(.leaves,"Ferns near gate",x:5.6,north:-2.4,size:1.35),
            block("Fallen stone - walk around",x:-0.6,north:0,width:1.2,depth:2.1,height:0.95,colour:"#526A65",solid:true)
        ]
        // Ordering matters: the walker moves first, pickups score second, then
        // the gate checks contact AND score in the same frame.
        trail.append(actor)
        let markers:[(Double,Double)] = [(-4,0),(1,2.6),(4,-1.65)]
        for (i,point) in markers.enumerated() {
            var marker = sprite(.coin,"Gold trail marker \(i+1)",x:point.0,north:point.1,size:1.05)
            if is3D { marker.y = 0.36 }
            marker.rules = [chain(.touch,other:actor.id,[GameAction(kind:.score,value:1),GameAction(kind:.destroy)])]
            trail.append(marker)
        }
        // The gate is a visible marker, not a solid wall; a contact condition
        // must remain true while the player stands within the gate marker.
        var gate = block("Teal gate",x:7.35,north:0,width:1.5,depth:2.2,height:2.1,colour:"#30C3B5")
        if is3D { gate.opacity = 0.82 }
        let touching = GameAction(kind:.ifTouch,targetID:actor.id)
        let ready = GameAction(kind:.ifScore,value:Double(markers.count))
        let load = GameAction(kind:.loadScene,text:lookoutID.uuidString)
        let travel = branching(.update,[touching,ready,load],links:[(0,.yes,1),(1,.yes,2)])
        let locked = GameAction(kind:.dialogue,value:3,text:"The teal gate needs all 3 gold markers. The upper one is past the stone.")
        let notice = branching(.touch,[readyWithNewID(ready),locked],other:actor.id,links:[(0,.no,1)])
        gate.rules = [travel,notice]
        trail.append(gate)
        var guide = screen("Trail guide","01   MOSSWOOD TRAIL\nWASD / arrows  -  Collect 3 gold markers. Enter the teal gate.",colour:"#B6F2DA")
        guide.rules = [try GameDialogueRecipe.rule(text:"Follow the gold markers. Go around the fallen stone, then find the teal gate to the east.",duration:4,trigger:.afterDelay,delay:0.5)]
        trail.append(guide)
        trail += try progressCards(total:markers.count)
        trail.append(try helpCard("MOSSWOOD FIELD GUIDE\nCollect all 3 markers. The teal gate checks your score when you enter. Go around the stone to reach the upper marker.\nSpace closes this guide."))

        var lookout = terrain("Lookout deck",ground:"#333846",edge:"#545368")
        lookout += [
            block("Lookout approach",x:0,north:0,width:15,depth:2.4,height:0.02,colour:"#454955"),
            sprite(.leaves,"Lookout leaves",x:3.7,north:-3.0,size:1.45),
            sprite(.tree,"Lookout spruce",x:-5,north:3.8,size:3.3),
            sprite(.crate,"Supply crate",x:-1.8,north:3.7,size:1.45),
            block("Lookout stone",x:1.15,north:0,width:1.35,depth:2.6,height:1.15,colour:"#777989",solid:true),
            beaconActor
        ]
        var ended = screen("Signal complete","SIGNAL RESTORED\nYou reached the lookout.\nRestart to run the trail again, or Stop to make it your own.",x:0.22,y:0.30,width:0.56,height:0.36,font:30,colour:"#FFE5AE")
        ended.visible = false
        var beacon = block("Amber beacon",x:6.25,north:1.8,width:1.6,depth:1.6,height:2.35,colour:"#E9AA54")
        beacon.rules = [chain(.touch,other:beaconActor.id,[
            GameAction(kind:.setVariable,value:1,text:"signal_restored"),
            GameAction(kind:.show,targetID:ended.id)
        ])]
        lookout.append(beacon)
        var heading = screen("Lookout guide","02   THE LOOKOUT\nWalk around the stone. Touch the amber beacon to restore the signal.",colour:"#FFE0A2")
        heading.rules = [try GameDialogueRecipe.rule(text:"The lookout is ahead. Touch the amber beacon to bring the signal back.",duration:4,trigger:.afterDelay,delay:0.5)]
        lookout += [heading,try helpCard("LOOKOUT FIELD GUIDE\nTouch the amber beacon on the far side of the stone. The completion card stays visible until you restart or stop Play.\nSpace closes this guide."),ended]

        var project = GameProject.starter(dimension)
        project.name = "\(title) - \(dimension.rawValue)"
        project.assets = assets
        project.scenes = [GameLevel(id:trailID,name:"Mosswood Trail",objects:trail),GameLevel(id:lookoutID,name:"Signal Lookout",objects:lookout)]
        project.activeSceneID = trailID; project.objects = trail
        try project.validate()
        return project
    }

    private static func place(_ object:inout GameObject,x:Double,north:Double,is3D:Bool) {
        object.x = x
        if is3D { object.y = object.size*object.scaleY/2-0.5; object.z = -north }
        else { object.y = north; object.z = 0 }
    }
    private static func chain(_ event:GameEvent,other:UUID? = nil,_ actions:[GameAction])->GameRule {
        var rule = GameRule(event:event,otherID:other,actions:actions); rule.graph = .chain(rule); return rule
    }
    private static func branching(_ event:GameEvent,_ actions:[GameAction],other:UUID? = nil,links:[(Int,GamePort,Int)])->GameRule {
        var rule = GameRule(event:event,otherID:other,actions:actions)
        var graph = GameGraph.chain(rule)
        graph.wires = [GameWire(from:rule.id,to:actions[0].id)] + links.map { from,port,to in
            GameWire(from:actions[from].id,port:port,to:actions[to].id)
        }
        rule.graph = graph
        return rule
    }
    private static func readyWithNewID(_ action:GameAction)->GameAction {
        var result = action; result.id = UUID(); return result
    }
    private static func screen(_ name:String,_ text:String,x:Double = 0.05,y:Double = 0.115,width:Double = 0.90,
                               height:Double = 0.16,font:Double = 25,colour:String = "#F6F9FF") -> GameObject {
        var object = GameObject(name:name,kind:.empty)
        var screen = GameScreenElement()
        screen.text = text; screen.x = x; screen.y = y; screen.width = width; screen.height = height
        screen.fontSize = font; screen.textColour = colour; screen.backgroundColour = "#132521"; screen.backgroundOpacity = 0.86
        object.screen = screen
        return object
    }
    private static func progressCards(total:Int) throws -> [GameObject] {
        // A compact portable score readout built with ordinary Show/Hide nodes.
        // Draw order overlays later stages; the previous card is hidden on a
        // score threshold so no text ever bleeds through a later card.
        var cards = (0...total).map { count in
            screen("Marker count \(count)","MARKERS  \(count) / \(total)    |    E guide",x:0.05,y:0.28,width:0.44,height:0.11,font:21,
                   colour:count == total ? "#A7FFD6" : "#FFDB8C")
        }
        for i in cards.indices where i > 0 {
            cards[i].visible = false
            let threshold = GameAction(kind:.ifScore,value:Double(i))
            cards[i].rules = [branching(.update,[threshold,GameAction(kind:.hide,targetID:cards[i-1].id),GameAction(kind:.show)],links:[(0,.yes,1),(1,.next,2)])]
            try cards[i].rules[0].graph?.validate(rule:cards[i].rules[0])
        }
        return cards
    }
    private static func helpCard(_ text:String) throws -> GameObject {
        var guide = screen("Keyboard help",text,x:0.16,y:0.42,width:0.68,height:0.32,font:25)
        try GamePopupControls.configure(&guide)
        return guide
    }
}
