"""Game Maker document and source export. Projects contain data, never executables."""
from __future__ import annotations

import base64
from copy import deepcopy
from functools import lru_cache
from importlib import util
import json
import math
import os
from pathlib import Path
import re
import shutil
import sys
import tempfile
from uuid import UUID, uuid4


RUNTIME = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parents[2])) / "assets/game-runtime"
EXPORTS = {
    "Three.js": ("index.html", "main.js", "runtime.mjs", "animation.mjs", "skin-three.mjs", "package.json", "serve.mjs"),
    "Python": ("game.py", "engine.py", "animation.py", "requirements.txt"),
}
KEYS = ("space", "w", "a", "s", "d", "up", "down", "left", "right", "e")
EVENTS = {"update": "Every frame", "start": "At start", "keyPressed": "Press key", "keyHeld": "Hold key",
          "touch": "Enter object", "timer": "Repeat timer", "once": "After delay"}
ACTIONS = {"keyboard": "WASD / arrows", "move": "Move per second", "position": "Set position",
           "rotate": "Rotate per second", "scale": "Set size", "opacity": "Set opacity", "score": "Add score",
           "dialogue": "Say dialogue", "loadScene": "Go to level", "show": "Show", "hide": "Hide",
           "destroy": "Destroy", "setVariable": "Set variable", "addVariable": "Add to variable",
           "playSound": "Play sound", "stopSound": "Stop sound", "walk": "Play rig animation",
           "spriteAnimation": "Play sprite sheet", "stopAnimation": "Stop animation"}
CONDITIONS = {"ifScore": "Score ≥", "ifKey": "Key held", "ifTouch": "Touching", "ifVariable": "Variable ≥"}
MAX_BYTES = 128 * 1024 * 1024
MAX_PROJECT = 190 * 1024 * 1024


@lru_cache(maxsize=2)
def template(name):
    """Use the same event interpreter and animation sampler as exported games."""
    if name not in ("engine", "animation"):
        raise ValueError("Unknown runtime")
    spec = util.spec_from_file_location("netvista_game_" + name, RUNTIME / (name + ".py"))
    module = util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def uid():
    return str(uuid4()).upper()


def scene(name):
    return dict(id=uid(), name=name, objects=[])


def new_project(dimension="2D"):
    level = scene("Level 1")
    return dict(format="netvista-game", version=7, name=f"Untitled {dimension} Game", dimension=dimension,
                objects=level["objects"], scenes=[level], activeSceneID=level["id"], assets=[])


def action(kind, value=1, **args):
    return dict(dict(id=uid(), kind=kind, value=value, x=0, y=0, z=0), **args)


def rule(event, *actions, **args):
    return dict(dict(id=uid(), event=event, key="space", interval=1, enabled=True, actions=list(actions)), **args)


def entity(kind, name, **fields):
    obj = dict(id=uid(), kind=kind, name=name, x=0, y=0, z=0, rotation=0, size=1, scaleX=1,
               scaleY=1, scaleZ=1, opacity=1, visible=True, solid=kind == "block", rules=[])
    if kind == "player":
        obj["rules"] = [rule("update", action("keyboard", 4))]
    obj.update(fields)
    return obj


def insert_asset(project, filename, data):
    if len(data) + sum(len(a["data"]) // 4 * 3 for a in project["assets"]) > MAX_BYTES:
        raise ValueError("Game assets must fit within 128 MB.")
    identity = uid()
    project["assets"].append(dict(id=identity, path=f"{identity}/{filename}",
                                  data=base64.b64encode(data).decode("ascii")))
    return identity


def require(condition, message="Invalid or incomplete NetVista game project."):
    if not condition:
        raise ValueError(message)


def check_ids(items, limit):
    require(isinstance(items, list) and len(items) <= limit)
    ids = {item["id"] for item in items}
    require(len(ids) == len(items) and all(str(UUID(i)).lower() == i.lower() for i in ids))
    return ids


def number(n, low=-10000, high=10000):
    return type(n) in (int, float) and low <= n <= high


def validate_animation(obj):
    sheet = obj.get("spriteSheet")
    if sheet is not None:
        require(all(type(sheet[k]) is int and 1 <= sheet[k] <= 64 for k in ("columns","rows"))
                and type(sheet["frames"]) is int and 1 <= sheet["frames"] <= sheet["rows"]*sheet["columns"]
                and number(sheet["fps"],.1,60), "Invalid sprite sheet.")
    rig = obj.get("rig")
    if rig is None:
        return
    joints = rig["joints"]
    require(obj.get("modelID") and 0 < len(joints) <= 64 and number(rig["speed"],.1,10)
            and number(rig["stride"],0,90), "Invalid rig.")
    for i, joint in enumerate(joints):
        parent = joint.get("parent")
        require(parent is None or type(parent) is int and 0 <= parent < i)
        require(all(number(joint[k],-10,10) for k in "xyz") and joint["name"].strip())
    clips = rig.get("clips") or []
    ids = check_ids(clips, 32)
    require(not rig.get("activeClipID") or rig["activeClipID"] in ids)
    for clip in clips:
        require(number(clip["duration"], .1, 60) and isinstance(clip["loop"],bool) and clip["name"].strip())
        check_ids(clip["keyframes"], 8192)
        for frame in clip["keyframes"]:
            require(type(frame["joint"]) is int and 0 <= frame["joint"] < len(joints) and
                    number(frame["time"],0,clip["duration"]) and all(number(frame[k],-3600,3600) for k in "xyz"))


def validate(project):
    """Check the active editor scene and all destinations before a save or Play."""
    require(project["format"] == "netvista-game" and project["version"] == 7 and project["dimension"] in ("2D", "3D"),
            "Choose a NetVista Game Maker version 7 project.")
    require(isinstance(project["name"], str) and len(project["name"]) <= 2000)
    levels = check_ids(project["scenes"], 32)
    require(project["activeSceneID"] in levels)
    assets = check_ids(project["assets"], 5000)
    scripts = check_ids(project.get("scripts") or [], 32)
    require(all(isinstance(s["source"],str) and s["name"].strip() and len(s["name"])<=80 for s in project.get("scripts") or []))
    sources = [s["source"].encode("utf-8") for s in project.get("scripts") or []]
    require(all(len(s) <= 128*1024 and b"\0" not in s for s in sources) and sum(map(len, sources)) <= 512*1024,
            "Use at most 128 KB per script and 512 KB combined.")
    byte_count = 0
    extensions = {}
    for asset in project["assets"]:
        require(isinstance(asset["data"], str) and isinstance(asset["path"], str))
        require(not any(part in ("", ".", "..") for part in asset["path"].split("/"))
                and not any(c in asset["path"] for c in ("\\", ":", "\0")), "Invalid asset path.")
        byte_count += len(base64.b64decode(asset["data"], validate=True))
        extensions[asset["id"]] = Path(asset["path"]).suffix.lower()
        require(byte_count <= MAX_BYTES, "Use up to 128 MB in assets.")
    all_ids = set()
    actions = 0
    for level in project["scenes"]:
        require(level["name"].strip() and len(level["name"]) <= 80)
        objects = check_ids(level["objects"], 2000)
        require(not objects.intersection(all_ids))
        all_ids.update(objects)
        require(len(all_ids) <= 2000, "Use at most 2,000 objects across all levels.")
        for obj in level["objects"]:
            require(isinstance(obj["name"], str) and obj["kind"] in ("block", "sprite", "coin", "empty", "player", "model"))
            require(all(number(obj[k]) for k in "xyz") and number(obj["rotation"], -360000, 360000))
            require(all(number(obj[k], .01, 1000) for k in ("size", "scaleX", "scaleY", "scaleZ")))
            require(number(obj["opacity"], 0, 1) and re.fullmatch("#[0-9a-fA-F]{6}", obj.get("colour") or "#FFFFFF"))
            require(all(obj.get(k) is None or obj[k] in assets for k in ("modelID", "imageID")))
            require(not obj.get("imageID") or extensions[obj["imageID"]] in (".png",".jpeg",".jpg",".webp"),
                    "Use PNG, JPEG or WebP sprites.")
            require(all(isinstance(obj[k],bool) for k in ("visible","solid")))
            validate_animation(obj)
            require(not obj.get("scriptID") or obj["scriptID"] in scripts)
            require(obj["kind"] != "model" or (obj.get("modelID") and project["dimension"] == "3D"))
            if (screen := obj.get("screen")) is not None:
                require(obj["kind"] == "empty" and not obj["solid"] and not obj.get("speaker"))
                require(isinstance(screen["text"], str) and len(screen["text"]) <= 2000)
                require(all(number(screen[k], 0, 1) for k in ("x", "y", "width", "height", "backgroundOpacity")))
                require(number(screen["fontSize"], 8, 160) and screen["width"] >= .02 and screen["height"] >= .02
                        and screen["x"]+screen["width"] <= 1.000001 and screen["y"]+screen["height"] <= 1.000001
                        and all(re.fullmatch("#[0-9a-fA-F]{6}",screen[k]) for k in ("backgroundColour","textColour")))
            if (speaker := obj.get("speaker")) is not None:
                require(obj["kind"] == "empty" and not obj["solid"] and number(speaker["radius"], .1, 10000)
                        and number(speaker["volume"], 0, 1)
                        and all(isinstance(speaker[k],bool) for k in ("loop","autoplay","spatial"))
                        and (not speaker.get("assetID") and not speaker["autoplay"]
                             or extensions.get(speaker.get("assetID")) in (".wav",".mp3")))
            check_ids(obj["rules"], 64)
            for r in obj["rules"]:
                require(r["event"] in EVENTS and r["key"] in KEYS and number(r["interval"], .02, 3600))
                require(not r.get("otherID") or r["otherID"] in objects)
                nodes = check_ids(r["actions"], 64)
                actions += len(nodes)
                require(actions <= 10000)
                if (graph := r.get("graph")) is not None:
                    require(len(graph["wires"]) <= 256)
                    for w in graph["wires"]:
                        require(w["to"] in nodes and w["from"] in nodes | {r["id"]} and w["port"] in ("next", "yes", "no"))
                for act in r["actions"]:
                    require(act["kind"] in ACTIONS or act["kind"] in CONDITIONS)
                    require(all(number(act[k]) for k in ("x", "y", "z", "value")))
                    require(not act.get("targetID") or act["targetID"] in objects)
                    require(isinstance(act.get("text", ""), str) and len(act.get("text","")) <= (1000 if act["kind"]=="dialogue" else 128))
                    if act["kind"] == "dialogue":
                        require(act["text"].strip() and len(act["text"]) <= 1000 and number(act["value"], .1, 3600))
                    if act["kind"] == "loadScene":
                        require(not act.get("text") or act["text"] in levels)


def read_project(path):
    path = Path(path)
    require(path.stat().st_size <= MAX_PROJECT, "Game exceeds 190 MB.")
    try:
        project = json.loads(path.read_bytes())
        if not project.get("scenes"):
            level = scene("Level 1")
            project.update(scenes=[level], activeSceneID=level["id"])
        require(len(project["objects"]) <= 2000 and 0 < len(project["scenes"]) <= 32)
        for level in project["scenes"]:
            if level["id"] == project["activeSceneID"]:
                level["objects"] = project["objects"]
            require(len(level["objects"]) <= 2000)
            for obj in level["objects"]:
                for key, value in entity(obj["kind"], obj["name"]).items():
                    if key != "id":
                        obj.setdefault(key, [] if key == "rules" else value)
        validate(project)
    except (AttributeError, KeyError, IndexError, TypeError, OverflowError, RecursionError) as exc:
        raise ValueError("Incomplete NetVista game project.") from exc
    return project


def write_project(project, path):
    validate(project)
    content = json.dumps(project, allow_nan=False, separators=(",", ":"), ensure_ascii=False).encode()
    require(len(content) <= MAX_PROJECT, "Game exceeds 190 MB.")
    path = Path(path)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as stage:
        try:
            stage.write(content)
            stage.close()
            os.replace(stage.name, path)
        finally:
            stage.close()
            Path(stage.name).unlink(missing_ok=True)


def mesh_data(asset):
    """Convert embedded OBJ (positive or relative indices) or Mac's compiled mesh."""
    data = base64.b64decode(asset["data"], validate=True)
    if asset["path"].endswith(".nvmesh"):
        mesh = json.loads(data)
    else:
        require(len(data) <= 32*1024**2, "Use an OBJ under 32 MB.")
        vertices, tex, positions, uv = [], [], [], []

        def index(raw, source):
            n = int(raw)
            require(n and -len(source) <= n <= len(source), "OBJ index out of range.")
            return source[n-1 if n > 0 else n]

        for line in data.decode("utf-8-sig").splitlines():
            fields = line.split("#", 1)[0].split()
            if not fields:
                continue
            if fields[0] in ("v", "vt"):
                count = 3 if fields[0] == "v" else 2
                values = list(map(float, fields[1:count+1]))
                require(len(values) == count and all(number(v, -1e9, 1e9) for v in values))
                (vertices if count == 3 else tex).append(values)
            if fields[0] == "f":
                require(4 <= len(fields) <= 100002)
                face = [token.split("/") for token in fields[1:]]
                for i in range(1, len(face)-1):
                    for part in (face[0], face[i], face[i+1]):
                        positions.extend(index(part[0], vertices))
                        uv.extend(index(part[1], tex) if len(part)>1 and part[1] else [0, 0])
                    require(len(positions) <= 900000, "Use at most 100,000 triangles.")
        require(positions, "No OBJ faces found.")
        low = [min(positions[i::3]) for i in range(3)]
        high = [max(positions[i::3]) for i in range(3)]
        span = max(.00001, max(b-a for a, b in zip(low, high)))
        mesh = dict(positions=[(p-(low[i%3]+high[i%3])/2)/span for i,p in enumerate(positions)], uv=uv)
    vertices = mesh["positions"]
    require(0 < len(vertices) <= 900000 and len(vertices) % 9 == 0
            and all(number(v, -10, 10) for v in vertices)
            and len(mesh["uv"]) == len(vertices)//3*2 and all(math.isfinite(v) for v in mesh["uv"]),
            "Invalid NetVista mesh geometry.")
    return mesh


def binding(mesh, rig):
    """Rigid assignments or four closest bone segments, matching GameCharacter.swift."""
    points = [tuple(j[k] for k in "xyz") for j in rig["joints"]]
    require(0 < len(points) <= 64)
    segments = [[] for _ in points]
    for i, joint in enumerate(rig["joints"]):
        if (p := joint.get("parent")) is not None:
            require(0 <= p < i)
            segments[p].append(tuple(a-b for a,b in zip(points[i], points[p])))
    indices, weights = [], []
    assigned = mesh.get("jointIndices")
    if assigned is not None:
        require(len(assigned)*3 == len(mesh["positions"]) and all(0 <= j < len(points) for j in assigned))
        for j in assigned:
            indices.extend((j, 0, 0, 0))
            weights.extend((1, 0, 0, 0))
    else:
        def distance(v, vec):
            t = max(0, min(1, sum(x*y for x,y in zip(v,vec))/max(.000001, sum(y*y for y in vec))))
            return sum((x-y*t)**2 for x,y in zip(v,vec))

        @lru_cache(maxsize=8192)
        def nearest(point):
            distances = []
            for j, origin in enumerate(points):
                delta = tuple(a-b for a,b in zip(point, origin))
                d = min((distance(delta, v) for v in segments[j]), default=sum(x*x for x in delta))
                distances.append((max(.00001,d),j))
            return sorted(distances)[:4]

        for offset in range(0,len(mesh["positions"]),3):
            pairs = nearest(tuple(mesh["positions"][offset:offset+3]))
            total = sum(1/d**2 for d,j in pairs)
            indices.extend([j for d,j in pairs] + [0]*(4-len(pairs)))
            weights.extend([1/d**2/total for d,j in pairs] + [0]*(4-len(pairs)))
    return dict(indices=indices, weights=weights)


def export_game(project, target, destination):
    validate(project)
    output = deepcopy(project)
    assets = {a["id"]: a for a in output["assets"]}
    output["assets"] = []
    output["meshes"], output["skinBindings"] = {}, {}
    for level in output["scenes"]:
        for obj in level["objects"]:
            require(target == "C++" or not obj.get("scriptID"), "Detach C++ scripts before exporting a Python or Three.js game.")
            if model := obj.get("modelID"):
                if model not in output["meshes"]:
                    output["meshes"][model] = mesh_data(assets[model])
                if rig := obj.get("rig"):
                    output["skinBindings"][obj["id"]] = binding(output["meshes"][model], rig)
    output.pop("scripts", None)
    destination = Path(destination)
    destination.mkdir(exist_ok=False)
    try:
        (destination/"assets").mkdir()
        # Never extract relative paths or programs from a project. Generate local names
        # only for actual supported media. Geometry lives in game.json.
        for asset in assets.values():
            suffix = Path(asset["path"]).suffix.lower()
            if suffix in (".png", ".jpeg", ".jpg", ".webp", ".wav", ".mp3"):
                name = f"assets/{asset['id']}{suffix}"
                (destination/name).write_bytes(base64.b64decode(asset["data"]))
                output["assets"].append(dict(id=asset["id"], path=name))
        if target == "C++":
            from .game_maker_native import native_export
            native_export(output, project.get("scripts") or [], destination)
            return
        (destination/"game.json").write_text(json.dumps(output, allow_nan=False), encoding="utf-8")
        for name in EXPORTS[target]:
            shutil.copyfile(RUNTIME / name, destination / name)
        setup = ("Install Node.js and run npm install, then npm start. Open http://localhost:8080/"
                 if target == "Three.js" else "Use Python 3.10–3.13 in a virtual environment.\nRun python -m pip install -r requirements.txt, then python game.py.")
        (destination/"README.txt").write_text(setup+"\n", encoding="utf-8")
    except Exception:
        shutil.rmtree(destination)
        raise
