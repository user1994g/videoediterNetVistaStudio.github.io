"""Editable draft of Studio's 48-piece starter in ModelingGenerators.swift."""
from __future__ import annotations

from math import cos, pi, sin, tau

from .modeling import Mesh, ModelObject, add, cross, dot, mul, primitive, sub, unit


def _tube(path, radii, sides=8, steps=5):
    """Capped sweep with Catmull–Rom interpolation and a transported frame."""
    centers, sizes = [], []
    for i in range(len(path)-1):
        a, b, c, d = path[max(0, i-1)], path[i], path[i+1], path[min(i+2, len(path)-1)]
        for j in range(steps):
            t = j/steps
            weights = (-t+2*t*t-t**3, 2-5*t*t+3*t**3, t+4*t*t-3*t**3, -t*t+t**3)
            centers.append(tuple(sum(x*y for x, y in zip(weights, axis))/2 for axis in zip(a, b, c, d)))
            sizes.append(radii[i]*(1-t)+radii[i+1]*t)
    centers.append(path[-1])
    sizes.append(radii[-1])
    mesh = Mesh()
    previous = (1., 0., 0.)
    for i, (origin, size) in enumerate(zip(centers, sizes)):
        tangent = unit(sub(centers[min(i+1, len(centers)-1)], centers[max(i-1, 0)]))
        u = previous = unit(sub(previous, mul(tangent, dot(previous, tangent))))
        v = cross(tangent, u)
        for j in range(sides):
            a = tau*j/sides
            mesh.vertices.append(add(origin, add(mul(u, size*cos(a)), mul(v, size*sin(a)))))
            if i:
                p, q = i*sides+j, i*sides+(j+1) % sides
                mesh.faces.append((p-sides, q-sides, q, p))
    cap = len(mesh.vertices)
    mesh.vertices.extend([path[0], path[-1]])
    for i in range(sides):
        j = (i+1) % sides
        mesh.faces.extend([(cap, j, i), (cap+1, cap-sides+i, cap-sides+j)])
    return mesh


def _wing(sign):
    rows, cols = 12, 8
    mesh = Mesh()
    offset = (rows+1)*(cols+1)
    for side in (-1, 1):
        for i in range(rows+1):
            t = i/rows
            x = sign*(.65+2.45*t)
            width = .05+1.45*sin(t*pi*.88)*(1-.12*sin(t*pi*6)**2)
            for j in range(cols+1):
                y = 1.76+sin(t*pi*.85)*.76 - j/cols*.16 + side*.018
                mesh.vertices.append((x, y, -.18-.85*t+width*j/cols))
                if i and j:
                    a = len(mesh.vertices)-1
                    face = (a-cols-2, a-1, a, a-cols-1)
                    mesh.faces.append(face if side < 0 else face[::-1])
    boundary = [i*(cols+1) for i in range(rows+1)]
    boundary.extend(range(rows*(cols+1)+1, offset))
    boundary.extend(i*(cols+1)+cols for i in reversed(range(rows)))
    boundary.extend(reversed(range(1, cols)))
    for a, b in zip(boundary, boundary[1:]+boundary[:1]):
        mesh.faces.append((b, a, a+offset, b+offset))
    if sign < 0:
        mesh.faces = [face[::-1] for face in mesh.faces]
    return mesh


def dragon():
    objects = []
    green, dark, bone = "#6F9285", "#577565", "#DFD4B8"

    def part(name, mesh, tint, center=(0., 0., 0.)):
        objects.append(ModelObject(name, mesh, position=center, colour=tint, metadata={"smoothShading": True}))

    def body(name, center, size, tint=green):
        mesh = primitive("Sphere")
        mesh.vertices = [tuple(2*a*b for a, b in zip(p, size)) for p in mesh.vertices]
        part(name, mesh, tint, center)

    def tube(name, centers, radii, tint=green):
        part(name, _tube(centers, radii), tint)

    body("Dragon · body", (0, 1.3, 0), (.62, .58, 1.04))
    body("Dragon · chest", (0, 1.52, -.63), (.52, .6, .55))
    tube("Dragon · neck", [(0, 1.65, -.72), (0, 1.95, -1.18), (0, 2.4, -1.42)], [.37, .3, .25])
    body("Dragon · head", (0, 2.46, -1.73), (.4, .32, .48))
    body("Dragon · muzzle", (0, 2.34, -2.17), (.28, .2, .44))
    body("Dragon · lower jaw", (0, 2.12, -2.13), (.25, .095, .44), "#B4BE9B")
    tube("Dragon · tail", [(0, 1.3, .78), (0, 1.02, 1.6), (.24, .68, 2.5), (.8, .37, 3.15),
                            (1.24, .55, 3.66)], [.37, .27, .18, .09, .009])
    for s, side in ((-1, "Left · "), (1, "Right · ")):
        tube(side+"front leg", [(s*.43, 1.5, -.58), (s*.73, .84, -.48), (s*.69, .27, -.91)], [.22, .16, .12])
        tube(side+"back leg", [(s*.4, 1.26, .66), (s*.76, .67, .95), (s*.69, .23, .45)], [.31, .21, .15])
        for z, leg in ((-.91, "front"), (.45, "back")):
            body(side+leg+" foot", (s*.69, .17, z-.11), (.2, .12, .32), dark)
            for toe in range(-1, 2):
                x = s*.69 + toe*.12
                tube(side+leg+f" claw {toe+2}", [(x, .18, z-.32), (x, .11, z-.5), (x, .08, z-.58)],
                     [.045, .024, .005], bone)
        tube(side+"crown horn", [(s*.24, 2.66, -1.51), (s*.35, 3.01, -1.24), (s*.41, 3.16, -.96)],
             [.12, .073, .006], bone)
        body(side+"eye", (s*.355, 2.51, -1.93), (.065, .072, .1), "#E4A742")
        part(side+"wing membrane", _wing(s), "#7C5158")
        tube(side+"wing leading edge", [(s*.47, 1.71, -.18), (s*1.5, 2.39, -.58), (s*3.1, 2.12, -1.03)],
             [.14, .08, .015], dark)
        for i in range(1, 4):
            r = i/4
            x, y, z = s*(.65+2.45*r), 1.76+sin(r*pi*.85)*.76, -.18-.85*r
            tube(side+f"wing finger {i}", [(s*.55, 1.74, -.12), (x, y, z),
                                         (x, y-.16, z+.05+1.45*sin(r*pi*.88))], [.06, .035, .008], dark)
    for i in range(7):
        z = -.65+i*.38
        y = 1.89 if z < 1 else 1.69-(z-1)*.24
        tube(f"Back · crest {i+1}", [(0, y, z), (0, y+.29, z+.02), (0, y+.39, z+.11)],
             [.085, .046, .006], "#B5C1A4")
    return objects
