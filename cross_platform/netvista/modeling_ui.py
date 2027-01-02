"""NetVista Studio 3D Editor: editable objects, surface tools and native project exchange."""
from __future__ import annotations

from dataclasses import replace
from pathlib import Path

from PySide6.QtCore import Qt, QTimer
from PySide6.QtGui import QColor, QKeySequence, QShortcut
from PySide6.QtWidgets import (
    QButtonGroup, QCheckBox, QColorDialog, QComboBox, QDoubleSpinBox, QFileDialog, QFormLayout,
    QFrame, QHBoxLayout, QLabel, QLineEdit, QListWidget, QMainWindow, QMessageBox, QPushButton,
    QScrollArea, QSplitter, QStackedWidget, QTabWidget, QVBoxLayout, QWidget,
)

from .modeling import (ONE, PHYSICS, ZERO, Mesh, Model, ModelObject, add, new_id,
                       primitive, read_obj)
from .modeling_dragon import dragon
from .modeling_view import ModelViewport, VIEWS
from .theme import build_app_style


def button(text, callback, role=""):
    widget = QPushButton(text)
    widget.setObjectName(role)
    widget.clicked.connect(lambda: callback())
    return widget


def number(low, high, value, step=.05):
    box = QDoubleSpinBox()
    box.setDecimals(3)
    box.setRange(low, high)
    box.setValue(value)
    box.setSingleStep(step)
    box.setKeyboardTracking(False)
    return box


def row(layout, *widgets):
    bar = QHBoxLayout()
    for w in widgets:
        if w is None:
            bar.addStretch(1)
        else:
            bar.addWidget(w)
    layout.addLayout(bar)


def heading(text):
    label = QLabel(text)
    label.setObjectName("panelTitle")
    return label


def note(text):
    label = QLabel(text)
    label.setWordWrap(True)
    label.setStyleSheet("color:#ACB7C9; padding:4px 0;")
    return label


def checkbox(label, checked=False):
    check = QCheckBox(label)
    check.setChecked(checked)
    return check


def combo(items):
    choices = QComboBox()
    choices.addItems(list(items))
    return choices


def update_field(widget, setter, value):
    previous = widget.blockSignals(True)
    setter(value)
    widget.blockSignals(previous)


class ModelingWindow(QMainWindow):
    def __init__(self, parent=None):
        super().__init__(parent, Qt.WindowType.Window)
        self.on_show_home = self.on_project_saved = None
        self.setStyleSheet(build_app_style())
        self.resize(1200, 780)
        self.setMinimumSize(820, 540)
        self.model = Model()
        self.index = -1
        self.mode = "Object"
        self.vertex = None
        self.faces = set()
        self.path = None
        self.past, self.future = [], []
        self.revision = self.saved = 0
        self.pending = None
        self.playing = False
        self.timer = QTimer(self)
        self.timer.setInterval(33)
        self.timer.timeout.connect(self.physics_step)
        self.view = ModelViewport(self)
        central = QWidget()
        self.setCentralWidget(central)
        layout = QVBoxLayout(central)
        layout.setContentsMargins(0, 0, 0, 0)
        layout.setSpacing(0)
        self.tools = QFrame()
        self.tools.setObjectName("topBar")
        tools = QHBoxLayout(self.tools)
        title = QLabel("3D Editor")
        title.setObjectName("brand")
        title.setStyleSheet("background: transparent")
        tools.addWidget(title)
        self.home = button("Studio Home", self.return_home)
        tools.addWidget(self.home)
        tools.addStretch()
        self.undo_btn = button("Undo", self.undo)
        self.redo_btn = button("Redo", self.redo)
        for w in [self.undo_btn, self.redo_btn, button("New", self.new_project),
                  button("Open…", self.choose_project), button("Save", self.save_project),
                  button("Save as…", lambda: self.save_project(True)), button("Export OBJ", self.export_obj, "primary")]:
            tools.addWidget(w)
        layout.addWidget(self.tools)
        split = QSplitter()
        split.setChildrenCollapsible(False)
        self.scene = self.scene_panel()
        split.addWidget(self.scene)
        workspace = QWidget()
        viewport_layout = QVBoxLayout(workspace)
        self.modes = QButtonGroup(self)
        buttons = []
        for i, label in enumerate(["Object", "Face", "Vertex", "Sculpt"]):
            w = button(label, lambda name=label: self.set_mode(name))
            w.setCheckable(True)
            self.modes.addButton(w, i)
            buttons.append(w)
        buttons[0].setChecked(True)
        row(viewport_layout, *buttons, None)
        self.camera = combo(VIEWS)
        self.camera.activated.connect(lambda: self.view.set_view(self.camera.currentText()))
        self.wire = checkbox("Wire")
        self.perspective = checkbox("Perspective")
        self.wire.toggled.connect(self.display_changed)
        self.perspective.toggled.connect(self.display_changed)
        row(viewport_layout, self.camera, self.wire, self.perspective, None)
        viewport_layout.addWidget(self.view, 1)
        row(viewport_layout, button("Frame all", self.view.frame), button("Focus  F", lambda: self.view.frame(True)), None)
        split.addWidget(workspace)
        self.tabs = QTabWidget()
        self.tabs.setMinimumWidth(268)
        self.tabs.setMaximumWidth(380)
        for title, contents in [("Geometry", self.geometry_panel()), ("Transform", self.transform_panel()),
                                ("Physics", self.physics_panel())]:
            scroll = QScrollArea()
            scroll.setWidgetResizable(True)
            scroll.setWidget(contents)
            self.tabs.addTab(scroll, title)
        split.addWidget(self.tabs)
        split.setSizes([202, 688, 310])
        split.setStretchFactor(1, 1)
        layout.addWidget(split, 1)
        self.statusBar().showMessage("Right drag to orbit   /   Middle drag to pan   /   Scroll to zoom   /   F to focus")
        for seq, callback in [("Ctrl+Z", self.undo), ("Ctrl+Shift+Z", self.redo), ("Ctrl+Y", self.redo),
                              ("Ctrl+D", self.duplicate), ("Ctrl+S", self.save_project), ("Ctrl+O", self.choose_project),
                              ("Ctrl+Shift+S", lambda: self.save_project(True)), ("Ctrl+N", self.new_project)]:
            QShortcut(QKeySequence(seq), self, activated=callback)
        self.refresh()

    @property
    def active(self):
        return self.model.objects[self.index] if 0 <= self.index < len(self.model.objects) else None

    @property
    def dirty(self):
        return self.saved != self.revision

    def scene_panel(self):
        panel = QWidget()
        panel.setMinimumWidth(175)
        panel.setMaximumWidth(280)
        col = QVBoxLayout(panel)
        col.addWidget(heading("ADD MESH"))
        row(col, button("Cube", lambda: self.add_mesh("Cube")), button("Sphere", lambda: self.add_mesh("Sphere")))
        row(col, button("Plane", lambda: self.add_mesh("Plane")), button("Cylinder", lambda: self.add_mesh("Cylinder")))
        col.addWidget(button("Sculpt sphere", self.sculpt_sphere))
        col.addWidget(button("Dragon starter", self.add_dragon))
        col.addWidget(button("Import OBJ…", self.import_obj))
        col.addSpacing(12)
        col.addWidget(heading("SCENE COLLECTION"))
        self.objects = QListWidget()
        self.objects.currentRowChanged.connect(self.select)
        col.addWidget(self.objects, 1)
        self.copy_btn = button("Duplicate", self.duplicate)
        self.delete_btn = button("Delete", self.delete_object, "danger")
        row(col, self.copy_btn, self.delete_btn)
        self.join_btn = button("Join visible meshes", self.join)
        col.addWidget(self.join_btn)
        return panel

    def geometry_panel(self):
        body = QWidget()
        col = QVBoxLayout(body)
        self.name = QLineEdit()
        self.name.setMaxLength(256)
        self.name.setPlaceholderText("No object selected")
        self.name.editingFinished.connect(lambda: self.update_object(name=self.name.text()))
        col.addWidget(self.name)
        self.visible = checkbox("Visible")
        self.visible.clicked.connect(lambda checked: self.update_object(visible=checked))
        self.tint = button("Surface colour", self.colour)
        row(col, self.visible, None, self.tint)
        col.addSpacing(8)
        col.addWidget(heading("MESH DETAIL"))
        row(col, button("Subdivide", lambda: self.edit(lambda: self.active.mesh.subdivide(), True)),
            button("Round", lambda: self.edit(lambda: self.active.mesh.subdivide(True), True)))
        self.properties = QStackedWidget()
        instructions = QWidget()
        info = QVBoxLayout(instructions)
        info.setContentsMargins(0, 10, 0, 0)
        info.addWidget(heading("OBJECT MODE"))
        info.addWidget(note("Select a mesh in the viewport or scene. Use Transform to reposition it or Physics to test gravity."))
        info.addWidget(note("Face · Extrude a surface or inset a panel.\n\nVertex · Drag individual points.\n\nSculpt · Paint volume straight onto the mesh."))
        info.addStretch()
        self.properties.addWidget(instructions)
        face_panel = QWidget()
        faces = QVBoxLayout(face_panel)
        faces.setContentsMargins(0, 10, 0, 0)
        faces.addWidget(heading("FACE SELECTION"))
        faces.addWidget(note("Shift-click to add or remove faces."))
        row(faces, button("Select all", self.select_all), button("Clear", self.clear_faces))
        row(faces, *(button(name, lambda op=name: self.neighbours(op)) for name in ("Grow", "Shrink", "Linked")))
        self.distance = number(-1000, 1000, .25)
        self.inset = number(.01, .95, .2)
        self.factor = number(.001, 100, 1.15)
        form = QFormLayout()
        form.addRow("Distance", self.distance)
        form.addRow("Inset fraction", self.inset)
        form.addRow("Scale factor", self.factor)
        faces.addLayout(form)
        self.face_actions = []
        for op in ("Extrude", "Move", "Inset", "Scale"):
            self.face_actions.append(button(op, lambda key=op: self.region(key)))
        row(faces, *self.face_actions[:2])
        row(faces, *self.face_actions[2:])
        self.face_actions.append(button("Extrude individually", lambda: self.region("Individual")))
        faces.addWidget(self.face_actions[-1])
        self.face_actions.append(button("Delete selected faces", self.remove, "danger"))
        faces.addWidget(self.face_actions[-1])
        faces.addWidget(heading("QUAD LOOP CUT"))
        self.direction = combo(["Direction A", "Direction B"])
        self.fraction = number(.01, .99, .5)
        row(faces, self.direction, self.fraction)
        self.cut_btn = button("Cut loop", self.loop_cut)
        self.cut_btn.setToolTip("Select one quad, then choose direction and cut fraction from 0.01 to 0.99.")
        faces.addWidget(self.cut_btn)
        faces.addStretch()
        self.properties.addWidget(face_panel)
        vertex_panel = QWidget()
        vertices = QVBoxLayout(vertex_panel)
        vertices.setContentsMargins(0, 10, 0, 0)
        vertices.addWidget(heading("VERTEX"))
        vertices.addWidget(note("Drag a vertex or type local coordinates. The first 2,500 vertices show handles."))
        form = QFormLayout()
        self.coords = [number(-100000, 100000, 0) for _ in range(3)]
        for axis, box in zip("XYZ", self.coords):
            form.addRow(axis, box)
            box.editingFinished.connect(self.move_vertex)
        self.axis = combo(["Free", "X", "Y", "Z"])
        form.addRow("Constrain", self.axis)
        vertices.addLayout(form)
        self.snap = checkbox("Snap 0.1")
        self.proportional = checkbox("Proportional editing")
        self.influence = number(.001, 10000, .5)
        vertices.addWidget(self.snap)
        vertices.addWidget(self.proportional)
        row(vertices, QLabel("Influence"), self.influence)
        vertices.addStretch()
        self.properties.addWidget(vertex_panel)
        brush_panel = QWidget()
        sculpt = QVBoxLayout(brush_panel)
        sculpt.setContentsMargins(0, 10, 0, 0)
        sculpt.addWidget(heading("SCULPT BRUSH"))
        self.brush = combo(["Draw", "Clay", "Inflate", "Crease", "Smooth", "Flatten", "Scrape", "Pinch", "Grab", "Mask"])
        sculpt.addWidget(self.brush)
        form = QFormLayout()
        self.radius = number(.001, 10000, .25)
        self.strength = number(.01, 1., .5)
        self.radius.valueChanged.connect(lambda: self.view.update())
        form.addRow("Radius", self.radius)
        form.addRow("Strength", self.strength)
        sculpt.addLayout(form)
        self.mirror, self.subtract = checkbox("Mirror X"), checkbox("Subtract")
        self.front, self.auto_detail = checkbox("Front-facing only", True), checkbox("Auto sculpt detail", True)
        row(sculpt, self.mirror, self.subtract)
        sculpt.addWidget(self.front)
        sculpt.addWidget(self.auto_detail)
        row(sculpt, button("Clear mask", lambda: self.mask(False)), button("Invert mask", lambda: self.mask(True)))
        sculpt.addWidget(note("Drag on the surface. Shift smooths, Ctrl reverses, [ ] adjust radius and Esc cancels the stroke."))
        sculpt.addStretch()
        self.properties.addWidget(brush_panel)
        col.addWidget(self.properties)
        col.addStretch()
        return body

    def transform_panel(self):
        panel = QWidget()
        col = QVBoxLayout(panel)
        self.transforms = {}
        for key, increment in [("position", .1), ("rotation", 5), ("scale", .1)]:
            col.addWidget(heading(key.upper() + ("   °" if key == "rotation" else "")))
            form = QFormLayout()
            boxes = []
            for axis in "XYZ":
                box = number(.001, 1000, 1, increment) if key == "scale" else number(-100000, 100000, 0, increment)
                box.editingFinished.connect(lambda field=key: self.apply_fields(field))
                form.addRow(axis, box)
                boxes.append(box)
            self.transforms[key] = boxes
            col.addLayout(form)
        col.addWidget(button("Reset transform", lambda: self.update_object(position=ZERO, rotation=ZERO, scale=ONE)))
        col.addWidget(button("Bake transform to mesh", self.bake_transform))
        col.addStretch()
        return panel

    def physics_panel(self):
        panel = QWidget()
        col = QVBoxLayout(panel)
        col.addWidget(heading("GRAVITY PREVIEW"))
        self.physics = combo(["Off", "Static collider", "Dynamic body"])
        self.physics.activated.connect(self.apply_physics)
        col.addWidget(self.physics)
        self.physics_boxes = {}
        form = QFormLayout()
        for key, title in [("restitution", "Bounce"), ("damping", "Damping")]:
            box = number(0, 1, PHYSICS[key])
            self.physics_boxes[key] = box
            form.addRow(title, box)
            box.editingFinished.connect(self.apply_physics)
        col.addLayout(form)
        self.gravity = checkbox("Affected by gravity", True)
        self.gravity.clicked.connect(self.apply_physics)
        col.addWidget(self.gravity)
        col.addWidget(note("Dynamic bodies fall onto the floor at Y = 0 and static bounding boxes. Preview only; no rotations or body-to-body forces."))
        self.play_button = button("Play", self.run_physics)
        self.reset_button = button("Reset", self.reset_physics)
        self.bake_button = button("Keep current pose", self.keep_pose)
        row(col, self.play_button, self.reset_button)
        col.addWidget(self.bake_button)
        col.addStretch()
        return panel

    def set_mode(self, label):
        if self.playing:
            return
        self.mode = label
        i = ["Object", "Face", "Vertex", "Sculpt"].index(label)
        self.modes.button(i).setChecked(True)
        self.properties.setCurrentIndex(i)
        self.tabs.setCurrentIndex(0)
        self.view.setFocus()
        self.refresh()

    def display_changed(self):
        self.view.wire = self.wire.isChecked()
        self.view.perspective = self.perspective.isChecked()
        self.view.invalidate()

    def refresh(self):
        current = self.active
        self.setWindowTitle(f"{'* ' if self.dirty else ''}{self.model.name} — NetVista Studio · 3D Editor")
        self.objects.blockSignals(True)
        self.objects.clear()
        self.objects.addItems([o.name + ("" if o.visible else "   [hidden]") for o in self.model.objects])
        self.objects.setCurrentRow(self.index)
        self.objects.blockSignals(False)
        self.undo_btn.setEnabled(bool(self.past))
        self.redo_btn.setEnabled(bool(self.future))
        self.tabs.setEnabled(current is not None)
        self.copy_btn.setEnabled(current is not None)
        self.delete_btn.setEnabled(current is not None)
        self.join_btn.setEnabled(sum(o.visible for o in self.model.objects) > 1)
        self.name.setText(current.name if current else "")
        self.visible.setChecked(bool(current and current.visible))
        self.tint.setStyleSheet(f"border-left: 12px solid {current.colour};" if current else "")
        self.reset_button.setEnabled(self.playing)
        self.bake_button.setEnabled(self.playing)
        if current:
            for key, fields in self.transforms.items():
                for w, value in zip(fields, getattr(current, key)):
                    update_field(w, w.setValue, value)
            settings = current.metadata.get("physics") or PHYSICS
            self.physics.setCurrentIndex(["off", "static", "dynamic"].index(settings["mode"]))
            self.gravity.setChecked(settings["affectedByGravity"])
            for key, box in self.physics_boxes.items():
                box.setValue(settings[key])
            for axis, box in enumerate(self.coords):
                box.setEnabled(self.vertex is not None)
                box.setValue(current.mesh.vertices[self.vertex][axis] if self.vertex is not None else 0.)
            for w in self.face_actions:
                w.setEnabled(bool(self.faces))
            self.cut_btn.setEnabled(len(self.faces) == 1)
        self.view.invalidate()

    def select(self, index):
        self.index = index
        self.faces = set()
        self.vertex = None
        self.refresh()

    def begin(self):
        self.pending = self.model.snapshot(), self.index, self.revision

    def cancel(self):
        if self.pending is not None:
            self.model, index, self.revision = self.pending
            self.pending = None
            self.select(index)

    def commit(self):
        if self.pending is None:
            return
        try:
            self.model.validate()
        except ValueError as exc:
            self.cancel()
            self.error(exc)
            return
        if self.pending[0] != self.model:
            self.past.append(self.pending)
            self.future.clear()
            self.revision = new_id()
            # Each snapshot reuses the immutable point and face tuples.
            total = 0
            for i, (model, _, _) in enumerate(reversed(self.past)):
                total += sum(len(o.mesh.vertices)+len(o.mesh.faces) for o in model.objects)
                if i and (i >= 30 or total > 2_000_000):
                    del self.past[:-i]
                    break
        self.pending = None
        self.refresh()

    def edit(self, operation, topology=False):
        if self.pending or self.playing:
            return
        self.begin()
        try:
            operation()
        except ValueError as exc:
            self.cancel()
            self.error(exc)
            return
        if topology:
            self.faces = set()
            self.vertex = None
        self.commit()

    def history(self, src, dest):
        if self.pending or self.playing or not src:
            return
        dest.append((self.model, self.index, self.revision))
        self.model, idx, self.revision = src.pop()
        if self.path:
            self.model.name = self.path.stem
        self.select(idx)

    def undo(self):
        self.history(self.past, self.future)

    def redo(self):
        self.history(self.future, self.past)

    def add_object(self, item):
        def apply():
            self.model.objects.append(item)
            self.index = len(self.model.objects)-1
        self.edit(apply, True)
        self.view.frame()
        self.set_mode("Object")

    def add_mesh(self, name):
        self.add_object(ModelObject(name, primitive(name)))

    def sculpt_sphere(self):
        mesh = primitive("Sphere")
        mesh.subdivide(True)
        self.add_object(ModelObject("Sculpt sphere", mesh, metadata={"smoothShading": True}))
        self.set_mode("Sculpt")

    def add_dragon(self):
        def apply():
            self.index = len(self.model.objects)
            self.model.objects.extend(dragon())
        self.edit(apply, True)
        self.set_mode("Object")
        self.view.yaw, self.view.pitch = 123., 16.
        self.view.frame()

    def duplicate(self):
        o = self.active
        if o:
            self.add_object(replace(o, mesh=o.mesh.copy(), id=new_id(), name=o.name[:250]+" copy",
                                    position=add(o.position, (.5, 0., 0.)), metadata=o.metadata.copy()))

    def delete_object(self):
        def apply():
            self.model.objects.pop(self.index)
            self.index = min(self.index, len(self.model.objects)-1)
        if self.active:
            self.edit(apply, True)

    def remove(self):
        if self.mode == "Face" and self.faces:
            self.edit(lambda: self.active.mesh.delete(self.faces), True)
        elif self.mode == "Object":
            self.delete_object()

    def join(self):
        def apply():
            visible = [o for o in self.model.objects if o.visible]
            mesh = Mesh(mask=[] if any(o.mesh.mask for o in visible) else None)
            for obj in visible:
                n = len(mesh.vertices)
                mesh.vertices.extend(obj.world())
                mesh.faces.extend(tuple(i+n for i in ring) for ring in obj.mesh.faces)
                if mesh.mask is not None:
                    mesh.mask.extend(obj.mesh.mask or [0.]*len(obj.mesh.vertices))
            self.model.objects = [o for o in self.model.objects if not o.visible]
            self.index = len(self.model.objects)
            self.model.objects.append(ModelObject("Joined mesh", mesh, colour=visible[0].colour))
        self.edit(apply, True)

    def select_all(self):
        if self.mode == "Face" and self.active:
            self.faces = set(range(len(self.active.mesh.faces)))
            self.refresh()

    def clear_faces(self):
        self.faces.clear()
        self.refresh()

    def neighbours(self, operation):
        self.faces = self.active.mesh.neighbours(self.faces, operation)
        self.refresh()

    def loop_cut(self):
        if len(self.faces) == 1:
            def apply():
                self.faces = self.active.mesh.loop_cut(next(iter(self.faces)), self.direction.currentIndex(),
                                                        self.fraction.value())
                self.vertex = None
            self.edit(apply)

    def region(self, operation):
        if self.mode != "Face" or not self.faces:
            return
        value = {"Inset": self.inset, "Scale": self.factor}.get(operation, self.distance).value()
        self.edit(lambda: self.active.mesh.region(self.faces, operation, value))

    def mask(self, invert):
        def apply():
            mesh = self.active.mesh
            mesh.mask = [1-m for m in (mesh.mask or [0]*len(mesh.vertices))] if invert else None
        self.edit(apply)

    def move_vertex(self):
        if self.active and self.vertex is not None:
            def apply():
                self.active.mesh.vertices[self.vertex] = tuple(w.value() for w in self.coords)
            self.edit(apply)

    def update_object(self, **changes):
        if self.active:
            def apply():
                self.model.objects[self.index] = replace(self.active, **changes)
            self.edit(apply)

    def colour(self):
        tint = QColorDialog.getColor(QColor(self.active.colour), self)
        if tint.isValid():
            self.update_object(colour=tint.name())

    def apply_fields(self, key):
        self.update_object(**{key: tuple(box.value() for box in self.transforms[key])})

    def bake_transform(self):
        def apply():
            o = self.active
            o.mesh.vertices = o.world()
            o.position, o.rotation, o.scale = ZERO, ZERO, ONE
        self.edit(apply)

    def apply_physics(self):
        if not self.active:
            return
        physics = dict(self.active.metadata.get("physics") or PHYSICS)
        physics.update({k: box.value() for k, box in self.physics_boxes.items()})
        physics.update(mode=["off", "static", "dynamic"][self.physics.currentIndex()],
                       affectedByGravity=self.gravity.isChecked())
        self.update_object(metadata=dict(self.active.metadata, physics=physics))

    def run_physics(self):
        if self.playing:
            if self.timer.isActive():
                self.timer.stop()
                self.play_button.setText("Resume")
            else:
                self.timer.start()
                self.play_button.setText("Pause")
            return
        self.bodies, self.obstacles = [], []
        for o in self.model.objects:
            settings = o.metadata.get("physics") or PHYSICS
            if settings["mode"] == "off" or not o.visible or not o.mesh.vertices:
                continue
            world = o.world()
            low, high = tuple(map(min, zip(*world))), tuple(map(max, zip(*world)))
            if settings["mode"] == "dynamic":
                self.bodies.append([o, low, high, 0., o.position[1]])
            else:
                self.obstacles.append((low, high))
        if not self.bodies:
            self.statusBar().showMessage("Choose Dynamic body on a visible mesh before playing.", 4000)
            return
        self.begin()
        self.playing = True
        self.lock_controls(True)
        self.play_button.setText("Pause")
        self.timer.start()

    def lock_controls(self, locked):
        for widget in [self.scene, self.tools, self.gravity, self.physics, *self.physics_boxes.values(),
                       *self.modes.buttons()]:
            widget.setDisabled(locked)
        for idx in (0, 1):
            self.tabs.setTabEnabled(idx, not locked)
        self.reset_button.setEnabled(locked)
        self.bake_button.setEnabled(locked)

    def physics_step(self):
        for body in self.bodies:
            obj, low, high, velocity, origin = body
            settings = obj.metadata["physics"]
            x, y, z = obj.position
            floor = 0.
            for a, b in self.obstacles:
                if (low[0] < b[0] and high[0] > a[0] and low[2] < b[2] and high[2] > a[2]
                        and low[1]+y-origin >= b[1]-1e-6):
                    floor = max(floor, b[1])
            velocity = (velocity - (9.81/30 if settings["affectedByGravity"] else 0))*(1-settings["damping"]/30)
            y += velocity / 30
            if y + low[1]-origin < floor:
                y = floor-low[1]+origin
                velocity = abs(velocity)*settings["restitution"]
            body[3] = velocity
            obj.position = (x, y, z)
        self.view.invalidate()

    def reset_physics(self, bake=False):
        if self.playing:
            self.timer.stop()
            self.playing = False
            self.bodies = []
            self.lock_controls(False)
            self.play_button.setText("Play")
            if bake:
                self.commit()
            else:
                self.cancel()

    def keep_pose(self):
        self.reset_physics(True)

    def error(self, exc):
        QMessageBox.warning(self, "3D Editor", str(exc))

    def can_replace(self):
        if self.playing:
            self.reset_physics()
        if self.pending:
            self.view.cancel()
        if not self.dirty:
            return True
        buttons = QMessageBox.StandardButton
        answer = QMessageBox.question(self, "3D Editor", "Save your model changes?",
                                      buttons.Save | buttons.Discard | buttons.Cancel, buttons.Save)
        return answer == buttons.Discard or (answer == buttons.Save and self.save_project())

    def replace_model(self, model, path):
        if not self.can_replace():
            return False
        self.model, self.path = model, path
        self.past.clear()
        self.future.clear()
        self.saved = self.revision = 0
        self.select(0 if model.objects else -1)
        self.set_mode("Object")
        self.view.frame()
        return True

    def new_project(self):
        return self.replace_model(Model(), None)

    def open_project(self, path: Path):
        path = Path(path)
        return self.replace_model(Model.load(path), path)

    def choose_project(self):
        name = QFileDialog.getOpenFileName(self, "Open model", "", "NetVista model (*.netvistamodel)")[0]
        if name:
            try:
                if self.open_project(Path(name)) and self.on_project_saved:
                    self.on_project_saved(self.path)
            except (OSError, ValueError) as exc:
                self.error(exc)

    def save_project(self, save_as=False):
        if self.playing or self.pending:
            return False
        path = self.path
        if save_as or not path:
            name = QFileDialog.getSaveFileName(self, "Save model", str(path or "Untitled Model.netvistamodel"),
                                                "NetVista model (*.netvistamodel)")[0]
            if not name:
                return False
            path = Path(name)
            if path.suffix.lower() != ".netvistamodel":
                path = Path(name+".netvistamodel")
        try:
            changed_name = replace(self.model, name=path.stem)
            changed_name.save(path)
        except (ValueError, OSError) as exc:
            self.error(exc)
            return False
        self.path = path
        self.model.name = changed_name.name
        self.saved = self.revision
        self.refresh()
        if self.on_project_saved:
            self.on_project_saved(path)
        return True

    def import_obj(self):
        name = QFileDialog.getOpenFileName(self, "Import mesh", "", "Wavefront OBJ (*.obj)")[0]
        if name:
            try:
                self.add_object(ModelObject(Path(name).stem, read_obj(Path(name))))
            except (OSError, ValueError) as exc:
                self.error(exc)

    def export_obj(self):
        name = QFileDialog.getSaveFileName(self, "Export visible meshes", "Model.obj", "Wavefront OBJ (*.obj)")[0]
        if name:
            try:
                self.model.export_obj(Path(name if name.lower().endswith(".obj") else name+".obj"))
                self.statusBar().showMessage("Exported visible geometry with transforms applied.", 4000)
            except (OSError, ValueError) as exc:
                self.error(exc)

    def return_home(self):
        if self.on_show_home:
            self.on_show_home()
        elif self.parentWidget():
            self.parentWidget().show()
            self.parentWidget().raise_()

    def closeEvent(self, event):
        if self.can_replace():
            # Studio Home reuses editor windows. A discarded draft must not
            # resurface on the next launch or prompt again during app quit.
            self.model, self.path = Model(), None
            self.past.clear()
            self.future.clear()
            self.saved = self.revision = 0
            self.select(-1)
            self.set_mode("Object")
            self.view.frame()
            event.accept()
        else:
            event.ignore()
