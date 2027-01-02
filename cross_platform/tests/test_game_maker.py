"""Native Game Maker contracts: home, scene editing, Play, document interchange, export."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

os.environ.setdefault("QT_QPA_PLATFORM","offscreen")
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))

from PySide6.QtCore import Qt
from PySide6.QtGui import QImage
from PySide6.QtTest import QTest
from PySide6.QtWidgets import QApplication, QFileDialog

from netvista.game_maker import GameMakerWindow
from netvista.game_maker_core import (action, entity, export_game, insert_asset, mesh_data, new_project, read_project,
                                     rule, template, uid, validate, write_project)
from netvista.game_maker_logic import NodeDialog, RuleDialog
from netvista.game_maker_native import TEMPLATE
from netvista.game_maker_starter import adventure


class GameDataTests(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.folder = Path(tmp.name)

    def test_two_levels_mac_format_round_trip_and_rules(self):
        for dimension in ("2D","3D"):
            doc = new_project(dimension)
            adventure(doc)
            path = self.folder/"game.netvistagame"
            write_project(doc,path)
            opened = read_project(path)
            self.assertEqual(opened,doc)
            self.assertIs(opened["objects"],opened["scenes"][0]["objects"])
            run = template("engine").GameRuntime(opened)
            hero = run.objects[0]
            run.step({"d"},.05)
            self.assertGreater(hero["x"],-7)
            if dimension=="3D":
                self.assertEqual(run.animations[hero["id"]],"walk")
            for obj in run.objects:
                if obj["kind"]=="coin" or obj["name"]=="Gate":
                    for k in "xyz":
                        hero[k] = obj[k]
                    run.step(set(),.02)
            self.assertEqual(run.score,3)
            self.assertTrue(run.consumeSceneRequest())
            self.assertEqual(run.activeSceneID,doc["scenes"][1]["id"])
            self.assertEqual(run.score,3)
            self.assertEqual(doc["objects"][0]["x"],-7)

    def test_malformed_documents_and_timer_are_rejected(self):
        doc = new_project()
        doc["objects"].append(entity("block","Wall",rules=[rule("timer",action("hide"),interval=0)]))
        with self.assertRaises(ValueError):
            validate(doc)
        for payload in ("{}", "[]", '{"format":"netvista-game","version":8}'):
            path = self.folder/"bad.netvistagame"
            path.write_text(payload)
            with self.assertRaises(ValueError):
                read_project(path)

    def test_exports_preserve_assets_and_rigs_without_extracting_user_paths(self):
        doc = new_project("3D")
        adventure(doc)
        key = insert_asset(doc,"art.png",b"art")
        doc["objects"].append(entity("sprite","Banner",imageID=key))
        for target,entry in (("Python","game.py"),("Three.js","main.js")):
            folder = self.folder/target
            export_game(doc,target,folder)
            game = json.loads((folder/"game.json").read_bytes())
            self.assertIn(doc["objects"][0]["id"],game["skinBindings"])
            self.assertTrue((folder/entry).is_file())
            self.assertEqual((folder/"assets"/(key+".png")).read_bytes(),b"art")
            with self.assertRaises(FileExistsError):
                export_game(doc,target,folder)
        doc["assets"][-1]["path"] = "../sneak.png"
        with self.assertRaises(ValueError):
            export_game(doc,"Python",self.folder/"invalid")
        self.assertFalse((self.folder/"sneak.png").exists())

    def test_cpp_source_is_inert_and_compiles_with_local_toolchain(self):
        doc = new_project("3D")
        adventure(doc)
        key = uid()
        doc["scripts"] = [dict(id=key,name="Spin",source=TEMPLATE)]
        doc["objects"][0].update(name='Actor "4" – Δ', scriptID=key)
        with self.assertRaises(ValueError):
            export_game(doc,"Python",self.folder/"python")
        target = self.folder/"cpp"
        with patch("subprocess.Popen",side_effect=AssertionError("Game export must not execute scripts")):
            export_game(doc,"C++",target)
        self.assertEqual((target/"scripts/script_0.cpp").read_text(),TEMPLATE)
        self.assertTrue((target/"licenses/raylib-LICENSE.txt").exists())
        # Prefer MinGW on Windows: the runner's standalone Clang can be older
        # than the minimum version required by its installed Visual Studio STL.
        compiler = shutil.which("g++") or shutil.which("clang++")
        if compiler:
            # Syntax check only the above local test fixture. Never build an opened project.
            subprocess.run([compiler,"-std=c++17","-fsyntax-only","-I.","project_data.cpp",
                            "scripts/wrapper_0.cpp","scripts/wrapper_callbacks.cpp","state_check.cpp"],
                           cwd=target,timeout=45,check=True)

    def test_obj_normalisation_and_bad_references(self):
        doc = new_project("3D")
        insert_asset(doc,"quad.obj",b"v 0 0 0\nv 2 0 0\nv 2 2 0\nv 0 2 0\nf -4 -3 -2 -1\n")
        mesh = mesh_data(doc["assets"][0])
        self.assertEqual(len(mesh["positions"]),18)
        self.assertEqual(max(mesh["positions"]),.5)
        insert_asset(doc,"bad.obj",b"f 1 2 3\n")
        with self.assertRaises(ValueError):
            mesh_data(doc["assets"][1])


class GameWorkspaceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.app = QApplication.instance() or QApplication([])

    def setUp(self):
        self.window = GameMakerWindow()
        self.window.resize(960,640)
        self.window.show()
        self.app.processEvents()

    def tearDown(self):
        self.window.saved = self.window.project
        self.window.close()
        self.app.processEvents()

    def test_play_controls_editor_history_and_save(self):
        w = self.window
        self.assertEqual(w.project["objects"],[])
        w.add("player")
        w.add("coin")
        w.duplicate()
        self.assertEqual(w.objects.count(),3)
        w.history(-1)
        self.assertEqual(w.objects.count(),2)
        w.history(1)
        w.remove()
        w.toggle_play()
        self.assertTrue(w.view.runtime)
        QTest.keyPress(w.view,Qt.Key.Key_D)
        self.assertIn("d", w.view.keys)
        # Keyboard and timer callbacks can share a clock tick on Windows.
        with patch("netvista.game_maker_stage.monotonic", return_value=w.view.last + 1/60):
            w.view.tick()
        self.assertGreater(w.view.runtime.objects[0]["x"],0)
        QTest.keyRelease(w.view,Qt.Key.Key_D)
        QTest.keyClick(w.view,Qt.Key.Key_Escape)
        self.assertIsNone(w.view.runtime)
        self.assertEqual(w.project["objects"][0]["x"],0)
        with TemporaryDirectory() as folder:
            path = Path(folder)/"Game.netvistagame"
            saved = []
            w.on_project_saved = saved.append
            with patch.object(QFileDialog,"getSaveFileName",return_value=(str(path),"")):
                self.assertTrue(w.save())
            self.assertEqual(saved,[path])
            w.create("3D")
            self.assertTrue(w.open_project(path))
            self.assertEqual(w.objects.count(),2)
            self.assertEqual(w.project["dimension"],"2D")

    def test_3d_animated_view_and_switch_level(self):
        w = self.window
        w.create("3D",True)
        self.app.processEvents()
        self.assertIn(0,w.view.bounds)
        self.assertIn(w.current["id"], w.view.skins)
        w.levels.setCurrentIndex(1)
        w.fields["x"].setValue(2)
        w.levels.setCurrentIndex(0)
        self.assertEqual(w.current["x"],-7)
        w.levels.setCurrentIndex(1)
        self.assertEqual(w.current["x"],2)
        w.toggle_play()
        QTest.keyPress(w.view,Qt.Key.Key_W)
        self.assertIn("w", w.view.keys)
        with patch("netvista.game_maker_stage.monotonic", return_value=w.view.last + 1/60):
            w.view.tick()
        w.view.repaint()
        self.assertLess(w.view.runtime.objects[0]["z"],0)
        w.toggle_play()
        self.assertEqual(w.current["z"],0)

    def test_native_asset_import_and_graph_authoring(self):
        w = self.window
        with TemporaryDirectory() as folder:
            image = QImage(10,10,QImage.Format.Format_RGB32)
            image.fill(Qt.GlobalColor.yellow)
            path = Path(folder)/"test.png"
            self.assertTrue(image.save(str(path)))
            w.add_file(path)
            self.assertTrue(w.current.get("imageID"))
            editor = RuleDialog(w.current,w.project,None,w)
            def accept(box):
                box.kind.setCurrentIndex(box.kind.findData("score"))
                box.value.setValue(7)
                box.accept()
                return True
            with patch.object(NodeDialog,"exec",accept):
                editor.add()
            editor.accept()
            w.current["rules"].append(editor.r)
            validate(w.project)
            w.toggle_play()
            self.assertEqual(w.view.runtime.score,7)
            w.toggle_play()
