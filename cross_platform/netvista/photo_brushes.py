"""Static NetVista/ABR brush-tip import matching the native PhotoRaster.swift limits."""
from __future__ import annotations

import base64
import json
from pathlib import Path
import struct

from PIL import Image

from .photo_document import atomic_write


class Reader:
    def __init__(self, data):
        self.data = memoryview(data)

    def take(self, n):
        if n > len(self.data) or n < 0:
            raise ValueError("Truncated brush data.")
        chunk, self.data = self.data[:n], self.data[n:]
        return chunk

    def unpack(self, fmt):
        return struct.unpack(">" + fmt, self.take(struct.calcsize(">" + fmt)))

    def integer(self, n):
        return int.from_bytes(self.take(n), "big")

    def child(self):
        return Reader(self.take(self.integer(4)))


def validate_size(w, h):
    if (type(w) is not int or type(h) is not int or not (1 <= w <= 8192 and 1 <= h <= 8192)
            or w*h > 32*1024*1024):
        raise ValueError("Invalid or oversized brush tip.")


def unpack_row(source, expected):
    row = bytearray()
    while source.data:
        token = source.integer(1)
        if token < 128:
            row.extend(source.take(token + 1))
        elif token > 128:
            row.extend(bytes(source.take(1)) * (257 - token))
        if len(row) > expected:
            raise ValueError("Corrupt PackBits brush data.")
    if len(row) != expected:
        raise ValueError("Incomplete PackBits brush row.")
    return row


def sampled(reader):
    top, left, bottom, right, depth, compression = reader.unpack("iiiiHB")
    w, h = right-left, bottom-top
    validate_size(w, h)
    if depth not in (8, 16) or compression not in (0, 1):
        raise ValueError("This tip is not an 8- or 16-bit sampled brush.")
    stride = w * (depth//8)
    if compression:
        lengths = reader.unpack(f"{h}H")
        pixels = b"".join(unpack_row(Reader(reader.take(n)), stride) for n in lengths)
    else:
        pixels = bytes(reader.take(stride*h))
    tip = Image.frombytes("L", (w, h), pixels[::depth//8])
    if tip.getbbox() is None:
        raise ValueError("Empty tip.")
    return tip


def abr_tips(data, title):
    reader = Reader(data)
    version, count = reader.unpack("HH")
    if version in (1, 2) and count <= 4096:
        for i in range(count):
            kind = reader.integer(2)
            record = reader.child()
            name = f"{title} {i+1}"
            record.take(6)
            if version == 2:
                label = bytes(record.take(2 * record.integer(4))).decode("utf-16-be").rstrip("\0")
                name = label or name
            if kind == 2:
                record.take(9)
                yield name, sampled(record), 100, 0
            elif kind == 1:
                diameter, _, _, hardness = record.unpack("HHhH")
                yield name, None, min(100, hardness), diameter
    elif version in (6, 7, 9, 10) and count in (1, 2):
        while reader.data:
            signature, tag, length = reader.unpack("4s4sI")
            if signature != b"8BIM":
                raise ValueError("Invalid ABR signature.")
            section = Reader(reader.take(length))
            if tag == b"samp":
                i = 0
                while section.data:
                    i += 1
                    if i > 4096:
                        raise ValueError("Too many samples.")
                    length_bytes = section.integer(4)
                    record = Reader(section.take(length_bytes))
                    section.take(-length_bytes % 4)
                    record.take(record.integer(1))
                    record.take(10 if count == 1 else 264)
                    yield f"{title} {i}", sampled(record), 100, 0
            for _ in range(-length % 4):
                if reader.data and reader.data[0] == 0:
                    reader.take(1)
    else:
        raise ValueError("Unsupported ABR version; choose a sampled brush pack or PNG tip.")


def import_brushes(path: Path):
    if path.stat().st_size > 128 * 1024 * 1024:
        raise ValueError("Brush packs are limited to 128 MB.")
    data = path.read_bytes()
    if path.suffix.lower() == ".netvistabrush":
        obj = json.loads(data)
        if not isinstance(obj, dict):
            raise ValueError("Invalid NetVista brush.")
        tip = None
        if obj.get("samples") is not None:
            w, h = obj.get("width"), obj.get("height")
            validate_size(w, h)
            raw = base64.b64decode(obj["samples"], validate=True)
            if len(raw) != w*h:
                raise ValueError("Damaged tip bitmap.")
            tip = Image.frombytes("L", (w, h), raw)
        return [(str(obj.get("name") or path.stem), tip,
                 round(float(obj.get("hardness", 1))*100), int(obj.get("diameter") or 0))]
    result, cost = [], 0
    for name, tip, hardness, diameter in abr_tips(data, path.stem):
        cost += 0 if tip is None else tip.width*tip.height
        if cost > 64*1024*1024 or len(result) >= 1024:
            raise ValueError("Decoded brushes exceed 64 MB or 1,024 tips.")
        result.append((name, tip, hardness, diameter))
    if not result:
        raise ValueError("No supported tip bitmaps found. Try a sampled brush or a PNG tip.")
    return result


def save_brush(path, name, tip, hardness, diameter):
    kind = {"Calligraphy": "calligraphy", "Chalk": "texture"}.get(name, "round")
    record = dict(name=name, kind=kind, hardness=hardness/100, width=0, height=0, diameter=diameter)
    if tip is not None:
        record.update(kind="sample", width=tip.width, height=tip.height,
                      samples=base64.b64encode(tip.tobytes()).decode("ascii"))
    atomic_write(path, json.dumps(record, allow_nan=False).encode())
