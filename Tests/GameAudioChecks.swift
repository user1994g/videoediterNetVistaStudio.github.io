import Foundation
import AVFoundation

@main struct GameAudioChecks {
    static func main() throws {
        var speaker = GameSpeaker(); speaker.radius = 10
        let listener = GameObject(name:"Player",kind:.block)
        var keyboard = GameObject(name:"Controlled",kind:.sprite); keyboard.rules = [GameRule(actions:[GameAction(kind:.keyboard)])]
        var scripted = GameObject(name:"Script controlled",kind:.sprite); scripted.scriptID = UUID()
        let scenery = GameObject(name:"Scenery",kind:.block,x:30)
        precondition(GameAudioMix.listener(in:GamePlayState(objects:[scenery])) == nil)
        precondition(GameAudioMix.listener(in:GamePlayState(objects:[scenery,scripted,keyboard]))?.id == scripted.id)
        scripted.visible = false
        precondition(GameAudioMix.listener(in:GamePlayState(objects:[scenery,scripted,keyboard]))?.id == keyboard.id)
        var source = GameObject(name:"Sound",kind:.empty,x:5)
        let side = GameAudioMix.values(speaker:speaker,source:source,listener:listener,dimension:.twoD)
        precondition(abs(side.volume-0.5)<0.0001 && abs(side.pan-0.5)<0.0001)
        let origin = GameAudioMix.values(speaker:speaker,source:source,listener:nil,dimension:.twoD)
        precondition(origin == side,"No player must use the world origin like the exports")
        source.x = -20
        let far = GameAudioMix.values(speaker:speaker,source:source,listener:listener,dimension:.threeD)
        precondition(far.volume == 0 && far.pan == -1)
        speaker.spatial = false
        precondition(GameAudioMix.values(speaker:speaker,source:source,listener:listener,dimension:.threeD).volume == 1)
        var wav = Data()
        func ascii(_ value:String) { wav.append(contentsOf:value.utf8) }
        func u16(_ value:UInt16) { var le = value.littleEndian; withUnsafeBytes(of:&le) { wav.append(contentsOf:$0) } }
        func u32(_ value:UInt32) { var le = value.littleEndian; withUnsafeBytes(of:&le) { wav.append(contentsOf:$0) } }
        ascii("RIFF"); u32(36+88200); ascii("WAVEfmt "); u32(16); u16(1); u16(1); u32(44100); u32(88200); u16(2); u16(16); ascii("data"); u32(88200); wav.append(Data(repeating:0,count:88200))
        let asset = GameAsset(path:"sounds/silence.wav",data:wav)
        try GameAudioController.validateSound(asset)
        do { try GameAudioController.validateSound(GameAsset(path:"invalid.wav",data:Data("bad audio".utf8))); preconditionFailure("Bad sound accepted") } catch {}
        speaker.assetID = asset.id; speaker.autoplay = true; speaker.volume = 0
        source.speaker = speaker; source.visible = true
        var state = GamePlayState(objects:[source]); state.step(keys:[],seconds:0.02)
        let audio = GameAudioController()
        audio.update(state:state,assets:[asset],listener:listener,paused:false)
        precondition(audio.activeVoiceCount == 1 && audio.hasPlayingVoice,"Valid sound must start")
        audio.pause(); precondition(!audio.hasPlayingVoice)
        audio.update(state:state,assets:[asset],listener:listener,paused:false)
        precondition(audio.hasPlayingVoice,"A paused voice must resume")
        let identity = audio.voiceIdentity(source.id)
        RunLoop.current.run(until:Date().addingTimeInterval(0.05))
        let beforeHidden = audio.voiceTime(source.id)!
        state.objects[0].visible = false; audio.update(state:state,assets:[asset],listener:listener,paused:false)
        precondition(audio.activeVoiceCount == 1 && audio.voiceIdentity(source.id) == identity && audio.voiceVolume(source.id) == 0,"Hide must mute the same voice, not destroy it")
        RunLoop.current.run(until:Date().addingTimeInterval(0.05))
        state.objects[0].visible = true; audio.update(state:state,assets:[asset],listener:listener,paused:false)
        precondition(audio.voiceIdentity(source.id) == identity && audio.voiceTime(source.id)! >= beforeHidden,"Showing a hidden speaker must not restart its sound")
        audio.stop(); precondition(audio.activeVoiceCount == 0)
        let invalid = GameAsset(path:"sounds/bad.wav",data:Data("not audio".utf8))
        var bad = GameObject(name:"Broken speaker",kind:.empty); var badSettings = GameSpeaker(); badSettings.assetID = invalid.id; bad.speaker = badSettings
        bad.rules = [GameRule(actions:[GameAction(kind:.playSound)])]
        var badState = GamePlayState(objects:[bad]); var warnings = 0, completions = 0
        audio.failed = { _ in warnings += 1 }; audio.completed = { id,generation in badState.completeSound(id,generation:generation); completions += 1 }
        for _ in 0..<100 { badState.step(keys:[],seconds:0.01); audio.update(state:badState,assets:[invalid],listener:nil,paused:false) }
        precondition(warnings == 1 && audio.failedAssetCount == 1 && completions == 100 && audio.activeVoiceCount == 0,"Malformed audio must not decode/warn/cache once per generation")
        audio.stop(); precondition(audio.failedAssetCount == 0)
        print("PASS: native WAV play/pause/resume, hidden/re-shown voice continuity, stop and bounded malformed sound retry handling")
        print("PASS: linear distance fade, world-origin fallback and stereo pan match exported games")
    }
}
