import Foundation
import AVFoundation

/// Lightweight positional stereo, not a rigid-body or HRTF sound engine.
/// Speakers use the listener/player's world position, including in 2D games.
enum GameAudioMix {
    static func listener(in state:GamePlayState)->GameObject? {
        state.objects.first { object in
            object.visible && object.kind != .empty && !state.destroyed.contains(object.id) &&
            (object.scriptID != nil || object.rules.contains { rule in
                rule.enabled && rule.actions.contains { $0.kind == .keyboard && ($0.targetID == nil || $0.targetID == object.id) }
            })
        }
    }
    static func values(speaker:GameSpeaker, source:GameObject, listener:GameObject?, dimension:GameDimension) -> (volume:Float,pan:Float) {
        guard speaker.spatial else { return (Float(speaker.volume),0) }
        let dx = source.x-(listener?.x ?? 0), dy = source.y-(listener?.y ?? 0)
        let dz = dimension == .threeD ? source.z-(listener?.z ?? 0) : 0
        let distance = sqrt(dx*dx+dy*dy+dz*dz), range = max(0.1,speaker.radius)
        let attenuation = max(0,1-distance/range)
        return (Float(speaker.volume*attenuation),Float(max(-1,min(1,dx/range))))
    }
}

private final class GameAudioVoice: NSObject, AVAudioPlayerDelegate {
    let player:AVAudioPlayer
    let assetID:UUID
    let generation:Int
    var started = false
    var ended = false
    var finished:((Int)->Void)?
    init(data:Data,assetID:UUID,generation:Int,loops:Bool) throws {
        self.assetID = assetID; self.generation = generation
        player = try AVAudioPlayer(data:data)
        super.init(); player.delegate = self; player.numberOfLoops = loops ? -1 : 0
        player.prepareToPlay()
    }
    func audioPlayerDidFinishPlaying(_ player:AVAudioPlayer,successfully flag:Bool) { ended = true; finished?(generation) }
    func audioPlayerDecodeErrorDidOccur(_ player:AVAudioPlayer,error:Error?) { ended = true; finished?(generation) }
}

/// Owns only preview audio. All gameplay requests live in GamePlayState so a
/// stop, restart, level change or window close can release every voice cleanly.
final class GameAudioController {
    private var voices:[UUID:GameAudioVoice] = [:]
    // Cache by asset, not playback generation: an Every frame → Play speaker
    // node must not repeatedly decode the same malformed file or grow a cache.
    private var failures:[UUID:String] = [:]
    private var epoch = UUID()
    var completed:((UUID,Int)->Void)?
    var failed:((String)->Void)?
    static func validateSound(_ asset:GameAsset) throws {
        let player = try AVAudioPlayer(data:asset.data)
        guard player.duration.isFinite, player.duration > 0 else { throw GameProjectError.invalid("The sound file has no decodable audio. Choose a valid WAV or MP3.") }
    }

    func update(state:GamePlayState,assets:[GameAsset],listener:GameObject?,paused:Bool) {
        let active = state.objects.filter { object in
            !state.destroyed.contains(object.id) && object.speaker?.assetID != nil && state.sounds[object.id]?.playing == true
        }
        let activeIDs = Set(active.map(\.id))
        for id in Array(voices.keys) where !activeIDs.contains(id) { voices.removeValue(forKey:id)?.player.stop() }
        for object in active {
            guard let speaker = object.speaker, let assetID = speaker.assetID,
                  let request = state.sounds[object.id], let asset = assets.first(where:{ $0.id == assetID }) else { continue }
            if failures[assetID] != nil { completed?(object.id,request.generation); continue }
            do {
                if voices[object.id]?.generation != request.generation || voices[object.id]?.assetID != assetID {
                    voices.removeValue(forKey:object.id)?.player.stop()
                    let voice = try GameAudioVoice(data:asset.data,assetID:assetID,generation:request.generation,loops:speaker.loop)
                    let currentEpoch = epoch
                    voice.finished = { [weak self] generation in
                        guard let self, self.epoch == currentEpoch else { return }
                        self.completed?(object.id,generation)
                    }
                    voices[object.id] = voice
                }
                guard let voice = voices[object.id] else { continue }
                let mix = GameAudioMix.values(speaker:speaker,source:object,listener:listener,dimension:state.dimension)
                // Hide mutes a speaker, like the exported games; it does not
                // destroy/restart a one-shot or loop when the object reappears.
                voice.player.volume = object.visible ? mix.volume : 0; voice.player.pan = mix.pan
                if paused { voice.player.pause() }
                else if !voice.player.isPlaying {
                    if voice.ended { continue }
                    guard voice.player.play() else { throw GameProjectError.invalid("The audio device could not start playback.") }
                    voice.started = true
                }
            } catch {
                failures[assetID] = error.localizedDescription; voices.removeValue(forKey:object.id)?.player.stop()
                failed?("Speaker \(object.name): \(error.localizedDescription)")
                completed?(object.id,request.generation)
            }
        }
    }
    func pause() { for voice in voices.values { voice.player.pause() } }
    func stop() { epoch = UUID(); for voice in voices.values { voice.player.stop() }; voices.removeAll(); failures.removeAll() }
    deinit { stop() }
    #if GAME_AUDIO_CHECKS
    var activeVoiceCount:Int { voices.count }
    var hasPlayingVoice:Bool { voices.values.contains { $0.player.isPlaying } }
    var failedAssetCount:Int { failures.count }
    func voiceIdentity(_ id:UUID)->ObjectIdentifier? { voices[id].map(ObjectIdentifier.init) }
    func voiceTime(_ id:UUID)->TimeInterval? { voices[id]?.player.currentTime }
    func voiceVolume(_ id:UUID)->Float? { voices[id]?.player.volume }
    #endif
}
