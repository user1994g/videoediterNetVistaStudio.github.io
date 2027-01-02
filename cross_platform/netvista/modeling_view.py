"""Native, driver-independent modelling viewport, hit testing and stroke edit gestures."""
from __future__ import annotations

import math

from PySide6.QtCore import Qt, QPointF
from PySide6.QtGui import QColor, QPainter, QPen, QPolygonF, QPixmap
from PySide6.QtWidgets import QWidget

from .modeling import ZERO, add, average, cross, dot, mul, sub, unit


VIEWS = {"Orbit": (32, 23), "Front": (0, 0), "Right": (90, 0), "Back": (180, 0),
         "Left": (-90, 0), "Top": (0, 90), "Bottom": (0, -90)}


def barycentric(p, a, b, c):
    x, y = p.x() - a[0], p.y() - a[1]
    bx, by, cx, cy = b[0]-a[0], b[1]-a[1], c[0]-a[0], c[1]-a[1]
    det = bx*cy - by*cx
    if abs(det) < 1e-10:
        return None
    u, v = (x*cy - y*cx)/det, (bx*y - by*x)/det
    if u < -1e-8 or v < -1e-8 or u+v > 1.00000001:
        return None
    # The final screen component is the perspective scale factor.
    weights = ((1-u-v)*a[3], u*b[3], v*c[3])
    return mul(weights, 1/sum(weights))


class ModelViewport(QWidget):
    def __init__(self, editor):
        super().__init__()
        self.editor = editor
        self.setMinimumSize(250, 240)
        self.setMouseTracking(True)
        self.setFocusPolicy(Qt.FocusPolicy.StrongFocus)
        self.setAccessibleName("3D model viewport")
        self.yaw, self.pitch = VIEWS["Orbit"]
        self.center = ZERO
        self.span = 3.0
        self.perspective = False
        self.wire = False
        self.gesture = None
        self.cursor_pos = None
        self.cache = None
        self.polygons = []
        self.screen = {}

    def invalidate(self):
        self.cache = None
        self.update()

    def set_view(self, label):
        self.yaw, self.pitch = VIEWS[label]
        self.invalidate()

    def frame(self, selected=False):
        active = self.editor.active
        points = [v for obj in self.editor.model.objects if obj.visible and
                  (not selected or obj is active) for v in obj.world()]
        if points:
            self._axes()
            self.center = ZERO
            sizes = []
            for axis in (self.right, self.up, self.forward):
                values = [dot(point, axis) for point in points]
                low, high = min(values), max(values)
                self.center = add(self.center, mul(axis, (low+high)/2))
                sizes.append(high-low)
            width, height = self.width(), self.height()
            self.span = max(.01, min(width, height) * max(sizes[0]/width, sizes[1]/height) * 1.35)
            if self.perspective:
                self.span = max(self.span, sizes[2]*1.1)
        else:
            self.center = ZERO
            self.span = 3
        self.invalidate()

    def project(self, p):
        d = sub(p, self.center)
        z = dot(d, self.forward)
        ratio = 1 / max(.08, 1-z/(self.span*2.2)) if self.perspective else 1
        factor = self.scale * ratio
        return (self.width()*.5 + factor*dot(d, self.right),
                self.height()*.5 - factor*dot(d, self.up), z, ratio)

    def world_delta(self, q, ratio=1):
        return mul(sub(mul(self.right, q.x()), mul(self.up, q.y())), 1/(self.scale*ratio))

    def _background(self, painter):
        painter.fillRect(self.rect(), QColor("#16191E"))
        spacing = 10 ** math.floor(math.log10(self.span/3.))
        if spacing*self.scale < 24:
            spacing *= 5
        # Anchor the grid at world coordinates even when panning.
        grid = [round(c/spacing)*spacing for c in self.center]
        for i, tint in ((0, "#457283"), (2, "#894b4e")):
            for j in range(-32, 33):
                start = [grid[0], 0., grid[2]]
                start[i] += j*spacing
                start[2-i] -= 32*spacing
                end = start.copy()
                end[2-i] += 64*spacing
                painter.setPen(QColor(tint if abs(start[i]) < spacing*.001 else "#262A32"))
                painter.drawLine(QPointF(*self.project(start)[:2]), QPointF(*self.project(end)[:2]))

    def _axes(self):
        yaw, pitch = map(math.radians, (self.yaw, self.pitch))
        self.right = (math.cos(yaw), 0., -math.sin(yaw))
        self.forward = (math.sin(yaw)*math.cos(pitch), math.sin(pitch), math.cos(yaw)*math.cos(pitch))
        self.up = cross(self.forward, self.right)

    def _build(self):
        self._axes()
        self.scale = min(self.width(), self.height()) / self.span
        self.cache = QPixmap(self.size() * self.devicePixelRatioF())
        self.cache.setDevicePixelRatio(self.devicePixelRatioF())
        painter = QPainter(self.cache)
        try:
            self._background(painter)
            self._geometry(painter)
            self._overlay(painter)
        finally:
            painter.end()

    def _geometry(self, painter):
        editor = self.editor
        polygons = []
        self.screen = {}
        light = unit(add(self.forward, add(self.up, mul(self.right, -.6))))
        for idx, obj in enumerate(editor.model.objects):
            if not obj.visible:
                continue
            world = obj.world()
            points = self.screen[idx] = [self.project(v) for v in world]
            colour = QColor(obj.colour)
            for i, ring in enumerate(obj.mesh.faces):
                pts = [points[j] for j in ring]
                if (max(p[0] for p in pts) < 0 or min(p[0] for p in pts) > self.width() or
                        max(p[1] for p in pts) < 0 or min(p[1] for p in pts) > self.height()):
                    continue
                n = unit(cross(sub(world[ring[2]], world[ring[0]]), sub(world[ring[-1]], world[ring[1]])))
                strength = .46 + .66*max(0., dot(n, light))
                if editor.mode == "Sculpt" and obj.mesh.mask:
                    strength *= 1 - .85 * sum(obj.mesh.mask[k] for k in ring)/len(ring)
                polygons.append((sum(p[2] for p in pts)/len(pts), idx, i,
                                 QPolygonF([QPointF(*p[:2]) for p in pts]),
                                 colour.lighter(round(100*strength))))
        polygons.sort(key=lambda p: p[0])
        self.polygons = polygons
        painter.setRenderHint(QPainter.RenderHint.Antialiasing, len(polygons) < 12000)
        for _, idx, face_id, polygon, colour in polygons:
            active = idx == editor.index
            selected = active and editor.mode == "Face" and face_id in editor.faces
            if selected:
                colour = QColor("#D48239")
            painter.setBrush(Qt.BrushStyle.NoBrush if self.wire and not selected else colour)
            if self.wire:
                edge = QColor("#F0AC64" if active else "#8795A8")
            elif selected:
                edge = QColor("#FFCA79")
            elif active and editor.mode != "Sculpt":
                edge = QColor("#AB7B59" if editor.mode == "Object" else "#414853")
            else:
                edge = colour
            painter.setPen(QPen(edge, .9))
            painter.drawPolygon(polygon)
        if editor.mode == "Vertex":
            painter.setPen(Qt.PenStyle.NoPen)
            for i, (x, y, _, _) in enumerate(self.screen.get(editor.index, ())[:2500]):
                chosen = i == editor.vertex
                painter.setBrush(QColor("#FFAD58" if chosen else "#E5EBF2"))
                r = 5 if chosen else 3
                painter.drawEllipse(QPointF(x, y), r, r)

    def _overlay(self, painter):
        origin = QPointF(self.width()-55, 55)
        for label, vector, tint in (("X", (1, 0, 0), "#ED747B"), ("Y", (0, 1, 0), "#77C995"),
                                    ("Z", (0, 0, 1), "#6FABF6")):
            arm = QPointF(dot(vector, self.right), -dot(vector, self.up))
            painter.setPen(QPen(QColor(tint), 2))
            painter.drawLine(origin, origin+arm*28)
            painter.drawText(origin+arm*38+QPointF(-4, 4), label)
        painter.setPen(QColor("#B2BED0"))
        if not self.screen:
            painter.drawText(self.rect(), Qt.AlignmentFlag.AlignCenter,
                             "No visible meshes" if self.editor.model.objects else "Add a mesh or import an OBJ to begin")
        obj = self.editor.active
        if obj:
            painter.drawText(14, 25, f"{len(obj.mesh.vertices):,} vertices   /   {len(obj.mesh.faces):,} faces")
            if self.editor.mode == "Face":
                painter.drawText(14, 44, f"{len(self.editor.faces)} selected")

    def paintEvent(self, _event):
        if self.cache is None:
            self._build()
        painter = QPainter(self)
        painter.drawPixmap(0, 0, self.cache)
        if self.cursor_pos is not None and self.editor.mode == "Sculpt" and self.editor.active:
            radius = self.editor.radius.value()*self.scale*sum(self.editor.active.scale)/3
            painter.setPen(QPen(QColor("#F3B878"), 1.5))
            painter.setRenderHint(QPainter.RenderHint.Antialiasing)
            painter.drawEllipse(self.cursor_pos, radius, radius)
        painter.end()

    def resizeEvent(self, event):
        self.invalidate()

    def hit(self, position):
        """Resolve actual surface depth at the cursor, not just polygon centre depth."""
        if self.cache is None:
            self._build()
        result, closest = None, -math.inf
        for _, idx, face_id, polygon, _colour in reversed(self.polygons):
            if not polygon.boundingRect().contains(position):
                continue
            mesh = self.editor.model.objects[idx].mesh
            ring = mesh.faces[face_id]
            for i in range(1, len(ring)-1):
                tri = (ring[0], ring[i], ring[i+1])
                pts = [self.screen[idx][j] for j in tri]
                weights = barycentric(position, *pts)
                if weights:
                    depth = dot(weights, [p[2] for p in pts])
                    if depth > closest:
                        closest = depth
                        point = mul(average(mul(mesh.vertices[j], w) for j, w in zip(tri, weights)), 3)
                        result = idx, face_id, point, mesh.normal(ring)
        return result

    def mousePressEvent(self, event):
        if self.gesture:
            return
        editor = self.editor
        self.start = self.last = event.position()
        if event.button() == Qt.MouseButton.MiddleButton:
            self.gesture = "pan"
            return
        if event.button() != Qt.MouseButton.LeftButton or event.modifiers() & Qt.KeyboardModifier.AltModifier:
            self.gesture = "orbit"
            return
        if self.cache is None:
            self._build()
        if editor.mode == "Vertex":
            candidates = [(math.dist((self.start.x(), self.start.y()), p[:2]), -p[2], i, p[3])
                          for i, p in enumerate(self.screen.get(editor.index, ())[:2500])]
            if candidates and min(candidates)[0] <= 10:
                _, _, editor.vertex, self.ratio = min(candidates)
                self.gesture = "vertex"
                editor.begin()
                editor.refresh()
                return
        hit = self.hit(self.start)
        if not hit or editor.playing:
            self.gesture = "orbit"
            return
        idx, face, point, axis = hit
        if idx != editor.index:
            editor.select(idx)
        if editor.mode == "Face":
            if event.modifiers() & Qt.KeyboardModifier.ShiftModifier:
                editor.faces.symmetric_difference_update({face})
            else:
                editor.faces = {face}
            editor.refresh()
        elif editor.mode == "Sculpt":
            self.gesture = "brush"
            editor.begin()
            mesh = editor.active.mesh
            if editor.auto_detail.isChecked() and mesh.faces:
                try:
                    while len(mesh.faces) < 512:
                        mesh.subdivide()
                except ValueError as error:
                    self.cancel()
                    editor.statusBar().showMessage(str(error), 4000)
                    return
            self.anchor = point, axis
            self.grab = editor.brush.currentText() == "Grab" and not event.modifiers() & Qt.KeyboardModifier.ShiftModifier
            if self.grab:
                self.original = mesh.copy()
            else:
                self.stamp(point, axis, event.modifiers())
            self.invalidate()
        else:
            self.gesture = "orbit"

    def stamp(self, point, axis, modifiers, delta=ZERO):
        editor = self.editor
        brush = "Smooth" if modifiers & Qt.KeyboardModifier.ShiftModifier and not self.grab else editor.brush.currentText()
        reverse = bool(modifiers & Qt.KeyboardModifier.ControlModifier) != editor.subtract.isChecked()
        editor.active.mesh.brush(point, axis, editor.radius.value(), editor.strength.value()*(-1 if reverse else 1),
                                 brush, editor.mirror.isChecked(), editor.front.isChecked(), delta)

    def mouseMoveEvent(self, event):
        self.cursor_pos = p = event.position()
        if not self.gesture:
            if self.editor.mode == "Sculpt":
                self.update()
            return
        d = p - self.last
        self.last = p
        e = self.editor
        if self.gesture == "orbit":
            self.yaw -= d.x()*.45
            self.pitch = max(-90, min(90, self.pitch + d.y()*.45))
        elif self.gesture == "pan":
            self.center = sub(self.center, self.world_delta(d))
        elif self.gesture == "vertex":
            orig = e.pending[0].objects[e.index].mesh.vertices
            shift = e.active.local_delta(self.world_delta(p-self.start, self.ratio))
            if e.axis.currentIndex():
                shift = tuple(t if i == e.axis.currentIndex()-1 else 0. for i, t in enumerate(shift))
            center = orig[e.vertex]
            if e.snap.isChecked():
                shift = sub(tuple(round(t, 1) for t in add(center, shift)), center)
            if e.proportional.isChecked():
                for i, pos in enumerate(orig):
                    weight = max(0., 1-math.dist(pos, center)/e.influence.value())
                    e.active.mesh.vertices[i] = add(pos, mul(shift, weight*weight))
            else:
                e.active.mesh.vertices[e.vertex] = add(center, shift)
        elif self.gesture == "brush":
            if self.grab:
                e.active.mesh = self.original.copy()
                self.stamp(*self.anchor, event.modifiers(), e.active.local_delta(self.world_delta(p-self.start)))
            else:
                hit = self.hit(p)
                if hit and hit[0] == e.index:
                    self.stamp(*hit[2:], event.modifiers())
        self.invalidate()

    def mouseReleaseEvent(self, event):
        changed = self.gesture in ("vertex", "brush")
        self.gesture = self.original = None
        if changed:
            self.editor.commit()

    def cancel(self):
        self.gesture = self.original = None
        self.editor.cancel()

    def wheelEvent(self, event):
        self.span = min(1e9, max(.001, self.span * 1.14**(-event.angleDelta().y()/120)))
        self.invalidate()

    def leaveEvent(self, event):
        self.cursor_pos = None
        self.update()

    def keyPressEvent(self, event):
        e = self.editor
        if event.key() == Qt.Key.Key_Escape:
            if e.playing:
                e.reset_physics()
            else:
                self.cancel()
        elif not self.gesture:
            commands = {Qt.Key.Key_F: lambda: self.frame(True), Qt.Key.Key_Delete: e.remove,
                        Qt.Key.Key_A: e.select_all, Qt.Key.Key_E: lambda: e.region("Extrude"),
                        Qt.Key.Key_I: lambda: e.region("Inset"),
                        Qt.Key.Key_BracketLeft: e.radius.stepDown, Qt.Key.Key_BracketRight: e.radius.stepUp}
            if event.key() in commands:
                commands[event.key()]()
            else:
                super().keyPressEvent(event)
