from __future__ import annotations

import json
import os
from pathlib import Path
import struct
import sys
import tempfile
import unittest
from unittest.mock import patch

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from PIL import Image
from PySide6.QtCore import QPoint, QPointF, QRectF, Qt
from PySide6.QtGui import QColor, QPainterPath
from PySide6.QtTest import QTest
from PySide6.QtWidgets import QApplication

from netvista.photo_brushes import import_brushes, save_brush
from netvista.photo_document import Layer, PhotoDocument, raster
from netvista.photo_editor import PhotoEditorWindow


class PhotoFiles(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.path = Path(folder.name) / "test.netvistaphoto"

    def test_shared_v2_schema_masks_unknown_fields_and_invalid_files(self):
        doc = PhotoDocument(20, 12, 300, Qt.transparent)
        doc.insert(Layer("Top", raster(doc.size, Qt.red), mask=raster(doc.size, Qt.white)))
        doc.active.mask.setPixelColor(1, 2, Qt.black)
        doc.save(self.path)
        project = json.loads(self.path.read_bytes())
        self.assertEqual(project["format"], "NetVista Photo Project")
        self.assertEqual(project["version"], 2)
        top = project["layers"][0]
        self.assertIn("maskPNG", top["extras"])
        self.assertIn("mirrored", top["adjustments"])
        self.assertEqual(top["id"], project["selectedLayerID"])
        top["futureField"] = {"precision": 3}
        top["sourcePath"] = "/missing/source/image.png"
        self.path.write_text(json.dumps(project), encoding="utf8")
        restored = PhotoDocument.load(self.path)
        self.assertEqual(restored.render(), doc.render())
        self.assertEqual(restored.render().pixelColor(1, 2).alpha(), 0)
        restored.save(self.path)
        self.assertEqual(json.loads(self.path.read_bytes())["layers"][0]["futureField"]["precision"], 3)
        for key, value in (("scale", 0), ("opacity", -1), ("pixels", None),
                           ("id", project["layers"][1]["id"]), ("pixels", "!!!")):
            with self.subTest(key=key):
                item = {**project, "layers": [{**top, key: value}, project["layers"][1]]}
                self.path.write_text(json.dumps(item), encoding="utf8")
                with self.assertRaises(ValueError):
                    PhotoDocument.load(self.path)

    def test_export_transparency_white_matte_and_resolution(self):
        doc = PhotoDocument(20, 12, 300, Qt.transparent)
        for suffix, expected in ((".png", (0, 0, 0, 0)), (".jpg", (255, 255, 255))):
            out = self.path.with_suffix(suffix)
            doc.export(out)
            with Image.open(out) as exported:
                self.assertEqual(exported.size, (20, 12))
                self.assertEqual(exported.getpixel((10, 6)), expected)
                self.assertAlmostEqual(exported.info["dpi"][0], 300, delta=1)

    def test_adobe_sampled_tips_raw_packbits_and_netvista_roundtrip(self):
        abr = self.path.with_suffix(".abr")
        for compression in (0, 1):
            pixels = b"\x00\xff" if not compression else b"\x00\x03\x01\x00\xff"
            sample = struct.pack(">iiiiHB", 0, 0, 1, 2, 8, compression) + pixels
            record = bytes(11) + sample
            section = struct.pack(">I", len(record)) + record + bytes(-len(record) % 4)
            abr.write_bytes(struct.pack(">HH8sI", 6, 1, b"8BIMsamp", len(section)) + section)
            tip = import_brushes(abr)[0][1]
            self.assertEqual(tip.tobytes(), b"\x00\xff")
            path = abr.with_suffix(".netvistabrush")
            save_brush(path, "Tip", tip, 100, 32)
            self.assertEqual(import_brushes(path)[0][1].tobytes(), tip.tobytes())
        abr.write_bytes(abr.read_bytes()[:-1])
        with self.assertRaises(ValueError):
            import_brushes(abr)

    def test_apple_y_axis_and_history_isolation(self):
        doc = PhotoDocument(8, 8, background=Qt.transparent)
        layer = Layer("Chip", raster(doc.size, Qt.transparent))
        layer.image.setPixelColor(3, 3, Qt.red)
        doc.insert(layer)
        doc.checkpoint()
        layer.y = 2
        self.assertEqual(doc.render().pixelColor(3, 1), QColor(Qt.red))
        layer.image.setPixelColor(3, 3, Qt.blue)
        doc.history()
        self.assertEqual(doc.render().pixelColor(3, 3), QColor(Qt.red))
        doc.history(True)
        self.assertEqual(doc.render().pixelColor(3, 1), QColor(Qt.blue))


class PhotoWorkspace(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.app = QApplication.instance() or QApplication([])

    def setUp(self):
        self.window = PhotoEditorWindow()
        self.window.install_document(PhotoDocument(100, 100))
        self.window.resize(960, 640)
        self.window.show()
        self.app.processEvents()
        self.window.set_colour(QColor(Qt.red))
        self.window.diameter.setValue(14)
        self.addCleanup(self.cleanup)

    def cleanup(self):
        self.window.doc.saved = self.window.doc.revision
        self.window.close()
        self.window.deleteLater()
        self.app.processEvents()

    def click(self, x, y, tool="Brush", modifier=Qt.NoModifier):
        self.window.select_tool(tool)
        canvas = self.window.canvas
        QTest.mouseClick(canvas, Qt.LeftButton, modifier, canvas.view().map(QPoint(x, y)))

    def test_layers_masks_locks_blend_adjustment_and_undo(self):
        w = self.window
        w.add_layer()
        self.click(50, 50)
        self.assertEqual(w.doc.render().pixelColor(50, 50), QColor(Qt.red))
        w.undo()
        self.assertEqual(w.doc.render().pixelColor(50, 50), QColor(Qt.white))
        w.redo()
        w.add_mask()
        w.invert_mask()
        self.assertEqual(w.doc.render().pixelColor(50, 50), QColor(Qt.white))
        w.remove_mask()
        w.lock.setChecked(True)
        self.click(50, 50, "Eraser")
        self.assertEqual(w.doc.render().pixelColor(50, 50), QColor(Qt.red))
        w.lock.setChecked(False)
        w.blend.setCurrentText("Screen")
        self.assertEqual(w.doc.render().pixelColor(50, 50), QColor(Qt.white))
        w.blend.setCurrentText("Normal")
        w.add_layer("Adjustment")
        w.controls["saturation"][0].setValue(0)
        pixel = w.doc.render().pixelColor(50, 50)
        self.assertEqual(pixel.red(), pixel.blue())
        w.layer_list.item(0).setCheckState(Qt.Unchecked)
        self.assertEqual(w.doc.render().pixelColor(50, 50), QColor(Qt.red))

    def test_wand_clone_eraser_fill_and_crop(self):
        w = self.window
        w.add_layer()
        self.click(50, 50)
        self.click(50, 50, "Clone", Qt.AltModifier)
        self.click(20, 20, "Clone")
        self.assertEqual(w.doc.render().pixelColor(20, 20), QColor(Qt.red))
        self.click(50, 50, "Wand")
        self.assertTrue(w.canvas.selection.contains(QPointF(50, 50)))
        self.assertFalse(w.canvas.selection.contains(QPointF(20, 20)))
        self.click(20, 20, "Eraser")
        self.assertEqual(w.doc.render().pixelColor(20, 20), QColor(Qt.red))
        w.deselect()
        self.click(20, 20, "Eraser")
        self.assertEqual(w.doc.render().pixelColor(20, 20), QColor(Qt.white))
        w.set_colour(QColor(Qt.green))
        self.click(50, 50, "Bucket")
        self.assertEqual(w.doc.render().pixelColor(50, 50), QColor(Qt.green))
        w.canvas.selection = QPainterPath()
        w.canvas.selection.addRect(QRectF(45, 40, 20, 30))
        w.crop()
        self.assertEqual(w.doc.render().pixelColor(5, 10), QColor(Qt.green))
        w.undo()
        self.assertEqual(w.doc.size.width(), 100)

    def test_group_reorder_duplicate_and_persistence(self):
        w = self.window
        w.add_layer("Folder")
        w.add_layer()
        self.click(50, 50)
        w.layer_list.setCurrentRow(0)
        w.duplicate()
        self.assertEqual(len(w.doc.layers), 5)
        self.assertEqual(w.doc.layers[1].parent, w.doc.active.uid)
        w.delete_layer()
        w.move(1)
        self.assertEqual(w.doc.render().pixelColor(50, 50), QColor(Qt.white))
        w.move(-1)
        paths = []
        w.on_project_saved = paths.append
        with tempfile.TemporaryDirectory() as folder:
            w.path = Path(folder) / "layered.netvistaphoto"
            w.save()
            self.assertEqual(paths, [w.path])
            self.assertTrue(w.open_project(w.path))
            self.assertEqual(w.doc.render().pixelColor(50, 50), QColor(Qt.red))
            w.add_layer()
            with patch.object(w, "can_replace", return_value=False):
                self.assertFalse(w.open_project(w.path))
            self.assertEqual(len(w.doc.layers), 4)

    def test_drag_is_one_step_and_image_export_matches_preview(self):
        w = self.window
        canvas = w.canvas
        point = lambda x: canvas.view().map(QPoint(x, 50))
        QTest.mousePress(canvas, Qt.LeftButton, Qt.NoModifier, point(10))
        for x in range(15, 80, 5):
            QTest.mouseMove(canvas, point(x))
        QTest.mouseRelease(canvas, Qt.LeftButton, Qt.NoModifier, point(80))
        self.assertEqual(len(w.doc.undo_stack), 1)
        self.assertEqual(w.doc.render().pixelColor(45, 50), QColor(Qt.red))
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "preview.png"
            w.doc.export(path)
            with Image.open(path) as im:
                self.assertEqual(im.getpixel((45, 50)), canvas.image().pixelColor(45, 50).getRgb())
        w.undo()
        self.assertEqual(canvas.image().pixelColor(45, 50), QColor(Qt.white))


if __name__ == "__main__":
    unittest.main()
