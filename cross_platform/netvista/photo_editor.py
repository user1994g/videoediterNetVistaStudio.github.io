"""Native Windows/Linux photo workspace. All project editing stays local."""
from __future__ import annotations

from pathlib import Path

from PIL import ImageChops, ImageOps
from PySide6.QtCore import QPointF, QRectF, QSignalBlocker, QSize, Qt
from PySide6.QtGui import (QColor, QFont, QFontMetrics, QIcon, QPainter,
                           QPainterPath, QPixmap)
from PySide6.QtWidgets import (
    QButtonGroup, QCheckBox, QColorDialog, QComboBox, QDialog, QDialogButtonBox,
    QDoubleSpinBox, QFileDialog, QFontComboBox, QFormLayout, QGridLayout,
    QHBoxLayout, QInputDialog, QLabel, QLineEdit, QListWidget, QListWidgetItem,
    QMainWindow, QMessageBox, QPushButton, QScrollArea, QSizePolicy, QSlider,
    QSpinBox, QSplitter, QTabWidget, QVBoxLayout, QWidget,
)

from .photo_canvas import BRUSHES, PhotoCanvas
from .photo_brushes import import_brushes, save_brush
from .photo_document import (BLENDS, EXTRAS, PRIMARY, Layer, PhotoDocument,
                             check_size, fresh_id, load_image, raster, to_pil)
from .theme import APP_STYLE


PRESETS = {
    "HD • Landscape": (1920, 1080, 72), "Social • Square": (1080, 1080, 72),
    "Social • Portrait": (1080, 1350, 72), "Story": (1080, 1920, 72),
    "Ultra HD": (3840, 2160, 72), "Print • A4": (2480, 3508, 300),
    "Print • US Letter": (2550, 3300, 300),
}
TOOLS = [
    ("Move", "V"), ("Hand", "H"), ("Marquee", "M"), ("Lasso", "L"), ("Wand", "W"),
    ("Brush", "B"), ("Eraser", "E"), ("Clone", "S"), ("Heal", "J"),
    ("Bucket", "G"), ("Picker", "I"), ("Text", "T"), ("Rectangle", "U"),
    ("Ellipse", ""), ("Line", ""), ("Polygon", ""),
]
ADJUSTMENTS = [
    ("Position X", "x", -16000, 16000, 1), ("Position Y", "y", -16000, 16000, 1),
    ("Scale %", "scale", 1, 800, 100), ("Rotate °", "rotation", -180, 180, 1),
    ("Skew", "skew", -100, 100, 100), ("Exposure", "exposure", -400, 400, 100),
    ("Brightness", "brightness", -100, 100, 100), ("Contrast", "contrast", 0, 250, 100),
    ("Saturation", "saturation", 0, 250, 100), ("Vibrance", "vibrance", -100, 100, 100),
    ("Highlights", "highlights", 0, 100, 100), ("Shadows", "shadows", -100, 100, 100),
    ("Warmth K", "temperature", 2000, 10000, 1), ("Tint", "tint", -150, 150, 1),
    ("Hue °", "hue", -180, 180, 1), ("Black", "black", 0, 99, 100),
    ("White", "white", 1, 100, 100), ("Curve ¼", "curveShadows", 0, 100, 100),
    ("Curve ½", "midtone", 0, 100, 100), ("Curve ¾", "curveHighlights", 0, 100, 100),
    ("Sharpen", "sharpen", 0, 200, 100), ("Blur", "blur", 0, 200, 10),
    ("Sepia", "sepia", 0, 100, 100), ("Vignette", "vignette", 0, 200, 100),
    ("Grain", "noise", 0, 100, 100),
]
IMAGES = "Images (*.png *.jpg *.jpeg *.bmp *.tif *.tiff *.webp *.gif)"
PROJECT = "NetVista Photo (*.netvistaphoto)"


def button(name, function, *, tip=None):
    widget = QPushButton(name)
    widget.clicked.connect(lambda _=False: function())
    if tip:
        widget.setToolTip(tip)
    return widget


def spin(low, high, value, suffix=""):
    field = QSpinBox()
    field.setRange(low, high)
    field.setValue(value)
    field.setSuffix(suffix)
    return field


def row(layout, *widgets):
    line = QHBoxLayout()
    line.setSpacing(5)
    for widget in widgets:
        if widget is None:
            line.addStretch()
        else:
            line.addWidget(QLabel(widget) if isinstance(widget, str) else widget)
    layout.addLayout(line)
    return line


def form_dialog(parent, title, pairs):
    dialog = QDialog(parent)
    dialog.setWindowTitle(title)
    layout = QFormLayout(dialog)
    for name, widget in pairs:
        layout.addRow(name, widget)
    actions = QDialogButtonBox(QDialogButtonBox.Ok | QDialogButtonBox.Cancel)
    actions.accepted.connect(dialog.accept)
    actions.rejected.connect(dialog.reject)
    layout.addRow(actions)
    return dialog.exec() == QDialog.Accepted


class PhotoEditorWindow(QMainWindow):
    def __init__(self, parent=None):
        super().__init__(parent, Qt.Window)
        self.on_show_home = self.on_project_saved = None
        self.path = None
        self.doc = PhotoDocument()
        self.colour = QColor("#202733")
        self.tool = "Brush"
        self.dragging = False
        self.refreshing = False
        self.setAcceptDrops(True)
        self.resize(1300, 820)
        self.setMinimumSize(880, 580)
        self.setStyleSheet(APP_STYLE + """
            QWidget#photoTools QPushButton { padding: 5px 7px; text-align: left; }
            QSpinBox, QDoubleSpinBox, QComboBox { padding: 4px; }
            QTabWidget::pane { border: 0; }
            QTabBar::tab { background: #22272f; padding: 8px 15px; }
            QTabBar::tab:selected { border-bottom: 2px solid #f05b5e; }
            QListWidget::item { padding: 4px; }
            QListWidget::item:selected { background: #3a465a; }
            QMenu::item:selected { background: #414a59; }
        """)
        self._menus()
        root = QWidget()
        self.setCentralWidget(root)
        layout = QVBoxLayout(root)
        layout.setContentsMargins(8, 6, 8, 4)
        title = QLabel("Photos")
        title.setObjectName("brand")
        suffix = QLabel("NETVISTA STUDIO")
        suffix.setObjectName("studio")
        self.export_button = button("Export…", self.export_dialog)
        self.export_button.setObjectName("primary")
        row(layout, title, suffix, button("Studio Home", self.home), None,
            button("New", self.new_dialog), button("Open", self.open_dialog),
            button("Add images", self.import_dialog), button("Save", self.save),
            button("Undo", self.undo), button("Redo", self.redo), self.export_button)

        self.diameter = spin(1, 1024, 36, " px")
        self.strength = spin(1, 100, 100, "%")
        self.flow = spin(1, 100, 100, "%")
        self.colour_button = button("", self.pick_colour, tip="Foreground colour")
        self.set_colour(self.colour)
        self.zoom_label = QLabel()
        self.canvas = PhotoCanvas(self)
        row(layout, self.colour_button, "Size", self.diameter, "Opacity", self.strength,
            "Flow", self.flow, None, button("−", lambda: self.canvas.zoom_at(self.canvas.zoom / 1.25)),
            self.zoom_label, button("+", lambda: self.canvas.zoom_at(self.canvas.zoom * 1.25)),
            button("100%", lambda: self.canvas.zoom_at(1)), button("Fit", self.canvas.fit_canvas))
        body = QHBoxLayout()
        layout.addLayout(body, 1)
        self.toolbox = QButtonGroup(self)
        tools = QWidget()
        tools.setObjectName("photoTools")
        column = QVBoxLayout(tools)
        column.setContentsMargins(0, 0, 0, 0)
        column.setSpacing(3)
        self.tool_buttons = {}
        for name, shortcut in TOOLS:
            tool = button(name, lambda n=name: self.select_tool(n))
            tool.setCheckable(True)
            if shortcut:
                tool.setShortcut(shortcut)
                tool.setToolTip(f"{name} ({shortcut})")
            self.toolbox.addButton(tool)
            self.tool_buttons[name] = tool
            column.addWidget(tool)
        column.addStretch()
        body.addWidget(tools)
        body.addWidget(self.canvas, 1)
        inspector = QSplitter(Qt.Vertical)
        inspector.setChildrenCollapsible(False)
        inspector.setSizePolicy(QSizePolicy.Fixed, QSizePolicy.Expanding)
        self.tabs = QTabWidget()
        for name, factory in (("Brushes", self._brushes), ("Properties", self._properties)):
            area = QScrollArea()
            area.setWidgetResizable(True)
            area.setWidget(factory())
            self.tabs.addTab(area, name)
        inspector.addWidget(self.tabs)
        inspector.addWidget(self._layers())
        inspector.setSizes([340, 320])
        inspector.setFixedWidth(322)
        body.addWidget(inspector)
        self.status = QLabel()
        self.status.setObjectName("status")
        self.status.setSizePolicy(QSizePolicy.Ignored, QSizePolicy.Preferred)
        layout.addWidget(self.status)
        self.select_tool("Brush")
        self.refresh()

    def _menus(self):
        items = {
            "File": [("New document…", "Ctrl+N", self.new_dialog), ("Open…", "Ctrl+O", self.open_dialog),
                     ("Import image layers…", "Ctrl+Shift+I", self.import_dialog),
                     ("Save", "Ctrl+S", self.save), ("Save as…", "Ctrl+Shift+S", lambda: self.save(True)),
                     ("Export…", "Ctrl+Shift+E", self.export_dialog)],
            "Edit": [("Undo", "Ctrl+Z", self.undo), ("Redo", "Ctrl+Shift+Z", self.redo),
                     ("Edit text layer…", "", self.text_layer)],
            "Layer": [("New pixel layer", "Ctrl+Shift+N", self.add_layer),
                      ("New folder", "Ctrl+G", lambda: self.add_layer("Folder")),
                      ("New adjustment layer", "", lambda: self.add_layer("Adjustment")),
                      ("Move into folder…", "", self.assign_folder),
                      ("Rename…", "F2", self.rename), ("Duplicate", "Ctrl+J", self.duplicate),
                      ("Delete", "", self.delete_layer), ("Flip horizontally", "", self.mirror),
                      ("Add mask / reveal selection", "", self.add_mask),
                      ("Invert mask", "", self.invert_mask), ("Remove mask", "", self.remove_mask)],
            "Select": [("Deselect", "Ctrl+D", self.deselect), ("Crop to selection", "", self.crop)],
            "View": [("Fit", "Ctrl+0", lambda: self.canvas.fit_canvas()),
                     ("Actual pixels", "Ctrl+1", lambda: self.canvas.zoom_at(1))],
        }
        for title, entries in items.items():
            menu = self.menuBar().addMenu(title)
            for name, shortcut, fn in entries:
                action = menu.addAction(name)
                if shortcut:
                    action.setShortcut(shortcut)
                action.triggered.connect(lambda _=False, f=fn: f())

    def _brushes(self):
        page = QWidget()
        layout = QVBoxLayout(page)
        self.tip = QComboBox()
        self.tip.setSizeAdjustPolicy(QComboBox.AdjustToMinimumContentsLengthWithIcon)
        self.tip.addItems(["Hard round", "Soft round", "Chalk", "Calligraphy"])
        self.tip.currentIndexChanged.connect(self.change_tip)
        layout.addWidget(self.tip)
        self.hardness = spin(0, 100, 100, "%")
        self.tolerance = spin(0, 255, 20)
        row(layout, "Hardness", self.hardness, None, "Fill range", self.tolerance)
        row(layout, button("Import…", self.import_tip, tip="Open ABR, NetVista or image tips"),
            button("Save tip…", self.save_tip), button("From layer", self.define_tip))
        palette = QGridLayout()
        layout.addLayout(palette)
        for i, hex_code in enumerate(("#151821", "#676c76", "#fff", "#e94f60", "#f7913d", "#fcd256",
                                      "#3fd39e", "#34c4e7", "#4794e3", "#6257dc", "#be6bd8", "#ec8aaf")):
            swatch = button("", lambda value=hex_code: self.set_colour(QColor(value)), tip=hex_code)
            swatch.setSizePolicy(QSizePolicy.Ignored, QSizePolicy.Fixed)
            swatch.setStyleSheet(f"background: {hex_code}; min-height: 13px")
            palette.addWidget(swatch, i//6, i%6)
        self.mask_check = QCheckBox("Paint mask • black hides, white reveals")
        layout.addWidget(self.mask_check)
        row(layout, button("Add mask", self.add_mask), button("Invert", self.invert_mask),
            button("Remove", self.remove_mask))
        hint = QLabel("Alt-click to sample for Clone or Heal. Middle-drag to pan. Use a marquee and Select → Crop to selection to trim the canvas.")
        hint.setWordWrap(True)
        hint.setObjectName("status")
        layout.addWidget(hint)
        layout.addStretch()
        return page

    def _properties(self):
        page = QWidget()
        layout = QVBoxLayout(page)
        row(layout, button("Flip", self.mirror), button("Text…", self.text_layer),
            button("Reset properties", self.reset_properties))
        self.controls = {}
        for label, key, low, high, factor in ADJUSTMENTS:
            slider = QSlider(Qt.Horizontal)
            slider.setRange(low, high)
            number = QDoubleSpinBox()
            number.setDecimals(0 if factor == 1 or key == "scale" else 2)
            display_scale = 1 if key == "scale" else factor
            number.setRange(low/display_scale, high/display_scale)
            number.setSingleStep(1 if key == "scale" else 1/factor)
            number.setKeyboardTracking(False)
            number.setFixedWidth(77)
            text = QLabel(label)
            text.setFixedWidth(74)
            row(layout, text, slider, number)
            self.controls[key] = (slider, number, factor)
            slider.sliderPressed.connect(self.begin_drag)
            slider.sliderReleased.connect(self.end_drag)
            slider.valueChanged.connect(lambda value, k=key: self.property_change(k, value))
            number.valueChanged.connect(lambda value, s=slider, f=factor, k=key:
                                        s.setValue(round(value if k == "scale" else value*f)))
        return page

    def _layers(self):
        pane = QWidget()
        layout = QVBoxLayout(pane)
        layout.setContentsMargins(6, 5, 6, 4)
        self.layer_list = QListWidget()
        self.layer_list.setMinimumHeight(84)
        self.layer_list.setIconSize(QSize(36, 32))
        self.layer_list.currentRowChanged.connect(self.selection_changed)
        self.layer_list.itemChanged.connect(self.change_visibility)
        self.layer_list.itemDoubleClicked.connect(lambda *_: self.rename())
        self.lock = QCheckBox("Lock")
        self.lock.toggled.connect(self.set_lock)
        self.opacity = spin(0, 100, 100, "%")
        self.opacity.setKeyboardTracking(False)
        self.opacity.valueChanged.connect(lambda value: self.set_layer("opacity", value/100))
        self.blend = QComboBox()
        self.blend.addItems(list(BLENDS))
        self.blend.currentTextChanged.connect(lambda mode: self.set_layer("blend", mode))
        row(layout, "LAYERS", None, self.blend, self.opacity, self.lock)
        layout.addWidget(self.layer_list)
        row(layout, button("+ Pixel", self.add_layer), button("+ Folder", lambda: self.add_layer("Folder")),
            button("+ Adjustment", lambda: self.add_layer("Adjustment")))
        row(layout, button("↑", lambda: self.move(-1), tip="Move up"),
            button("↓", lambda: self.move(1), tip="Move down"), button("Copy", self.duplicate),
            button("Rename", self.rename), button("Delete", self.delete_layer))
        return pane

    def home(self):
        if callable(self.on_show_home):
            self.on_show_home()
        elif self.parentWidget() is not None:
            self.parentWidget().show()
            self.parentWidget().raise_()

    def note(self, message=""):
        size = self.doc.size
        self.status.setText(f"{size.width()} × {size.height()} px    •    {self.doc.dpi:g} ppi    |    {message or self.tool}")

    def select_tool(self, name):
        self.tool = name
        self.tool_buttons[name].setChecked(True)
        self.canvas.setCursor(Qt.OpenHandCursor if name == "Hand" else Qt.CrossCursor)
        self.tabs.setCurrentIndex(1 if name == "Move" else 0)
        self.note("Alt-click the source, then paint." if name in ("Clone", "Heal") else name)

    def set_colour(self, colour):
        if not colour.isValid():
            return
        self.colour = QColor(colour.name())
        self.colour_button.setText(self.colour.name().upper())
        fg = "black" if colour.lightness() > 150 else "white"
        self.colour_button.setStyleSheet(f"background: {self.colour.name()}; color: {fg};")

    def pick_colour(self):
        self.set_colour(QColorDialog.getColor(self.colour, self))

    def change_tip(self, index):
        self.hardness.setEnabled(self.tip.currentData() is None)
        options = self.tip.itemData(index, Qt.UserRole + 1)
        self.hardness.setValue([100, 0, 70, 90][index] if index < 4 else options[0] if options else 100)
        if options and options[1]:
            self.diameter.setValue(options[1])
        if self.tool not in BRUSHES:
            self.select_tool("Brush")

    def add_tip(self, image, name):
        im = to_pil(image)
        im.thumbnail((512, 512))
        coverage = ImageChops.multiply(ImageOps.invert(im.convert("L")), im.getchannel("A"))
        if not coverage.getbbox():
            self.note("Choose a tip with visible dark pixels.")
            return
        self.tip.addItem(name, coverage)
        self.tip.setCurrentIndex(self.tip.count() - 1)

    def define_tip(self):
        self.add_tip(self.doc.active.image, self.doc.active.name)

    def import_tip(self):
        name, _ = QFileDialog.getOpenFileName(self, "Import a brush tip", "",
                                             "Brush packs (*.abr *.netvistabrush);;" + IMAGES)
        if name:
            self.load_tip(Path(name))

    def load_tip(self, path):
        try:
            if path.suffix.lower() in (".abr", ".netvistabrush"):
                imported = import_brushes(path)
                start = self.tip.count()
                if start + len(imported) > 1028:
                    raise ValueError("Brush library is limited to 1,024 imported tips.")
                for name, bitmap, hardness, diameter in imported:
                    self.tip.addItem(name, bitmap)
                    self.tip.setItemData(self.tip.count()-1, (hardness, diameter), Qt.UserRole + 1)
                self.tip.setCurrentIndex(start)
                self.note(f"Imported {len(imported)} static tips. Photoshop dynamics aren't included.")
            else:
                self.add_tip(load_image(path), path.stem)
        except (ValueError, TypeError, OSError, OverflowError, RecursionError) as exc:
            self.error(exc)

    def save_tip(self):
        path, _ = QFileDialog.getSaveFileName(self, "Save brush", "Brush.netvistabrush",
                                              "NetVista brush (*.netvistabrush)")
        if path:
            if not path.lower().endswith(".netvistabrush"):
                path += ".netvistabrush"
            try:
                save_brush(path, self.tip.currentText(), self.tip.currentData(),
                           self.hardness.value(), self.diameter.value())
            except (ValueError, OSError) as exc:
                self.error(exc)

    def error(self, exc):
        QMessageBox.warning(self, "Photos", str(exc))

    def title(self):
        name = self.path.name if self.path else "Untitled photo"
        dirty = " *" if self.doc.saved != self.doc.revision else ""
        self.setWindowTitle(f"{name}{dirty} — NetVista Studio • Photos")

    def refresh(self):
        self.refreshing = True
        self.layer_list.clear()
        for layer in self.doc.layers:
            label = ("   ↳  " if layer.parent else "") + layer.name
            if layer.group:
                label = "▾  " + label
            if layer.mask is not None:
                label += "   [mask]"
            if layer.locked:
                label += "   [locked]"
            item = QListWidgetItem(label)
            item.setFlags(item.flags() | Qt.ItemIsUserCheckable)
            item.setCheckState(Qt.Checked if layer.visible else Qt.Unchecked)
            if not layer.group and not layer.adjustment:
                item.setIcon(QIcon(QPixmap.fromImage(layer.image.scaled(
                    36, 32, Qt.KeepAspectRatio, Qt.SmoothTransformation))))
            self.layer_list.addItem(item)
        self.layer_list.setCurrentRow(self.doc.index)
        if self.doc.active.mask is None:
            self.mask_check.setChecked(False)
        self.refresh_properties()
        self.title()
        self.note()
        self.canvas.invalidate()

    def selection_changed(self, index):
        if self.refreshing or index < 0:
            return
        self.doc.index = index
        self.mask_check.setChecked(False)
        self.refresh_properties()

    def refresh_properties(self):
        # Refresh only controls during list callbacks; never destroy an item mid-event.
        self.refreshing = True
        layer = self.doc.active
        self.opacity.setValue(round(layer.opacity*100))
        self.blend.setCurrentText(layer.blend)
        self.lock.setChecked(layer.locked)
        self.opacity.setEnabled(self.doc.editable(layer))
        self.blend.setEnabled(self.doc.editable(layer))
        self.mask_check.setEnabled(self.doc.editable(layer) and layer.mask is not None)
        for key, (slider, number, factor) in self.controls.items():
            transform = key in ("x", "y", "rotation", "skew", "scale")
            slider.setEnabled(self.doc.editable(layer) and not (transform and (layer.group or layer.adjustment)))
            number.setEnabled(slider.isEnabled())
            value = self.property_value(key)
            slider.setValue(round(value*factor))
            number.setValue(value*factor if key == "scale" else value)
        self.refreshing = False

    def change_visibility(self, item):
        if self.refreshing:
            return
        layer = self.doc.layers[self.layer_list.row(item)]
        self.doc.checkpoint()
        layer.visible = item.checkState() == Qt.Checked
        self.title()
        self.canvas.invalidate()

    def set_lock(self, checked):
        if not self.refreshing:
            self.doc.checkpoint()
            self.doc.active.locked = checked
            self.refresh()

    def set_layer(self, key, value):
        if not self.refreshing and self.editable():
            self.doc.checkpoint()
            setattr(self.doc.active, key, value)
            self.title()
            self.canvas.invalidate()

    def editable(self):
        if not self.doc.editable(self.doc.active):
            self.note("Unlock this layer or its folder first.")
            return False
        return True

    def property_value(self, key):
        layer = self.doc.active
        if key in PRIMARY:
            return layer.primary[key]
        if key in EXTRAS:
            return layer.extra[key]
        return getattr(layer, key)

    def begin_drag(self):
        self.dragging = True
        self.doc.checkpoint()

    def end_drag(self):
        self.dragging = False

    def property_change(self, key, value):
        if self.refreshing or not self.editable():
            return
        if not self.dragging:
            self.doc.checkpoint()
        _, field, factor = self.controls[key]
        layer = self.doc.active
        if key in PRIMARY:
            layer.primary[key] = value / factor
        elif key in EXTRAS:
            layer.extra[key] = value / factor
        else:
            setattr(layer, key, value / factor)
        with QSignalBlocker(field):
            field.setValue(value if key == "scale" else value/factor)
        self.title()
        self.canvas.invalidate()

    def reset_properties(self):
        if self.editable():
            self.doc.checkpoint()
            layer = self.doc.active
            layer.x = layer.y = layer.rotation = 0
            layer.scale = 1
            layer.primary.update(PRIMARY)
            layer.extra.update({k: v for k, v in EXTRAS.items() if k not in ("isGroup", "isAdjustment")})
            self.refresh()

    def mirror(self):
        if self.editable():
            self.doc.checkpoint()
            a = self.doc.active.primary
            a["mirrored"] = not a["mirrored"]
            self.refresh()

    def add_layer(self, kind="Layer"):
        layer = Layer(kind, raster(QSize(1, 1) if kind == "Folder" else self.doc.size))
        layer.extra.update(isGroup=kind == "Folder", isAdjustment=kind == "Adjustment")
        self.doc.checkpoint()
        self.doc.insert(layer)
        self.refresh()
        if layer.adjustment:
            self.tabs.setCurrentIndex(1)

    def assign_folder(self):
        layer = self.doc.active
        if not self.editable() or layer.group:
            return
        folders = [s for s in self.doc.layers if s.group and not s.locked]
        names = ["Outside folders"] + [f"{i+1}. {s.name}" for i, s in enumerate(folders)]
        name, ok = QInputDialog.getItem(self, "Move layer", "Destination", names, 0, False)
        if ok:
            self.doc.checkpoint()
            self.doc.layers.remove(layer)
            index = names.index(name)
            folder = folders[index-1] if index else None
            layer.extra["groupID"] = folder.uid if folder else None
            self.doc.index = self.doc.layers.index(folder)+1 if folder else 0
            self.doc.layers.insert(self.doc.index, layer)
            self.refresh()

    def rename(self):
        if not self.editable():
            return
        name, ok = QInputDialog.getText(self, "Rename layer", "Name", text=self.doc.active.name)
        if ok and name.strip() and len(name.encode()) <= 4096:
            self.doc.checkpoint()
            self.doc.active.name = name.strip()
            self.refresh()

    def duplicate(self):
        if not self.editable():
            return
        self.doc.checkpoint()
        copies = [s.snapshot() for s in self.doc.block(self.doc.active)]
        copies[0].name = copies[0].name[:1000] + " copy"
        for i, layer in enumerate(copies):
            layer.uid = fresh_id()
            if i:
                layer.extra["groupID"] = copies[0].uid
        self.doc.layers[self.doc.index:self.doc.index] = copies
        self.refresh()

    def delete_layer(self):
        if not self.editable():
            return
        block = self.doc.block(self.doc.active)
        if any(s.locked for s in block):
            self.note("Unlock all layers in this folder first.")
            return
        self.doc.checkpoint()
        self.doc.layers = [s for s in self.doc.layers if s not in block] or [Layer("Layer", raster(self.doc.size))]
        self.doc.index = min(self.doc.index, len(self.doc.layers)-1)
        self.refresh()

    def move(self, direction):
        self.doc.move(direction)
        self.refresh()

    def add_mask(self):
        layer = self.doc.active
        if not self.editable() or layer.group:
            self.note("Select an unlocked image or adjustment layer.")
            return
        if layer.mask is None:
            self.doc.checkpoint()
            layer.mask = raster(layer.image.size(), Qt.white)
            if not self.canvas.selection.isEmpty():
                layer.mask.fill(Qt.black)
                with QPainter(layer.mask) as p:
                    p.fillPath(layer.transform(self.doc.size, False).inverted()[0].map(self.canvas.selection), Qt.white)
        self.mask_check.setChecked(True)
        self.refresh()

    def remove_mask(self):
        if self.editable() and self.doc.active.mask is not None:
            self.doc.checkpoint()
            self.doc.active.mask = None
            self.refresh()

    def invert_mask(self):
        if self.editable() and self.doc.active.mask is not None:
            self.doc.checkpoint()
            self.doc.active.mask.invertPixels()
            self.refresh()

    def text_layer(self, point=None):
        existing = self.doc.active if point is None else None
        if existing and (not existing.extra.get("text") or not self.editable()):
            self.note("Select an editable text layer, or click the canvas with Text to create one.")
            return
        e = existing.extra if existing else {}
        text = QLineEdit(e.get("text") or "Your text")
        font = QFontComboBox()
        font.setCurrentFont(QFont(e.get("fontName") or "Arial"))
        size = spin(1, 2000, int(e.get("fontSize") or 64), " px")
        colour = QColor.fromRgbF(*e["textColor"]) if e.get("textColor") else self.colour
        def choose():
            nonlocal colour
            c = QColorDialog.getColor(colour, self)
            if c.isValid():
                colour = c
                well.setText(c.name())
        well = button(colour.name(), choose)
        if not form_dialog(self, "Text layer", [("Text", text), ("Font", font), ("Size", size), ("Colour", well)]):
            return
        value = text.text().strip()
        if not value:
            return
        f = font.currentFont()
        f.setPixelSize(size.value())
        bounds = QFontMetrics(f).boundingRect(value).adjusted(-3, -3, 3, 3)
        try:
            image = raster(bounds.size())
        except ValueError as exc:
            self.error(exc)
            return
        with QPainter(image) as p:
            p.setPen(colour)
            p.setFont(f)
            p.drawText(-bounds.left(), -bounds.top(), value)
        self.doc.checkpoint()
        if existing:
            layer = existing
            if layer.mask is not None:
                layer.mask = layer.mask.scaled(image.size())
            layer.image = image
        else:
            layer = Layer(value[:40], image)
            layer.x = point.x() + image.width()/2 - self.doc.size.width()/2
            layer.y = self.doc.size.height()/2 - point.y() - image.height()/2
            self.doc.insert(layer)
        layer.extra.update(text=value, fontName=f.family(), fontSize=size.value(), textColor=list(colour.getRgbF()))
        self.refresh()

    def deselect(self):
        self.canvas.selection = QPainterPath()
        self.canvas.update()

    def crop(self):
        rect = self.canvas.selection.boundingRect().toAlignedRect().intersected(
            QRectF(0, 0, self.doc.size.width(), self.doc.size.height()).toRect())
        if rect.isEmpty():
            self.note("Select an area with Marquee or Lasso first.")
            return
        self.doc.checkpoint()
        for layer in self.doc.layers:
            if layer.adjustment:
                layer.image = layer.image.copy(rect)
                if layer.mask is not None:
                    layer.mask = layer.mask.copy(rect)
            elif not layer.group:
                layer.x += (self.doc.size.width()-rect.width())/2 - rect.x()
                layer.y -= (self.doc.size.height()-rect.height())/2 - rect.y()
        self.doc.size = rect.size()
        self.canvas.reset()
        self.refresh()

    def undo(self):
        self.history(False)

    def redo(self):
        self.history(True)

    def history(self, redo):
        before = self.doc.size
        if not self.canvas.gesture and self.doc.history(redo):
            if self.doc.size != before:
                self.canvas.reset()
            self.refresh()

    def can_replace(self):
        if self.doc.saved == self.doc.revision:
            return True
        answer = QMessageBox.question(self, "Photos", "Save your changes before continuing?",
                                      QMessageBox.Save | QMessageBox.Discard | QMessageBox.Cancel,
                                      QMessageBox.Save)
        return answer == QMessageBox.Discard or (answer == QMessageBox.Save and self.save())

    def closeEvent(self, event):
        if self.can_replace():
            event.accept()
        else:
            event.ignore()

    def install_document(self, doc, path=None):
        self.doc, self.path = doc, path
        self.canvas.reset()
        self.refresh()

    def new_dialog(self):
        preset = QComboBox()
        preset.addItems([*PRESETS, "Custom"])
        w, h, dpi = spin(1, 16000, 1920), spin(1, 16000, 1080), spin(1, 1200, 72)
        def choose(name):
            if name in PRESETS:
                for field, v in zip((w, h, dpi), PRESETS[name]):
                    with QSignalBlocker(field):
                        field.setValue(v)
        preset.currentTextChanged.connect(choose)
        for field in (w, h, dpi):
            field.valueChanged.connect(lambda _: preset.setCurrentText("Custom"))
        background = QComboBox()
        background.addItems(["White", "Transparent", "Black", "Foreground colour"])
        if form_dialog(self, "New document", [("Preset", preset), ("Width", w), ("Height", h),
                                                ("Resolution (ppi)", dpi), ("Background", background)]):
            try:
                check_size(w.value(), h.value())
                if self.can_replace():
                    colour = (Qt.white, Qt.transparent, Qt.black, self.colour)[background.currentIndex()]
                    self.install_document(PhotoDocument(w.value(), h.value(), dpi.value(), colour))
            except ValueError as exc:
                self.error(exc)

    def open_project(self, path: Path):
        path = Path(path)
        if path.suffix.lower() == ".netvistaphoto":
            document = PhotoDocument.load(path)
        else:
            image = load_image(path)
            document = PhotoDocument(1, 1)
            document.size = image.size()
            document.layers = [Layer(path.stem, image)]
            path = None
        if not self.can_replace():
            return False
        self.install_document(document, path)
        if path and callable(self.on_project_saved):
            self.on_project_saved(path)
        return True

    def open_dialog(self):
        path, _ = QFileDialog.getOpenFileName(self, "Open photo", "", PROJECT + ";;" + IMAGES)
        if path:
            self.open_files([path], replace=True)

    def import_dialog(self):
        paths, _ = QFileDialog.getOpenFileNames(self, "Import image layers", "", IMAGES)
        if paths:
            self.open_files(paths)

    def open_files(self, paths, replace=False):
        files = [Path(path) for path in paths]
        try:
            if len(files) == 1 and files[0].suffix.lower() in (".abr", ".netvistabrush"):
                return self.load_tip(files[0])
            if len(files) == 1 and (replace or files[0].suffix.lower() == ".netvistaphoto"):
                return self.open_project(files[0])
            layers = [Layer(path.stem, load_image(path)) for path in files]
            self.doc.checkpoint()
            for layer in layers:
                layer.scale = min(1., self.doc.size.width()/layer.image.width(),
                                  self.doc.size.height()/layer.image.height())
                self.doc.insert(layer)
            self.refresh()
            self.select_tool("Move")
        except (ValueError, OSError) as exc:
            self.error(exc)

    def dragEnterEvent(self, event):
        if event.mimeData().hasUrls() and all(url.isLocalFile() for url in event.mimeData().urls()):
            event.acceptProposedAction()

    def dropEvent(self, event):
        self.open_files([url.toLocalFile() for url in event.mimeData().urls() if url.isLocalFile()])
        event.acceptProposedAction()

    def save(self, save_as=False):
        path = self.path
        if save_as or path is None:
            name, _ = QFileDialog.getSaveFileName(self, "Save layered photo", str(path or "Untitled.netvistaphoto"), PROJECT)
            if not name:
                return False
            path = Path(name if name.lower().endswith(".netvistaphoto") else name + ".netvistaphoto")
        try:
            self.doc.save(path)
        except (ValueError, OSError) as exc:
            self.error(exc)
            return False
        self.path = path
        self.title()
        self.note(f"Saved {path.name}")
        if callable(self.on_project_saved):
            self.on_project_saved(path)
        return True

    def export_dialog(self):
        name, fmt = QFileDialog.getSaveFileName(self, "Export flattened photo",
                                                self.path.stem if self.path else "Untitled",
                                                "PNG (*.png);;JPEG (*.jpg *.jpeg)")
        if name:
            if Path(name).suffix.lower() not in (".png", ".jpg", ".jpeg"):
                name += ".jpg" if fmt.startswith("JPEG") else ".png"
            try:
                self.doc.export(name)
                self.note(f"Exported {Path(name).name}")
            except (OSError, ValueError) as exc:
                self.error(exc)
