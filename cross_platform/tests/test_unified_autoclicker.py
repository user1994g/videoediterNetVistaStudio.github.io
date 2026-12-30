"""Unified Studio integration contracts; no Qt, OS hooks or real input needed."""
from __future__ import annotations

import ast
from pathlib import Path
import sys
import types
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[2]
PORTABLE = ROOT / "cross_platform"
sys.path.insert(0, str(PORTABLE))


def portable_method(name):
    source = (PORTABLE / "netvista/main_window.py").read_text()
    tree = ast.parse(source)
    window = next(node for node in tree.body if isinstance(node, ast.ClassDef) and node.name == "MainWindow")
    method = next(node for node in window.body if isinstance(node, ast.FunctionDef) and node.name == name)
    method.returns = None
    for argument in method.args.args:
        argument.annotation = None
    module = ast.Module(body=[method], type_ignores=[])
    return compile(ast.fix_missing_locations(module), "<isolated Studio method>", "exec")


class UnifiedAutoClickerTests(unittest.TestCase):
    def test_portable_home_opens_one_owned_in_process_window(self):
        created = []
        class FakeWindow:
            def __init__(self, parent):
                self.parent, self.shown = parent, 0
                created.append(self)
            def show(self): self.shown += 1
            def raise_(self): pass
            def activateWindow(self): pass
        namespace = {"__name__":"netvista.main_window", "__package__":"netvista"}
        exec(portable_method("show_autoclicker"), namespace)
        studio = types.SimpleNamespace(autoclicker_window=None, return_from_autoclicker=lambda:None)
        fake_module = types.ModuleType("netvista.autoclicker_ui")
        fake_module.AutoClickerWindow = FakeWindow
        with patch.dict(sys.modules, {"netvista.autoclicker_ui": fake_module}):
            namespace["show_autoclicker"](studio)
            namespace["show_autoclicker"](studio)
        self.assertEqual(len(created), 1)
        self.assertIs(created[0].parent, studio)
        self.assertIs(studio.autoclicker_window, created[0])
        self.assertEqual(created[0].shown, 2)
        self.assertIs(studio.autoclicker_window.on_show_home, studio.return_from_autoclicker)

    def test_portable_home_route_restores_the_existing_studio(self):
        events = []
        namespace = {}
        exec(portable_method("return_from_autoclicker"), namespace)
        studio = types.SimpleNamespace(**{name:(lambda name=name:events.append(name)) for name in ("show_home", "show", "raise_", "activateWindow")})
        namespace["return_from_autoclicker"](studio)
        self.assertEqual(events, ["show_home", "show", "raise_", "activateWindow"])

    def test_portable_close_never_opens_modal_before_input_stops(self):
        events = []
        namespace = {"QMessageBox": types.SimpleNamespace(question=lambda *a, **k: self.fail("Unsafe modal before shutdown"))}
        exec(portable_method("closeEvent"), namespace)
        utility = types.SimpleNamespace(shutdown=lambda: events.append("shutdown") or False)
        studio = types.SimpleNamespace(autoclicker_window=utility, project_dirty=True, status=lambda message: events.append("status"))
        event = types.SimpleNamespace(ignore=lambda:events.append("ignore"), accept=lambda:self.fail("Must not close with active input"))
        namespace["closeEvent"](studio, event)
        self.assertEqual(events, ["shutdown", "status", "ignore"])

    def test_normal_packaging_has_only_studio_entry_points(self):
        mac = (ROOT / "build_app.sh").read_text()
        self.assertIn("AutoClicker.swift", mac)
        self.assertIn("NetVistaStudio.swift", mac)
        self.assertNotIn("AutoClickerMain.swift", mac)
        for filename in ("build_linux.sh", "build_windows.ps1"):
            script = (PORTABLE / filename).read_text()
            self.assertIn("app.py", script)
            self.assertNotIn("autoclicker.py", script)
        entry = (PORTABLE / "app.py").read_text()
        self.assertIn("MainWindow", entry)
        self.assertNotIn("AutoClickerWindow()", entry)

    def test_mac_home_and_menu_route_to_retained_controller(self):
        home = (ROOT / "StudioHome.swift").read_text()
        app = (ROOT / "NetVistaStudio.swift").read_text()
        self.assertIn('button("Auto Clicker"', home)
        self.assertIn("onOpenAutoClicker?()", home)
        self.assertIn("welcome.onOpenAutoClicker", app)
        self.assertIn('studioMenu.addItem(withTitle:"Auto Clicker"', app)
        method = app.split("@objc private func showAutoClicker()", 1)[1].split("@objc private func chooseGameType()", 1)[0]
        self.assertIn("if let window = autoClickerWindow", method)
        self.assertIn("AutoClickerViewController()", method)
        self.assertIn("controller.onShowStudioHome", method)
        self.assertNotIn("Process()", method)
        self.assertNotIn("NSWorkspace", method)

    def test_mac_quit_stops_input_before_any_confirmation(self):
        app = (ROOT / "NetVistaStudio.swift").read_text()
        quit_method = app.split("func applicationShouldTerminate(_ sender: NSApplication)", 1)[1].split("func applicationShouldTerminateAfterLastWindowClosed", 1)[0]
        stop = quit_method.index("autoClicker?.cancelRun()")
        self.assertLess(stop, quit_method.index("updater.mayQuit()"))
        self.assertLess(stop, quit_method.index("game.confirmClose()"))
        self.assertLess(stop, quit_method.index("model.confirmClose()"))


if __name__ == "__main__": unittest.main()
