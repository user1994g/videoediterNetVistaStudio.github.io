"""Studio's desktop launcher. Projects stay in their own editor windows."""
from __future__ import annotations

import sys
from pathlib import Path

from PySide6.QtCore import QPointF, QRectF, QSettings, Qt, Signal
from PySide6.QtGui import QColor, QFont, QLinearGradient, QPainter, QPainterPath, QPen, QPixmap
from PySide6.QtWidgets import (QButtonGroup, QGridLayout, QHBoxLayout, QLabel, QLineEdit,
                               QListWidget, QListWidgetItem, QPushButton, QScrollArea,
                               QSizePolicy, QVBoxLayout, QWidget)


WORKSPACES = {
    "video": ("Video Editor", "Timeline, colour, sound & effects.", "video-coast"),
    "photo": ("Photo Editor", "Layers, brushes & adjustments.", "photo-petals"),
    "game": ("Game Maker", "2D, 3D, logic & C++ scripting.", "game-world"),
    "runner": ("Game Runner", "Steam library & local games.", None),
    "model": ("3D Editor", "Model, sculpt & export meshes.", "modeling"),
    "clicker": ("Auto Clicker", "Timed clicks & editable macros.", None),
}
PROJECTS = {".netvistastudio": "video", ".netvistaphoto": "photo",
            ".netvistagame": "game", ".netvistamodel": "model"}


class StudioCard(QPushButton):
    """One tab stop per card, with the same artwork as Studio on Mac."""
    def __init__(self, key):
        title, self.detail, picture = WORKSPACES[key]
        super().__init__(title)
        self.setObjectName(f"open-{key}")
        self.setAccessibleDescription(self.detail)
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.setSizePolicy(QSizePolicy.Policy.Ignored, QSizePolicy.Policy.Fixed)
        self.setFixedHeight(218)
        self.key = key
        self.art = QPixmap()
        if picture:
            root = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parents[2]))
            self.art = QPixmap(str(root / "assets" / f"home-{picture}.png")).scaledToWidth(
                960, Qt.TransformationMode.SmoothTransformation)

    def paintEvent(self, event):
        painter = QPainter(self)
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        painter.setRenderHint(QPainter.RenderHint.SmoothPixmapTransform)
        shape = QPainterPath()
        shape.addRoundedRect(QRectF(self.rect()).adjusted(1, 1, -1, -1), 8, 8)
        painter.setClipPath(shape)
        active = self.hasFocus() or self.underMouse()
        painter.fillPath(shape, QColor("#303238" if active else "#252629"))
        area = QRectF(0, 0, self.width(), self.height() - 72)
        if not self.art.isNull():
            scale = min(self.art.width() / area.width(), self.art.height() / area.height())
            crop = QRectF(0, 0, area.width() * scale, area.height() * scale)
            crop.moveCenter(QRectF(self.art.rect()).center())
            painter.drawPixmap(area, self.art, crop)
        else:
            self._draw_tool(painter, area)
        painter.setClipping(False)
        painter.setPen(QPen(QColor("#f36667" if active else "#393b42"), 2 if active else 1))
        painter.drawPath(shape)
        font = QFont(self.font())
        font.setPixelSize(18)
        font.setBold(True)
        painter.setFont(font)
        painter.setPen(QColor("#fafafa"))
        painter.drawText(16, self.height() - 42, self.text())
        painter.drawText(self.width() - 34, self.height() - 42, "↗")
        font.setPixelSize(12)
        font.setBold(False)
        painter.setFont(font)
        painter.setPen(QColor("#b5b9c3"))
        painter.drawText(16, self.height() - 20, painter.fontMetrics().elidedText(
            self.detail, Qt.TextElideMode.ElideRight, self.width() - 30))

    def _draw_tool(self, p, box):
        runner = self.key == "runner"
        fade = QLinearGradient(box.topLeft(), box.bottomRight())
        fade.setColorAt(0, QColor("#192444" if runner else "#461c38"))
        fade.setColorAt(1, QColor("#21678a" if runner else "#a74938"))
        p.fillRect(box, fade)
        p.save()
        p.setClipRect(box)
        p.translate(box.center())
        p.rotate(-12)
        for radius in range(65, 220, 14):
            p.setPen(QPen(QColor(255, 255, 255, 34), 1))
            p.drawEllipse(QPointF(0, 0), radius, radius)
        p.setBrush(QColor("#f4f1ec"))
        p.setPen(Qt.PenStyle.NoPen)
        path = QPainterPath()
        if runner:
            path.moveTo(-32, -28)
            path.lineTo(32, -28)
            path.cubicTo(51, -28, 56, -5, 61, 24)
            path.cubicTo(64, 44, 45, 52, 26, 20)
            path.lineTo(-26, 20)
            path.cubicTo(-45, 52, -64, 44, -61, 24)
            path.cubicTo(-56, -5, -51, -28, -32, -28)
            p.drawPath(path)
            p.setBrush(QColor("#214366"))
            for x, y in ((26, 1), (38, -10)):
                p.drawEllipse(QPointF(x, y), 5, 5)
            p.drawRoundedRect(-42, -8, 24, 7, 2, 2)
            p.drawRoundedRect(-34, -16, 7, 23, 2, 2)
        else:
            for x, y in ((-18, -36), (39, 11), (11, 14), (24, 40), (8, 47), (-5, 21), (-22, 39)):
                path.lineTo(x, y) if path.elementCount() else path.moveTo(x, y)
            p.drawPath(path)
            p.setPen(QPen(QColor("#ffd59f"), 5, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap))
            for _ in range(3):
                p.drawLine(-19, -48, -19, -58)
                p.translate(-19, -36)
                p.rotate(-52)
                p.translate(19, 36)
        p.restore()


class StudioHome(QWidget):
    launch = Signal(str)
    open_path = Signal(str)
    browse = Signal()

    def __init__(self, header, settings=None):
        super().__init__(objectName="studioHome")
        self.settings = settings if settings is not None else QSettings("NetVista Studio", "Studio Home")
        self.setStyleSheet("""
            QWidget#studioHome, QWidget#homeContent, QScrollArea#homeScroll {background:#1b1c1e}
            QFrame#homeHeader {background:#232426}
            QWidget#homeRail {background:#141517}
            QLabel {background:transparent}
            QPushButton#homeNav {text-align:left;border:0;background:transparent;padding:11px 14px;font-size:13px}
            QPushButton#homeNav:hover, QPushButton#homeNav:checked {background:#292a2e;border-left:3px solid #f36667}
            QPushButton#browseProjects {font-weight:bold; background:#ececef;color:#17191e;padding:8px 18px}
            QPushButton#browseProjects:hover {background:#fff}
            QListWidget {border:1px solid #38393c;border-radius:6px}
        """)
        root = QVBoxLayout(self)
        root.setContentsMargins(0, 0, 0, 0)
        root.setSpacing(0)
        root.addWidget(header)
        row = QHBoxLayout()
        row.setSpacing(0)
        root.addLayout(row, 1)
        rail = QWidget(objectName="homeRail")
        rail.setFixedWidth(178)
        row.addWidget(rail)
        menu = QVBoxLayout(rail)
        menu.setContentsMargins(12, 26, 12, 18)
        menu.setSpacing(7)
        self.nav = QButtonGroup(self)
        for index, caption in enumerate(("Home", "Recent projects")):
            button = QPushButton(caption, objectName="homeNav")
            button.setCheckable(True)
            self.nav.addButton(button, index)
            button.clicked.connect(lambda checked, i=index: self.page(i))
            menu.addWidget(button)
        menu.addSpacing(22)
        menu.addWidget(QLabel("    W O R K S P A C E S", objectName="panelTitle"))
        menu.addSpacing(5)
        for key, (title, *_) in WORKSPACES.items():
            button = QPushButton(title, objectName="homeNav")
            button.clicked.connect(lambda checked, k=key: self.launch.emit(k))
            menu.addWidget(button)
        menu.addStretch()
        clear = QPushButton("Clear recent list")
        clear.setToolTip("Forget the list on this device without deleting any files.")
        clear.clicked.connect(self.clear_recent)
        menu.addWidget(clear)
        self.scroll = QScrollArea(objectName="homeScroll")
        self.scroll.setWidgetResizable(True)
        row.addWidget(self.scroll, 1)
        content = QWidget(objectName="homeContent")
        self.scroll.setWidget(content)
        column = QVBoxLayout(content)
        column.setContentsMargins(32, 26, 32, 24)
        column.setSpacing(16)
        top = QHBoxLayout()
        self.heading = QLabel()
        self.heading.setStyleSheet("font-size:26px;font-weight:600")
        top.addWidget(self.heading, 1)
        open_button = QPushButton("Open project…", objectName="browseProjects")
        open_button.clicked.connect(self.browse.emit)
        top.addWidget(open_button)
        column.addLayout(top)
        self.gallery = QWidget()
        self.gallery.setStyleSheet("background:transparent")
        grid = QGridLayout(self.gallery)
        grid.setContentsMargins(0, 0, 0, 0)
        grid.setSpacing(16)
        self.cards = {}
        for i, key in enumerate(WORKSPACES):
            card = self.cards[key] = StudioCard(key)
            card.clicked.connect(lambda checked, k=key: self.launch.emit(k))
            grid.addWidget(card, i // 3, i % 3)
            grid.setColumnStretch(i % 3, 1)
        column.addWidget(self.gallery)
        filters = QHBoxLayout()
        self.recent_label = QLabel("Recent projects")
        self.recent_label.setStyleSheet("font-size:17px;font-weight:600")
        filters.addWidget(self.recent_label)
        filters.addStretch()
        self.filters = QButtonGroup(self)
        for idx, name in enumerate(("All", "Video", "Photos", "Games", "Models")):
            button = QPushButton(name)
            button.setMinimumWidth(0)
            button.setCheckable(True)
            self.filters.addButton(button, idx)
            filters.addWidget(button)
        self.filters.button(0).setChecked(True)
        self.filters.idClicked.connect(self.render_recent)
        self.query = QLineEdit(placeholderText="Search projects…")
        self.query.setMaximumWidth(220)
        self.query.setClearButtonEnabled(True)
        self.query.textChanged.connect(self.render_recent)
        filters.addWidget(self.query)
        column.addLayout(filters)
        self.recent = QListWidget()
        self.recent.setMinimumHeight(115)
        self.recent.itemActivated.connect(lambda item: self.open_path.emit(item.data(Qt.ItemDataRole.UserRole)))
        column.addWidget(self.recent, 1)
        self.empty = QLabel()
        self.empty.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.empty.setMinimumHeight(100)
        self.empty.setStyleSheet("border:1px dashed #44464d; color:#adb0ba; border-radius:6px")
        column.addWidget(self.empty, 1)
        self.page(0)

    def page(self, index):
        self.nav.button(index).setChecked(True)
        self.heading.setText("Recent projects" if index else "Welcome to your studio.")
        self.gallery.setVisible(not index)
        self.recent_label.setVisible(not index)
        self.scroll.verticalScrollBar().setValue(0)
        self.render_recent()

    def recent_paths(self):
        paths = self.settings.value("projects", [], type=list)
        return [s for s in paths if isinstance(s, str) and Path(s).suffix.lower() in PROJECTS][:30]

    def remember(self, path):
        filename = str(Path(path).absolute())
        paths = [filename] + [p for p in self.recent_paths() if Path(p) != Path(filename)]
        self.settings.setValue("projects", paths[:30])
        self.render_recent()

    def clear_recent(self):
        self.settings.remove("projects")
        self.render_recent()

    def render_recent(self):
        self.recent.clear()
        paths = self.recent_paths()
        kind = (None, *PROJECTS.values())[self.filters.checkedId()]
        term = self.query.text().strip().casefold()
        for name in paths:
            path = Path(name)
            key = PROJECTS[path.suffix.lower()]
            if (kind and kind != key) or term not in path.name.casefold():
                continue
            item = QListWidgetItem(f"{path.stem}      ·      {WORKSPACES[key][0]}      ·      {path.parent}")
            item.setData(Qt.ItemDataRole.UserRole, name)
            item.setToolTip(name)
            self.recent.addItem(item)
        self.empty.setText("No matching projects." if paths else "Your saved projects will appear here.")
        self.recent.setVisible(bool(self.recent.count()))
        self.empty.setVisible(not self.recent.count())
