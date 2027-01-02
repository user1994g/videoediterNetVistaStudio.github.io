"""Layer model and native v2 NetVista photo documents (see PhotoProjectCodec.swift)."""
from __future__ import annotations

import base64
import json
import uuid
from copy import deepcopy
from dataclasses import dataclass, field, replace
from io import BytesIO
from pathlib import Path

from PIL import Image, ImageChops, ImageEnhance, ImageFilter, ImageOps
from PySide6.QtCore import QIODevice, QSaveFile, QSize, Qt
from PySide6.QtGui import QImage, QPainter, QTransform


BLENDS = {
    name: getattr(QPainter.CompositionMode, "CompositionMode_" + mode)
    for name, mode in (
        ("Normal", "SourceOver"), ("Multiply", "Multiply"), ("Screen", "Screen"),
        ("Overlay", "Overlay"), ("Soft Light", "SoftLight"), ("Darken", "Darken"),
        ("Lighten", "Lighten"), ("Color Dodge", "ColorDodge"),
    )
}
PRIMARY = dict(exposure=0., brightness=0., contrast=1., saturation=1., vibrance=0.,
               highlights=1., shadows=0., temperature=6500., tint=0., sharpen=0.,
               blur=0., sepia=0., vignette=0., mirrored=False)
EXTRAS = dict(isGroup=False, isAdjustment=False, skew=0., hue=0., black=0.,
              white=1., midtone=.5, curveShadows=.25, curveHighlights=.75, noise=0.)
FORMAT = "NetVista Photo Project"
MAX_BYTES = 512 * 1024 * 1024
MAX_PIXELS = 64_000_000


def check_size(w, h):
    if not (1 <= w <= 16000 and 1 <= h <= 16000 and w * h <= MAX_PIXELS
            and int(w) == w and int(h) == h):
        raise ValueError("Use whole pixels, at most 16,000 per side and 64 megapixels.")
    return QSize(int(w), int(h))


def raster(size, colour=Qt.transparent):
    check_size(size.width(), size.height())
    image = QImage(size, QImage.Format.Format_ARGB32_Premultiplied)
    if image.isNull():
        raise ValueError("Not enough memory for this image.")
    image.fill(colour)
    return image


def to_pil(image):
    rgba = image.convertToFormat(QImage.Format.Format_RGBA8888)
    return Image.frombytes("RGBA", (rgba.width(), rgba.height()), bytes(rgba.constBits()))


def from_pil(image):
    data = image.convert("RGBA").tobytes()
    return QImage(data, image.width, image.height, image.width * 4,
                  QImage.Format.Format_RGBA8888).convertToFormat(QImage.Format.Format_ARGB32_Premultiplied)


def load_image(source, budget=None):
    with Image.open(source, formats=("PNG", "JPEG", "WEBP", "TIFF", "BMP", "GIF")) as image:
        check_size(*image.size)
        if budget is not None:
            budget[0] -= image.width * image.height * 4
            if budget[0] < 0:
                raise ValueError("This project exceeds the 512 MB decoded image limit.")
        return from_pil(ImageOps.exif_transpose(image))


def png(image):
    buffer = BytesIO()
    to_pil(image).save(buffer, "PNG")
    return base64.b64encode(buffer.getvalue()).decode("ascii")


def atomic_write(path, data):
    file = QSaveFile(str(path))
    if not file.open(QIODevice.WriteOnly) or file.write(data) != len(data) or not file.commit():
        raise OSError(file.errorString())


def adjust(image, settings, extras):
    """Keep source pixels intact. Apply the same controls in preview and export."""
    if (all(settings[k] == v for k, v in PRIMARY.items() if k != "mirrored")
            and all(extras[k] == v for k, v in EXTRAS.items() if k not in ("isGroup", "isAdjustment", "skew"))):
        return image
    rgba = to_pil(image)
    im = rgba.convert("RGB")
    a, e = settings, extras
    warm, tint = (a["temperature"] - 6500) / 18000, a["tint"] / 1000
    gain = 2 ** a["exposure"]

    def tone(i):
        x = (i / 255 * gain - .5) * a["contrast"] + .5 + a["brightness"]
        x = min(1., max(0., x))
        return x + .45 * (a["shadows"] * (1-x)**2 + (a["highlights"] - 1) * x*x)

    im = im.point([round((tone(i) + shift) * 255)
                   for shift in (warm + tint, -tint, -warm + tint) for i in range(256)])
    saturation = a["saturation"] * max(0, 1 + .65 * a["vibrance"])
    if saturation != 1:
        im = ImageEnhance.Color(im).enhance(saturation)
    if a["sharpen"]:
        im = im.filter(ImageFilter.UnsharpMask(2, round(a["sharpen"] * 100), 1))
    if a["blur"]:
        im = im.filter(ImageFilter.GaussianBlur(a["blur"]))
    if a["sepia"]:
        im = Image.blend(im, ImageOps.colorize(im.convert("L"), "#180c08", "#ffedc2"), a["sepia"])
    if a["vignette"]:
        mask = Image.radial_gradient("L").point(lambda v: max(0, v - 85) * a["vignette"])
        im = Image.composite(Image.new("RGB", im.size), im, mask.resize(im.size))
    if e["hue"]:
        h, s, v = im.convert("HSV").split()
        h = h.point(lambda i: (i + round(e["hue"] * 256 / 360)) % 256)
        im = Image.merge("HSV", (h, s, v)).convert("RGB")
    curve = [0., e["curveShadows"], e["midtone"], e["curveHighlights"], 1.]
    if curve != [0., .25, .5, .75, 1.] or e["black"] or e["white"] != 1:
        def lookup(i):
            t = 4 * min(1., max(0., (i/255 - e["black"]) / max(.01, e["white"] - e["black"])))
            low = min(int(t), 3)
            return round(255 * (curve[low] + (curve[low+1] - curve[low]) * (t-low)))
        im = im.point([lookup(i) for i in range(256)] * 3)
    if e["noise"]:
        # A fixed tile keeps the grain identical when the canvas repaints.
        tile = Image.frombytes("L", (128, 128), bytes((i * 71 + (i*i >> 6)) % 256 for i in range(16384)))
        noise = Image.new("L", im.size)
        for y in range(0, im.height, 128):
            for x in range(0, im.width, 128):
                noise.paste(tile, (x, y))
        im = Image.blend(im, ImageChops.soft_light(im, noise.convert("RGB")), e["noise"])
    im.putalpha(rgba.getchannel("A"))
    return from_pil(im)


def fresh_id():
    return str(uuid.uuid4()).upper()


@dataclass(eq=False)
class Layer:
    name: str
    image: QImage
    uid: str = field(default_factory=fresh_id)
    visible: bool = True
    locked: bool = False
    opacity: float = 1.
    blend: str = "Normal"
    x: float = 0.
    y: float = 0.
    scale: float = 1.
    rotation: float = 0.
    primary: dict = field(default_factory=PRIMARY.copy)
    extra: dict = field(default_factory=EXTRAS.copy)
    mask: QImage | None = None
    other: dict = field(default_factory=dict)

    @property
    def parent(self):
        return self.extra.get("groupID")

    @property
    def group(self):
        return self.extra["isGroup"]

    @property
    def adjustment(self):
        return self.extra["isAdjustment"]

    def snapshot(self):
        # QImage uses implicit sharing: painting detaches just the changed buffer.
        return replace(self, image=QImage(self.image), mask=None if self.mask is None else QImage(self.mask),
                       primary=self.primary.copy(), extra=deepcopy(self.extra))

    def transform(self, size, pixels=True):
        t = QTransform()
        if self.group or self.adjustment:
            return t
        # Core Image uses a bottom-left origin, Qt a top-left origin.
        t.translate(size.width()/2 + self.x, size.height()/2 - self.y)
        t.rotate(-self.rotation)
        t.scale(self.scale, self.scale)
        t.shear(-self.extra["skew"], 0)
        if pixels and self.primary["mirrored"]:
            t.scale(-1, 1)
        t.translate(-self.image.width()/2, -self.image.height()/2)
        return t

    def encode(self):
        extra = self.extra.copy()
        if self.mask is not None:
            extra["maskPNG"] = png(self.mask)
        return {**self.other, "id": self.uid, "name": self.name, "sourcePath": "",
                "isVisible": self.visible, "isLocked": self.locked, "opacity": self.opacity,
                "blendMode": self.blend, "positionX": self.x, "positionY": self.y,
                "scale": self.scale, "rotation": self.rotation, "pixels": png(self.image),
                "adjustments": self.primary, "extras": extra}

    @classmethod
    def decode(cls, raw, budget):
        def number(v, low, high):
            if type(v) not in (int, float) or not low <= v <= high:
                raise ValueError("Invalid numeric layer setting.")
            return v

        def identifier(v):
            return str(uuid.UUID(v)).upper()

        def embedded(data):
            if not isinstance(data, str):
                raise ValueError("This file has no embedded pixels. Re-save it on Mac as a v2 project.")
            return load_image(BytesIO(base64.b64decode(data, validate=True)), budget)

        image = embedded(raw.pop("pixels", None))
        primary = {**PRIMARY, **raw.pop("adjustments")}
        extra = {**EXTRAS, **(raw.pop("extras", None) or {})}
        mask_data = extra.pop("maskPNG", None)
        mask = None if mask_data is None else embedded(mask_data)
        if mask is not None and mask.size() != image.size():
            raise ValueError("Layer and mask dimensions do not match.")
        if extra.get("groupID") is not None:
            extra["groupID"] = identifier(extra["groupID"])
        for k, bound in dict(exposure=20, brightness=2, vibrance=2, shadows=4, tint=1000).items():
            number(primary[k], -bound, bound)
        for k, bound in dict(sharpen=10, blur=500, contrast=10, saturation=10, highlights=4,
                             sepia=1, vignette=10).items():
            number(primary[k], 0, bound)
        number(primary["temperature"], 1000, 40000)
        number(extra["skew"], -10, 10)
        number(extra["hue"], -360, 360)
        for k in ("black", "white", "midtone", "curveShadows", "curveHighlights", "noise"):
            number(extra[k], 0, 1)
        if extra.get("fontSize") is not None:
            number(extra["fontSize"], 1, 2000)
        if extra.get("textColor") is not None:
            if not isinstance(extra["textColor"], list) or len(extra["textColor"]) != 4:
                raise ValueError("Invalid text colour.")
            for value in extra["textColor"]:
                number(value, 0, 1)
        if any(not isinstance(extra.get(k) or "", str) for k in ("text", "fontName")):
            raise ValueError("Invalid text layer.")
        name, blend = raw.pop("name"), raw.pop("blendMode")
        visible, locked = raw.pop("isVisible"), raw.pop("isLocked")
        if (not isinstance(name, str) or not name or len(name.encode()) > 4096 or blend not in BLENDS
                or not all(type(v) is bool for v in (visible, locked, extra["isGroup"],
                                                      extra["isAdjustment"], primary["mirrored"]))):
            raise ValueError("Invalid layer metadata.")
        raw.pop("sourcePath", None)  # Never resolve arbitrary local or network paths in a document.
        return cls(name, image, identifier(raw.pop("id")), visible, locked,
                   number(raw.pop("opacity"), 0, 1), blend,
                   number(raw.pop("positionX"), -1e6, 1e6), number(raw.pop("positionY"), -1e6, 1e6),
                   number(raw.pop("scale"), 1e-8, 100), number(raw.pop("rotation"), -360000, 360000),
                   primary, extra, mask, raw)


class PhotoDocument:
    def __init__(self, w=1920, h=1080, dpi=72, background=Qt.white):
        self.size = check_size(w, h)
        self.dpi = dpi
        self.layers = [Layer("Background", raster(self.size, background))]
        self.index = 0
        self.undo_stack, self.redo_stack = [], []
        self.revision = self.saved = 0
        self.sequence = 0
        self.other = {}

    @property
    def active(self):
        return self.layers[self.index]

    def parent_of(self, layer):
        return next((s for s in self.layers if s.uid == layer.parent), None)

    def editable(self, layer):
        parent = self.parent_of(layer)
        return not layer.locked and not (parent and parent.locked)

    def _snapshot(self):
        return self.size, [layer.snapshot() for layer in self.layers], self.index, self.revision

    def checkpoint(self):
        self.undo_stack.append(self._snapshot())
        self.redo_stack.clear()
        self.sequence += 1
        self.revision = self.sequence
        retained, cost = set(), 0
        for i, (_, layers, _, _) in enumerate(reversed(self.undo_stack)):
            for layer in layers:
                for im in (layer.image, layer.mask):
                    if im is not None and im.cacheKey() not in retained:
                        retained.add(im.cacheKey())
                        cost += im.sizeInBytes()
            if i >= 80 or (i and cost > MAX_BYTES):
                del self.undo_stack[:-i]
                break

    def history(self, redo=False):
        source, dest = (self.redo_stack, self.undo_stack) if redo else (self.undo_stack, self.redo_stack)
        if not source:
            return False
        dest.append(self._snapshot())
        self.size, self.layers, self.index, self.revision = source.pop()
        return True

    def insert(self, layer):
        current = self.active
        parent = current if current.group else self.parent_of(current)
        if parent and not layer.group and not parent.locked:
            layer.extra["groupID"] = parent.uid
            self.index += int(current.group)
        elif parent:
            self.index = self.layers.index(parent)
        self.layers.insert(self.index, layer)

    def block(self, layer):
        return [layer] + [s for s in self.layers if s.parent == layer.uid]

    def move(self, direction):
        current = self.active
        peers = [s for s in self.layers if s.parent == current.parent]
        target = peers.index(current) + direction
        if not self.editable(current) or not 0 <= target < len(peers):
            return
        self.checkpoint()
        i, j = sorted((peers.index(current), target))
        a, b = self.block(peers[i]), self.block(peers[j])
        start = self.layers.index(a[0])
        self.layers[start:start+len(a)+len(b)] = b + a
        self.index = self.layers.index(current)

    def render(self, parent=None):
        result = raster(self.size)
        for layer in reversed(self.layers):
            if layer.parent != parent or not layer.visible or not layer.opacity:
                continue
            source = self.render(layer.uid) if layer.group else result if layer.adjustment else layer.image
            if layer.primary["mirrored"]:
                source = source.mirrored(True, False)
            source = adjust(source, layer.primary, layer.extra)
            if layer.adjustment:
                if layer.blend != "Normal":
                    mixed = result.copy()
                    with QPainter(mixed) as p:
                        p.setCompositionMode(BLENDS[layer.blend])
                        p.drawImage(0, 0, source)
                    source = mixed
                if layer.mask is not None:
                    mask = to_pil(layer.mask).convert("L").resize((result.width(), result.height()))
                    source = from_pil(Image.composite(to_pil(source), to_pil(result), mask))
                if layer.opacity < 1:
                    source = from_pil(Image.blend(to_pil(result), to_pil(source), layer.opacity))
                result = source
                continue
            if layer.mask is not None:
                im = to_pil(source)
                im.putalpha(ImageChops.multiply(im.getchannel("A"), to_pil(layer.mask).convert("L")))
                source = from_pil(im)
            with QPainter(result) as p:
                p.setRenderHint(QPainter.SmoothPixmapTransform)
                p.setCompositionMode(BLENDS[layer.blend])
                p.setOpacity(layer.opacity)
                p.setTransform(layer.transform(self.size, pixels=False))
                p.drawImage(0, 0, source)
        return result

    def save(self, path):
        if sum(s.image.sizeInBytes() + (s.mask.sizeInBytes() if s.mask is not None else 0)
               for s in self.layers) > MAX_BYTES or len(self.layers) > 1024:
            raise ValueError("Project is too large. Reduce to 512 MB of pixels and 1,024 layers.")
        data = json.dumps(dict(self.other, format=FORMAT, version=2, canvasWidth=self.size.width(),
                               canvasHeight=self.size.height(), selectedLayerID=self.active.uid,
                               layers=[layer.encode() for layer in self.layers], dpi=self.dpi),
                          allow_nan=False, separators=(",", ":")).encode()
        if len(data) > MAX_BYTES:
            raise ValueError("The encoded project exceeds 512 MB.")
        atomic_write(path, data)
        self.saved = self.revision

    @classmethod
    def load(cls, path):
        if Path(path).stat().st_size > MAX_BYTES:
            raise ValueError("Projects must be under 512 MB.")
        try:
            data = json.loads(Path(path).read_bytes())
            layers = data.pop("layers")
            if (data.pop("format") != FORMAT or data.pop("version") != 2
                    or not isinstance(layers, list) or not 1 <= len(layers) <= 1024):
                raise ValueError("Open a self-contained .netvistaphoto v2 document.")
            document = cls(1, 1)
            document.size = check_size(data.pop("canvasWidth"), data.pop("canvasHeight"))
            document.dpi = data.pop("dpi", 72)
            if not 1 <= document.dpi <= 1200:
                raise ValueError("Invalid print resolution.")
            budget = [MAX_BYTES]
            decoded = [Layer.decode(layer, budget) for layer in layers]
            groups = {s.uid for s in decoded if s.group}
            if (len({s.uid for s in decoded}) != len(decoded)
                    or any((s.parent and s.parent not in groups) or (s.group and (s.parent or s.adjustment))
                           for s in decoded)):
                raise ValueError("Invalid layer hierarchy.")
            document.layers = []
            for layer in decoded:
                if not layer.parent:
                    document.layers.append(layer)
                    if layer.group:
                        document.layers.extend(s for s in decoded if s.parent == layer.uid)
            selected = str(data.pop("selectedLayerID", "")).upper()
            document.index = next((i for i, s in enumerate(document.layers) if s.uid == selected), 0)
            document.other = data
            return document
        except (TypeError, KeyError, AttributeError, OverflowError, RecursionError) as exc:
            raise ValueError("Malformed photo project.") from exc

    def export(self, path):
        image = to_pil(self.render())
        fmt = "PNG"
        if Path(path).suffix.lower() in (".jpg", ".jpeg"):
            opaque = Image.new("RGB", image.size, "white")
            opaque.paste(image, mask=image.getchannel("A"))
            image, fmt = opaque, "JPEG"
        buffer = BytesIO()
        image.save(buffer, fmt, quality=95, dpi=(self.dpi, self.dpi))
        atomic_write(path, buffer.getvalue())
