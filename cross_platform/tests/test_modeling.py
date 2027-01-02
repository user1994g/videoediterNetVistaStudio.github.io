"""Editable mesh, native project exchange and pointer-driven viewport checks."""
from __future__ import annotations

import json
import math
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")

from netvista.modeling import Model, ModelObject, PHYSICS, primitive, read_obj
from netvista.modeling_dragon import dragon

try:
    from PySide6.QtCore import QPoint, Qt
    from PySide6.QtTest import QTest
    from PySide6.QtWidgets import QApplication, QFileDialog
except ImportError:
    QApplication = None
else:
    from netvista.modeling_ui import ModelingWindow


class GeometryTests(unittest.TestCase):
    def test_dragon_parts_loop_cut_and_face_growth(self):
        scene = Model(objects=dragon())
        self.assertEqual(len(scene.objects), 48)
        scene.validate()
        mesh = primitive("Cube")
        self.assertEqual(mesh.neighbours({0}, "Linked"), set(range(6)))
        self.assertEqual(mesh.neighbours({0}, "Grow"), {0, 2, 3, 4, 5})
        self.assertEqual(mesh.neighbours({0, 2, 3, 4, 5}, "Shrink"), {0})
        mesh.mask = [0., 0., 1., 1.]*2
        selected = mesh.loop_cut(0, 0, .25)
        self.assertEqual(len(selected), 8)
        self.assertEqual(len(mesh.faces), 10)
        self.assertEqual(len(mesh.vertices), 12)
        self.assertEqual(mesh.mask[-4:], [.25]*4)
        mesh.validate()
        with self.assertRaises(ValueError):
            primitive("Sphere").loop_cut(0, 0, .5)

    def test_region_topology_and_masks(self):
        mesh = primitive("Cube")
        mesh.mask = [.25]*8
        mesh.region({1, 3}, "Extrude", .5)
        mesh.validate()
        self.assertEqual((len(mesh.vertices), len(mesh.faces)), (14, 12))
        self.assertEqual(len(set(mesh.faces[1]).intersection(mesh.faces[3])), 2)
        self.assertEqual(mesh.mask, [.25]*14)
        mesh.region({1}, "Inset", .25)
        mesh.region({1}, "Move", .2)
        mesh.region({1}, "Scale", .8)
        self.assertEqual(len(mesh.faces), 16)
        mesh.delete({1, 2})
        mesh.validate()
        self.assertEqual(len(mesh.faces), 14)
        mesh = primitive("Cube")
        with self.assertRaises(ValueError):
            mesh.region({0, 1}, "Extrude", 1.)

    def test_subdivision_and_masked_sculpt(self):
        for kind in ("Cube", "Plane", "Cylinder", "Sphere"):
            for smooth in (True, False):
                mesh = primitive(kind)
                mesh.mask = [0.4]*len(mesh.vertices)
                original = len(mesh.faces)
                mesh.subdivide(smooth)
                mesh.validate()
                self.assertGreaterEqual(len(mesh.faces), original * 3)
                self.assertTrue(all(math.isclose(m, .4) for m in mesh.mask))
        mesh = primitive("Cube")
        mesh.subdivide()
        center, axis = (0., 0., .5), (0., 0., 1.)
        original = mesh.vertices.copy()
        mesh.brush(center, axis, .4, 1., "Mask")
        mesh.brush(center, axis, .4, 1., "Draw")
        self.assertEqual(original, mesh.vertices)
        mesh.brush(center, axis, .4, -1., "Mask")
        mesh.brush(center, axis, .4, 1., "Draw")
        self.assertGreater(mesh.vertices[original.index(center)][2], .5)

    def test_project_codec_obj_and_transactional_validation(self):
        with tempfile.TemporaryDirectory() as tmp:
            native = Path(tmp)/"Moon.netvistamodel"
            obj = Path(tmp)/"Moon.obj"
            item = ModelObject("Moon", primitive("Cube"), position=(1., 2., 3.), scale=(2., 3., 4.),
                               rotation=(0., 0., 90.), metadata={"physics": PHYSICS, "smoothShading": True})
            item.mesh.mask = [.25]*8
            model = Model("Moon", [item, ModelObject("Hidden", primitive("Plane"), visible=False)], {"future": 10})
            model.save(native)
            self.assertEqual(Model.load(native), model)
            data = json.loads(native.read_text())
            self.assertEqual(data["objects"][0]["mesh"]["vertices"][0], dict(x=-.5, y=-.5, z=-.5))
            self.assertEqual(data["format"], "netvista-model")
            model.export_obj(obj)
            imported = read_obj(obj)
            self.assertEqual(len(imported.faces), 6)
            self.assertTrue(math.dist(imported.vertices[0], (2.5, 1., 1.)) < 1e-8)
            shift = (2., -.3, .7)
            self.assertTrue(math.dist(item.local_delta(shift), (-.15, -2/3, .175)) < 1e-8)
            item.mesh.vertices[0] = (math.inf, 0., 0.)
            with self.assertRaises(ValueError):
                model.save(native)
            self.assertEqual(json.loads(native.read_text()), data)
            for ring in [[1, 1, 0], [1, 2, 45], [True, 2, 3]]:
                data["objects"][0]["mesh"]["faces"][0] = ring
                native.write_text(json.dumps(data), encoding="utf8")
                with self.assertRaises(ValueError):
                    Model.load(native)
            obj.write_text("v 0 0 0\nv 1 0 0\nv 1 0 1\nf -3//1 -2//1 -1//1\n")
            self.assertEqual(read_obj(obj).faces, [(0, 1, 2)])


@unittest.skipUnless(QApplication, "Install PySide6 to check Qt modelling controls")
class ViewportTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.app = QApplication.instance() or QApplication([])

    def setUp(self):
        self.editor = ModelingWindow()
        self.editor.resize(960, 640)
        self.editor.show()
        self.app.processEvents()
        self.editor.add_mesh("Cube")
        self.editor.view.set_view("Front")
        self.app.processEvents()

    def tearDown(self):
        self.editor.reset_physics()
        self.editor.view.cancel()
        self.editor.saved = self.editor.revision
        self.editor.close()
        self.editor.deleteLater()
        self.app.processEvents()

    def test_face_sculpt_and_cancel(self):
        window = self.editor
        view = window.view
        self.assertLess(window.tools.height(), 100)
        window.set_mode("Face")
        left = Qt.MouseButton.LeftButton
        p = view.rect().center()
        QTest.mouseClick(view, left, pos=p)
        self.assertEqual(window.faces, {1})
        window.face_actions[0].click()
        self.assertEqual(len(window.active.mesh.faces), 10)
        window.undo()
        self.assertEqual(len(window.active.mesh.faces), 6)
        window.redo()
        self.assertEqual(len(window.active.mesh.faces), 10)
        window.undo()
        window.set_mode("Sculpt")
        QTest.mouseClick(view, left, pos=p)
        self.assertTrue(any(v[2] > .5 for v in window.active.mesh.vertices))
        self.assertGreaterEqual(len(window.active.mesh.faces), 512)
        window.undo()
        self.assertEqual(window.active.mesh, primitive("Cube"))
        QTest.mousePress(view, left, pos=p)
        QTest.keyClick(view, Qt.Key.Key_Escape)
        QTest.mouseRelease(view, left, pos=p)
        self.assertEqual(window.active.mesh, primitive("Cube"))

    def test_vertex_drag_and_physics_preview(self):
        w = self.editor
        w.set_mode("Vertex")
        view = w.view
        self.app.processEvents()
        x, y, *_ = view.screen[0][4]
        start = QPoint(round(x), round(y))
        end = start + QPoint(27, 0)
        QTest.mousePress(view, Qt.MouseButton.LeftButton, pos=start)
        QTest.mouseMove(view, end)
        QTest.mouseRelease(view, Qt.MouseButton.LeftButton, pos=end)
        self.assertGreater(w.active.mesh.vertices[4][0], -.5)
        w.undo()
        w.set_mode("Object")
        w.update_object(position=(0., 2., 0.))
        w.physics.setCurrentIndex(2)
        w.apply_physics()
        w.run_physics()
        w.physics_step()
        self.assertLess(w.active.position[1], 2)
        w.reset_physics()
        self.assertEqual(w.active.position[1], 2)
        w.run_physics()
        for _ in range(90):
            w.physics_step()
        w.keep_pose()
        self.assertAlmostEqual(w.active.position[1], .5)
        w.undo()
        self.assertEqual(w.active.position[1], 2)

    def test_open_and_save_callbacks(self):
        w = self.editor
        paths = []
        w.on_project_saved = paths.append
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)/"Studio.netvistamodel"
            w.duplicate()
            w.join()
            self.assertEqual(len(w.active.mesh.faces), 12)
            with patch.object(QFileDialog, "getSaveFileName", return_value=(str(path), "")):
                self.assertTrue(w.save_project())
            self.assertEqual(paths, [path])
            w.new_project()
            self.assertTrue(w.open_project(path))
            self.assertFalse(w.dirty)
            self.assertEqual(len(w.active.mesh.faces), 12)
            with self.assertRaises(OSError):
                w.open_project(path.with_suffix(".missing"))
            self.assertEqual(len(w.active.mesh.faces), 12)


if __name__ == "__main__":
    unittest.main()
