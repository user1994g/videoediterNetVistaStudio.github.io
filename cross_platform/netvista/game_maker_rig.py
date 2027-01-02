"""Per-joint keyframe authoring for the existing NetVista clip format."""
from copy import deepcopy

from PySide6.QtWidgets import (QCheckBox, QDialog, QFormLayout, QHBoxLayout,
                               QLabel, QListWidget, QPushButton, QVBoxLayout)

from .game_maker_core import uid
from .game_maker_logic import buttons, combo, spin


def humanoid():
    joints = [dict(name="Hips",x=0,y=0,z=0),
              dict(name="Chest",parent=0,x=0,y=.25,z=0),dict(name="Head",parent=1,x=0,y=.39,z=0)]
    for side,s in (("Left",1),("Right",-1)):
        for name,parent,x,y in (("arm",1,.13,.27),("elbow",len(joints),.29,.27),("hand",len(joints)+1,.43,.27),
                                ("thigh",0,.09,-.02),("knee",len(joints)+3,.09,-.25),("foot",len(joints)+4,.09,-.47)):
            joints.append(dict(name=side+" "+name,x=x*s,y=y,z=0,parent=parent))
    return dict(joints=joints,speed=1.8,stride=30)


class RigDialog(QDialog):
    def __init__(self, rig, parent):
        super().__init__(parent)
        self.setWindowTitle("Rig & keyframes")
        self.resize(485,500)
        self.rig = deepcopy(rig) if rig else humanoid()
        if not self.rig.get("clips"):
            keys = []
            for i,j in enumerate(self.rig["joints"]):
                if "thigh" in j["name"]:
                    sign = 1 if j["name"].startswith("Left") else -1
                    for t,x in ((0,25),(.4,-25)):
                        keys.append(dict(id=uid(),joint=i,time=t,x=sign*x,y=0,z=0))
            self.rig["clips"] = [dict(id=uid(),name="Walk",duration=.8,loop=True,keyframes=keys)]
        self.clip = next((c for c in self.rig["clips"] if c["id"]==self.rig.get("activeClipID")),self.rig["clips"][0])
        self.rig["activeClipID"] = self.clip["id"]
        self.keys = self.clip["keyframes"]
        layout = QVBoxLayout(self)
        info = QLabel("Set rest joints in normalised mesh coordinates. Use Play to preview the active clip."
                      if rig else "Auto-fit humanoid rig: adjust the rest coordinates to match a T-pose before playing.")
        info.setWordWrap(True)
        layout.addWidget(info)
        form = QFormLayout()
        layout.addLayout(form)
        self.joint = combo({i:j["name"] for i,j in enumerate(self.rig["joints"])})
        form.addRow("Joint",self.joint)
        self.rest = [spin(0,-10,10) for _ in "xyz"]
        self.rotation = [spin(0,-3600,3600) for _ in "xyz"]
        self.time = spin(0,0,self.clip["duration"])
        self.time.setDecimals(4)
        self.loop = QCheckBox("Loop")
        self.loop.setChecked(self.clip["loop"])
        self.loop.toggled.connect(lambda value:self.clip.update(loop=value))
        for boxes,name in ((self.rest,"Rest X / Y / Z"),(self.rotation,"Angles X / Y / Z")):
            row = QHBoxLayout()
            for axis,box in zip("xyz",boxes):
                box.setPrefix(axis.upper()+" ")
                box.setDecimals(4 if boxes is self.rest else 2)
                row.addWidget(box)
                if boxes is self.rest:
                    box.valueChanged.connect(lambda v,k=axis:self.change_joint(k,v))
            form.addRow(name,row)
        form.addRow(f'{self.clip["name"]} · seconds',self.time)
        form.addRow(f'Duration: {self.clip["duration"]:g}s',self.loop)
        self.list = QListWidget()
        layout.addWidget(self.list)
        self.list.currentRowChanged.connect(self.choose)
        self.joint.currentIndexChanged.connect(self.load_joint)
        self.load_joint()
        row = QHBoxLayout()
        layout.addLayout(row)
        for label,callback in (("Add / update key",self.add),("Remove key",self.remove)):
            button = QPushButton(label)
            button.clicked.connect(callback)
            row.addWidget(button)
        buttons(self,layout)

    def change_joint(self,k,v):
        self.rig["joints"][self.joint.currentData()][k] = v

    def load_joint(self):
        data = self.rig["joints"][self.joint.currentData()]
        for k,box in zip("xyz",self.rest):
            box.blockSignals(True)
            box.setValue(data[k])
            box.blockSignals(False)
        self.list.clear()
        self.track = sorted((k for k in self.keys if k["joint"]==self.joint.currentData()),key=lambda k:k["time"])
        for k in self.track:
            self.list.addItem(f'{k["time"]:.4f} s    ·    {k["x"]:g}°    {k["y"]:g}°    {k["z"]:g}°')

    def choose(self,i):
        if i>=0:
            key = self.track[i]
            self.time.setValue(key["time"])
            for axis,box in zip("xyz",self.rotation):
                box.setValue(key[axis])

    def add(self):
        time = self.time.value()
        item = next((k for k in self.track if abs(k["time"]-time)<.000051),None)
        if item is None:
            if len(self.keys)>=8192:
                return
            item = dict(id=uid(),joint=self.joint.currentData(),time=time)
            self.keys.append(item)
        item.update({k:box.value() for k,box in zip("xyz",self.rotation)})
        self.load_joint()

    def remove(self):
        if self.list.currentRow()>=0:
            self.keys.remove(self.track[self.list.currentRow()])
            self.load_joint()
