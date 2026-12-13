// A small diagnostic executable. Optional arguments: frames, held-key bitmask.
#include "runtime.hpp"
#include <iomanip>
#include <iostream>
int main(int argc,char**argv){
    const auto project=netvista::makeProject();netvista::Runtime state(project);
    const int frames=argc>1?std::max(0,atoi(argv[1])):1;const unsigned keys=argc>2?(unsigned)strtoul(argv[2],nullptr,10):0;
    for(int i=0;i<frames;++i){state.step(keys,1.0/60);state.consumeSceneRequest();}
    std::cout<<std::setprecision(17)<<"score "<<state.score<<"\nlevel "<<state.activeSceneID<<"\ntime "<<state.elapsed<<"\n";
    for(const auto&pair:state.variables)std::cout<<"variable "<<pair.first<<" "<<pair.second<<"\n";
    for(const auto&o:state.objects)std::cout<<"object "<<o.id<<" "<<o.position.x<<" "<<o.position.y<<" "<<o.position.z<<" "<<o.rotation<<" "<<o.size<<" "<<o.opacity<<" "<<o.visible<<" "<<state.destroyed.count(o.id)<<"\n";
    if(!state.scriptError.empty()){std::cerr<<state.scriptError<<"\n";return 1;}
}
