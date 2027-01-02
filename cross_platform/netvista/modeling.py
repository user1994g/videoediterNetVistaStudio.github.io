"""NetVista editable polygon meshes. Model coordinates and JSON match ModelingDocument.swift."""
from __future__ import annotations

from collections import defaultdict
from dataclasses import dataclass, field, replace
import json
import math
import os
from pathlib import Path
import re
from tempfile import NamedTemporaryFile
from uuid import UUID, uuid4


Point = tuple[float, float, float]
ZERO = (0., 0., 0.)
ONE = (1., 1., 1.)
MESH_LIMIT = 250_000
PROJECT_LIMIT = 500_000
MAX_BYTES = 128 * 1024 * 1024


def add(a, b):
    return a[0]+b[0], a[1]+b[1], a[2]+b[2]


def sub(a, b):
    return a[0]-b[0], a[1]-b[1], a[2]-b[2]


def mul(a, t):
    return a[0]*t, a[1]*t, a[2]*t


def cross(a, b):
    return a[1]*b[2]-a[2]*b[1], a[2]*b[0]-a[0]*b[2], a[0]*b[1]-a[1]*b[0]


def dot(a, b):
    return a[0]*b[0]+a[1]*b[1]+a[2]*b[2]


def unit(v):
    n = math.hypot(*v)
    return mul(v, 1/n) if n > 1e-10 else ZERO


def average(points):
    return tuple(sum(axis)/len(axis) for axis in zip(*points))


def edges(ring):
    return zip(ring, ring[1:] + ring[:1])


def edge(a, b):
    return (a, b) if a < b else (b, a)


def check(test, message="Invalid model data."):
    if not test:
        raise ValueError(message)


def number(n, low=-100_000, high=100_000):
    return type(n) in (float, int) and low <= n <= high


def point(data):
    return data["x"], data["y"], data["z"]


def xyz(v):
    return dict(zip("xyz", v))


def new_id():
    return str(uuid4()).upper()


def atomic_write(path: Path, data: bytes):
    with NamedTemporaryFile(dir=path.parent, delete=False) as f:
        temp = Path(f.name)
        try:
            f.write(data)
            f.close()
            os.replace(temp, path)
        finally:
            temp.unlink(missing_ok=True)


@dataclass
class Mesh:
    vertices: list[Point] = field(default_factory=list)
    faces: list[tuple[int, ...]] = field(default_factory=list)
    mask: list[float] | None = None

    def copy(self):
        return Mesh(self.vertices.copy(), self.faces.copy(), None if self.mask is None else self.mask.copy())

    def validate(self):
        n = len(self.vertices)
        check(max(n, len(self.faces)) <= MESH_LIMIT, "Mesh limit: 250,000 vertices and faces.")
        check(all(len(p) == 3 and all(map(number, p)) for p in self.vertices), "Invalid vertex coordinates.")
        for face in self.faces:
            check(len(face) in (3, 4) and all(type(i) is int and 0 <= i < n for i in face)
                  and len(set(face)) == len(face), "Invalid triangle or quad.")
        if self.mask is not None:
            check(isinstance(self.mask, list) and len(self.mask) == n and
                  all(number(m, 0, 1) for m in self.mask), "Invalid sculpt mask.")

    def normal(self, ring):
        v = self.vertices
        return unit(cross(sub(v[ring[2]], v[ring[0]]), sub(v[ring[-1]], v[ring[1]])))

    def append(self, p, source):
        check(len(self.vertices) < MESH_LIMIT, "This edit would exceed 250,000 vertices.")
        self.vertices.append(p)
        if self.mask is not None:
            self.mask.append(sum(self.mask[i] for i in source) / len(source))
        return len(self.vertices) - 1

    def delete(self, selection):
        kept = [f for i, f in enumerate(self.faces) if i not in selection]
        used = sorted({i for ring in kept for i in ring})
        ids = {v: i for i, v in enumerate(used)}
        self.vertices = [self.vertices[i] for i in used]
        self.faces = [tuple(ids[i] for i in ring) for ring in kept]
        if self.mask is not None:
            self.mask = [self.mask[i] for i in used]

    def region(self, selection, operation, amount):
        """Extrude welded regions without internal walls, or inset each face."""
        check(selection, "Select faces first.")
        rings = [self.faces[i] for i in sorted(selection)]
        indices = sorted({v for ring in rings for v in ring})
        v = self.vertices
        if operation == "Individual":
            for i in sorted(selection):
                self.region({i}, "Extrude", amount)
            return
        if operation == "Inset":
            check(.01 <= amount <= .95, "Inset must be 1–95%.")
            for i, ring in zip(sorted(selection), rings):
                center = average(v[j] for j in ring)
                cap = {p: self.append(add(v[p], mul(sub(center, v[p]), amount)), [p]) for p in ring}
                self.faces[i] = tuple(cap[p] for p in ring)
                self.faces.extend((p, q, cap[q], cap[p]) for p, q in edges(ring))
            return
        if operation == "Scale":
            center = average(v[j] for j in indices)
            for i in indices:
                v[i] = add(center, mul(sub(v[i], center), amount))
            return
        normal = unit(average(self.normal(ring) for ring in rings))
        check(normal != ZERO and amount != 0, "Use a nonzero distance on faces with a common direction.")
        d = mul(normal, amount)
        if operation == "Move":
            for i in indices:
                v[i] = add(v[i], d)
            return
        boundary = defaultdict(list)
        for ring in rings:
            for a, b in edges(ring):
                boundary[edge(a, b)].append((a, b))
        check(all(len(f) == 1 or (len(f) == 2 and f[0] == f[1][::-1]) for f in boundary.values()),
              "Extrusion needs consistently wound neighbouring faces.")
        cap = {i: self.append(add(v[i], d), [i]) for i in indices}
        for i, ring in zip(sorted(selection), rings):
            self.faces[i] = tuple(cap[p] for p in ring)
        for pairs in boundary.values():
            if len(pairs) == 1:
                a, b = pairs[0]
                self.faces.append((a, b, cap[b], cap[a]))

    def neighbours(self, selection, operation):
        owners = defaultdict(set)
        for i, ring in enumerate(self.faces):
            for pair in edges(ring):
                owners[edge(*pair)].add(i)
        selected = selection.copy()
        pending = list(selection)
        while pending:
            i = pending.pop()
            for pair in edges(self.faces[i]):
                others = owners[edge(*pair)]
                if operation == "Shrink":
                    if len(others) < 2 or others - selection:
                        selected.discard(i)
                        break
                else:
                    if operation == "Linked":
                        pending.extend(others - selected)
                    selected.update(others)
        return selected

    def loop_cut(self, index, direction, fraction):
        """Follow opposite edges across adjacent quads, then split with welded cut points."""
        check(0 <= index < len(self.faces) and direction in (0, 1) and .01 <= fraction <= .99)
        owners = defaultdict(list)
        for i, ring in enumerate(self.faces):
            for k, (a, b) in enumerate(edges(ring)):
                owners[edge(a, b)].append((i, k))
        pending, cuts, entries = [(index, direction, fraction)], {}, {}
        while pending:
            f, entry, t = pending.pop()
            ring = self.faces[f]
            check(len(ring) == 4 and self.normal(ring) != ZERO, "Loop cut needs a strip of valid quads.")
            if f in entries:
                check(entries[f] % 2 == entry % 2, "This strip crosses itself.")
            entries[f] = entry
            for k, factor in [(entry, t), ((entry+2) % 4, 1-t)]:
                a, b = ring[k], ring[(k+1) % 4]
                key = edge(a, b)
                ratio = factor if a < b else 1-factor
                if key in cuts:
                    check(math.isclose(cuts[key], ratio), "Try a centre cut on this twisted strip.")
                    continue
                cuts[key] = ratio
                check(len(owners[key]) <= 2, "Non-manifold loop edge.")
                for other, offset in owners[key]:
                    if other != f:
                        check(self.faces[other][offset] == b, "Inconsistent winding on this strip.")
                        pending.append((other, offset, 1-factor))
        check(max(len(self.faces)+len(entries), len(self.vertices)+len(cuts)) <= MESH_LIMIT,
              "This loop would exceed the mesh limit.")
        points = {}
        for key, t in cuts.items():
            a, b = key
            p = add(mul(self.vertices[a], 1-t), mul(self.vertices[b], t))
            points[key] = self.append(p, key)
            if self.mask is not None:
                self.mask[-1] = self.mask[a]*(1-t) + self.mask[b]*t
        selected = set(entries)
        for i, offset in entries.items():
            ring = self.faces[i]
            a, b, c, d = ring[offset:] + ring[:offset]
            u, v = points[edge(a, b)], points[edge(c, d)]
            self.faces[i] = (a, u, v, d)
            selected.add(len(self.faces))
            self.faces.append((u, b, c, v))
        return selected

    def subdivide(self, smooth=False):
        """Welded flat or Catmull–Clark subdivision; preserve open boundaries and masks."""
        check(len(self.faces) * 4 <= MESH_LIMIT, "Next level would exceed 250,000 faces.")
        v, faces = self.vertices, self.faces
        centers = [average(v[i] for i in ring) for ring in faces]
        owners = defaultdict(list)
        incident = defaultdict(list)
        for i, ring in enumerate(faces):
            for a, b in edges(ring):
                owners[edge(a, b)].append(i)
                incident[a].append(i)
        check(len(v) + len(owners) + sum(smooth or len(f) == 4 for f in faces) <= MESH_LIMIT,
              "Next level would exceed 250,000 vertices.")
        result = Mesh(v.copy(), [], None if self.mask is None else self.mask.copy())
        cuts, borders, mids = {}, defaultdict(list), defaultdict(list)
        for key, shared in owners.items():
            a, b = key
            mid = mul(add(v[a], v[b]), .5)
            p = mid
            if smooth:
                check(len(shared) <= 2, "Cannot round a non-manifold surface.")
                mids[a].append(mid)
                mids[b].append(mid)
                if len(shared) == 2:
                    p = average([v[a], v[b], centers[shared[0]], centers[shared[1]]])
                else:
                    borders[a].append(v[b])
                    borders[b].append(v[a])
            cuts[key] = result.append(p, key)
        if smooth:
            for i, adj in incident.items():
                n = len(adj)
                if borders[i]:
                    check(len(borders[i]) == 2, "Repair the branching boundary before rounding.")
                    result.vertices[i] = add(mul(v[i], .75), mul(average(borders[i]), .25))
                else:
                    fr = add(average(centers[j] for j in adj), mul(average(mids[i]), 2))
                    result.vertices[i] = mul(add(fr, mul(v[i], n-3)), 1/n)
        for i, ring in enumerate(faces):
            mid = [cuts[edge(a, b)] for a, b in edges(ring)]
            if not smooth and len(ring) == 3:
                result.faces.extend((p, mid[k], mid[k-1]) for k, p in enumerate(ring))
                result.faces.append(tuple(mid))
            else:
                c = result.append(centers[i], ring)
                result.faces.extend((p, mid[k], c, mid[k-1]) for k, p in enumerate(ring))
        self.vertices, self.mask, self.faces = result.vertices, result.mask, result.faces

    def brush(self, center, normal, radius, strength, kind, mirror=False, front=True, drag=ZERO):
        """Stamp a local-space brush, respecting the mask and surface direction."""
        v = self.vertices.copy()
        samples = [(center, normal, drag)]
        if mirror:
            samples.append(tuple((-x, y, z) for x, y, z in samples[0]))
        near = {}
        for i, p in enumerate(v):
            for origin, axis, delta in samples:
                relative = sub(p, origin)
                dist = math.hypot(*relative)/radius
                if dist < 1 and (i not in near or near[i][0] > dist):
                    near[i] = dist, relative, axis, delta
        if not near:
            return
        normals, adjacency = defaultdict(list), defaultdict(set)
        if front or kind in ("Inflate", "Smooth"):
            for ring in self.faces:
                points = [i for i in ring if i in near]
                if points:
                    n = self.normal(ring)
                    for i in points:
                        normals[i].append(n)
                        if kind == "Smooth":
                            adjacency[i].update(ring)
        if kind == "Mask" and self.mask is None:
            self.mask = [0.] * len(v)
        for i, (dist, offset, axis, delta) in near.items():
            own = unit(average(normals[i])) if normals[i] else axis
            if front and dot(own, axis) < 0:
                continue
            weight = (1-dist*dist)**2 * strength
            if kind == "Mask":
                self.mask[i] = min(1., max(0., self.mask[i] + weight))
                continue
            if self.mask:
                weight *= 1 - self.mask[i]
            height = dot(offset, axis)
            if kind == "Smooth" and adjacency[i]:
                d = sub(average(v[j] for j in adjacency[i]), v[i])
                weight = abs(weight)
            elif kind == "Grab":
                d = delta
            elif kind == "Inflate":
                d = mul(own, radius*.25)
            elif kind == "Flatten":
                d = mul(axis, -height)
                weight = abs(weight)
            elif kind in ("Clay", "Scrape"):
                plane = radius * (.14 if kind == "Clay" else -.05)
                level = plane - (height if weight > 0 else -height)
                d = mul(axis, max(0, level) if kind == "Clay" else min(0, level))
            elif kind == "Pinch":
                d = mul(offset, -.45)
            elif kind == "Crease":
                d = add(mul(axis, -.18 * radius), mul(offset, -.4))
            else:
                d = mul(axis, radius*.25)
            if mirror and abs(v[i][0]) < 1e-10:
                d = (0., d[1], d[2])
            self.vertices[i] = add(v[i], mul(d, weight))


def primitive(name: str) -> Mesh:
    if name == "Cube":
        return Mesh([tuple(.5 if i & bit else -.5 for bit in (1, 2, 4)) for i in range(8)],
                    [(0, 2, 3, 1), (4, 5, 7, 6), (0, 4, 6, 2), (1, 3, 7, 5), (0, 1, 5, 4), (2, 6, 7, 3)])
    if name == "Plane":
        return Mesh([(-1, 0, -1), (-1, 0, 1), (1, 0, 1), (1, 0, -1)], [(0, 1, 2, 3)])
    cylinder = name == "Cylinder"
    segments, rows = 24, (2 if cylinder else 11)
    mesh = Mesh()
    for row in range(rows):
        phi = math.pi*(row+1)/(rows+1)
        y, radius = (.5-row, .5) if cylinder else (.5*math.cos(phi), .5*math.sin(phi))
        for i in range(segments):
            angle = math.tau*i/segments
            mesh.vertices.append((radius*math.cos(angle), y, radius*math.sin(angle)))
    top = len(mesh.vertices)
    mesh.vertices.extend([(0., .5, 0.), (0., -.5, 0.)])
    for i in range(segments):
        j = (i+1) % segments
        mesh.faces.append((top, j, i))
        for k in range(0, top-segments, segments):
            mesh.faces.append((k+i, k+j, k+segments+j, k+segments+i))
        mesh.faces.append((top+1, top-segments+i, top-segments+j))
    return mesh


def axes(rotation):
    """Columns of the same Rz · Ry · Rx transform as on Mac."""
    x, y, z = map(math.radians, rotation)
    a, b, c = map(math.cos, (x, y, z))
    d, e, f = map(math.sin, (x, y, z))
    return (b*c, b*f, -e), (d*e*c-a*f, d*e*f+a*c, d*b), (a*e*c+d*f, a*e*f-d*c, a*b)


PHYSICS = dict(mode="off", mass=1., friction=.6, restitution=.15, affectedByGravity=True,
               damping=.1, angularDamping=.1)


@dataclass
class ModelObject:
    name: str
    mesh: Mesh
    id: str = field(default_factory=new_id)
    position: Point = ZERO
    rotation: Point = ZERO
    scale: Point = ONE
    colour: str = "#92A9BE"
    visible: bool = True
    metadata: dict = field(default_factory=dict)

    def validate(self):
        check(isinstance(self.name, str) and len(self.name) <= 256 and isinstance(self.visible, bool))
        check(isinstance(self.colour, str) and re.fullmatch("#[0-9a-fA-F]{6}", self.colour))
        check(all(map(number, self.position+self.rotation)) and all(number(n, .001, 1000) for n in self.scale),
              "Position or scale outside supported range.")
        physics = self.metadata.get("physics")
        if physics is not None:
            check(isinstance(physics, dict) and physics.get("mode") in ("static", "off", "dynamic")
                  and isinstance(physics.get("affectedByGravity"), bool)
                  and number(physics.get("mass"), .001, 10000) and all(number(physics.get(k), 0, 1)
                  for k in ("friction", "restitution", "damping", "angularDamping")), "Invalid physics settings.")
        check(self.metadata.get("smoothShading") is None or type(self.metadata["smoothShading"]) is bool)
        self.mesh.validate()

    def world(self):
        a, b, c = (mul(axis, s) for axis, s in zip(axes(self.rotation), self.scale))
        return [add(self.position, add(mul(a, x), add(mul(b, y), mul(c, z)))) for x, y, z in self.mesh.vertices]

    def local_delta(self, delta):
        return tuple(dot(delta, axis)/s for axis, s in zip(axes(self.rotation), self.scale))

    def record(self):
        mesh = dict(vertices=list(map(xyz, self.mesh.vertices)), faces=self.mesh.faces)
        if self.mesh.mask is not None:
            mesh["sculptMask"] = self.mesh.mask
        return dict(self.metadata, name=self.name, id=self.id, mesh=mesh, visible=self.visible,
                    position=xyz(self.position), rotation=xyz(self.rotation), scale=xyz(self.scale), colour=self.colour)

    @classmethod
    def decode(cls, data):
        raw = data.pop("mesh")
        check(isinstance(raw["vertices"], list) and isinstance(raw["faces"], list))
        mesh = Mesh(list(map(point, raw["vertices"])), list(map(tuple, raw["faces"])), raw.get("sculptMask"))
        return cls(data.pop("name"), mesh, str(UUID(data.pop("id"))).upper(), point(data.pop("position")),
                   point(data.pop("rotation")), point(data.pop("scale")), data.pop("colour"), data.pop("visible"), data)


@dataclass
class Model:
    name: str = "Untitled Model"
    objects: list[ModelObject] = field(default_factory=list)
    metadata: dict = field(default_factory=dict)

    def snapshot(self):
        # Point tuples, face rings and metadata values are never edited in place.
        return Model(self.name, [replace(o, mesh=o.mesh.copy(), metadata=o.metadata.copy()) for o in self.objects],
                     self.metadata.copy())

    def validate(self):
        check(isinstance(self.name, str) and len(self.name) <= 256 and len(self.objects) <= 256)
        check(len({o.id for o in self.objects}) == len(self.objects), "Duplicate object IDs.")
        check(sum(len(o.mesh.vertices) for o in self.objects) <= PROJECT_LIMIT and
              sum(len(o.mesh.faces) for o in self.objects) <= PROJECT_LIMIT, "Limit: 500,000 vertices or faces.")
        for obj in self.objects:
            obj.validate()

    @classmethod
    def load(cls, path):
        check(path.stat().st_size <= MAX_BYTES, "Project exceeds 128 MB.")
        try:
            record = json.loads(path.read_text(encoding="utf-8"), parse_constant=lambda _: check(False))
            check(isinstance(record, dict) and record.pop("format") == "netvista-model"
                  and type(record.get("version")) is int and record.pop("version") == 1,
                  "Not a version 1 NetVista model.")
            items = record.pop("objects")
            check(isinstance(items, list) and len(items) <= 256)
            model = cls(record.pop("name"), [ModelObject.decode(o) for o in items], record)
            model.validate()
            return model
        except (KeyError, TypeError, AttributeError, IndexError, OverflowError, RecursionError) as exc:
            raise ValueError("Malformed model project.") from exc

    def save(self, path):
        self.validate()
        payload = dict(self.metadata, name=self.name, format="netvista-model", version=1,
                       objects=[o.record() for o in self.objects])
        data = json.dumps(payload, separators=(",", ":"), allow_nan=False).encode()
        check(len(data) <= MAX_BYTES, "Project exceeds 128 MB.")
        atomic_write(path, data)

    def export_obj(self, path):
        self.validate()
        lines, start = ["# NetVista Studio — transforms baked"], 1
        for obj in self.objects:
            if not obj.visible or not obj.mesh.faces:
                continue
            lines.append("o " + re.sub(r"\W", "_", obj.name))
            lines.extend(f"v {x} {y} {z}" for x, y, z in obj.world())
            lines.extend("f " + " ".join(str(v+start) for v in ring) for ring in obj.mesh.faces)
            start += len(obj.mesh.vertices)
        check(start > 1, "No visible geometry to export.")
        atomic_write(path, ("\n".join(lines)+"\n").encode())


def read_obj(path):
    check(path.stat().st_size <= MAX_BYTES//2, "OBJ exceeds 64 MB.")
    mesh = Mesh()
    with path.open(encoding="utf-8-sig") as f:
        for line in f:
            fields = line.partition("#")[0].split(None, 6)
            if not fields:
                continue
            if fields[0] == "v":
                check(len(fields) >= 4 and len(mesh.vertices) < MESH_LIMIT, "Bad vertex or too many vertices.")
                mesh.vertices.append(tuple(map(float, fields[1:4])))
            elif fields[0] == "f":
                check(4 <= len(fields) <= 5 and len(mesh.faces) < MESH_LIMIT, "Only triangles and quads supported.")
                ids = [int(t.partition("/")[0]) for t in fields[1:]]
                check(0 not in ids, "OBJ indices start at 1.")
                mesh.faces.append(tuple(i-1 if i > 0 else len(mesh.vertices)+i for i in ids))
    check(mesh.faces, "No faces found in this OBJ.")
    mesh.validate()
    return mesh
