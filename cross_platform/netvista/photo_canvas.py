"""Interactive photo canvas. Gesture coordinates are transformed into layer pixels."""
from __future__ import annotations

import math

from PIL import Image, ImageChops, ImageDraw
from PySide6.QtCore import QPointF, QRectF, QSize, Qt
from PySide6.QtGui import (QBitmap, QBrush, QColor, QImage, QPainter, QPainterPath, QPen, QPixmap,
                           QRadialGradient, QRegion, QTransform)
from PySide6.QtWidgets import QWidget

from .photo_document import Layer, from_pil, raster, to_pil


BRUSHES = ("Brush", "Eraser", "Clone", "Heal")
SHAPES = ("Rectangle", "Ellipse", "Line", "Polygon")
SELECTIONS = ("Marquee", "Lasso")


def brush_tip(size, colour, hardness, kind, sample=None):
    if sample is not None:
        ratio = size / max(sample.size)
        coverage = sample.resize((max(1, round(sample.width*ratio)), max(1, round(sample.height*ratio))))
        im = Image.new("RGBA", coverage.size, colour.name())
        im.putalpha(coverage)
        return from_pil(im)
    tip = raster(QSize(size, size))
    with QPainter(tip) as p:
        p.setRenderHint(QPainter.Antialiasing)
        p.setPen(Qt.NoPen)
        radius = size / 2
        p.translate(radius, radius)
        if kind == "Calligraphy":
            p.rotate(-45)
            p.scale(1, .3)
        if hardness == 100:
            p.setBrush(colour)
        else:
            grad = QRadialGradient(0, 0, radius)
            grad.setColorAt(hardness / 100, colour)
            transparent = QColor(colour)
            transparent.setAlpha(0)
            grad.setColorAt(1, transparent)
            p.setBrush(grad)
        p.drawEllipse(QPointF(), radius, radius)
    if kind == "Chalk":
        im = to_pil(tip)
        im.putalpha(ImageChops.multiply(im.getchannel("A"), Image.effect_noise(im.size, 100)))
        return from_pil(im)
    return tip


class PhotoCanvas(QWidget):
    def __init__(self, editor):
        super().__init__()
        self.editor = editor
        self.setMinimumSize(180, 180)
        self.setFocusPolicy(Qt.StrongFocus)
        self.setMouseTracking(True)
        self.zoom = 1
        self.pan = QPointF()
        self.fit = True
        self.selection = QPainterPath()
        self.gesture = None
        self.cursor_point = self.clone_source = self.composite = None
        tile = QPixmap(20, 20)
        tile.fill(QColor("#d0d0d0"))
        with QPainter(tile) as painter:
            for i in (0, 10):
                painter.fillRect(i, i, 10, 10, QColor("#f4f4f4"))
        self.tiles = QBrush(tile)

    @property
    def doc(self):
        return self.editor.doc

    def reset(self):
        self.selection = QPainterPath()
        self.gesture = self.clone_source = self.composite = None
        self.fit_canvas()

    def fit_canvas(self):
        self.fit = True
        self.pan = QPointF()
        size = self.doc.size
        self.zoom = max(.001, min((self.width()-48)/size.width(), (self.height()-48)/size.height()))
        self.editor.zoom_label.setText(f"{self.zoom:.0%}")
        self.update()

    def resizeEvent(self, event):
        if self.fit:
            self.fit_canvas()

    def view(self):
        t = QTransform()
        t.translate(self.width()/2 + self.pan.x(), self.height()/2 + self.pan.y())
        t.scale(self.zoom, self.zoom)
        t.translate(-self.doc.size.width()/2, -self.doc.size.height()/2)
        return t

    def zoom_at(self, scale, point=None):
        self.fit = False
        point = point or QPointF(self.width()/2, self.height()/2)
        before = self.view().inverted()[0].map(point)
        self.zoom = min(32, max(.005, scale))
        self.pan += point - self.view().map(before)
        self.editor.zoom_label.setText(f"{self.zoom:.0%}")
        self.update()

    def wheelEvent(self, event):
        self.zoom_at(self.zoom * 1.15**(event.angleDelta().y()/120), event.position())

    def invalidate(self):
        self.composite = None
        self.update()

    def image(self):
        if self.composite is None:
            self.composite = self.doc.render()
        return self.composite

    def paintEvent(self, event):
        with QPainter(self) as p:
            p.fillRect(self.rect(), QColor("#121418"))
            p.setRenderHint(QPainter.SmoothPixmapTransform, self.zoom < 1)
            bounds = self.view().mapRect(
                QRectF(0, 0, self.doc.size.width(), self.doc.size.height()))
            p.fillRect(bounds, self.tiles)
            p.drawImage(bounds, self.image())
            p.setRenderHint(QPainter.Antialiasing)
            if self.gesture in SHAPES:
                p.setPen(QPen(self.editor.colour, max(1, self.editor.diameter.value() * self.zoom)))
                if self.gesture != "Line":
                    p.setPen(Qt.NoPen)
                    p.setBrush(self.editor.colour)
                p.drawPath(self.view().map(self.path))
            selection = self.path if self.gesture in SELECTIONS else self.selection
            if not selection.isEmpty():
                p.setBrush(Qt.NoBrush)
                p.setPen(QPen(Qt.black, 1))
                p.drawPath(self.view().map(selection))
                p.setPen(QPen(Qt.white, 1, Qt.DashLine))
                p.drawPath(self.view().map(selection))
            if self.cursor_point is not None and self.editor.tool in BRUSHES:
                r = self.editor.diameter.value() * self.zoom * self.doc.active.scale / 2
                p.setPen(QPen(Qt.black, 2))
                p.drawEllipse(self.cursor_point, r, r)
                p.setPen(QPen(Qt.white, 1))
                p.drawEllipse(self.cursor_point, r, r)

    def leaveEvent(self, event):
        self.cursor_point = None
        self.update()

    def mask_enabled(self):
        return self.doc.active.mask is not None and self.editor.mask_check.isChecked()

    def inverse(self):
        return self.doc.active.transform(self.doc.size, not self.mask_enabled()).inverted()[0]

    def set_pixels(self, pixels):
        if self.mask_enabled():
            self.doc.active.mask = pixels
        else:
            self.doc.active.image = pixels
        self.invalidate()

    def wand(self):
        image = to_pil(self.image())
        seed = (int(self.start.x()), int(self.start.y()))
        ref = Image.new("RGBA", image.size, image.getpixel(seed))
        r, g, b, a = ImageChops.difference(image, ref).split()
        delta = ImageChops.lighter(ImageChops.lighter(r, g), ImageChops.lighter(b, a))
        permitted = delta.point(lambda v: 255 if v <= self.editor.tolerance.value() else 0)
        ImageDraw.floodfill(permitted, seed, 128)
        # QRegion interprets black, not white, as foreground.
        raw = permitted.point(lambda v: 0 if v == 128 else 255).tobytes()
        mask = QImage(raw, image.width, image.height, image.width, QImage.Format_Grayscale8)
        region = QRegion(QBitmap.fromImage(mask, Qt.MonoOnly))
        self.selection = QPainterPath()
        self.selection.addRegion(region)
        self.update()

    def mousePressEvent(self, event):
        if self.gesture:
            return
        self.setFocus()
        self.start_widget = event.position()
        tool = self.editor.tool
        if event.button() == Qt.MiddleButton or tool == "Hand":
            self.gesture, self.base_pan = "Hand", self.pan
            return
        if event.button() != Qt.LeftButton:
            return
        self.start = self.view().inverted()[0].map(self.start_widget)
        if not (0 <= self.start.x() < self.doc.size.width() and 0 <= self.start.y() < self.doc.size.height()):
            return
        layer = self.doc.active
        if tool == "Wand":
            self.wand()
            return
        if tool == "Picker":
            self.editor.set_colour(self.image().pixelColor(int(self.start.x()), int(self.start.y())))
            return
        if tool == "Text":
            self.editor.text_layer(self.start)
            return
        if tool in SELECTIONS + SHAPES:
            self.path = QPainterPath(self.start)
        elif not self.doc.editable(layer) or not layer.visible or (
                self.doc.parent_of(layer) and not self.doc.parent_of(layer).visible):
            self.editor.note("Unlock and show this layer and its folder to edit it.")
            return
        elif tool == "Move":
            if layer.group or layer.adjustment:
                self.editor.note("Select a pixel or text layer to move it.")
                return
            self.base = layer.x, layer.y
            self.doc.checkpoint()
        else:
            if layer.group or ((layer.adjustment or layer.extra.get("text")) and not self.mask_enabled()):
                self.editor.note("Select a pixel layer or paint on a mask.")
                return
            self.base = layer.mask if self.mask_enabled() else layer.image
            self.last = self.inverse().map(self.start)
            if not QRectF(self.base.rect()).contains(self.last) or int(self.last.x()) >= self.base.width() or int(self.last.y()) >= self.base.height():
                self.editor.note("Choose a layer that covers this area.")
                return
            colour = self.editor.colour
            if self.mask_enabled():
                v = 255 if tool == "Eraser" else colour.lightness()
                colour = QColor(v, v, v)
            if tool == "Bucket":
                if not self.selection.isEmpty() and not self.selection.contains(self.start):
                    return
                im = to_pil(self.base)
                ImageDraw.floodfill(im, (int(self.last.x()), int(self.last.y())), colour.getRgb(),
                                    thresh=self.editor.tolerance.value())
                self.doc.checkpoint()
                result = self.base.copy()
                with QPainter(result) as p:
                    if not self.selection.isEmpty():
                        p.setClipPath(self.inverse().map(self.selection))
                    p.setCompositionMode(QPainter.CompositionMode_Source)
                    p.drawImage(0, 0, from_pil(im))
                self.set_pixels(result)
                self.editor.refresh()
                return
            if tool in ("Clone", "Heal"):
                if event.modifiers() & Qt.AltModifier:
                    self.clone_source = (layer.uid, self.last)
                    self.editor.note("Source selected. Paint to sample it.")
                    return
                if not self.clone_source or self.clone_source[0] != layer.uid:
                    self.editor.note("Alt-click on this layer to set a source, then paint.")
                    return
                self.offset = self.clone_source[1] - self.last
            self.tip = brush_tip(self.editor.diameter.value(), colour, self.editor.hardness.value(),
                                 self.editor.tip.currentText(), self.editor.tip.currentData())
            self.ink = raster(self.base.size())
            self.doc.checkpoint()
            self.gesture = tool
            self.stroke(self.last)
            return
        self.gesture = tool

    def stroke(self, point):
        delta = point - self.last
        steps = min(4096, max(1, math.ceil(math.hypot(delta.x(), delta.y()) / max(1, self.tip.width()*.10))))
        with QPainter(self.ink) as p:
            if not self.selection.isEmpty():
                p.setClipPath(self.inverse().map(self.selection))
            p.setOpacity(self.editor.flow.value()/100)
            for step in range(1, steps+1):
                target = self.last + delta * (step/steps)
                origin = target - QPointF(self.tip.width()/2, self.tip.height()/2)
                stamp = self.tip
                if self.gesture in ("Clone", "Heal"):
                    stamp = raster(self.tip.size())
                    with QPainter(stamp) as sampler:
                        sampler.drawImage(-origin - self.offset, self.base)
                        sampler.setCompositionMode(QPainter.CompositionMode_DestinationIn)
                        sampler.drawImage(0, 0, self.tip)
                        if self.gesture == "Heal" and self.base.rect().contains(target.toPoint()):
                            sampler.setCompositionMode(QPainter.CompositionMode_SourceAtop)
                            sampler.setOpacity(.35)
                            sampler.fillRect(stamp.rect(), self.base.pixelColor(target.toPoint()))
                p.drawImage(origin, stamp)
        # Use a frozen start image so repeated dabs cannot exceed stroke opacity.
        result = self.base.copy()
        with QPainter(result) as p:
            if self.gesture == "Eraser" and not self.mask_enabled():
                p.setCompositionMode(QPainter.CompositionMode_DestinationOut)
            p.setOpacity(self.editor.strength.value()/100)
            p.drawImage(0, 0, self.ink)
        self.set_pixels(result)
        self.last = point

    def mouseMoveEvent(self, event):
        self.cursor_point = event.position()
        self.update()
        if not self.gesture:
            return
        point = self.view().inverted()[0].map(event.position())
        if self.gesture == "Hand":
            self.pan = self.base_pan + (event.position() - self.start_widget)
            self.fit = False
        elif self.gesture == "Move":
            d = point - self.start
            self.doc.active.x = self.base[0] + d.x()
            self.doc.active.y = self.base[1] - d.y()
            self.invalidate()
        elif self.gesture in BRUSHES:
            self.stroke(self.inverse().map(point))
        elif self.gesture in ("Polygon", "Lasso"):
            self.path.lineTo(point)
        else:
            self.path = QPainterPath(self.start)
            rect = QRectF(self.start, point).normalized()
            if self.gesture == "Line":
                self.path.lineTo(point)
            elif self.gesture == "Ellipse":
                self.path.addEllipse(rect)
            else:
                self.path.addRect(rect)

    def mouseReleaseEvent(self, event):
        if not self.gesture:
            return
        if self.gesture not in BRUSHES or self.inverse().map(self.view().inverted()[0].map(event.position())) != self.last:
            self.mouseMoveEvent(event)
        if self.gesture in SELECTIONS:
            self.path.closeSubpath()
            self.selection = self.path
        elif self.gesture in SHAPES and not self.path.isEmpty():
            image = raster(self.doc.size)
            with QPainter(image) as p:
                p.setRenderHint(QPainter.Antialiasing)
                if self.gesture == "Line":
                    p.strokePath(self.path, QPen(self.editor.colour, self.editor.diameter.value()))
                else:
                    p.fillPath(self.path, self.editor.colour)
            self.doc.checkpoint()
            self.doc.insert(Layer(self.gesture, image))
        self.gesture = self.base = self.ink = None
        self.editor.refresh()
