#include "runtime.hpp"
#include "expected.hpp"
#include <cassert>
#include <iostream>

int main(){
    auto project=netvista::makeProject();netvista::Runtime nodes(project);
    for(int i=0;i<60;++i)nodes.step(1u<<3,1.0/60,false);
    for(size_t i=0;i<nodes.objects.size();++i)assert(std::abs(nodes.objects[i].position.x-expectedNodeX[i])<1e-7);
    assert(nodes.animations[nodes.objects[0].id]=="sprite");
    netvista::Runtime coded(project);
    for(int i=0;i<60;++i)coded.step(1u<<3,1.0/60);
    assert(coded.score==6);assert(std::abs(coded.objects[1].position.x-5)<1e-7);assert(std::abs(coded.objects[2].position.x-5)<1e-7);
    assert(coded.objects[1].opacity==1&&coded.objects[2].opacity==1); // independent global counters
    coded.step(1u<<9,1.0/60);assert(!coded.requestedSceneID.empty());assert(coded.score==6);assert(coded.consumeSceneRequest());
    assert(coded.elapsed==0&&coded.objects.size()==1);coded.step(0,1.0/60);assert(coded.score==13);
    coded.restart();assert(coded.score==0&&coded.objects.size()==project.levels[0].objects.size());
    if(!expectedSkin.empty()){
        const auto&object=project.levels[0].objects.back();const auto&mesh=project.meshes[object.mesh];
        const auto positions=netvista::deform(mesh,object,netvista::animationPose(object.rig,0.31,true));assert(positions.size()==expectedSkin.size());
        for(size_t i=0;i<positions.size();++i)assert(std::abs(positions[i]-expectedSkin[i])<3e-6);
    }
    netvista::Runtime collision(project);auto hidden=project.levels[0].objects[0];hidden.id="hidden";hidden.visible=false;hidden.size=1;hidden.scale={1,1,1};hidden.position={-1.5,0,0};
    hidden.rules[0].actions={netvista::Action{"move","keyboard","",0,0,0,4,""}};hidden.rules[0].graph=false;hidden.rules.resize(1);
    netvista::Object wall;wall.id="wall";wall.kind="block";wall.solid=true;wall.position={0,0,0};collision.objects={hidden,wall};
    for(int i=0;i<60;++i)collision.step(1u<<3,1.0/60,false);assert(collision.objects[0].position.x<=-1);
    std::cout<<"PASS: "<<(project.threeD?"3D":"2D")<<" C++ node parity, attached source/standard headers/isolated globals, scenes, restart, hidden collision and rig skinning\n";
}
