"""Interactive world viewport, native keyboard controls and project-local audio."""
from __future__ import annotations
import base64
from math import cos, sin, radians, hypot
from time import monotonic

from PySide6.QtCore import QBuffer, QIODevice, QPointF, QRectF, Qt, QTimer, Signal
from PySide6.QtGui import QColor, QImage, QPainter, QPen, QPolygonF
from PySide6.QtMultimedia import QAudioOutput, QMediaPlayer
from PySide6.QtWidgets import QWidget

from .game_maker_core import binding, mesh_data, template, validate


CUBE = ((-.5,-.5,-.5), (.5,-.5,-.5), (.5,.5,-.5), (-.5,.5,-.5),
        (-.5,-.5,.5), (.5,-.5,.5), (.5,.5,.5), (-.5,.5,.5))
FACES = ((0,3,2,1), (4,5,6,7), (1,2,6,5), (0,4,7,3), (3,7,6,2), (0,1,5,4))
BUTTONS = {Qt.Key.Key_Left: "left", Qt.Key.Key_Right: "right", Qt.Key.Key_Up: "up",
           Qt.Key.Key_Down: "down", Qt.Key.Key_Space: "space", Qt.Key.Key_W: "w",
           Qt.Key.Key_A: "a", Qt.Key.Key_S: "s", Qt.Key.Key_D: "d", Qt.Key.Key_E: "e"}


class WorldView(QWidget):
    picked = Signal(int)
    moved = Signal(dict)
    stopped = Signal(str)
    status = Signal(str)

    def __init__(self, parent=None):
        super().__init__(parent)
        self.setMinimumSize(200, 200)
        self.setFocusPolicy(Qt.FocusPolicy.StrongFocus)
        self.doc, self.runtime, self.drag = None, None, None
        self.keys = set()
        self.bounds = {}
        self.selected = -1
        self.images, self.meshes, self.skins, self.voices = {}, {}, {}, {}
        self.timer = QTimer(self)
        self.timer.setInterval(16)
        self.timer.timeout.connect(self.tick)
        self.reset_view()

    def reset_view(self):
        self.zoom = 1
        self.pan = QPointF()
        self.yaw = .45
        self.update()

    def show_scene(self, doc, selected):
        self.doc, self.selected = doc, selected
        self.is3d = doc["dimension"] == "3D"
        self.assets = {a["id"]: a for a in doc["assets"]}
        for cache in (self.images, self.meshes):
            for key in cache.keys() - self.assets.keys():
                del cache[key]
        self.skins.clear()
        self.update()

    def play(self):
        validate(self.doc)
        self.runtime = template("engine").GameRuntime(self.doc)
        self.keys.clear()
        self.drag = None
        self.last = monotonic()
        self.setFocus()
        self.timer.start()
        self.tick()

    def stop(self, message=""):
        self.timer.stop()
        self.keys.clear()
        self.stop_sounds()
        self.runtime = None
        self.stopped.emit(message)
        self.update()

    def stop_sounds(self):
        for player, _, _ in self.voices.values():
            player.stop()
            player.deleteLater()
        self.voices.clear()

    def play_sounds(self):
        run = self.runtime
        if not run.sounds and not self.voices:
            return
        listener = next((obj for obj in run.objects if obj["visible"] and obj["id"] not in run.destroyed
                         and any(r["enabled"] and any(a["kind"] == "keyboard" for a in r["actions"])
                                 for r in obj["rules"])), dict(x=0,y=0,z=0))
        for key, (player, _, generation) in list(self.voices.items()):
            sound = run.sounds.get(key, {})
            if not sound.get("playing") or sound.get("generation") != generation:
                player.stop()
                player.deleteLater()
                self.voices.pop(key)
        for obj in run.objects:
            key = obj["id"]
            state = run.sounds.get(key)
            speaker = obj.get("speaker")
            if not speaker or not state or not state["playing"]:
                continue
            if key not in self.voices:
                player = QMediaPlayer(self)
                output = QAudioOutput(player)
                player.setAudioOutput(output)
                buf = QBuffer(player)
                buf.setData(base64.b64decode(self.assets[speaker["assetID"]]["data"]))
                buf.open(QIODevice.OpenModeFlag.ReadOnly)
                generation = state["generation"]
                self.voices[key] = (player, output, generation)
                player.setSourceDevice(buf)
                player.setLoops(-1 if speaker["loop"] else 1)
                player.play()
            player, output, generation = self.voices[key]
            if player.mediaStatus() in (QMediaPlayer.MediaStatus.EndOfMedia, QMediaPlayer.MediaStatus.InvalidMedia):
                run.completeSound(key, generation)
            distance = hypot(*(obj[k]-listener[k] for k in ("xyz" if self.is3d else "xy")))
            attenuation = max(0, 1-distance/speaker["radius"]) if speaker["spatial"] else 1
            output.setVolume(speaker["volume"]*attenuation if obj["visible"] else 0)

    def tick(self):
        now = monotonic()
        try:
            self.runtime.step(self.keys, now-self.last)
            if self.runtime.consumeSceneRequest():
                self.stop_sounds()
            self.play_sounds()
            level = next(lvl for lvl in self.doc["scenes"] if lvl["id"] == self.runtime.activeSceneID)
            self.status.emit(f'{level["name"]}     •     Score {self.runtime.score:g}     •     WASD / arrows to move     •     Esc to stop')
            self.update()
        except (KeyError, ValueError, TypeError, ArithmeticError) as exc:
            self.stop(f"Could not play this level: {exc}")
        self.last = now

    def keyPressEvent(self, event):
        if self.runtime and event.key() == Qt.Key.Key_Escape:
            self.stop()
        elif self.runtime and event.key() in BUTTONS:
            self.keys.add(BUTTONS[event.key()])
        else:
            super().keyPressEvent(event)

    def keyReleaseEvent(self, event):
        if not event.isAutoRepeat():
            self.keys.discard(BUTTONS.get(event.key()))
        super().keyReleaseEvent(event)

    def focusOutEvent(self, event):
        self.keys.clear()
        super().focusOutEvent(event)

    def wheelEvent(self, event):
        if not self.runtime:
            self.zoom = min(8., max(.2, self.zoom * 1.1**(event.angleDelta().y()/120)))
            self.update()

    def mousePressEvent(self, event):
        self.setFocus()
        if self.runtime:
            return
        point = event.position()
        if event.button() == Qt.MouseButton.LeftButton:
            i = next((i for i in reversed(self.bounds) if self.bounds[i].contains(point)), -1)
            self.picked.emit(i)
            if i >= 0:
                self.drag = (point, "object", self.doc["objects"][i])
                return
        mode = "orbit" if event.button() == Qt.MouseButton.RightButton and self.is3d else "pan"
        self.drag = (point, mode, None)

    def mouseMoveEvent(self, event):
        if not self.drag or self.runtime:
            return
        start, mode, obj = self.drag
        delta = event.position() - start
        if mode == "orbit":
            self.yaw += delta.x() / 130
        elif mode == "pan":
            self.pan += delta
        else:
            dx, dy = delta.x()/self.scale, delta.y()/self.scale
            if obj.get("screen"):
                s = obj["screen"]
                s["x"] = min(1-s["width"], max(0, s["x"]+delta.x()/self.width()))
                s["y"] = min(1-s["height"], max(0, s["y"]+delta.y()/self.height()))
            elif self.is3d:
                obj["x"] += dx*self.c + dy*self.s/.66
                obj["z"] += dy*self.c/.66 - dx*self.s
            else:
                obj["x"] += dx
                obj["y"] -= dy
            for k in "xyz":
                obj[k] = max(-10000, min(10000, obj[k]))
        self.drag = (event.position(), mode, obj)
        self.update()

    def mouseReleaseEvent(self, event):
        if self.drag and self.drag[1] == "object":
            self.moved.emit(self.drag[2])
        self.drag = None

    def project(self, x, y, z=0):
        if self.is3d:
            x, y = x*self.c-z*self.s, y*.75-(x*self.s+z*self.c)*.66
        return self.center + QPointF(x*self.scale, -y*self.scale)

    def paintEvent(self, event):
        p = QPainter(self)
        try:
            p.fillRect(self.rect(), QColor("#161B23"))
            if not self.doc:
                return
            p.setRenderHint(QPainter.RenderHint.Antialiasing)
            p.setRenderHint(QPainter.RenderHint.SmoothPixmapTransform)
            self.scale = min(self.width()/21, self.height()/13)*(1 if self.runtime else self.zoom)
            self.center = QPointF(self.width()/2, self.height()/2)
            if not self.runtime:
                self.center += self.pan
            angle = 0 if self.runtime else self.yaw
            self.c, self.s = cos(angle), sin(angle)
            if not self.runtime:
                for i in range(-24, 25):
                    p.setPen(QColor("#394458" if i == 0 else "#252D3B"))
                    for j in (True, False):
                        def line(t):
                            x, y = (i, t) if j else (t, i)
                            return self.project(x, 0, y) if self.is3d else self.project(x, y)
                        p.drawLine(line(-24), line(24))
            self.bounds.clear()
            objs = self.runtime.objects if self.runtime else self.doc["objects"]
            items = list(enumerate(objs))
            if self.is3d:
                items.sort(key=lambda pair: pair[1]["x"]*self.s + pair[1]["z"]*self.c + pair[1]["y"]*.88)
            items.sort(key=lambda pair: bool(pair[1].get("screen")))
            for i, obj in items:
                if not obj["visible"] or self.runtime and obj["id"] in self.runtime.destroyed:
                    continue
                p.save()
                try:
                    bounds = self.draw_object(p, obj)
                finally:
                    p.restore()
                if bounds is not None and not self.runtime:
                    self.bounds[i] = bounds.adjusted(-3,-3,3,3)
                    if i == self.selected:
                        p.setPen(QPen(QColor("#FFD383"), 1.5))
                        p.drawRect(self.bounds[i])
            if self.runtime:
                self.draw_dialogue(p)
            elif not objs:
                p.setPen(QColor("#B4C0D1"))
                p.drawText(self.rect(), Qt.AlignmentFlag.AlignCenter, "Add a player or import an asset to start your level")
        except (ValueError, TypeError, AttributeError, KeyError, IndexError, ArithmeticError) as exc:
            self.status.emit(f"Cannot draw object: {exc}")
        finally:
            p.end()

    def draw_object(self, p, obj):
        p.setOpacity(obj["opacity"])
        if screen := obj.get("screen"):
            rect = QRectF(self.width()*screen["x"], self.height()*screen["y"],
                          self.width()*screen["width"], self.height()*screen["height"])
            bg = QColor(screen["backgroundColour"])
            bg.setAlphaF(screen["backgroundOpacity"])
            p.fillRect(rect, bg)
            p.setPen(QColor(screen["textColour"]))
            font = p.font()
            font.setPixelSize(max(8, round(screen["fontSize"]*self.height()/720)))
            p.setFont(font)
            p.drawText(rect.adjusted(5,4,-5,-4), Qt.TextFlag.TextWordWrap, screen["text"])
            return rect
        center = self.project(obj["x"], obj["y"], obj["z"])
        scale = self.scale*obj["size"]
        w, h = scale*obj["scaleX"], scale*obj["scaleY"]
        kind = obj["kind"]
        if kind == "empty":
            if self.runtime:
                return None
            w = h = 18
        rect = QRectF(-w/2, -h/2, w, h)
        color = QColor(obj.get("colour") or ("#FFC45C" if kind == "coin" else "#589FD8"))
        name = obj["id"]
        t = self.runtime.animationTimes.get(name, self.runtime.elapsed)*self.runtime.animationSpeeds.get(name,1) if self.runtime else 0
        anim = self.runtime.animations.get(name) if self.runtime else None
        if self.is3d and kind in ("model", "block", "player"):
            return self.draw_solid(p, obj, color, t, anim)
        p.translate(center)
        p.rotate(-obj["rotation"])
        p.setBrush(color)
        p.setPen(Qt.PenStyle.NoPen)
        if image := obj.get("imageID"):
            if image not in self.images:
                self.images[image] = QImage.fromData(base64.b64decode(self.assets[image]["data"]))
            photo = self.images[image]
            crop = QRectF(photo.rect())
            if sheet := obj.get("spriteSheet"):
                frame = template("animation").sprite_frame(sheet, t, anim=="sprite")
                crop = QRectF(photo.width()*frame["x"], photo.height()*(1-frame["y"]-frame["height"]),
                              photo.width()*frame["width"], photo.height()*frame["height"])
            p.drawImage(rect, photo, crop)
        elif kind == "coin":
            p.drawEllipse(rect)
        elif kind == "empty":
            p.setPen(QColor("#D0DBEC"))
            p.drawText(rect, Qt.AlignmentFlag.AlignCenter, "♪" if obj.get("speaker") else "+")
        else:
            p.drawRect(rect)
        return p.transform().mapRect(rect)

    def draw_solid(self, p, obj, color, time, anim):
        if model := obj.get("modelID"):
            if model not in self.meshes:
                self.meshes[model] = mesh_data(self.assets[model])
            mesh = self.meshes[model]
            xyz = mesh["positions"]
            # Limit preview triangle density only. Export always uses the source mesh.
            stride = 9*max(1, (len(xyz)+17999)//18000)
            if stride > 9:
                xyz = [v for i in range(0, len(xyz), stride) for v in xyz[i:i+9]]
            if rig := obj.get("rig"):
                if obj["id"] not in self.skins:
                    sample = dict(positions=xyz)
                    if joints := mesh.get("jointIndices"):
                        sample["jointIndices"] = [j for i in range(0,len(joints),stride//3) for j in joints[i:i+3]]
                    self.skins[obj["id"]] = binding(sample, rig)
                lib = template("animation")
                rotations = lib.animation_pose(rig, time, anim=="walk")
                xyz = lib.deform_positions(dict(positions=xyz), self.skins[obj["id"]], rig, rotations)
            points = zip(*[iter(xyz)]*3)
            faces = (range(i, i+3) for i in range(0, len(xyz)//3, 3))
        else:
            points, faces = CUBE, FACES
        theta = radians(obj["rotation"])
        co, si = cos(theta), sin(theta)
        vertices = []
        for x, y, z in points:
            x *= obj["scaleX"]*obj["size"]
            y *= obj["scaleY"]*obj["size"]
            z *= obj["scaleZ"]*obj["size"]
            xx, zz = co*x + si*z, co*z - si*x
            screen = self.project(xx+obj["x"], y+obj["y"], zz+obj["z"])
            vertices.append((screen, xx*self.s+zz*self.c+y*.88))
        bounds = QPolygonF([v[0] for v in vertices]).boundingRect()
        if not bounds.intersects(QRectF(self.rect())):
            return bounds
        p.setPen(Qt.PenStyle.NoPen)
        for face in sorted(faces, key=lambda indices: sum(vertices[i][1] for i in indices)):
            poly = QPolygonF([vertices[i][0] for i in face])
            a,b,c = poly[0],poly[1],poly[2]
            area = abs((b.x()-a.x())*(c.y()-a.y()) - (c.x()-a.x())*(b.y()-a.y()))
            p.setBrush(color.darker(138-int(55*min(1, area/max(1,poly.boundingRect().width()*poly.boundingRect().height())))))
            p.drawPolygon(poly)
        return bounds

    def draw_dialogue(self, p):
        lines = [obj["name"]+": "+self.runtime.dialogues[obj["id"]]["text"]
                 for obj in self.runtime.objects if obj["id"] in self.runtime.dialogues]
        if lines:
            box = QRectF(15, self.height()-96, self.width()-30, 82)
            p.fillRect(box, QColor("#EB101419"))
            p.setPen(QColor("#FFFFFF"))
            p.drawText(box.adjusted(12,8,-12,-8), Qt.TextFlag.TextWordWrap, "\n".join(lines[-3:]))
