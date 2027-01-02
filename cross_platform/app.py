from __future__ import annotations

import sys
import tempfile
from pathlib import Path

from PySide6.QtCore import QCoreApplication, QTimer, Qt
from PySide6.QtGui import QIcon
from PySide6.QtWidgets import QApplication

from netvista import __version__
from netvista.main_window import MainWindow


def resource_path(name: str) -> Path:
    """Return a development or PyInstaller-bundled asset path."""
    bundle_root = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parent))
    return bundle_root / "assets" / name


def smoke_test(window: MainWindow) -> int:
    """Exercise the actual frozen windows and game runtimes, without user content."""
    from netvista.game_maker_core import export_game, new_project, template
    from netvista.game_maker_starter import adventure
    from netvista.photo_document import PhotoDocument

    for key in ("photo", "game", "model", "runner"):
        panel = window.launch_workspace(key, scan_games=False)
        if not panel.isWindow() or not panel.isVisible() or not panel.close():
            return 3
    window.show_autoclicker()
    if not window.autoclicker_window.isVisible() or not window.autoclicker_window.close():
        return 4
    with tempfile.TemporaryDirectory(prefix="studio-check-") as folder:
        root = Path(folder)
        for mode in ("2D", "3D"):
            project = new_project(mode)
            adventure(project)
            runtime = template("engine").GameRuntime(project)
            start = runtime.objects[0]["x"]
            runtime.step({"d"}, 0.05)
            if runtime.objects[0]["x"] <= start:
                return 5
        template("animation")
        for fmt, dest in (("Three.js", "web"), ("Python", "python"), ("C++", "native")):
            export_game(project, fmt, root / dest)
        PhotoDocument(16, 16).export(root / "photo.png")
    window.show_page("Export")
    window.resolution_combo.setCurrentText("16K Ultra HD")
    return 0 if (window.width_spin.value(), window.height_spin.value()) == (15360, 8640) else 2


def main() -> int:
    QCoreApplication.setOrganizationName("NetVista Studio")
    QCoreApplication.setApplicationName("NetVista Studio")
    QCoreApplication.setApplicationVersion(__version__)
    QApplication.setHighDpiScaleFactorRoundingPolicy(Qt.HighDpiScaleFactorRoundingPolicy.PassThrough)
    app = QApplication(sys.argv)
    app.setStyle("Fusion")
    app.setWindowIcon(QIcon(str(resource_path("NetVistaStudio.png"))))
    window = MainWindow()
    window.show()
    if "--smoke-test" in sys.argv:
        # Packaging jobs use this to prove the frozen executable can construct
        # the complete UI and enter its event loop on the target OS.
        result = smoke_test(window)
        if result:
            return result
        QTimer.singleShot(250, app.quit)
    else:
        from netvista.account_ui import AccountController
        window.account_controller = AccountController(window)
        app.aboutToQuit.connect(window.account_controller.stop)
        QTimer.singleShot(0, window.account_controller.start)
    return app.exec()


if __name__ == "__main__":
    raise SystemExit(main())
