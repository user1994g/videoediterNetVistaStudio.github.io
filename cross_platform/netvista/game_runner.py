"""Native Steam handoff: no credentials, web login, command lines or Wine on Windows."""
from __future__ import annotations

import os
import re
import sys
from itertools import islice
from pathlib import Path

from PySide6.QtCore import QObject, QRunnable, QSettings, QThreadPool, QUrl, Qt, Signal
from PySide6.QtGui import QDesktopServices
from PySide6.QtWidgets import (QFileDialog, QHBoxLayout, QLabel, QLineEdit, QListWidget,
                               QListWidgetItem, QMainWindow, QMessageBox, QPushButton,
                               QVBoxLayout, QWidget)

from .theme import build_app_style


def steam_url(action: str, game_id: str = "") -> QUrl:
    if action == "library":
        return QUrl("steam://open/games")
    if action not in {"install", "rungameid"} or not re.fullmatch("[1-9][0-9]{0,9}", game_id) or int(game_id) > 4294967295:
        raise ValueError("Enter a valid numeric Steam App ID.")
    return QUrl(f"steam://{action}/{game_id}")


def local_absolute(path: Path) -> bool:
    if not path.is_absolute() or str(path).startswith(("//", "\\\\")):
        return False
    if sys.platform == "win32":
        return bool(re.fullmatch("[a-zA-Z]:", path.drive)) and ":" not in str(path)[2:]
    return True


def default_roots():
    if sys.platform == "win32":
        import winreg
        try:
            with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Valve\Steam") as key:
                directory, _ = winreg.QueryValueEx(key, "SteamPath")
                if isinstance(directory, str):
                    yield Path(directory)
        except OSError:
            pass
        for var in ("ProgramFiles(x86)", "ProgramFiles"):
            if os.environ.get(var):
                yield Path(os.environ[var]) / "Steam"
    elif sys.platform == "darwin":
        yield Path.home() / "Library/Application Support/Steam"
    else:
        for suffix in (".local/share/Steam", ".steam/steam", ".var/app/com.valvesoftware.Steam/data/Steam"):
            yield Path.home() / suffix


def _vdf(path):
    # Only installation metadata. No profiles, loginusers, config or cookies.
    try:
        if path.is_symlink() or not path.is_file() or path.stat().st_size > 2_097_152:
            return ""
        with path.open("rb") as stream:
            return stream.read(2_097_152).decode("utf-8-sig")
    except (OSError, UnicodeError):
        return ""


def _libraries(root):
    yield root / "steamapps"
    folders = _vdf(root / "steamapps/libraryfolders.vdf") or _vdf(root / "config/libraryfolders.vdf")
    for match in islice(re.finditer(r'(?im)^\s*"(?:path|[0-9]+)"[ \t]+"([^"\r\n\x00]{1,4096})"', folders), 4096):
        folder = Path(match[1].replace("\\\\", "\\"))
        if local_absolute(folder) and ".." not in folder.parts:
            yield folder / "steamapps"


def installed_games(roots):
    """Match GameRunnerRuntime.swift: only complete installs with matching IDs."""
    found, seen = {}, set()
    for root in roots:
        if not local_absolute(root):
            continue
        for folder in islice(_libraries(root), 128):
            if folder in seen:
                continue
            seen.add(folder)
            try:
                for path in islice(folder.glob("appmanifest_*.acf"), 10000):
                    match = re.fullmatch(r"appmanifest_([1-9][0-9]{0,9})\.acf", path.name)
                    if not match or int(match[1]) > 4294967295 or match[1] == "228980":
                        continue
                    fields = {}
                    for key, value in re.findall(r'(?im)^\s*"(appid|name|stateflags)"[ \t]+"([^"\r\n]{1,512})"', _vdf(path)):
                        fields.setdefault(key.lower(), value.strip())
                    flags, name = fields.get("stateflags", ""), fields.get("name", "")
                    if (fields.get("appid") == match[1] and re.fullmatch("[0-9]{1,10}", flags)
                            and int(flags) & 4 and name and name.isprintable()):
                        found[match[1]] = name[:160]
            except OSError:
                continue
    return sorted(found.items(), key=lambda pair: (pair[1].casefold(), pair[0]))


class _Signals(QObject):
    ready = Signal(list)


class _Scan(QRunnable):
    def __init__(self, directory):
        super().__init__()
        self.directory = directory
        self.signals = _Signals()

    def run(self):
        roots = [Path(self.directory)] if self.directory else default_roots()
        self.signals.ready.emit(installed_games(roots))


class GameRunnerWindow(QMainWindow):
    def __init__(self, parent=None, *, scan=True):
        super().__init__(parent, Qt.WindowType.Window)
        self.on_show_home = None
        self.settings = QSettings("NetVista Studio", "Game Runner")
        self.source = self.settings.value("SteamFolder", "", type=str)
        self.setWindowTitle("NetVista Studio — Game Runner")
        self.setStyleSheet(build_app_style())
        self.resize(970, 690)
        body = QWidget()
        self.setCentralWidget(body)
        layout = QVBoxLayout(body)
        layout.setContentsMargins(28, 22, 28, 22)
        layout.setSpacing(14)
        bar = QHBoxLayout()
        layout.addLayout(bar)
        heading = QLabel("Game Runner")
        heading.setStyleSheet("font-size:26px;font-weight:bold")
        bar.addWidget(heading, 1)
        self._button(bar, "Studio Home", self._home)
        note = QLabel("Sign in and manage your games in Steam. NetVista reads local install details only. "
                      "Steam checks your account and game licences when you play.")
        note.setWordWrap(True)
        layout.addWidget(note)
        choices = QHBoxLayout()
        layout.addLayout(choices)
        self._button(choices, "Open Steam library", lambda: self.send("library"), True)
        self._button(choices, "Get Steam", lambda: QDesktopServices.openUrl(QUrl("https://store.steampowered.com/about/")))
        choices.addStretch()
        if sys.platform == "win32":
            self._button(choices, "Open local .exe…", self.choose_game)
        self._button(choices, "Locate Steam folder…", self.choose_folder)
        self.reset = self._button(choices, "Use default", self.default_source)
        filters = QHBoxLayout()
        layout.addLayout(filters)
        self.search = QLineEdit(placeholderText="Search installed games by title or App ID")
        self.search.setClearButtonEnabled(True)
        self.search.textChanged.connect(self.filter)
        filters.addWidget(self.search, 1)
        self.refresh = self._button(filters, "Refresh", self.reload)
        self.games = QListWidget()
        self.games.itemActivated.connect(self.play_selected)
        layout.addWidget(self.games, 1)
        footer = QHBoxLayout()
        layout.addLayout(footer)
        self.app_id = QLineEdit(placeholderText="Steam App ID")
        self.app_id.setMaxLength(10)
        footer.addWidget(self.app_id)
        for action, caption in (("install", "Install by ID"), ("rungameid", "Play by ID")):
            self._button(footer, caption, lambda checked=False, cmd=action: self.send(cmd, self.app_id.text().strip()))
        footer.addStretch()
        self.play = self._button(footer, "Play selected", self.play_selected, True)
        self.play.setEnabled(False)
        self.games.currentRowChanged.connect(lambda row: self.play.setEnabled(row >= 0))
        self.status = QLabel("Select an installed game or open your Steam library.", objectName="status")
        self.status.setWordWrap(True)
        self.status.setTextFormat(Qt.TextFormat.PlainText)
        layout.addWidget(self.status)
        self.entries = []
        self.reset.setVisible(bool(self.source))
        if scan:
            self.reload()

    @staticmethod
    def _button(row, text, callback, primary=False):
        button = QPushButton(text)
        if primary:
            button.setObjectName("primary")
        button.clicked.connect(callback)
        row.addWidget(button)
        return button

    def _home(self):
        if self.on_show_home:
            self.on_show_home()
            self.hide()

    def reload(self):
        if not self.refresh.isEnabled():
            return
        self.refresh.setEnabled(False)
        self.reset.setVisible(bool(self.source))
        self.status.setText("Reading installed games…")
        self.scan = _Scan(self.source)
        self.scan.signals.ready.connect(self.populate)
        QThreadPool.globalInstance().start(self.scan)

    def populate(self, games):
        self.refresh.setEnabled(True)
        if hasattr(self, "scan") and self.source != self.scan.directory:
            self.reload()
            return
        self.entries = games
        self.filter()

    def filter(self):
        query = self.search.text().strip().casefold()
        self.games.clear()
        for app_id, name in self.entries:
            if query in name.casefold() or query in app_id:
                item = QListWidgetItem(f"{name}     ·     {app_id}")
                item.setData(Qt.ItemDataRole.UserRole, app_id)
                self.games.addItem(item)
        if self.games.count():
            self.games.setCurrentRow(0)
        self.status.setText(f"{self.games.count()} of {len(self.entries)} installed titles. Open Steam for your full library."
                            if self.entries else "No installed titles found. Open Steam or choose a Steam folder containing steamapps.")

    def choose_folder(self):
        directory = QFileDialog.getExistingDirectory(self, "Steam or SteamLibrary folder")
        if not directory:
            return
        if not local_absolute(Path(directory)) or not (Path(directory) / "steamapps").is_dir():
            self.status.setText("Select a local folder containing steamapps.")
            return
        self.source = directory
        self.settings.setValue("SteamFolder", directory)
        self.reload()

    def default_source(self):
        self.source = ""
        self.settings.remove("SteamFolder")
        self.reload()

    def play_selected(self):
        item = self.games.currentItem()
        if item is not None:
            self.send("rungameid", item.data(Qt.ItemDataRole.UserRole))

    def send(self, action, app_id=""):
        try:
            launched = QDesktopServices.openUrl(steam_url(action, app_id))
            self.status.setText("Sent to Steam. Check the Steam window to continue." if launched
                                else "Couldn’t open Steam. Install it or check the Steam link handler.")
        except ValueError as error:
            self.status.setText(str(error))

    def choose_game(self):
        filename, _ = QFileDialog.getOpenFileName(self, "Choose a trusted game", "", "Windows games (*.exe)")
        if not filename:
            return
        path = Path(filename)
        if (sys.platform != "win32" or path.suffix.lower() != ".exe" or not local_absolute(path)
                or not path.is_file() or path.is_symlink()):
            self.status.setText("Choose a local Windows game executable.")
            return
        confirm = QMessageBox(QMessageBox.Icon.Question, "Start this game?", "",
                              QMessageBox.StandardButton.Yes | QMessageBox.StandardButton.Cancel, self)
        confirm.setDefaultButton(QMessageBox.StandardButton.Cancel)
        confirm.setTextFormat(Qt.TextFormat.PlainText)
        confirm.setText(f"Windows will run this program. Only open games you trust.\n\n{path}")
        if confirm.exec() == QMessageBox.StandardButton.Yes:
            ok = QDesktopServices.openUrl(QUrl.fromLocalFile(filename))
            self.status.setText("Sent to Windows." if ok else "Windows couldn’t open this game.")
