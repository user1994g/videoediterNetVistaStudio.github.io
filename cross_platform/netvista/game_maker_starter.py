"""Editable starter assets. No implicit behaviour is inserted into a blank scene."""
import json

from .game_maker_core import action, entity, insert_asset, rule, scene, uid
from .game_maker_stage import CUBE, FACES


def graph(event, nodes, edges, **fields):
    result = rule(event, *nodes, **fields)
    ids = [result["id"], *(n["id"] for n in nodes)]
    wires = [{"from":ids[a], "to":ids[b], "port":port} for a,b,port in edges]
    result["graph"] = dict(wires=wires, positions=[dict(id=k,x=40+i*260,y=80) for i,k in enumerate(ids)])
    return result


def person(project):
    """Six-piece rigid skin and an editable loop in the Mac character format."""
    joints, positions, joint_ids, keys = [], [], [], []
    pieces = [
        ("Torso",0,.115,0,.36,.31,.19,0,.12,0),
        ("Head",0,.386,0,.235,.225,.225,0,.27,0),
        ("Left arm",.24,.08,0,.105,.375,.11,.24,.25,-32),
        ("Right arm",-.24,.08,0,.105,.375,.11,-.24,.25,32),
        ("Left thigh",.10,-.267,0,.15,.46,.155,.1,-.04,28),
        ("Right thigh",-.10,-.267,0,.15,.46,.155,-.1,-.04,-28),
    ]
    for i, (name,x,y,z,w,h,d,px,py,swing) in enumerate(pieces):
        joint = dict(name=name,x=px,y=py,z=0)
        if i:
            joint["parent"] = 0
        joints.append(joint)
        for face in FACES:
            for n in (0,1,2,0,2,3):
                a,b,c = CUBE[face[n]]
                positions.extend((x+w*a,y+h*b,z+d*c))
                joint_ids.append(i)
        if swing:
            for t, angle in ((0,swing),(.35,-swing)):
                keys.append(dict(id=uid(),joint=i,time=t,x=angle,y=0,z=0))
    mesh = dict(positions=positions,jointIndices=joint_ids,uv=[0,0]*len(joint_ids))
    model = insert_asset(project,"person.nvmesh",json.dumps(mesh).encode())
    walk = dict(id=uid(),name="Walk",loop=True,duration=.7,keyframes=keys)
    rig = dict(joints=joints,speed=1.8,stride=30,clips=[walk],activeClipID=walk["id"])
    movement = graph("update",[action("keyboard",4),action("ifKey",text="movement"),action("walk"),action("stopAnimation")],
                     [(0,1,"next"),(1,2,"next"),(2,3,"yes"),(2,4,"no")])
    return entity("model","Walker",size=1.8,colour="#52DBC3",modelID=model,rig=rig,rules=[movement])


def adventure(project):
    """Two levels with a gated exit, collisions, HUD, and coins. All can be edited."""
    project["name"] = "Signal Run"
    level = project["scenes"][0]
    level["name"] = "Canal"
    second = scene("Observatory")
    project["scenes"].append(second)
    for final, current in enumerate((level,second)):
        hero = person(project) if project["dimension"]=="3D" else entity("player","Runner",colour="#52DBC3")
        hero["x"] = -7
        objects = current["objects"]
        objects.append(hero)
        depth = "scaleZ" if project["dimension"]=="3D" else "scaleY"
        axis = "z" if project["dimension"]=="3D" else "y"
        for x,y,w,h in ((0,5,19,.4),(0,-5,19,.4),(-9.5,0,.4,10),(9.5,0,.4,10),(0,0,1.3,3.5)):
            objects.append(entity("block","Barrier",x=x,scaleX=w,colour="#395672",**{axis:y,depth:h}))
        for x,y in ((-4,-2),(0,3.5),(4,0)):
            objects.append(entity("coin","Beacon",x=x,size=.75,rules=[
                rule("touch", action("score"), action("destroy"), otherID=hero["id"])],**{axis:y}))
        check = action("ifScore",6 if final else 3)
        win = action("dialogue",4,text="Signal restored. You win!") if final else action("loadScene",text=second["id"])
        hint = action("dialogue",2,text="Collect every gold beacon, then come back.")
        gate = graph("touch",[check,win,hint],[(0,1,"next"),(1,2,"yes"),(1,3,"no")],otherID=hero["id"])
        objects.append(entity("block","Gate",x=7.8,solid=False,size=1.4,colour="#F16D69",rules=[gate]))
        objects.append(entity("empty","Instructions",screen=dict(text=f'{current["name"]}  /  Collect 3 beacons, then enter the red gate.',
                             x=.05,y=.025,width=.90,height=.105,fontSize=23,textColour="#E2E7F0",
                             backgroundColour="#17222F",backgroundOpacity=.9)))
