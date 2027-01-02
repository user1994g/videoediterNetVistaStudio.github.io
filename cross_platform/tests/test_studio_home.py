"""Cross-workspace routing and Steam integration without touching the user's games."""
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from PySide6.QtCore import QSettings
from PySide6.QtWidgets import QApplication

from netvista.game_runner import GameRunnerWindow, installed_games, steam_url
from netvista.main_window import MainWindow
from netvista.model import Project


class StudioTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.app = QApplication.instance() or QApplication([])
        cls.app.setStyle("Fusion")

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        settings = QSettings(str(self.root / "home.ini"), QSettings.Format.IniFormat)
        for mock in (patch("netvista.studio_home.QSettings", return_value=settings),
                     patch("netvista.game_runner.GameRunnerWindow.reload"),
                     patch.dict(os.environ, {"XDG_DATA_HOME": folder.name, "APPDATA": folder.name})):
            mock.start()
            self.addCleanup(mock.stop)

    def studio(self):
        window = MainWindow()
        self.addCleanup(window.close)
        window.show()
        self.app.processEvents()
        return window

    def test_all_six_cards_open_real_workspaces(self):
        window = self.studio()
        cards = window.home.cards
        self.assertEqual(set(cards), {"photo", "video", "game", "runner", "model", "clicker"})
        window.resize(960, 640)
        self.app.processEvents()
        self.assertEqual(window.home.scroll.horizontalScrollBar().maximum(), 0)
        for key in ("video", "game", "photo", "model"):
            self.assertFalse(cards[key].art.isNull())
        cards["video"].click()
        self.assertTrue(window.editor_root.isVisible())
        window.show_home()
        for key, caption in (("photo", "Photo"), ("game", "Game Maker"), ("runner", "Game Runner"), ("model", "3D Editor")):
            with self.subTest(workspace=key):
                cards[key].click()
                editor = window.workspaces[key]
                self.assertTrue(editor.isWindow() and editor.isVisible())
                self.assertIn(caption, editor.windowTitle())
                editor.on_show_home()
                self.assertTrue(window.home.isVisible())
                self.assertIs(editor, window.launch_workspace(key))
        cards["clicker"].click()
        self.assertTrue(window.autoclicker_window.isVisible())

    def test_history_routes_without_replacing_open_video(self):
        window = self.studio()
        project = Project(title="Primary timeline")
        video = project.save(self.root / "primary.netvistastudio")
        window.open_studio_path(str(video))
        self.assertEqual(window.project.title, project.title)
        window.show_home()
        game = self.root / "other.netvistagame"
        game.touch()
        with patch.object(window, "launch_workspace") as launch:
            window.open_studio_path(str(game))
            launch.assert_called_once_with("game", game)
        window.home.remember(game)
        window.home.remember(video)
        self.assertEqual(window.home.recent.count(), 2)
        window.home.filters.button(3).click()
        self.assertEqual(window.home.recent.count(), 1)
        window.home.query.setText("not-in-list")
        self.assertEqual(window.home.recent.count(), 0)
        self.assertEqual(window.project.title, project.title)
        window.home.clear_recent()
        self.assertTrue(game.exists() and video.exists())

    def test_cancel_editor_close_keeps_studio_open(self):
        window = self.studio()
        editor = window.launch_workspace("runner")
        with patch.object(editor, "close", return_value=False):
            self.assertFalse(window.close())
            self.assertTrue(window.isVisible())
            self.assertFalse(window._closing)

    def test_steam_is_the_only_login_and_launch_handler(self):
        window = GameRunnerWindow(scan=False)
        self.addCleanup(window.close)
        window.populate([("10", "First game"), ("20", "Second game")])
        window.search.setText("second")
        self.assertEqual(window.games.count(), 1)
        with patch("netvista.game_runner.QDesktopServices.openUrl", return_value=True) as launch:
            window.play.click()
            self.assertEqual(launch.call_args.args[0].toString(), "steam://rungameid/20")
            window.send("install", "10")
            self.assertEqual(launch.call_args.args[0].toString(), "steam://install/10")
            window.send("library")
            self.assertEqual(launch.call_args.args[0].toString(), "steam://open/games")
            window.send("install", "10/anything")
            self.assertEqual(launch.call_count, 3)
        for value in ("0", "001", "4294967296", "-1", "10?anything", "٠١", "10\n"):
            with self.assertRaises(ValueError):
                steam_url("rungameid", value)

    def test_steam_install_metadata_in_multiple_libraries(self):
        steam = self.root / "Main"
        extra = self.root / "Games library"
        for folder in (steam, extra):
            (folder / "steamapps").mkdir(parents=True)
        path = str(extra).replace("\\", "\\\\")
        (steam / "steamapps/libraryfolders.vdf").write_text(
            f'"libraryfolders"\n{{\n"1"\n{{\n"path" "{path}"\n}}\n}}', encoding="utf-8")
        def manifest(base, name, number, flags, actual=None):
            (base / "steamapps" / f"appmanifest_{number}.acf").write_text(
                f'"AppState"\n{{\n"appid" "{actual or number}"\n"name" "{name}"\n"StateFlags" "{flags}"\n}}',
                encoding="utf-8")
        manifest(steam, "Bravo", 10, 4)
        manifest(extra, "Alpha", 20, 6)
        manifest(extra, "Shared", 228980, 4)
        manifest(extra, "Uninstalled", 30, 2)
        manifest(extra, "Mismatch", 40, 4, 41)
        self.assertEqual(installed_games([steam, steam]), [("20", "Alpha"), ("10", "Bravo")])
