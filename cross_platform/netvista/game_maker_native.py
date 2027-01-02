"""C++17 source export for NetVista's raylib backend. Never compiles or runs code."""
import math
import shutil

from .game_maker_core import RUNTIME, require

# NetVista's GameScriptSDK.header from GameScripting.swift.
SDK = r'''#pragma once
#include <algorithm>
#include <cmath>
#include <vector>
#include <string>
namespace nv {
enum class Key { W, A, S, D, Up, Down, Left, Right, Space, E };
struct Input {
    double dt=0, time=0, x=0, y=0, z=0, rotation=0, size=1, opacity=1;
    unsigned keys=0; bool is3D=false;
    bool key(Key k) const { return (keys & (1u << static_cast<unsigned>(k))) != 0; }
};
struct Command { std::string kind; double x,y,z,value; };
struct Commands {
    std::vector<Command> values;
    void add(const char* kind,double x=0,double y=0,double z=0,double value=0) {
        if(values.size()<64) values.push_back({kind,x,y,z,value});
    }
    void move(double vx,double vy,double vz=0) { add("move",vx,vy,vz); }
    void position(double x,double y,double z=0) { add("position",x,y,z); }
    void rotate(double degrees_per_second) { add("rotate",0,0,0,degrees_per_second); }
    void scale(double size) { add("scale",0,0,0,size); }
    void opacity(double value) { add("opacity",0,0,0,value); }
    void show() { add("show"); } void hide() { add("hide"); }
    void destroy() { add("destroy"); } void score(double value) { add("score",0,0,0,value); }
    void walk(double speed=1) { add("walk",0,0,0,speed); }
    void sprite_animation(double speed=1) { add("spriteAnimation",0,0,0,speed); }
    void stop_animation() { add("stopAnimation"); }
    // Beginner-friendly controller. Normalised diagonals, the correct 2D/
    // 3D axes and animation switching live here instead of in every script.
    bool move_with_keys(const Input& in,double speed=4,bool animate=true) {
        if(!std::isfinite(speed) || speed<0 || speed>10000) return false;
        const double dx = (in.key(Key::D)||in.key(Key::Right))-(in.key(Key::A)||in.key(Key::Left));
        const double dy = (in.key(Key::W)||in.key(Key::Up))-(in.key(Key::S)||in.key(Key::Down));
        const double length = std::max(1.0,std::hypot(dx,dy));
        move(dx*speed/length,in.is3D?0:dy*speed/length,in.is3D?-dy*speed/length:0);
        const bool moving = dx!=0 || dy!=0;
        if(animate) { if(moving) { if(in.is3D) walk(); else sprite_animation(); } else stop_animation(); }
        return moving;
    }
};
}
'''

TEMPLATE = '''#include "netvista.hpp"

void on_start(const nv::Input& in, nv::Commands& out) {
    // Called once at level start.
}

void on_update(const nv::Input& in, nv::Commands& out) {
    out.rotate(45.0);
    // out.move_with_keys(in, 4.0);   // WASD and arrow keys
}
'''


def literal(value):
    """Generated data is always a typed literal; script code lives in separate files."""
    if isinstance(value, str):
        return '"' + "".join(chr(n) if 32 <= n < 127 and n not in (34,63,92)
                             else f"\\{n:03o}" for n in value.encode()) + '"'
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (int, float)) and math.isfinite(value):
        return str(value)
    if isinstance(value, (tuple,list)):
        return "{" + ",".join(map(literal, value)) + "}"
    raise ValueError("Invalid C++ project field.")


def xyz(obj):
    return [obj[k] for k in "xyz"]


def rule_data(r):
    nodes = [(a["id"],a["kind"],a.get("targetID") or "",*xyz(a),a["value"],a.get("text") or "") for a in r["actions"]]
    wires = [(w["from"],w["port"],w["to"]) for w in (r.get("graph") or {}).get("wires",[])]
    return (r["id"],r["event"],r["key"],r.get("otherID") or "",r["interval"],r["enabled"],bool(r.get("graph")),nodes,wires)


def rig_data(rig):
    if not rig:
        return ()
    joints = [(j["name"],j.get("parent") if j.get("parent") is not None else -1,xyz(j)) for j in rig["joints"]]
    clips = [(clip["id"],clip["name"],clip["duration"],clip["loop"],
              [(k["joint"],k["time"],xyz(k)) for k in clip["keyframes"]]) for clip in rig.get("clips") or []]
    return (joints,rig["speed"],rig["stride"],clips,rig.get("activeClipID") or "")


def entity_data(obj, media, models, bindings):
    sheet = obj.get("spriteSheet")
    hud = obj.get("screen")
    speaker = obj.get("speaker")
    return (
        obj["id"], obj["name"], obj["kind"], xyz(obj), obj["size"],
        [obj[k] for k in ("scaleX","scaleY","scaleZ")], obj["rotation"],obj["opacity"],obj["visible"],
        obj["solid"],obj.get("colour") or "",media.get(obj.get("imageID"),""),models.get(obj.get("modelID"),-1),
        [rule_data(r) for r in obj["rules"]],rig_data(obj.get("rig")),
        (sheet["columns"],sheet["rows"],sheet["frames"],sheet["fps"]) if sheet else (),bool(sheet),
        (bindings[obj["id"]]["indices"],bindings[obj["id"]]["weights"]) if obj["id"] in bindings else (),
        bool(hud), (hud["text"], hud["x"], hud["y"], hud["width"], hud["height"], hud["fontSize"],
                    hud["textColour"],hud["backgroundColour"],hud["backgroundOpacity"]) if hud else (),
        bool(speaker), (media.get(speaker.get("assetID"),""),speaker["volume"],speaker["radius"],
                        speaker["loop"],speaker["autoplay"],speaker["spatial"]) if speaker else ())


def native_export(output, scripts, destination):
    root = RUNTIME.parent / "game-native-runtime"
    for name in ("main.cpp", "runtime.hpp", "state_check.cpp", "CMakeLists.txt",
                 "THIRD_PARTY_NOTICES.md", "licenses/raylib-LICENSE.txt"):
        (destination / name).parent.mkdir(exist_ok=True)
        shutil.copyfile(root/name, destination/name)
    (destination/"netvista.hpp").write_text(SDK,encoding="utf-8")
    media = {a["id"]: a["path"] for a in output["assets"]}
    models = {key:i for i,key in enumerate(output["meshes"])}
    with (destination/"project_data.cpp").open("w",encoding="utf-8") as source:
        source.write('#include "runtime.hpp"\nnamespace netvista { Project makeProject() { Project p;\n')
        source.write(f'p.name={literal(output["name"])};p.threeD={literal(output["dimension"]=="3D")};')
        source.write(f'p.active={literal(output["activeSceneID"])};\n')
        for mesh in output["meshes"].values():
            parts = ["{" + ",".join(str(float(v))+"f" for v in mesh[key]) + "}" for key in ("positions","uv")]
            source.write("p.meshes.push_back({" + ",".join(parts) + "});\n")
        for lvl in output["scenes"]:
            objects = [entity_data(o, media, models, output["skinBindings"]) for o in lvl["objects"]]
            source.write("p.levels.push_back(" + literal((lvl["id"],lvl["name"],objects)) + ");\n")
        source.write("return p; } }\n")
    code = destination/"scripts"
    code.mkdir()
    attached = [o for s in output["scenes"] for o in s["objects"] if o.get("scriptID")]
    require(len(attached) <= 64, "Use up to 64 attached C++ scripts.")
    callbacks = '#include "runtime.hpp"\n'
    rows = []
    for i, obj in enumerate(attached):
        script = next(s for s in scripts if s["id"]==obj["scriptID"])
        (code/f"script_{i}.cpp").write_text(script["source"],encoding="utf-8")
        wrapper = '#include "netvista.hpp"\n#include <iostream>\n#include <array>\n#include <map>\n'
        wrapper += f'namespace nv_object_{i} {{\n#include "script_{i}.cpp"\n}}\n'
        for event in ("start", "update"):
            signature = f'extern "C" void nv_{event}_{i}(const nv::Input& in,nv::Commands& out)'
            callbacks += signature + ";\n"
            wrapper += signature + f" {{ nv_object_{i}::on_{event}(in,out); }}\n"
        (code/f"wrapper_{i}.cpp").write_text(wrapper,encoding="utf-8")
        rows.append("{" + literal(obj["id"]) + ",{nv_start_" + str(i) + ",nv_update_" + str(i) + "}}")
    callbacks += "namespace netvista { std::map<std::string,Script> makeScripts(){ return {" + ",".join(rows) + "}; } }\n"
    (code/"wrapper_callbacks.cpp").write_text(callbacks,encoding="utf-8")
    (destination/"README.txt").write_text(
        "Review all C++ scripts first. They run with your ordinary user permissions. Never build untrusted code.\n"
        "Install a C++17 toolchain and CMake 3.24+. First configure fetches pinned raylib 5.5.\n"
        "cmake -S . -B build -DCMAKE_BUILD_TYPE=Release\ncmake --build build --config Release\n"
        "Run netvista_game from build or build/Release. Keep the assets folder beside it.\n",encoding="utf-8")
