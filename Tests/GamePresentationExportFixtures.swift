import Foundation

@main struct GamePresentationExportFixtures {
    static func main() throws {
        let root = URL(fileURLWithPath:CommandLine.arguments[1])
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        var wav = Data()
        func bytes(_ value:String) { wav.append(contentsOf:value.utf8) }
        func u16(_ value:UInt16) { var little=value.littleEndian; withUnsafeBytes(of:&little) { wav.append(contentsOf:$0) } }
        func u32(_ value:UInt32) { var little=value.littleEndian; withUnsafeBytes(of:&little) { wav.append(contentsOf:$0) } }
        let samples=1600
        bytes("RIFF");u32(UInt32(36+samples*2));bytes("WAVEfmt ");u32(16);u16(1);u16(1);u32(8000);u32(16000);u16(2);u16(16);bytes("data");u32(UInt32(samples*2))
        for n in 0..<samples { u16(UInt16(bitPattern:Int16(sin(Double(n)*440*2*Double.pi/8000)*2000))) }
        for dimension in [GameDimension.twoD,.threeD] {
            var project=GameProject.starter(dimension)
            project.name="Presentation \(dimension.rawValue)"
            let sound=GameAsset(path:"audio/tone.wav",data:wav);project.assets=[sound]
            var actor=GameObject(name:"Player",kind:.block)
            actor.rules=[GameRule(actions:[GameAction(kind:.keyboard,value:4)]),
                         GameRule(event:.once,interval:0.1,actions:[GameAction(kind:.dialogue,value:0.15,text:"Hello <script> & friends")])]
            var hud=GameObject(name:"HUD",kind:.empty)
            var screen=GameScreenElement();screen.text="OBJECTIVE\nReach the blue door <b>literal</b>";screen.backgroundOpacity=0.8;screen.y=0.12;screen.height=0.24;hud.screen=screen
            var speaker=GameObject(name:"Speaker",kind:.empty,x:2)
            var audio=GameSpeaker();audio.assetID=sound.id;audio.autoplay=true;audio.loop=true;speaker.speaker=audio
            speaker.rules=[GameRule(actions:[GameAction(kind:.playSound)]),GameRule(event:.keyPressed,key:"e",actions:[GameAction(kind:.stopSound)])]
            var area=GameObject(name:"Door area",kind:.empty,x:4)
            area.rules=[GameRule(event:.touch,otherID:actor.id,actions:[GameAction(kind:.dialogue,value:2,text:"You reached the door.")])]
            project.objects=[actor,hud,speaker,area];GameLevelEditing.sync(&project)
            try project.save(to:root.appendingPathComponent(dimension.rawValue+".netvistagame"))
            try GameNativeExporter.export(project,to:root.appendingPathComponent(dimension.rawValue+"-native"))
            try GameExporter.export(project,to:root.appendingPathComponent(dimension.rawValue+"-web"),target:.threeJS)
            try GameExporter.export(project,to:root.appendingPathComponent(dimension.rawValue+"-python"),target:.python)
            print("PASS: \(dimension.rawValue) screen, timed dialogue, contact area and audio source export")
        }
    }
}
