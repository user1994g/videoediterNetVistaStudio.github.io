"""NetVista Game Maker for the Qt desktop app."""
from __future__ import annotations

from copy import deepcopy
from pathlib import Path

from PySide6.QtCore import Qt
from PySide6.QtGui import QColor, QFontDatabase, QImage, QKeySequence
from PySide6.QtWidgets import (QCheckBox, QColorDialog, QComboBox, QDialog, QFileDialog, QFormLayout, QFrame,
                               QHBoxLayout, QInputDialog, QLabel, QLineEdit, QListWidget, QMainWindow, QMenu,
                               QMessageBox, QPlainTextEdit, QPushButton, QScrollArea, QSplitter, QVBoxLayout,
                               QWidget)

from .game_maker_core import (EXPORTS, MAX_BYTES, action, entity, export_game, insert_asset, mesh_data, new_project,
                              read_project, require, rule, scene, uid, validate, write_project)
from .game_maker_logic import RuleDialog, buttons, event_name, node_name, spin
from .game_maker_native import TEMPLATE
from .game_maker_stage import WorldView


def button(title, callback=None, *, primary=False, shortcut=None):
    widget = QPushButton(title)
    if callback:
        widget.clicked.connect(lambda: callback())
    if primary:
        widget.setObjectName("primary")
    if shortcut:
        widget.setShortcut(QKeySequence(shortcut))
    return widget


def menu_button(label, commands):
    widget = button(label)
    menu = QMenu(widget)
    for name, callback in commands.items():
        entry = menu.addAction(name)
        entry.triggered.connect(lambda checked=False, fn=callback:fn())
    widget.setMenu(menu)
    return widget


def strip(*widgets):
    row = QHBoxLayout()
    row.setSpacing(5)
    for w in widgets:
        row.addWidget(w)
    return row


def title(text):
    label = QLabel(text, objectName="panelTitle")
    label.setWordWrap(True)
    return label


class GameMakerWindow(QMainWindow):
    def __init__(self, parent=None):
        super().__init__(parent, Qt.WindowType.Window)
        self.setAttribute(Qt.WidgetAttribute.WA_DeleteOnClose)
        self.resize(1240, 776)
        self.on_show_home = self.on_project_saved = None
        self.loading = True
        self.path = None

        panel = QWidget()
        self.setCentralWidget(panel)
        layout = QVBoxLayout(panel)
        layout.setContentsMargins(0,0,0,0)
        layout.setSpacing(0)
        top = QFrame(objectName="topBar")
        bar = QHBoxLayout(top)
        bar.addWidget(button("Studio Home", self.show_home))
        bar.addWidget(QLabel("Game Maker", objectName="brand"))
        self.dimension = QLabel(objectName="studio")
        bar.addWidget(self.dimension)
        bar.addStretch()
        self.tools = QWidget()
        tools = strip(
            menu_button("New", {"Empty 2D":lambda:self.create("2D"), "Empty 3D":lambda:self.create("3D"),
                                "2D adventure":lambda:self.create("2D",True), "3D adventure":lambda:self.create("3D",True)}),
            button("Open", self.browse, shortcut=QKeySequence.StandardKey.Open),
            button("Save", self.save, shortcut=QKeySequence.StandardKey.Save),
            button("Save as", lambda:self.save(True), shortcut=QKeySequence.StandardKey.SaveAs),
            menu_button("Export", {t:lambda t=t:self.export(t) for t in (*EXPORTS, "C++")}))
        tools.setContentsMargins(0,0,0,0)
        self.tools.setLayout(tools)
        bar.addWidget(self.tools)
        self.play_button = button("Play", self.toggle_play, primary=True, shortcut="F5")
        self.play_button.setMinimumWidth(76)
        bar.addWidget(self.play_button)
        layout.addWidget(top)

        split = QSplitter()
        split.setChildrenCollapsible(False)
        split.setHandleWidth(3)
        layout.addWidget(split,1)
        self.left = QWidget()
        split.addWidget(self.left)
        self.left.setMinimumWidth(176)
        side = QVBoxLayout(self.left)
        side.addWidget(title("LEVELS"))
        self.levels = QComboBox()
        self.levels.setSizeAdjustPolicy(QComboBox.SizeAdjustPolicy.AdjustToMinimumContentsLengthWithIcon)
        self.levels.currentIndexChanged.connect(self.select_level)
        side.addWidget(self.levels)
        side.addLayout(strip(button("+ Level", self.add_level), menu_button("Level", {
            "Rename level…": self.rename_level, "Delete level": self.delete_level, "Rename game…":self.rename_game})))
        side.addSpacing(10)
        side.addWidget(title("SCENE"))
        self.objects = QListWidget()
        self.objects.currentRowChanged.connect(self.select_object)
        side.addWidget(self.objects,1)
        side.addLayout(strip(button("Duplicate", self.duplicate), button("Delete", self.remove)))
        side.addSpacing(8)
        side.addWidget(title("ADD TO SCENE"))
        side.addLayout(strip(button("Player",lambda:self.add("player")), button("Coin",lambda:self.add("coin"))))
        side.addLayout(strip(button("Block",lambda:self.add("block")), button("Trigger",lambda:self.add("empty"))))
        side.addLayout(strip(button("Text",self.add_text),button("Speaker",lambda:self.import_asset("Audio (*.wav *.mp3)"))))
        self.person = button("Animated person", self.add_person)
        side.addWidget(self.person)
        side.addWidget(button("Import sprite / OBJ…", lambda:self.import_asset("Assets (*.png *.jpg *.jpeg *.webp *.obj)")))

        middle = QWidget()
        world = QVBoxLayout(middle)
        world.setContentsMargins(0,0,0,0)
        world.setSpacing(0)
        self.undo = button("Undo",lambda:self.history(-1),shortcut=QKeySequence.StandardKey.Undo)
        self.redo = button("Redo",lambda:self.history(1),shortcut=QKeySequence.StandardKey.Redo)
        self.view = WorldView()
        self.view.picked.connect(self.objects.setCurrentRow)
        self.view.moved.connect(lambda _obj:self.commit())
        self.view.status.connect(self.message)
        self.view.stopped.connect(self.stopped)
        view_tools = strip(self.undo, self.redo)
        view_tools.setContentsMargins(6,6,6,6)
        view_tools.addStretch()
        view_tools.addWidget(button("Fit view", self.view.reset_view))
        world.addLayout(view_tools)
        world.addWidget(self.view,1)
        split.addWidget(middle)

        self.inspector = QScrollArea()
        self.inspector.setMinimumWidth(245)
        self.inspector.setWidgetResizable(True)
        self.inspector.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        content = QWidget()
        self.inspector.setWidget(content)
        right = QVBoxLayout(content)
        right.addWidget(title("OBJECT PROPERTIES"))
        self.name = QLineEdit()
        self.name.setMaxLength(80)
        self.name.editingFinished.connect(self.rename_object)
        right.addWidget(self.name)
        self.visible = QCheckBox("Visible")
        self.solid = QCheckBox("Solid")
        self.visible.clicked.connect(lambda b:self.edit(visible=b))
        self.solid.clicked.connect(lambda b:self.edit(solid=b))
        right.addLayout(strip(self.visible, self.solid, button("Colour",self.colour)))
        form = QFormLayout()
        form.setFieldGrowthPolicy(QFormLayout.FieldGrowthPolicy.AllNonFixedFieldsGrow)
        self.fields = {}
        for name,label in (("x","X"),("y","Y"),("z","Z"),("size","Size"),("scaleX","Width"),
                           ("scaleY","Height"),("scaleZ","Depth"),("rotation","Rotation °"),("opacity","Opacity")):
            low, high = ((-360000,360000) if name=="rotation" else (-10000,10000) if name in "xyz"
                         else (0,1) if name=="opacity" else (.01,1000))
            box = spin(0,low,high)
            box.setKeyboardTracking(False)
            box.valueChanged.connect(lambda v,k=name:self.edit(**{k:v}))
            self.fields[name] = box
            form.addRow(label,box)
        self.form = form
        right.addLayout(form)
        self.extra = button("Edit…",self.edit_extra)
        right.addWidget(self.extra)
        self.poses = button("Rig & keyframes…",self.pose)
        right.addWidget(self.poses)
        right.addSpacing(8)
        right.addWidget(title("LOGIC   /   EVENTS & BLOCKS"))
        right.addLayout(strip(button("Set WASD", self.movement),button("C++ script",self.script)))
        self.rules = QListWidget()
        self.rules.setMinimumHeight(105)
        self.rules.itemDoubleClicked.connect(lambda _:self.behaviour(True))
        right.addWidget(self.rules,1)
        right.addLayout(strip(button("+ Event",self.behaviour),button("Edit",lambda:self.behaviour(True)),
                              button("Remove", self.remove_rule)))
        split.addWidget(self.inspector)
        split.setStretchFactor(1,1)
        split.setSizes([210,735,295])
        self.status = QLabel(objectName="status")
        self.status.setTextFormat(Qt.TextFormat.PlainText)
        self.status.setWordWrap(True)
        layout.addWidget(self.status)
        self.replace(new_project())

    @property
    def current(self):
        i = self.objects.currentRow()
        if 0 <= i < len(self.project["objects"]):
            return self.project["objects"][i]
        return None

    def message(self, text):
        self.status.setText(text)

    def hint(self):
        hint = "Drag to move • Drag background to pan • Scroll to zoom"
        if self.project["dimension"] == "3D":
            hint += " • Right-drag to orbit"
        self.message(hint + " • F5 to play")

    def show_home(self):
        if self.view.runtime:
            self.view.stop()
        if self.on_show_home:
            self.on_show_home()
        else:
            self.close()

    def replace(self, doc, path=None):
        if self.view.runtime:
            self.view.stop()
        self.project = doc
        self.path = path
        self.saved = deepcopy(doc)
        self.snapshots = [deepcopy(doc)]
        self.position = 0
        self.view.images.clear()
        self.view.meshes.clear()
        self.view.reset_view()
        self.refresh(0)
        self.hint()

    def refresh(self, index=None):
        self.loading = True
        if index is None:
            index = self.objects.currentRow()
        self.dimension.setText(self.project["dimension"])
        self.person.setVisible(self.project["dimension"] == "3D")
        self.levels.clear()
        for level in self.project["scenes"]:
            self.levels.addItem(level["name"],level["id"])
        self.levels.setCurrentIndex(self.levels.findData(self.project["activeSceneID"]))
        self.objects.clear()
        for obj in self.project["objects"]:
            self.objects.addItem(obj["name"] + ("    • C++" if obj.get("scriptID") else ""))
        self.objects.setCurrentRow(min(self.objects.count()-1, index))
        self.loading = False
        self.select_object(self.objects.currentRow())
        self.update_title()

    def update_title(self):
        self.undo.setEnabled(self.position > 0 and not self.view.runtime)
        self.redo.setEnabled(self.position+1 < len(self.snapshots) and not self.view.runtime)
        marker = " •" if self.project != self.saved else ""
        self.setWindowTitle(f'{self.project["name"]}{marker} — Game Maker | NetVista Studio')

    def select_object(self, i):
        if self.loading:
            return
        self.loading = True
        self.view.show_scene(self.project,i)
        obj = self.current
        self.inspector.setEnabled(bool(obj) and not self.view.runtime)
        self.name.setText(obj["name"] if obj else "")
        self.rules.clear()
        self.poses.setVisible(bool(obj and obj.get("modelID")))
        self.extra.setVisible(False)
        if obj:
            self.visible.setChecked(obj["visible"])
            self.solid.setChecked(obj["solid"])
            self.solid.setEnabled(not (obj.get("screen") or obj.get("speaker")))
            for key,box in self.fields.items():
                box.setValue(obj[key])
                visible = key not in ("z","scaleZ") or self.project["dimension"]=="3D"
                self.form.setRowVisible(box, visible and (not obj.get("screen") or key=="opacity"))
            for r in obj["rules"]:
                description = "\n".join(node_name(a) for a in r["actions"])
                self.rules.addItem(event_name(r)+"\n"+description.split("\n")[0][:32])
                self.rules.item(self.rules.count()-1).setToolTip(description)
            self.extra.setVisible(bool(obj.get("screen") or obj.get("speaker") or obj.get("imageID") or obj.get("rig")))
            self.extra.setText("Edit screen text…" if obj.get("screen") else "Speaker settings…" if obj.get("speaker")
                               else "Rig animation…" if obj.get("rig") else "Sprite sheet…")
        else:
            self.visible.setChecked(False)
            self.solid.setChecked(False)
            for key,box in self.fields.items():
                box.setValue(0 if key in ("x","y","z","rotation") else 1)
                self.form.setRowVisible(box,key not in ("z","scaleZ") or self.project["dimension"]=="3D")
        self.loading = False

    def commit(self, index=None, refresh=True):
        if self.loading or self.project == self.snapshots[self.position]:
            return
        self.snapshots = self.snapshots[:self.position+1][-39:] + [deepcopy(self.project)]
        self.position = len(self.snapshots)-1
        if refresh:
            self.refresh(index)
        else:
            self.update_title()
            self.view.update()

    def history(self, delta):
        if self.view.runtime or not 0 <= self.position+delta < len(self.snapshots):
            return
        self.position += delta
        self.project = deepcopy(self.snapshots[self.position])
        self.refresh()

    def can_replace(self):
        if self.project == self.saved:
            return True
        btn = QMessageBox.StandardButton
        choice = QMessageBox.question(self,"Save game?","Save changes to this game?",btn.Save|btn.Discard|btn.Cancel,btn.Save)
        return choice==btn.Discard or choice==btn.Save and self.save()

    def closeEvent(self,event):
        if self.view.runtime:
            self.view.stop()
        if self.can_replace():
            event.accept()
        else:
            event.ignore()

    def create(self, dimension, starter=False):
        if self.can_replace():
            self.replace(new_project(dimension))
            if starter:
                from .game_maker_starter import adventure
                adventure(self.project)
                self.commit(0)
                self.message("Press Play. Use WASD or arrows to collect the coins, then reach the coral gate.")

    def open_project(self, path):
        incoming = read_project(path)
        if not self.can_replace():
            return False
        self.replace(incoming,Path(path))
        return True

    def browse(self):
        name, _ = QFileDialog.getOpenFileName(self,"Open game","","NetVista game (*.netvistagame)")
        if name:
            try:
                if self.open_project(Path(name)) and self.on_project_saved:
                    self.on_project_saved(self.path)
            except (OSError, ValueError) as exc:
                QMessageBox.warning(self,"Open game",str(exc))

    def save(self, choose=False):
        path = self.path
        if choose or not path:
            name, _ = QFileDialog.getSaveFileName(self,"Save game",str(path or "Game.netvistagame"),
                                                  "NetVista game (*.netvistagame)")
            if not name:
                return False
            path = Path(name)
            if path.suffix.lower() != ".netvistagame":
                path = Path(name+".netvistagame")
                if path.exists():
                    QMessageBox.warning(self,"Save as","That game exists. Select its full name to replace it.")
                    return False
        try:
            write_project(self.project,path)
        except (OSError,ValueError) as exc:
            QMessageBox.warning(self,"Save game",str(exc))
            return False
        self.path, self.saved = path, deepcopy(self.project)
        self.update_title()
        self.message(f"Saved {path.name}")
        if self.on_project_saved:
            self.on_project_saved(path)
        return True

    def export(self, target):
        parent = QFileDialog.getExistingDirectory(self,"Choose destination for a new game folder")
        if not parent:
            return
        folder = Path(parent) / ("NetVista-" + target + "-" + uid()[:8])
        try:
            export_game(self.project,target,folder)
            self.message(f"Exported {target} source to {folder}  •  See README.txt for build instructions.")
        except (OSError, ValueError, KeyError, TypeError, ArithmeticError, IndexError) as exc:
            QMessageBox.warning(self,"Export game",str(exc))

    def add_level(self):
        if len(self.project["scenes"]) == 32:
            self.message("This game already has 32 levels.")
            return
        name, ok = QInputDialog.getText(self,"New level","Name",text=f'Level {len(self.project["scenes"])+1}')
        if ok and name.strip():
            level = scene(name.strip()[:80])
            self.project["scenes"].append(level)
            self.activate_level(level)

    def select_level(self,index):
        if not self.loading and index>=0:
            self.activate_level(self.project["scenes"][index])

    def activate_level(self,level):
        self.project.update(activeSceneID=level["id"],objects=level["objects"])
        self.view.reset_view()
        self.commit(0)

    def rename_level(self):
        level = self.project["scenes"][self.levels.currentIndex()]
        name,ok = QInputDialog.getText(self,"Rename level","Name",text=level["name"])
        if ok and name.strip():
            level["name"] = name.strip()[:80]
            self.commit()

    def rename_game(self):
        name,ok = QInputDialog.getText(self,"Rename game","Name",text=self.project["name"])
        if ok and name.strip():
            self.project["name"] = name.strip()[:80]
            self.commit()

    def delete_level(self):
        scenes = self.project["scenes"]
        if len(scenes)<=1:
            self.message("Keep at least one level.")
            return
        current = self.project["activeSceneID"]
        if any(a["kind"]=="loadScene" and a.get("text")==current for s in scenes if s["id"]!=current
               for o in s["objects"] for r in o["rules"] for a in r["actions"]):
            self.message("Remove the other levels’ links to this scene before deleting it.")
            return
        if QMessageBox.question(self,"Delete level","Delete this level and its objects?")==QMessageBox.StandardButton.Yes:
            scenes.pop(self.levels.currentIndex())
            self.activate_level(scenes[0])

    def append(self,obj):
        if sum(len(s["objects"]) for s in self.project["scenes"]) >= 2000:
            self.message("This project already has 2,000 objects.")
            return
        self.project["objects"].append(obj)
        self.commit(len(self.project["objects"])-1)

    def add(self, kind):
        objects = self.project["objects"]
        obj = entity(kind, "Trigger" if kind=="empty" else kind.title(), x=(len(objects)*2)%9)
        if kind=="block":
            obj["colour"] = "#56758C"
        if kind=="coin":
            player = next((o for o in objects if any(a["kind"]=="keyboard" for r in o["rules"] for a in r["actions"])),None)
            if player:
                obj["rules"] = [rule("touch",action("score"),action("destroy"),otherID=player["id"])]
        self.append(obj)

    def add_person(self):
        from .game_maker_starter import person
        try:
            self.append(person(self.project))
        except ValueError as exc:
            self.message(str(exc))

    def pose(self):
        from .game_maker_rig import RigDialog
        obj = self.current
        dialog = RigDialog(obj.get("rig"),self)
        if dialog.exec():
            obj["rig"] = dialog.rig
            if not any(a["kind"]=="walk" for r in obj["rules"] for a in r["actions"]):
                obj["rules"].append(rule("start", action("walk")))
            self.commit()

    def add_text(self):
        text,ok = QInputDialog.getText(self,"Screen text","Text")
        if ok and text:
            self.append(entity("empty","Screen text",screen=dict(text=text[:2000],x=.06,y=.08,width=.5,height=.2,
                                fontSize=28,textColour="#FFFFFF",backgroundColour="#161B24",backgroundOpacity=.85)))

    def import_asset(self, filters):
        filename,_ = QFileDialog.getOpenFileName(self,"Import asset","",filters)
        if filename:
            try:
                self.add_file(Path(filename))
            except (OSError,ValueError) as exc:
                QMessageBox.warning(self,"Import",str(exc))

    def add_file(self,path):
        require(path.is_file() and path.stat().st_size <= MAX_BYTES, "Use a file smaller than 128 MB.")
        suffix = path.suffix.lower()
        data = path.read_bytes()
        require(data,"The asset is empty.")
        if suffix == ".obj":
            require(self.project["dimension"]=="3D","Start a 3D project to import an OBJ model.")
            obj = entity("model",path.stem,size=2)
        elif suffix in (".mp3",".wav"):
            obj = entity("empty",path.stem)
        else:
            require(suffix in (".png",".jpg",".jpeg",".webp") and not QImage.fromData(data).isNull(),
                    "Choose a PNG, JPEG, WebP, WAV, MP3 or OBJ file.")
            obj = entity("sprite",path.stem,size=2)
        require(len(self.project["assets"]) < 5000)
        key = insert_asset(self.project,path.name,data)
        if obj["kind"]=="model":
            try:
                self.view.meshes[key] = mesh_data(self.project["assets"][-1])
            except Exception:
                self.project["assets"].pop()
                raise
            obj["modelID"] = key
        elif obj["kind"]=="empty":
            obj["speaker"] = dict(assetID=key,volume=1,radius=15,loop=False,autoplay=True,spatial=True)
        else:
            obj["imageID"] = key
        self.append(obj)

    def duplicate(self):
        if self.current:
            copy = deepcopy(self.current)
            old = copy["id"]
            copy.update(id=uid(), name=copy["name"][:74]+" copy", x=min(10000,copy["x"]+1))
            for r in copy["rules"]:
                for a in r["actions"]:
                    if a.get("targetID")==old:
                        a["targetID"] = copy["id"]
            self.append(copy)

    def remove(self):
        obj = self.current
        if not obj:
            return
        refs = [(o,r) for o in self.project["objects"] if o!=obj for r in o["rules"]
                if r.get("otherID")==obj["id"] or any(a.get("targetID")==obj["id"] for a in r["actions"])]
        if refs and QMessageBox.question(self,"Delete object",f"Also remove {len(refs)} events referencing this object?") != QMessageBox.StandardButton.Yes:
            return
        for other,r in refs:
            other["rules"].remove(r)
        self.project["objects"].remove(obj)
        self.commit()

    def edit(self, **fields):
        if not self.loading and self.current:
            self.current.update(fields)
            self.commit(refresh=False)

    def rename_object(self):
        if not self.loading and self.current and self.name.text().strip():
            self.edit(name=self.name.text().strip())
            self.objects.currentItem().setText(self.current["name"])

    def colour(self):
        obj = self.current
        if obj:
            key = "textColour" if obj.get("screen") else "colour"
            target = obj.get("screen") or obj
            result = QColorDialog.getColor(QColor(target.get(key) or "#589FD8"),self)
            if result.isValid():
                target[key] = result.name()
                self.commit()

    def edit_extra(self):
        obj = self.current
        dialog = QDialog(self)
        dialog.setWindowTitle(obj["name"])
        layout = QVBoxLayout(dialog)
        form = QFormLayout()
        layout.addLayout(form)
        fields = {}
        if screen := obj.get("screen"):
            target = screen
            fields["text"] = QLineEdit(screen["text"])
            fields["text"].setMaxLength(2000)
            fields["fontSize"] = spin(screen["fontSize"],8,160)
            fields["backgroundOpacity"] = spin(screen["backgroundOpacity"],0,1)
            fields["width"] = spin(screen["width"],.02,1)
            fields["height"] = spin(screen["height"],.02,1)
        elif speaker := obj.get("speaker"):
            target = speaker
            fields["volume"] = spin(speaker["volume"],0,1)
            fields["radius"] = spin(speaker["radius"],.1,10000)
            for key in ("autoplay","loop","spatial"):
                fields[key] = QCheckBox()
                fields[key].setChecked(speaker[key])
        elif rig := obj.get("rig"):
            target = rig
            if rig.get("clips"):
                from .game_maker_logic import combo
                fields["activeClipID"] = combo({c["id"]:c["name"] for c in rig["clips"]},rig.get("activeClipID"))
            else:
                fields["stride"] = spin(rig["stride"],0,90)
                fields["speed"] = spin(rig["speed"],.1,10)
        else:
            target = obj.get("spriteSheet") or dict(columns=1,rows=1,frames=1,fps=10)
            for key in ("columns","rows","frames","fps"):
                fields[key] = spin(target[key],.1 if key=="fps" else 1,4096 if key=="frames" else 60 if key=="fps" else 64)
                if key!="fps":
                    fields[key].setDecimals(0)
                    fields[key].setSingleStep(1)
        for k,control in fields.items():
            form.addRow({"activeClipID":"Animation","fontSize":"Font size","backgroundOpacity":"Background opacity"}.get(k,k.title()),control)
        buttons(dialog,layout)
        if dialog.exec():
            for k,control in fields.items():
                if isinstance(control,QLineEdit):
                    target[k] = control.text()
                elif isinstance(control,QCheckBox):
                    target[k] = control.isChecked()
                elif isinstance(control,QComboBox):
                    target[k] = control.currentData()
                else:
                    target[k] = int(control.value()) if k in ("columns","rows","frames") else control.value()
            if "frames" in target:
                target["frames"] = min(target["frames"],target["columns"]*target["rows"])
                obj["spriteSheet"] = target
                if not any(a["kind"]=="spriteAnimation" for r in obj["rules"] for a in r["actions"]):
                    obj["rules"].append(rule("start", action("spriteAnimation")))
            if "width" in target:
                target["x"] = min(1-target["width"],target["x"])
                target["y"] = min(1-target["height"],target["y"])
            self.commit()

    def movement(self):
        obj = self.current
        existing = next((a for r in obj["rules"] if r["event"]=="update" for a in r["actions"]
                         if a["kind"]=="keyboard" and not a.get("targetID")),None)
        value,ok = QInputDialog.getDouble(self,"WASD and arrows","World units per second",existing["value"] if existing else 4,.01,10000,2)
        if ok:
            if existing:
                existing["value"] = value
            else:
                obj["rules"].append(rule("update",action("keyboard",value)))
            self.commit()

    def behaviour(self,edit=False):
        row = self.rules.currentRow()
        obj = self.current
        if edit and row<0:
            return
        if not edit and len(obj["rules"]) >= 64:
            self.message("Use up to 64 events per object.")
            return
        dialog = RuleDialog(obj,self.project,obj["rules"][row] if edit else None,self)
        if dialog.exec():
            if edit:
                obj["rules"][row] = dialog.r
            else:
                obj["rules"].append(dialog.r)
            self.commit()

    def remove_rule(self):
        i = self.rules.currentRow()
        if i>=0:
            self.current["rules"].pop(i)
            self.commit()

    def script(self):
        obj = self.current
        scripts = self.project.get("scripts") or []
        existing = next((s for s in scripts if s["id"]==obj.get("scriptID")),None)
        dialog = QDialog(self)
        dialog.setWindowTitle("C++  ·  " + obj["name"])
        dialog.resize(690,465)
        layout = QVBoxLayout(dialog)
        layout.addWidget(title("C++17   /   SOURCE ONLY   •   Preview runs blocks. Export C++ and build trusted scripts outside NetVista."))
        code = QPlainTextEdit(existing["source"] if existing else TEMPLATE)
        code.setFont(QFontDatabase.systemFont(QFontDatabase.SystemFont.FixedFont))
        layout.addWidget(code)
        detach = QCheckBox("Detach script from this object")
        detach.setVisible(existing is not None)
        layout.addWidget(detach)
        buttons(dialog,layout)
        if not dialog.exec():
            return
        candidate = deepcopy(self.project)
        selected = candidate["objects"][self.objects.currentRow()]
        if detach.isChecked():
            selected.pop("scriptID",None)
        else:
            if not candidate.get("scripts"):
                candidate["scripts"] = []
            if existing:
                next(s for s in candidate["scripts"] if s["id"]==existing["id"])["source"] = code.toPlainText()
            else:
                selected["scriptID"] = uid()
                candidate["scripts"].append(dict(id=selected["scriptID"],name=obj["name"][:80],source=code.toPlainText()))
        try:
            validate(candidate)
        except ValueError as exc:
            QMessageBox.warning(self,"Script",str(exc))
            return
        self.project = candidate
        self.commit()

    def toggle_play(self):
        if self.view.runtime:
            self.view.stop()
            return
        if not self.project["objects"]:
            self.message("Add an object before pressing Play.")
            return
        scripts = any(o.get("scriptID") for s in self.project["scenes"] for o in s["objects"])
        if scripts and QMessageBox.question(self,"Preview blocks only?",
            "C++ runs in the native source export. Play this preview using only event blocks?") != QMessageBox.StandardButton.Yes:
            return
        self.play_button.setText("Stop")
        for widget in (self.left,self.tools,self.inspector,self.undo,self.redo):
            widget.setEnabled(False)
        try:
            self.view.play()
        except (OSError,ValueError,ImportError) as exc:
            self.view.stop(str(exc))

    def stopped(self,message):
        self.play_button.setText("Play")
        self.tools.setEnabled(True)
        self.left.setEnabled(True)
        self.inspector.setEnabled(bool(self.current))
        self.update_title()
        self.hint()
        if message:
            self.message(message)
