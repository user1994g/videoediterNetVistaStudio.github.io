"""Native event / action editing. The graph remains data, even for external projects."""
from copy import deepcopy

from PySide6.QtWidgets import (QCheckBox, QComboBox, QDialog, QDialogButtonBox, QDoubleSpinBox,
                               QFormLayout, QHBoxLayout, QLabel, QLineEdit, QListWidget, QMessageBox,
                               QPushButton, QVBoxLayout)

from .game_maker_core import ACTIONS, CONDITIONS, EVENTS, KEYS, action, rule


def combo(choices, current=None):
    box = QComboBox()
    for key, label in choices.items():
        box.addItem(label, key)
    if (i := box.findData(current)) >= 0:
        box.setCurrentIndex(i)
    return box


def spin(value, low=-10000, high=10000):
    box = QDoubleSpinBox()
    box.setRange(low, high)
    box.setSingleStep(.1)
    box.setValue(value)
    return box


def buttons(dialog, layout):
    bar = QDialogButtonBox(QDialogButtonBox.StandardButton.Ok | QDialogButtonBox.StandardButton.Cancel)
    bar.accepted.connect(dialog.accept)
    bar.rejected.connect(dialog.reject)
    layout.addWidget(bar)


def node_name(node):
    kind = node["kind"]
    title = (ACTIONS | CONDITIONS)[kind]
    if kind in ("move", "position"):
        return title + "    " + ", ".join(f"{node[k]:g}" for k in "xyz")
    if kind in ("show","hide","destroy","stopAnimation","playSound","stopSound","loadScene","ifTouch"):
        return title
    return f'{title}    {node.get("text","")[:26]} {node["value"]:g}'


def event_name(r):
    suffix = r["key"].upper() if r["event"] in ("keyHeld", "keyPressed") else (
        f'{r["interval"]:g}s' if r["event"] in ("timer","once") else "")
    return f'{"" if r["enabled"] else "Off · "}{EVENTS[r["event"]]} {suffix}'.strip()


class NodeDialog(QDialog):
    def __init__(self, owner, project, node, parent):
        super().__init__(parent)
        self.setWindowTitle("Action block")
        self.node = node
        self.setMinimumWidth(340)
        layout = QVBoxLayout(self)
        self.form = QFormLayout()
        layout.addLayout(self.form)
        self.kind = combo(ACTIONS | CONDITIONS, node["kind"])
        self.target = combo({None:"Self"} | {o["id"]:o["name"] for o in project["objects"] if o != owner}, node.get("targetID"))
        self.value = spin(node["value"])
        self.text = QLineEdit(node.get("text", ""))
        self.level = combo({s["id"]:s["name"] for s in project["scenes"]}, node.get("text"))
        self.key = combo({k:k for k in (*KEYS,"movement")}, node.get("text"))
        self.coords = [spin(node[k]) for k in "xyz"]
        for label, control in zip(("Action", "Target", "Value", "Text", "Level", "Key", "X", "Y", "Z"),
                                  (self.kind, self.target, self.value, self.text, self.level, self.key, *self.coords)):
            self.form.addRow(label,control)
        if node["kind"] in CONDITIONS:
            self.kind.setEnabled(False)
        buttons(self, layout)
        self.kind.currentIndexChanged.connect(self.configure)
        self.configure()

    def configure(self):
        kind = self.kind.currentData()
        self.form.setRowVisible(self.target, kind not in ("score","loadScene","ifScore","ifKey","ifVariable","setVariable","addVariable"))
        self.form.setRowVisible(self.level, kind=="loadScene")
        self.form.setRowVisible(self.key, kind=="ifKey")
        self.form.setRowVisible(self.text, kind in ("dialogue","ifVariable","addVariable","setVariable"))
        self.form.labelForField(self.text).setText("Dialogue" if kind=="dialogue" else "Variable")
        self.text.setMaxLength(1000 if kind=="dialogue" else 128)
        for box in self.coords:
            self.form.setRowVisible(box, kind in ("move","position"))
        self.form.setRowVisible(self.value, kind in ("keyboard","scale","rotate","opacity","score","dialogue","ifScore",
                                                     "walk","spriteAnimation","setVariable","addVariable","ifVariable"))
        self.form.labelForField(self.value).setText({"keyboard":"Units / sec","rotate":"Degrees / sec",
                                                    "dialogue":"Seconds","walk":"Speed","spriteAnimation":"Speed"}.get(kind,"Value"))
        self.value.setRange(*{"dialogue":(.1,3600),"opacity":(0,1),"scale":(.01,1000),
                             "keyboard":(.01,10000),"walk":(.01,10),"spriteAnimation":(.01,10)}.get(kind,(-10000,10000)))

    def accept(self):
        kind = self.kind.currentData()
        if kind == "ifTouch" and not self.target.currentData():
            QMessageBox.warning(self, "Target", "Choose another object to test for contact.")
            return
        self.node.update(kind=kind, value=self.value.value(), **{k:v.value() for k,v in zip("xyz",self.coords)})
        for key in ("targetID","text"):
            self.node.pop(key, None)
        if self.target.currentData() and not self.target.isHidden():
            self.node["targetID"] = self.target.currentData()
        if kind=="loadScene":
            self.node["text"] = self.level.currentData()
        elif kind=="ifKey":
            self.node["text"] = self.key.currentData()
        elif not self.text.isHidden():
            self.node["text"] = self.text.text().strip()
            if not self.node["text"]:
                QMessageBox.warning(self, "Missing text", "Fill in the text field.")
                return
        super().accept()


class RuleDialog(QDialog):
    """Add actions to an event or either output of a condition, preserving Mac connections."""
    def __init__(self, owner, project, current, parent):
        super().__init__(parent)
        self.setWindowTitle("Event graph  ·  " + owner["name"])
        self.resize(470, 480)
        self.owner, self.project = owner, project
        self.r = deepcopy(current) if current else rule("update")
        self.nodes = self.r["actions"]
        if not self.r.get("graph"):
            ids = [self.r["id"]] + [n["id"] for n in self.nodes]
            self.r["graph"] = dict(wires=[{"from":a, "port":"next", "to":b} for a,b in zip(ids,ids[1:])], positions=[])
        self.graph = self.r["graph"]
        layout = QVBoxLayout(self)
        self.form = QFormLayout()
        layout.addLayout(self.form)
        self.event = combo(EVENTS, self.r["event"])
        self.key = combo({k:k.upper() for k in KEYS}, self.r["key"])
        self.interval = spin(self.r["interval"], .02, 3600)
        self.target = combo({o["id"]:o["name"] for o in project["objects"] if o != owner}, self.r.get("otherID"))
        self.enabled = QCheckBox("Enabled")
        self.enabled.setChecked(self.r["enabled"])
        for label, box in (("When",self.event),("Key",self.key),("Seconds",self.interval),("Other object",self.target)):
            self.form.addRow(label,box)
        layout.addWidget(self.enabled)
        self.list = QListWidget()
        self.list.itemDoubleClicked.connect(self.edit)
        layout.addWidget(self.list)
        layout.addWidget(QLabel("Select an input above. Add a block after it, or double-click to edit."))
        row = QHBoxLayout()
        layout.addLayout(row)
        self.port = combo({"yes":"Yes", "no":"No"})
        row.addWidget(self.port)
        for label, method in (("+ Block",self.add), ("Edit",self.edit), ("Remove",self.remove)):
            button = QPushButton(label)
            button.clicked.connect(method)
            row.addWidget(button)
        buttons(self, layout)
        self.event.currentIndexChanged.connect(self.refresh)
        self.list.currentRowChanged.connect(self.port_changed)
        self.refresh()

    def port_changed(self, row):
        self.port.setVisible(row > 0 and self.nodes[row-1]["kind"] in CONDITIONS)

    def refresh(self):
        self.form.setRowVisible(self.key, self.event.currentData() in ("keyHeld","keyPressed"))
        self.form.setRowVisible(self.target, self.event.currentData()=="touch")
        self.form.setRowVisible(self.interval, self.event.currentData() in ("timer","once"))
        self.list.clear()
        self.list.addItem("Start    ·    " + self.event.currentText())
        labels = {self.r["id"]:"Start"} | {n["id"]:str(i+1) for i,n in enumerate(self.nodes)}
        for i,node in enumerate(self.nodes,1):
            inbound = ", ".join(labels[w["from"]]+(" "+w["port"] if w["port"] != "next" else "")
                                for w in self.graph["wires"] if w["to"] == node["id"])
            self.list.addItem(f'{i}.   {node_name(node)}   ←   {inbound or "Disconnected"}')
        self.list.setCurrentRow(len(self.nodes))

    def add(self):
        if len(self.nodes) >= 64:
            QMessageBox.warning(self, "Block limit", "Use up to 64 blocks in one event.")
            return
        row = self.list.currentRow()
        source = self.nodes[row-1] if row>0 else self.r
        node = action("keyboard", 4)
        if NodeDialog(self.owner,self.project,node,self).exec():
            port = self.port.currentData() if source.get("kind") in CONDITIONS else "next"
            self.nodes.append(node)
            self.graph["wires"].append({"from":source["id"], "to":node["id"], "port":port})
            self.refresh()

    def edit(self):
        row = self.list.currentRow()
        if row > 0:
            node = deepcopy(self.nodes[row-1])
            if NodeDialog(self.owner,self.project,node,self).exec():
                for w in self.graph["wires"]:
                    if node["kind"] in CONDITIONS and w["from"]==node["id"] and w["port"]=="next":
                        w["port"] = "yes"
                self.nodes[row-1] = node
                self.refresh()
                self.list.setCurrentRow(row)

    def remove(self):
        row = self.list.currentRow()
        if row > 0:
            key = self.nodes.pop(row-1)["id"]
            wires = self.graph["wires"]
            self.graph["wires"] = [w for w in wires if key not in (w["from"],w["to"])]
            self.graph["positions"] = [p for p in self.graph.get("positions",[]) if p["id"] != key]
            for incoming in (w for w in wires if w["to"]==key):
                for outgoing in (w for w in wires if w["from"]==key and w["port"]=="next"):
                    join = dict(incoming, to=outgoing["to"])
                    if join not in self.graph["wires"]:
                        self.graph["wires"].append(join)
            self.refresh()

    def accept(self):
        self.r.update(event=self.event.currentData(), interval=self.interval.value(), key=self.key.currentData(),
                      enabled=self.enabled.isChecked())
        if not self.nodes:
            QMessageBox.warning(self,"Event","Add at least one action block.")
            return
        self.r.pop("otherID",None)
        if self.r["event"] == "touch":
            if not self.target.currentData():
                QMessageBox.warning(self,"Event","Add another object for this contact event first.")
                return
            self.r["otherID"] = self.target.currentData()
        for node in self.nodes:
            if node["kind"] in ("playSound", "stopSound"):
                target = node.get("targetID",self.owner["id"])
                if not any(o["id"]==target and o.get("speaker") for o in self.project["objects"]):
                    QMessageBox.warning(self,"Event","Sound actions must target a speaker.")
                    return
        # Supply canvas positions for new graph nodes in the Mac editor.
        positions = self.graph.setdefault("positions", [])
        for i, item in enumerate([self.r, *self.nodes]):
            if not any(p["id"]==item["id"] for p in positions):
                positions.append(dict(id=item["id"], x=40+265*(i%5), y=50+160*(i//5)))
        super().accept()
