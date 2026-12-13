#include "runtime.hpp"
#include <cassert>
#include <iostream>
int main(){
    const auto project=netvista::makeProject();netvista::Runtime runtime(project);assert(runtime.objects.size()==4);
    const auto actor=runtime.objects[0].id,speaker=runtime.objects[2].id,area=runtime.objects[3].id;
    assert(runtime.objects[1].hasScreen&&runtime.objects[1].screen.text=="OBJECTIVE\nReach the blue door <b>literal</b>");
    runtime.step(1u<<3,.05,false);assert(runtime.sounds.at(speaker).generation==1&&runtime.sounds.at(speaker).playing);assert(!runtime.dialogues.count(actor));
    runtime.step(1u<<3,.05,false);assert(runtime.dialogues.at(actor).text=="Hello <script> & friends");assert(std::abs(runtime.objects[0].position.x-.4)<1e-9);
    runtime.completeSound(speaker,0);assert(runtime.sounds.at(speaker).playing);runtime.completeSound(speaker,1);assert(!runtime.sounds.at(speaker).playing);
    runtime.step(0,.05,false);assert(runtime.sounds.at(speaker).generation==2);for(int n=0;n<5;++n)runtime.step(0,.05,false);assert(!runtime.dialogues.count(actor));
    runtime.step(1u<<9,.05,false);assert(!runtime.sounds.at(speaker).playing);runtime.step(0,.05,false);assert(runtime.sounds.at(speaker).generation==3);
    runtime.objects[0].position.x=runtime.objects[3].position.x;runtime.step(0,.05,false);assert(runtime.dialogues.at(area).text=="You reached the door.");
    runtime.dialogues[area].text="still inside";runtime.step(0,.05,false);assert(runtime.dialogues.at(area).text=="still inside");
    runtime.objects[0].position.x=20;runtime.step(0,.05,false);runtime.objects[0].position.x=runtime.objects[3].position.x;runtime.step(0,.05,false);assert(runtime.dialogues.at(area).text=="You reached the door.");
    runtime.restart();assert(runtime.dialogues.empty()&&runtime.sounds.empty());runtime.objects[0].rules[1].enabled=false;for(int n=0;n<3;++n)runtime.step(0,.05,false);runtime.objects[0].rules[1].enabled=true;runtime.step(0,.05,false);assert(runtime.dialogues.count(actor));
    std::cout<<"PASS: "<<(project.threeD?"3D":"2D")<<" native presentation, once/late enable, dialogue expiry/reentry, audio generations and restart\n";
}
