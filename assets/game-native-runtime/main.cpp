// Original NetVista scene player, using raylib for the platform window, input,
// drawing, model buffers and textures. See THIRD_PARTY_NOTICES.md and licenses/.
#include "runtime.hpp"
#include "raylib.h"
#include "raymath.h"
#include "rlgl.h"
#include <filesystem>
#include <iostream>
#include <memory>

namespace {
Color tint(const netvista::Object&o){
    const auto text=o.colour.empty()?(o.image.empty()?(o.kind=="coin"?"#F5C45C":"#589FD8"):"#FFFFFF"):o.colour;
    unsigned long value=0x589fd8;try{value=std::stoul(text.substr(1),nullptr,16);}catch(...){}
    return Color{(unsigned char)(value>>16),(unsigned char)(value>>8),(unsigned char)value,(unsigned char)std::lround(std::clamp(o.opacity,0.0,1.0)*255)};
}
unsigned readKeys(){
    const int names[10]={KEY_W,KEY_A,KEY_S,KEY_D,KEY_UP,KEY_DOWN,KEY_LEFT,KEY_RIGHT,KEY_SPACE,KEY_E};unsigned keys=0;
    for(unsigned i=0;i<10;++i)if(IsKeyDown(names[i]))keys|=1u<<i;return keys;
}
struct DrawObject { Mesh mesh{}; Material material{}; bool allocated=false; };
Color uiColour(const std::string&text,double alpha=1){unsigned long value=0xffffff;try{value=std::stoul(text.substr(1),nullptr,16);}catch(...){}return Color{(unsigned char)(value>>16),(unsigned char)(value>>8),(unsigned char)value,(unsigned char)std::lround(std::clamp(alpha,0.0,1.0)*255)};}
void drawWrapped(const std::string&text,Rectangle bounds,float size,Color colour){
    const Font font=GetFontDefault();float x=bounds.x,y=bounds.y;const float line=size*1.2f;
    BeginScissorMode((int)bounds.x,(int)bounds.y,(int)bounds.width,(int)bounds.height);
    for(size_t at=0;at<text.size();){int bytes=0;const int codepoint=GetCodepointNext(text.c_str()+at,&bytes);if(bytes<=0)break;at+=(size_t)bytes;
        if(codepoint=='\n'){x=bounds.x;y+=line;continue;}if(codepoint=='\r')continue;
        int count=0;const char*glyph=CodepointToUTF8(codepoint,&count);const std::string single(glyph,(size_t)count);const float width=MeasureTextEx(font,single.c_str(),size,0).x;
        if(x+width>bounds.x+bounds.width&&x>bounds.x){x=bounds.x;y+=line;}if(y+size>bounds.y+bounds.height)break;
        DrawTextCodepoint(font,codepoint,{x,y},size,colour);x+=width;
    }EndScissorMode();
}
void drawInterface(const netvista::Runtime&runtime){
    const float width=(float)GetScreenWidth(),height=(float)GetScreenHeight(),scale=height/720.0f;
    for(const auto&o:runtime.objects){if(!o.hasScreen||!o.visible||runtime.destroyed.count(o.id))continue;const auto&s=o.screen;
        Rectangle bounds{(float)s.x*width,(float)s.y*height,(float)s.width*width,(float)s.height*height};DrawRectangleRec(bounds,uiColour(s.backgroundColour,s.backgroundOpacity*o.opacity));
        drawWrapped(s.text,{bounds.x+10,bounds.y+8,std::max(0.0f,bounds.width-20),std::max(0.0f,bounds.height-16)},std::clamp((float)s.fontSize*scale,8.0f,160.0f),uiColour(s.textColour,o.opacity));
    }
    std::vector<const netvista::Object*> lines;for(const auto&o:runtime.objects)if(runtime.dialogues.count(o.id)&&!runtime.destroyed.count(o.id))lines.push_back(&o);if(lines.size()>3)lines.erase(lines.begin(),lines.end()-3);
    const float panelHeight=std::min(128.0f,std::max(74.0f,height*.18f));int row=0;
    for(const auto*o:lines){const auto&d=runtime.dialogues.at(o->id);
        Rectangle bounds{width*.08f,std::max(8.0f,height-(float)(lines.size()-row)*(panelHeight+10)),width*.84f,panelHeight};DrawRectangleRec(bounds,Color{22,27,36,240});
        drawWrapped(o->name+"\n"+d.text,{bounds.x+10,bounds.y+8,bounds.width-20,bounds.height-16},std::clamp(25*std::max(600.0f,height)/720,8.0f,160.0f),WHITE);++row;
    }
}
struct AudioPlayer {
    struct Voice { Music music{};unsigned generation=0;bool started=false,loop=false,paused=false; };
    std::map<std::string,Voice> voices;std::set<std::string> failedAssets,scriptOwners;bool enabled=false;std::string warning;
    explicit AudioPlayer(const netvista::Project&project){for(const auto&script:netvista::makeScripts())scriptOwners.insert(script.first);bool needed=false;for(const auto&level:project.levels)for(const auto&o:level.objects)needed=needed||(o.hasSpeaker&&!o.speaker.asset.empty());if(needed){InitAudioDevice();enabled=IsAudioDeviceReady();if(!enabled)warning="Game audio unavailable: no audio output device.";}}
    void reset(){for(auto&pair:voices){StopMusicStream(pair.second.music);UnloadMusicStream(pair.second.music);}voices.clear();failedAssets.clear();if(enabled)warning.clear();}
    ~AudioPlayer(){reset();if(enabled)CloseAudioDevice();}
    static float pan(bool spatial,double dx,double radius){
        // raylib 5.5's mixer defines 1 as left and 0 as right (raudio.c).
        return (float)(spatial?.5-.5*std::clamp(dx/radius,-1.0,1.0):.5);
    }
    netvista::Vec listener(const netvista::Runtime&runtime)const{
        for(const auto&o:runtime.objects){if(!o.visible||o.kind=="empty"||runtime.destroyed.count(o.id))continue;bool player=scriptOwners.count(o.id)>0;for(const auto&r:o.rules)if(r.enabled)for(const auto&a:r.actions)if(a.kind=="keyboard"&&(a.target.empty()||a.target==o.id))player=true;if(player)return o.position;}return {};
    }
    void update(netvista::Runtime&runtime,const netvista::Project&project,bool active){
        if(!enabled)return;const auto ear=listener(runtime);
        for(auto it=voices.begin();it!=voices.end();){auto request=runtime.sounds.find(it->first);if(request==runtime.sounds.end()||!request->second.playing||runtime.destroyed.count(it->first)){StopMusicStream(it->second.music);UnloadMusicStream(it->second.music);it=voices.erase(it);}else++it;}
        for(const auto&o:runtime.objects){auto request=runtime.sounds.find(o.id);if(!o.hasSpeaker||o.speaker.asset.empty()||request==runtime.sounds.end()||!request->second.playing||runtime.destroyed.count(o.id))continue;auto found=voices.find(o.id);
            if(failedAssets.count(o.speaker.asset)){runtime.completeSound(o.id,request->second.generation);continue;}
            if(found==voices.end()){
                Music music=LoadMusicStream(o.speaker.asset.c_str());
                if(!IsMusicValid(music)){
                    if(music.ctxData||music.stream.buffer)UnloadMusicStream(music);
                    failedAssets.insert(o.speaker.asset);warning="Speaker unavailable: "+o.speaker.asset;std::cerr<<warning<<"\n";
                    runtime.completeSound(o.id,request->second.generation);continue;
                }
                music.looping=o.speaker.loop;found=voices.emplace(o.id,Voice{music,0,false,o.speaker.loop}).first;
            }
            auto&voice=found->second;const auto&s=o.speaker;const double dx=o.position.x-ear.x,dy=o.position.y-ear.y,dz=project.threeD?o.position.z-ear.z:0,distance=std::sqrt(dx*dx+dy*dy+dz*dz);
            SetMusicVolume(voice.music,(float)(o.visible?s.volume*(s.spatial?std::max(0.0,1-distance/s.radius):1):0));SetMusicPan(voice.music,pan(s.spatial,dx,s.radius));
            if(!voice.started||voice.generation!=request->second.generation){StopMusicStream(voice.music);PlayMusicStream(voice.music);voice.generation=request->second.generation;voice.started=true;voice.paused=false;}
            if(!active&&!voice.paused){PauseMusicStream(voice.music);voice.paused=true;}else if(active&&voice.paused){ResumeMusicStream(voice.music);voice.paused=false;}
            if(active){UpdateMusicStream(voice.music);if(voice.started&&!voice.loop&&!IsMusicStreamPlaying(voice.music))runtime.completeSound(o.id,voice.generation);}
        }
    }
};
void normals(Mesh&m){
    for(int i=0;i<m.vertexCount;i+=3){Vector3 a{m.vertices[i*3],m.vertices[i*3+1],m.vertices[i*3+2]},b{m.vertices[(i+1)*3],m.vertices[(i+1)*3+1],m.vertices[(i+1)*3+2]},c{m.vertices[(i+2)*3],m.vertices[(i+2)*3+1],m.vertices[(i+2)*3+2]};
        const auto n=Vector3Normalize(Vector3CrossProduct(Vector3Subtract(b,a),Vector3Subtract(c,a)));for(int j=0;j<3;++j){m.normals[(i+j)*3]=n.x;m.normals[(i+j)*3+1]=n.y;m.normals[(i+j)*3+2]=n.z;}}
}
Mesh portableMesh(const netvista::MeshData&data){
    Mesh mesh{};mesh.vertexCount=(int)data.positions.size()/3;mesh.triangleCount=mesh.vertexCount/3;
    mesh.vertices=(float*)MemAlloc((unsigned int)(data.positions.size()*sizeof(float)));std::copy(data.positions.begin(),data.positions.end(),mesh.vertices);
    mesh.texcoords=(float*)MemAlloc((unsigned int)(data.uv.size()*sizeof(float)));for(size_t i=0;i<data.uv.size();++i)mesh.texcoords[i]=i%2?1-data.uv[i]:data.uv[i];
    mesh.normals=(float*)MemAlloc((unsigned int)(data.positions.size()*sizeof(float)));normals(mesh);UploadMesh(&mesh,true);return mesh;
}
struct Renderer {
    const netvista::Project& project;std::map<std::string,Texture2D>textures;std::map<std::string,std::uint64_t>textureHashes;std::map<std::string,DrawObject>draws;bool follow=true;
    static std::uint64_t textureHash(Texture2D texture){Image image=LoadImageFromTexture(texture);if(!image.data||image.width<=0||image.height<=0)throw std::runtime_error("Texture readback failed");Color*colours=LoadImageColors(image);if(!colours){UnloadImage(image);throw std::runtime_error("Texture pixel conversion failed");}std::uint64_t hash=1469598103934665603ull;for(int i=0;i<image.width*image.height;++i)for(auto byte:{colours[i].r,colours[i].g,colours[i].b,colours[i].a}){hash^=byte;hash*=1099511628211ull;}UnloadImageColors(colours);UnloadImage(image);return hash;}
    Renderer(const netvista::Project&p,bool verify=false):project(p){for(const auto&level:p.levels)for(const auto&o:level.objects)if(!o.image.empty()&&!textures.count(o.image)){Texture2D texture=LoadTexture(o.image.c_str());if(!texture.id)throw std::runtime_error("Missing/unreadable texture: "+o.image);SetTextureFilter(texture,TEXTURE_FILTER_POINT);textures[o.image]=texture;if(verify)textureHashes[o.image]=textureHash(texture);}}
    void verifyTextures()const{for(const auto&pair:textures)if(textureHash(pair.second)!=textureHashes.at(pair.first))throw std::runtime_error("Texture pixels changed after scene/restart");}
    void clear(){for(auto&pair:draws){if(pair.second.allocated){UnloadMesh(pair.second.mesh);pair.second.material.maps[MATERIAL_MAP_DIFFUSE].texture={};UnloadMaterial(pair.second.material);}}draws.clear();}
    ~Renderer(){clear();for(auto&pair:textures)UnloadTexture(pair.second);}
    void load(const netvista::Runtime&runtime){clear();if(!project.threeD)return;
        for(const auto&o:runtime.objects){if(o.kind=="empty")continue;DrawObject d;
            if(o.mesh>=0)d.mesh=portableMesh(project.meshes[o.mesh]);
            else if(o.kind=="coin")d.mesh=GenMeshSphere(0.5f,16,16);
            else if(o.kind=="sprite")d.mesh=portableMesh(netvista::MeshData{{-.5f,-.5f,0,.5f,-.5f,0,.5f,.5f,0,-.5f,-.5f,0,.5f,.5f,0,-.5f,.5f,0},{0,0,1,0,1,1,0,0,1,1,0,1}});
            else d.mesh=GenMeshCube(1,1,1);
            d.material=LoadMaterialDefault();if(!o.image.empty())d.material.maps[MATERIAL_MAP_DIFFUSE].texture=textures.at(o.image);d.allocated=true;draws[o.id]=d;}
    }
    int frame(const netvista::Object&o,const netvista::Runtime&runtime)const{
        auto name=runtime.animations.find(o.id);if(!o.hasSheet||name==runtime.animations.end()||name->second!="sprite")return 0;
        auto t=runtime.animationTimes.find(o.id),speed=runtime.animationSpeeds.find(o.id);const double time=t==runtime.animationTimes.end()?0:t->second,multiplier=speed==runtime.animationSpeeds.end()?1:speed->second;
        return(int)floor(std::max(0.0,time)*multiplier*o.sheet.fps)%o.sheet.frames;
    }
    netvista::Vec focus(const netvista::Runtime&runtime)const{
        if(!follow)return {};static const auto scripts=netvista::makeScripts();
        for(const auto&o:runtime.objects){if(!o.visible||runtime.destroyed.count(o.id))continue;bool player=scripts.count(o.id)>0;
            for(const auto&r:o.rules)if(r.enabled)for(const auto&a:r.actions)if(a.kind=="keyboard"&&(a.target.empty()||a.target==o.id))player=true;
            if(player)return o.position;}return {};
    }
    void draw2D(const netvista::Runtime&runtime){
        const auto target=focus(runtime);const float scale=std::min(GetScreenWidth()/21.0f,GetScreenHeight()/13.0f),cx=GetScreenWidth()/2.0f-(float)target.x*scale,cy=GetScreenHeight()/2.0f+(float)target.y*scale;
        for(const auto&o:runtime.objects){if(!o.visible||runtime.destroyed.count(o.id)||o.kind=="empty")continue;
            const float width=(float)(o.size*o.scale.x)*scale,height=(float)(o.size*o.scale.y)*scale;Rectangle rect{cx+(float)o.position.x*scale,cy-(float)o.position.y*scale,width,height};const Color colour=tint(o);
            if(!o.image.empty()){const Texture2D texture=textures.at(o.image);const int f=frame(o,runtime);const int cols=o.hasSheet?o.sheet.columns:1,rows=o.hasSheet?o.sheet.rows:1;
                Rectangle source{(float)(f%cols)*texture.width/cols,(float)(f/cols)*texture.height/rows,(float)texture.width/cols,(float)texture.height/rows};DrawTexturePro(texture,source,rect,{width/2,height/2},(float)-o.rotation,colour);}
            else if(o.kind=="coin")DrawEllipse((int)rect.x,(int)rect.y,width/2,height/2,colour);
            else DrawRectanglePro(rect,{width/2,height/2},(float)-o.rotation,colour);
        }
    }
    void draw3D(const netvista::Runtime&runtime){
        const auto target=focus(runtime);Camera3D camera{follow?Vector3{(float)target.x,(float)target.y+8,(float)target.z+10}:Vector3{0,15,17},{(float)target.x,(float)target.y,(float)target.z},{0,1,0},45,CAMERA_PERSPECTIVE};BeginMode3D(camera);rlDisableBackfaceCulling();
        for(const auto&o:runtime.objects){if(!o.visible||runtime.destroyed.count(o.id)||o.kind=="empty")continue;auto&d=draws.at(o.id);
            if(o.mesh>=0&&!o.rig.joints.empty()){
                auto name=runtime.animations.find(o.id);auto t=runtime.animationTimes.find(o.id),speed=runtime.animationSpeeds.find(o.id);
                const bool walking=name!=runtime.animations.end()&&name->second=="walk";const double time=walking&&t!=runtime.animationTimes.end()?t->second:runtime.elapsed,multiplier=speed==runtime.animationSpeeds.end()?1:speed->second;
                auto vertices=netvista::deform(project.meshes[o.mesh],o,netvista::animationPose(o.rig,time*multiplier,walking));std::copy(vertices.begin(),vertices.end(),d.mesh.vertices);normals(d.mesh);
                UpdateMeshBuffer(d.mesh,0,d.mesh.vertices,(int)vertices.size()*sizeof(float),0);UpdateMeshBuffer(d.mesh,2,d.mesh.normals,(int)vertices.size()*sizeof(float),0);
            }
            if(o.kind=="sprite"&&o.hasSheet){const int f=frame(o,runtime);const float u=(float)(f%o.sheet.columns)/o.sheet.columns,v=(float)(f/o.sheet.columns)/o.sheet.rows;
                const float local[12]={0,1,1,1,1,0,0,1,1,0,0,0};for(int i=0;i<6;++i){d.mesh.texcoords[i*2]=u+local[i*2]/o.sheet.columns;d.mesh.texcoords[i*2+1]=v+local[i*2+1]/o.sheet.rows;}UpdateMeshBuffer(d.mesh,1,d.mesh.texcoords,12*sizeof(float),0);}
            d.material.maps[MATERIAL_MAP_DIFFUSE].color=tint(o);
            const Matrix transform=MatrixMultiply(MatrixMultiply(MatrixScale((float)(o.size*o.scale.x),(float)(o.size*o.scale.y),(float)(o.size*o.scale.z)),MatrixRotateY((float)(o.rotation*netvista::pi/180))),MatrixTranslate((float)o.position.x,(float)o.position.y,(float)o.position.z));
            DrawMesh(d.mesh,d.material,transform);
        }rlEnableBackfaceCulling();EndMode3D();
    }
};
}

int main(int argc,char**argv){
    try{
        // Keep relative assets portable when launched from the build directory.
        const auto executable=std::filesystem::absolute(argv[0]).parent_path();
        if(std::filesystem::exists(executable/"assets"))std::filesystem::current_path(executable);
        else if(std::filesystem::exists(executable.parent_path()/"assets"))std::filesystem::current_path(executable.parent_path());
        const auto project=netvista::makeProject();netvista::Runtime runtime(project);
        int limit=0;std::string screenshot;bool verifyRestart=false;
        for(int i=1;i<argc;++i){if(std::string(argv[i])=="--frames"&&i+1<argc)limit=std::max(1,atoi(argv[++i]));else if(std::string(argv[i])=="--screenshot"&&i+1<argc)screenshot=argv[++i];else if(std::string(argv[i])=="--verify-restart")verifyRestart=true;}
        SetConfigFlags(FLAG_WINDOW_RESIZABLE|FLAG_VSYNC_HINT);InitWindow(1100,700,project.name.c_str());SetTargetFPS(60);SetExitKey(KEY_ESCAPE);
        {Renderer renderer(project,verifyRestart);renderer.load(runtime);AudioPlayer audio(project);int frames=0;
            while(!WindowShouldClose()){
                if(IsKeyPressed(KEY_R)){runtime.restart();renderer.load(runtime);audio.reset();}
                if(IsKeyPressed(KEY_C))renderer.follow=!renderer.follow;
                if(verifyRestart&&frames==10){runtime.restart();renderer.load(runtime);audio.reset();renderer.verifyTextures();std::cout<<"PASS: cached texture pixels survived restart\n";}
                if(verifyRestart&&frames==15&&project.levels.size()>1){runtime.loadScene(project.levels[1].id);renderer.load(runtime);audio.reset();renderer.verifyTextures();}
                if(verifyRestart&&frames==20){runtime.restart();renderer.load(runtime);audio.reset();renderer.verifyTextures();std::cout<<"PASS: cached texture pixels survived scene changes\n";}
                if(verifyRestart&&frames==25&&project.threeD)for(auto&o:runtime.objects)if(o.kind=="sprite")o.rotation=180;
                if(IsWindowFocused())runtime.step(readKeys(),GetFrameTime());if(runtime.consumeSceneRequest()){renderer.load(runtime);audio.reset();}audio.update(runtime,project,IsWindowFocused());
                BeginDrawing();ClearBackground(Color{23,27,35,255});if(project.threeD)renderer.draw3D(runtime);else renderer.draw2D(runtime);
                DrawRectangle(0,0,GetScreenWidth(),60,Color{12,15,20,220});DrawText(project.name.c_str(),18,10,18,RAYWHITE);
                DrawText(TextFormat("Score %.0f  |  WASD / arrows  |  C camera  |  R restart  |  Esc quit",runtime.score),18,34,14,LIGHTGRAY);
                drawInterface(runtime);if(!audio.warning.empty())DrawText(audio.warning.c_str(),18,GetScreenHeight()-48,16,ORANGE);
                if(!runtime.scriptError.empty())DrawText(runtime.scriptError.c_str(),18,GetScreenHeight()-28,16,ORANGE);
                EndDrawing();if(limit&&++frames>=limit){if(!screenshot.empty())TakeScreenshot(screenshot.c_str());break;}
            }
        }CloseWindow();return 0;
    }catch(const std::exception&error){std::cerr<<"NetVista game error: "<<error.what()<<"\n";return 1;}
}
