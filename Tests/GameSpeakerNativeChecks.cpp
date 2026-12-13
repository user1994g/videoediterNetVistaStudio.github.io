// Compile against the exported runtime/SDK and pinned raylib. No graphics
// window is required; the test opens the audio device with all voices muted.
#define main netvista_exported_main
#include "main.cpp"
#undef main
#include <cassert>
#include <fstream>

namespace netvista {
Project makeProject(){return {};}
std::map<std::string,Script> makeScripts(){return {{"script-player",{}}};}
}
int main(int argc,char**argv){
    assert(argc==3);
    std::ofstream(argv[2])<<"not a wave file";
    assert(std::abs(AudioPlayer::pan(true,5,10)-.25f)<1e-6f);
    assert(std::abs(AudioPlayer::pan(true,-10,10)-1.f)<1e-6f);
    assert(AudioPlayer::pan(false,5,10)==.5f);
    for(bool threeD:{false,true}){
        netvista::Project project;project.name="Audio regression";project.threeD=threeD;project.active="level";
        netvista::Object scenery;scenery.id="scenery";scenery.kind="block";scenery.position.x=30;
        netvista::Object actor;actor.id="script-player";actor.kind="block";actor.position.x=3;
        netvista::Object keyboard;keyboard.id="keys";keyboard.kind="block";keyboard.position.x=-2;
        netvista::Rule control;control.id="control";control.event="update";control.actions.push_back({"move","keyboard","",0,0,0,4,""});keyboard.rules.push_back(control);
        netvista::Object good;good.id="good";good.kind="empty";good.hasSpeaker=true;good.speaker.asset=argv[1];good.speaker.volume=0;good.speaker.loop=true;good.speaker.autoplay=true;
        netvista::Object bad=good;bad.id="bad";bad.speaker.asset=argv[2];bad.speaker.loop=false;
        netvista::Rule retry;retry.id="retry";retry.event="update";retry.actions.push_back({"play","playSound","",0,0,0,1,""});bad.rules.push_back(retry);
        project.levels.push_back({"level","Level",{scenery,actor,keyboard,good,bad}});
        netvista::Runtime runtime(project);AudioPlayer audio(project);assert(audio.enabled);
        assert(audio.listener(runtime).x==3);runtime.objects[1].visible=false;assert(audio.listener(runtime).x==-2);runtime.objects[2].visible=false;assert(audio.listener(runtime).x==0);
        for(int i=0;i<100;++i){runtime.step(0,.01);audio.update(runtime,project,true);}
        assert(audio.failedAssets.size()==1&&audio.voices.size()==1&&!runtime.sounds.at("bad").playing&&!audio.warning.empty());
        const auto buffer=audio.voices.at("good").music.stream.buffer;
        runtime.objects[3].visible=false;audio.update(runtime,project,true);assert(audio.voices.at("good").music.stream.buffer==buffer);
        runtime.objects[3].visible=true;audio.update(runtime,project,false);assert(audio.voices.at("good").paused);
        audio.update(runtime,project,true);assert(!audio.voices.at("good").paused&&audio.voices.at("good").music.stream.buffer==buffer);
        runtime.destroyed.insert("good");audio.update(runtime,project,true);assert(audio.voices.empty());
        audio.reset();assert(audio.failedAssets.empty()&&audio.warning.empty());
        std::cout<<"PASS: "<<(threeD?"3D":"2D")<<" raylib pan direction, script/origin listener, decode failure cache, hidden voice continuity, focus pause/resume and cleanup\n";
    }
}
