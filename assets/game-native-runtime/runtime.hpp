// NetVista's portable game model and node interpreter. Original NetVista code.
// Rendering/input are supplied by the separately credited raylib dependency.
#pragma once
#include "netvista.hpp"
#include <array>
#include <cctype>
#include <functional>
#include <map>
#include <set>
#include <stdexcept>
#include <utility>
#include <cstdint>

namespace netvista {
constexpr double pi=3.14159265358979323846;
struct Vec { double x=0,y=0,z=0; };
inline Vec add(Vec a,Vec b){return {a.x+b.x,a.y+b.y,a.z+b.z};}
inline Vec sub(Vec a,Vec b){return {a.x-b.x,a.y-b.y,a.z-b.z};}
inline Vec mul(Vec a,double b){return {a.x*b,a.y*b,a.z*b};}
inline Vec rotate(Vec p,Vec degrees){
    const double x=degrees.x*pi/180,y=degrees.y*pi/180,z=degrees.z*pi/180;
    const Vec a{p.x,p.y*cos(x)-p.z*sin(x),p.y*sin(x)+p.z*cos(x)};
    const Vec b{a.x*cos(y)+a.z*sin(y),a.y,-a.x*sin(y)+a.z*cos(y)};
    return {b.x*cos(z)-b.y*sin(z),b.x*sin(z)+b.y*cos(z),b.z};
}
struct Action { std::string id,kind,target; double x=0,y=0,z=0,value=0; std::string text; };
struct Wire { std::string from,port,to; };
struct Rule { std::string id,event,key,other; double interval=1; bool enabled=true,graph=false; std::vector<Action> actions; std::vector<Wire> wires; };
struct Joint { std::string name; int parent=-1; Vec position; };
struct PoseKey { int joint=0; double time=0; Vec rotation; };
struct Clip { std::string id,name; double duration=1; bool loop=true; std::vector<PoseKey> keys; };
struct Rig { std::vector<Joint> joints; double speed=1.8,stride=30; std::vector<Clip> clips; std::string active; };
struct Sheet { int columns=1,rows=1,frames=1; double fps=10; };
struct MeshData { std::vector<float> positions,uv; };
struct Skin { std::vector<unsigned short> indices; std::vector<float> weights; };
struct Screen { std::string text;double x=.06,y=.06,width=.4,height=.14,fontSize=28;std::string textColour="#FFFFFF",backgroundColour="#161B24";double backgroundOpacity=0; };
struct Speaker { std::string asset;double volume=1,radius=15;bool loop=false,autoplay=false,spatial=true; };
struct Dialogue { std::string text;double expiresAt=0; };
struct SoundPlayback { unsigned generation=0;bool playing=false; };
struct Object {
    std::string id,name,kind; Vec position; double size=1; Vec scale{1,1,1};
    double rotation=0,opacity=1; bool visible=true,solid=false; std::string colour,image;
    int mesh=-1; std::vector<Rule> rules; Rig rig; Sheet sheet; bool hasSheet=false; Skin skin;
    bool hasScreen=false;Screen screen;bool hasSpeaker=false;Speaker speaker;
};
struct Level { std::string id,name; std::vector<Object> objects; };
struct Project { std::string name; bool threeD=false; std::string active; std::vector<Level> levels; std::vector<MeshData> meshes; };
using Callback=void(*)(const nv::Input&,nv::Commands&);
struct Script { Callback start=nullptr,update=nullptr; };
std::map<std::string,Script> makeScripts();
Project makeProject();

inline std::vector<Vec> sampleClip(const Rig& rig,const Clip& clip,double time){
    std::vector<Vec> result(rig.joints.size());
    const double t=clip.loop?fmod(fmod(time,clip.duration)+clip.duration,clip.duration):std::clamp(time,0.0,clip.duration);
    for(int joint=0;joint<(int)rig.joints.size();++joint){
        std::vector<PoseKey> keys; for(const auto& k:clip.keys)if(k.joint==joint)keys.push_back(k);
        std::sort(keys.begin(),keys.end(),[](const auto&a,const auto&b){return a.time<b.time;});
        if(keys.empty())continue; if(keys.size()==1){result[joint]=keys[0].rotation;continue;}
        const auto& first=keys.front();const auto& last=keys.back();PoseKey a=first,b=last;double at=first.time,bt=last.time;
        if(t<first.time){if(!clip.loop){result[joint]=first.rotation;continue;}a=last;b=first;at=last.time-clip.duration;bt=first.time;}
        else if(t>last.time){if(!clip.loop){result[joint]=last.rotation;continue;}a=last;b=first;at=last.time;bt=first.time+clip.duration;}
        else{for(size_t i=0;i<keys.size();++i)if(keys[i].time>=t){if(i==0){a=b=keys[0];at=bt=keys[0].time;}else{a=keys[i-1];b=keys[i];at=a.time;bt=b.time;}break;}}
        const double amount=bt-at>0.000001?std::clamp((t-at)/(bt-at),0.0,1.0):1;
        result[joint]=add(a.rotation,mul(sub(b.rotation,a.rotation),amount));
    }return result;
}
inline std::vector<Vec> animationPose(const Rig& rig,double time,bool walking){
    if(!rig.clips.empty()){
        const Clip* selected=nullptr;
        if(walking){for(const auto& c:rig.clips)if(c.id==rig.active)selected=&c;if(!selected)selected=&rig.clips[0];}
        else for(const auto& c:rig.clips){std::string name=c.name;for(char&v:name)v=(char)std::tolower((unsigned char)v);if(name=="idle"){selected=&c;break;}}
        return selected?sampleClip(rig,*selected,time):std::vector<Vec>(rig.joints.size());
    }
    std::vector<Vec> result;const double swing=walking?sin(time*rig.speed*pi*2)*rig.stride:0;
    for(const auto& j:rig.joints){const double sign=j.name.rfind("Left",0)==0?1:-1;const bool arm=j.name.find("arm")!=std::string::npos;
        result.push_back({j.name.find("thigh")!=std::string::npos?swing*sign:j.name.find("knee")!=std::string::npos?std::max(0.0,-swing*sign)*0.7:arm?-swing*sign:0,0,walking&&arm?-sign*90:0});}
    return result;
}
inline std::vector<float> deform(const MeshData& mesh,const Object& object,const std::vector<Vec>& rotations){
    if(object.rig.joints.empty())return mesh.positions;
    // Build each hierarchical skin matrix once. No per-vertex trigonometry or
    // ancestry walks: large meshes only perform four affine transforms/vertex.
    struct Affine { std::array<double,12> v{}; Vec apply(Vec p)const{return {v[0]*p.x+v[1]*p.y+v[2]*p.z+v[3],v[4]*p.x+v[5]*p.y+v[6]*p.z+v[7],v[8]*p.x+v[9]*p.y+v[10]*p.z+v[11]};} };
    auto compose=[](const Affine&a,const Affine&b){Affine c;for(int r=0;r<3;++r){for(int col=0;col<3;++col)for(int k=0;k<3;++k)c.v[r*4+col]+=a.v[r*4+k]*b.v[k*4+col];c.v[r*4+3]=a.v[r*4+3];for(int k=0;k<3;++k)c.v[r*4+3]+=a.v[r*4+k]*b.v[k*4+3];}return c;};
    std::vector<Affine> world(object.rig.joints.size()),skin(object.rig.joints.size());
    for(size_t i=0;i<object.rig.joints.size();++i){const auto&j=object.rig.joints[i];const Vec a=rotate({1,0,0},rotations[i]),b=rotate({0,1,0},rotations[i]),c=rotate({0,0,1},rotations[i]),t=j.parent>=0?sub(j.position,object.rig.joints[j.parent].position):j.position;
        Affine local{{a.x,b.x,c.x,t.x,a.y,b.y,c.y,t.y,a.z,b.z,c.z,t.z}};world[i]=j.parent>=0?compose(world[j.parent],local):local;skin[i]=world[i];
        const auto offset=world[i].apply(mul(j.position,-1));skin[i].v[3]=offset.x;skin[i].v[7]=offset.y;skin[i].v[11]=offset.z;}
    std::vector<float> result(mesh.positions.size());
    for(size_t vertex=0;vertex<mesh.positions.size()/3;++vertex){Vec sum{},source{mesh.positions[vertex*3],mesh.positions[vertex*3+1],mesh.positions[vertex*3+2]};
        for(int slot=0;slot<4;++slot){const size_t influence=vertex*4+slot;const double weight=object.skin.weights[influence];if(weight==0)continue;
            const int joint=object.skin.indices[influence];const Vec p=skin[joint].apply(source);
            sum=add(sum,mul(p,weight));}
        result[vertex*3]=(float)sum.x;result[vertex*3+1]=(float)sum.y;result[vertex*3+2]=(float)sum.z;
    }return result;
}

class Runtime {
    const Project* project;
    std::map<std::string,Script> scripts;
    std::set<std::string> startedScripts,failedScripts,contacts,onceFired;
    unsigned previousKeys=0;bool started=false;
    int index(const std::string&id)const{for(size_t i=0;i<objects.size();++i)if(objects[i].id==id)return(int)i;return-1;}
    bool touching(const Object&a,const Object&b)const{return a.id!=b.id&&a.visible&&b.visible&&!destroyed.count(a.id)&&!destroyed.count(b.id)&&overlaps(a,b);}
    void animate(const Object&o,const std::string&name,double speed,double dt){if(animations[o.id]!=name)animationTimes[o.id]=dt;animations[o.id]=name;animationSpeeds[o.id]=std::clamp(speed,0.01,10.0);}
    bool execute(const Object&owner,const Action&a,unsigned keys,double dt,bool&branch,bool&condition){
        const int i=index(a.target.empty()?owner.id:a.target);if(i<0||destroyed.count(objects[i].id))return false;auto&o=objects[i];
        if(a.kind=="keyboard"){double dx=key(keys,"d")+key(keys,"right")>0?1:0,dy=key(keys,"w")+key(keys,"up")>0?1:0;dx-=key(keys,"a")||key(keys,"left")?1:0;dy-=key(keys,"s")||key(keys,"down")?1:0;const double rate=a.value*dt/std::max(1.0,std::hypot(dx,dy));move(i,dx*rate,project->threeD?0:dy*rate,project->threeD?-dy*rate:0);}
        else if(a.kind=="move")move(i,a.x*dt,a.y*dt,a.z*dt);
        else if(a.kind=="position")o.position={a.x,a.y,a.z};
        else if(a.kind=="rotate")o.rotation=fmod(o.rotation+a.value*dt,360);
        else if(a.kind=="scale")o.size=std::clamp(a.value,0.01,1000.0);
        else if(a.kind=="opacity")o.opacity=std::clamp(a.value,0.0,1.0);
        else if(a.kind=="show")o.visible=true;else if(a.kind=="hide")o.visible=false;else if(a.kind=="destroy"){destroyed.insert(o.id);dialogues.erase(o.id);sounds.erase(o.id);}
        else if(a.kind=="score")score+=a.value;
        else if(a.kind=="dialogue"&&a.text.find_first_not_of(" \t\r\n")!=std::string::npos)dialogues[o.id]={a.text,elapsed+std::clamp(a.value,.1,3600.0)};
        else if(a.kind=="playSound"&&o.hasSpeaker&&!o.speaker.asset.empty()){auto&sound=sounds[o.id];if(!sound.playing){++sound.generation;sound.playing=true;}}
        else if(a.kind=="stopSound"){auto sound=sounds.find(o.id);if(sound!=sounds.end())sound->second.playing=false;}
        else if(a.kind=="setVariable")variables[a.text.empty()?"health":a.text]=a.value;
        else if(a.kind=="addVariable")variables[a.text.empty()?"health":a.text]+=a.value;
        else if(a.kind=="walk"||a.kind=="spriteAnimation")animate(o,a.kind=="walk"?"walk":"sprite",a.value,dt);
        else if(a.kind=="stopAnimation"){animations.erase(o.id);animationSpeeds.erase(o.id);animationTimes.erase(o.id);}
        else if(a.kind=="ifKey"){condition=true;branch=a.text=="movement"?(keys&255u)!=0:key(keys,a.text.empty()?"space":a.text);}
        else if(a.kind=="ifScore"){condition=true;branch=score>=a.value;}
        else if(a.kind=="ifVariable"){condition=true;branch=variables[a.text.empty()?"health":a.text]>=a.value;}
        else if(a.kind=="ifTouch"){condition=true;branch=touching(objects[index(owner.id)],o);}
        else if(a.kind=="loadScene"){for(const auto&level:project->levels)if(level.id==a.text){requestedSceneID=a.text;return true;}}
        return false;
    }
public:
    std::vector<Object>objects;std::set<std::string>destroyed;std::map<std::string,double>variables,animationSpeeds,animationTimes;
    std::map<std::string,std::string>animations;std::map<std::string,Dialogue>dialogues;std::map<std::string,SoundPlayback>sounds;std::string activeSceneID,requestedSceneID,scriptError;double score=0,elapsed=0;
    void completeSound(const std::string&id,unsigned generation){auto it=sounds.find(id);if(it!=sounds.end()&&it->second.generation==generation)it->second.playing=false;}
    explicit Runtime(const Project&p):project(&p),scripts(makeScripts()){restart();}
    static bool key(unsigned keys,const std::string&name){const std::array<std::string,10> names{"w","a","s","d","up","down","left","right","space","e"};for(unsigned i=0;i<names.size();++i)if(name==names[i])return(keys&(1u<<i))!=0;return false;}
    bool overlaps(const Object&a,const Object&b)const{return std::abs(a.position.x-b.position.x)<(a.size*a.scale.x+b.size*b.scale.x)/2&&std::abs(a.position.y-b.position.y)<(a.size*a.scale.y+b.size*b.scale.y)/2&&(!project->threeD||std::abs(a.position.z-b.position.z)<(a.size*a.scale.z+b.size*b.scale.z)/2);}
    void move(int i,double x,double y,double z){for(int axis=0;axis<(project->threeD?3:2);++axis){auto&a=objects[i];Vec next=a.position;double&value=axis==0?next.x:axis==1?next.y:next.z;value=std::clamp(value+(axis==0?x:axis==1?y:z),-10000.0,10000.0);bool blocked=false;for(const auto&b:objects)if(b.id!=a.id&&b.solid&&b.visible&&!destroyed.count(b.id)&&std::abs(next.x-b.position.x)<(a.size*a.scale.x+b.size*b.scale.x)/2&&std::abs(next.y-b.position.y)<(a.size*a.scale.y+b.size*b.scale.y)/2&&(!project->threeD||std::abs(next.z-b.position.z)<(a.size*a.scale.z+b.size*b.scale.z)/2)){blocked=true;break;}if(!blocked)a.position=next;}}
    bool loadScene(const std::string&id){for(const auto&level:project->levels)if(level.id==id){objects=level.objects;activeSceneID=id;elapsed=0;destroyed.clear();animations.clear();animationSpeeds.clear();animationTimes.clear();contacts.clear();onceFired.clear();dialogues.clear();sounds.clear();startedScripts.clear();failedScripts.clear();previousKeys=0;started=false;requestedSceneID.clear();scriptError.clear();return true;}return false;}
    void restart(){score=0;variables.clear();if(!loadScene(project->active)&&!project->levels.empty())loadScene(project->levels[0].id);}
    bool consumeSceneRequest(){const auto id=requestedSceneID;requestedSceneID.clear();return !id.empty()&&loadScene(id);}
    void step(unsigned keys,double seconds,bool enableScripts=true){
        const double dt=std::isfinite(seconds)?std::clamp(seconds,0.0,0.05):0,oldTime=elapsed;elapsed+=dt;for(auto&v:animationTimes)v.second+=dt;std::set<std::string>nextContacts;
        for(auto it=dialogues.begin();it!=dialogues.end();)if(it->second.expiresAt<=elapsed||destroyed.count(it->first))it=dialogues.erase(it);else++it;
        if(!started)for(const auto&o:objects)if(o.hasSpeaker&&o.speaker.autoplay&&!o.speaker.asset.empty())sounds[o.id]={1,true};
        // Actions mutate transforms/state, never the object/rule arrays. Keep
        // stable references instead of copying every rig and keyframe per frame.
        const auto& owners=objects;
        for(const auto&owner:owners){if(destroyed.count(owner.id))continue;for(const auto&rule:owner.rules){if(!rule.enabled||destroyed.count(owner.id))continue;bool fire=false;
            if(rule.event=="start")fire=!started;else if(rule.event=="update")fire=true;else if(rule.event=="keyHeld")fire=key(keys,rule.key);else if(rule.event=="keyPressed")fire=key(keys,rule.key)&&!key(previousKeys,rule.key);
            else if(rule.event=="timer")fire=floor(elapsed/rule.interval)>floor(oldTime/rule.interval);else if(rule.event=="once"){const auto token=owner.id+rule.id;fire=elapsed+1e-9>=rule.interval&&!onceFired.count(token);if(fire)onceFired.insert(token);}else if(rule.event=="touch"){const int a=index(owner.id),b=index(rule.other);const bool hit=a>=0&&b>=0&&touching(objects[a],objects[b]);if(hit)nextContacts.insert(owner.id+rule.id);fire=hit&&!contacts.count(owner.id+rule.id);}
            if(!fire)continue;std::vector<std::string>pending;if(rule.graph){for(const auto&w:rule.wires)if(w.from==rule.id)pending.push_back(w.to);}else for(const auto&a:rule.actions)pending.push_back(a.id);std::set<std::string>visited;
            while(!pending.empty()){auto id=pending.front();pending.erase(pending.begin());if(!visited.insert(id).second)continue;const Action*action=nullptr;for(const auto&a:rule.actions)if(a.id==id)action=&a;if(!action)continue;bool branch=false,condition=false;
                if(execute(owner,*action,keys,dt,branch,condition)){previousKeys=keys;started=true;return;}
                if(rule.graph){std::vector<std::string>next;for(const auto&w:rule.wires)if(w.from==id&&w.port==(condition?(branch?"yes":"no"):"next"))next.push_back(w.to);pending.insert(pending.begin(),next.begin(),next.end());}
            }
        }}for(const auto&id:destroyed){dialogues.erase(id);sounds.erase(id);}contacts=std::move(nextContacts);started=true;previousKeys=keys;
        if(enableScripts)for(size_t i=0;i<objects.size();++i){auto&o=objects[i];const auto script=scripts.find(o.id);if(script==scripts.end()||destroyed.count(o.id)||failedScripts.count(o.id))continue;
            nv::Input in;in.dt=dt;in.time=elapsed;in.x=o.position.x;in.y=o.position.y;in.z=o.position.z;in.rotation=o.rotation;in.size=o.size;in.opacity=o.opacity;in.keys=keys;in.is3D=project->threeD;nv::Commands out;
            try{if(startedScripts.insert(o.id).second&&script->second.start)script->second.start(in,out);if(script->second.update)script->second.update(in,out);}catch(...){failedScripts.insert(o.id);scriptError="C++ callback threw an exception: "+o.name;continue;}
            for(const auto&c:out.values){if(!std::isfinite(c.x)||!std::isfinite(c.y)||!std::isfinite(c.z)||!std::isfinite(c.value)||std::abs(c.x)>10000||std::abs(c.y)>10000||std::abs(c.z)>10000||std::abs(c.value)>10000)continue;
                static const std::set<std::string>allowed{"move","position","rotate","scale","opacity","show","hide","destroy","score","walk","spriteAnimation","stopAnimation"};if(!allowed.count(c.kind))continue;
                bool branch=false,condition=false;execute(o,Action{"",c.kind,o.id,c.x,c.y,c.z,c.value,""},keys,dt,branch,condition);if(destroyed.count(o.id))break;
            }
        }
    }
};
}
