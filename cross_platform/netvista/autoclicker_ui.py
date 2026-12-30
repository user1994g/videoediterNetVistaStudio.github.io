"""Native desktop click/macro workspace; input is lazy and explicitly started."""
from __future__ import annotations

from pathlib import Path

from PySide6.QtCore import QSettings, QTimer, Qt, Signal
from PySide6.QtGui import QCloseEvent, QKeySequence, QShortcut
from PySide6.QtWidgets import (
    QCheckBox, QComboBox, QDoubleSpinBox, QFileDialog, QFormLayout, QGroupBox,
    QHBoxLayout, QLabel, QLineEdit, QListWidget, QMainWindow, QMessageBox,
    QPushButton, QScrollArea, QSpinBox, QSplitter, QTabWidget, QVBoxLayout, QWidget,
)

from .autoclicker import (Macro, RunController, RunOptions, Step, read_macro, write_macro,
                         Hotkey, HotkeyController, HOTKEY_KEYS, MIN_INTERVAL_MS, MAX_INTERVAL_MS)
from .theme import build_app_style


KEY_NAMES = tuple("abcdefghijklmnopqrstuvwxyz0123456789") + (
    "space", "enter", "escape", "tab", "arrowup", "arrowdown", "arrowleft", "arrowright",
) + tuple(f"f{i}" for i in range(1, 13))


def _number(low: int, high: int, value: int, suffix: str = "") -> QSpinBox:
    widget = QSpinBox()
    widget.setRange(low, high)
    widget.setValue(value)
    widget.setSuffix(suffix)
    return widget


class AutoClickerWindow(QMainWindow):
    """No account, network, listeners, controllers or input on construction."""
    status_received = Signal(str)
    hotkey_status_received = Signal(int, str)
    hotkey_toggle_received = Signal(int)
    hotkey_stop_received = Signal(int)

    def __init__(self, parent: QWidget | None = None, controller: RunController | None = None,
                 hotkey_controller: HotkeyController | None = None, settings=None) -> None:
        super().__init__(parent, Qt.WindowType.Window)
        self.controller = controller if controller is not None else RunController()
        self.hotkey_controller = hotkey_controller if hotkey_controller is not None else HotkeyController()
        self._hotkey_generation = 0
        self._interval_factor = 1.0
        self.settings = settings if settings is not None else QSettings("NetVista Studio", "Auto Clicker")
        self.on_show_home = None
        self.steps: list[Step] = []
        self.setWindowTitle("NetVista Studio — Auto Clicker")
        self.resize(980, 760)
        self.setMinimumSize(720, 610)
        self.setStyleSheet(build_app_style())
        central = QWidget()
        self.setCentralWidget(central)
        layout = QVBoxLayout(central)
        layout.setContentsMargins(24, 22, 24, 18)
        layout.setSpacing(14)
        title = QLabel("Auto Clicker")
        title.setStyleSheet("font-size:26px;font-weight:600")
        heading = QHBoxLayout()
        heading.addWidget(title, 1)
        self.home_button = QPushButton("Studio Home")
        self.home_button.clicked.connect(self.return_to_home)
        heading.addWidget(self.home_button)
        layout.addLayout(heading)
        description = QLabel("Timed clicks and editable macros. Built for your desktop, with everything kept on this computer.")
        description.setWordWrap(True)
        layout.addWidget(description)

        scroll = QScrollArea()
        scroll.setWidgetResizable(True)
        body = QWidget()
        body_layout = QVBoxLayout(body)
        body_layout.setContentsMargins(0, 0, 0, 0)
        self.tabs = QTabWidget()
        self.tabs.addTab(self._click_page(), "Auto click")
        self.tabs.addTab(self._macro_page(), "Macro builder")
        body_layout.addWidget(self.tabs)
        self.run_group = QGroupBox("RUN SETTINGS")
        run_form = QFormLayout(self.run_group)
        self.interval = QDoubleSpinBox()
        self.interval.setDecimals(3)
        self.interval.setRange(MIN_INTERVAL_MS, MAX_INTERVAL_MS)
        self.interval.setValue(100)
        self.interval.setSingleStep(1)
        self.interval.setToolTip("Requested pause between clicks or complete macro cycles. OS scheduling and target-app limits affect the actual rate.")
        self.interval_unit = QComboBox()
        for label, factor in (("milliseconds", 1.0), ("seconds", 1000.0), ("minutes", 60_000.0), ("hours", 3_600_000.0)):
            self.interval_unit.addItem(label, factor)
        self.interval_unit.currentIndexChanged.connect(self._change_interval_unit)
        interval_row = QHBoxLayout()
        interval_row.addWidget(self.interval, 1)
        interval_row.addWidget(self.interval_unit)
        self.repeats = _number(1, 1_000_000, 100)
        self.until_stopped = QCheckBox("Repeat until I stop it")
        self.until_stopped.toggled.connect(self.repeats.setDisabled)
        repeat_row = QHBoxLayout()
        repeat_row.addWidget(self.repeats)
        repeat_row.addWidget(self.until_stopped)
        self.delay = _number(1, 30, 3, " sec")
        run_form.addRow("Cycle interval", interval_row)
        run_form.addRow("Repeat count", repeat_row)
        run_form.addRow("Start countdown", self.delay)
        rate_note = QLabel("Choose 0.1 ms to 24 hours. This is requested timing, not a guaranteed click rate; very fast input may be limited by your OS or game.")
        rate_note.setWordWrap(True)
        run_form.addRow(rate_note)
        body_layout.addWidget(self.run_group)
        hotkeys = QGroupBox("GLOBAL START / STOP HOTKEY")
        hotkey_form = QFormLayout(hotkeys)
        self.hotkey_key = QComboBox()
        self.hotkey_key.addItems([name.upper() if name != "space" else "Space" for name in HOTKEY_KEYS])
        self.hotkey_key.setCurrentText("F6")
        key_row = QHBoxLayout()
        key_row.addWidget(self.hotkey_key)
        self.hotkey_modifiers = {}
        for name, label in (("ctrl", "Ctrl"), ("alt", "Alt"), ("shift", "Shift"), ("cmd", "Command / Win")):
            check = QCheckBox(label)
            self.hotkey_modifiers[name] = check
            key_row.addWidget(check)
        try:
            saved = Hotkey(self.settings.value("hotkeyKey", "f6"), frozenset(self.settings.value("hotkeyModifiers", [])))
        except (TypeError, ValueError):
            saved = Hotkey()
        self.hotkey_key.setCurrentText(saved.key.upper() if saved.key != "space" else "Space")
        for name, check in self.hotkey_modifiers.items():
            check.setChecked(name in saved.modifiers)
            check.toggled.connect(self._save_hotkey_choice)
        self.hotkey_key.currentIndexChanged.connect(self._save_hotkey_choice)
        self.hotkey_enabled = QCheckBox("Enable hotkey while this tool is open")
        self.hotkey_enabled.toggled.connect(self._set_hotkey_enabled)
        self.hotkey_status = QLabel("Disabled. Opening NetVista never enables keyboard monitoring or starts clicks.")
        self.hotkey_status.setWordWrap(True)
        hotkey_form.addRow("Shortcut", key_row)
        hotkey_form.addRow(self.hotkey_enabled)
        hotkey_form.addRow(self.hotkey_status)
        hotkey_note = QLabel("Enable explicitly, then press your shortcut in another app to start or stop. Escape and F8 always stop and cannot be assigned. Other keys are not recorded; a plain letter can also reach the game.")
        hotkey_note.setWordWrap(True)
        hotkey_form.addRow(hotkey_note)
        body_layout.addWidget(hotkeys)
        scroll.setWidget(body)
        layout.addWidget(scroll, 1)

        safety = QLabel("Stop anytime with Escape, F8 or by moving the pointer to the top-left corner of your main screen. "
                        "The countdown gives you time to switch to the target app. Use only where automation is permitted; "
                        "some games block synthetic input or prohibit macros. Linux requires an X11 desktop; "
                        "Wayland is not supported. Windows games may reject synthetic input. On Mac, Start may need "
                        "Accessibility and Input Monitoring permission.")
        safety.setWordWrap(True)
        safety.setStyleSheet("color:#A7AFBB;font-size:11px")
        layout.addWidget(safety)
        self.status = QLabel("Ready. Nothing runs until you press Start.")
        self.status.setWordWrap(True)
        self.status.setObjectName("status")
        layout.addWidget(self.status)
        commands = QHBoxLayout()
        self.start_button = QPushButton("Start")
        self.start_button.setObjectName("primary")
        self.start_button.setMinimumHeight(38)
        self.start_button.clicked.connect(self.start_run)
        self.stop_button = QPushButton("Stop · Escape")
        self.stop_button.setObjectName("danger")
        self.stop_button.setMinimumHeight(38)
        self.stop_button.setEnabled(False)
        self.stop_button.clicked.connect(self.stop_run)
        commands.addWidget(self.start_button)
        commands.addWidget(self.stop_button)
        layout.addLayout(commands)
        self.escape_shortcut = QShortcut(QKeySequence("Escape"), self)
        self.escape_shortcut.setContext(Qt.ShortcutContext.WindowShortcut)
        self.escape_shortcut.activated.connect(self.stop_run)
        self.f8_shortcut = QShortcut(QKeySequence("F8"), self)
        self.f8_shortcut.setContext(Qt.ShortcutContext.WindowShortcut)
        self.f8_shortcut.activated.connect(self.stop_run)
        self.status_received.connect(self._receive_status)
        self.hotkey_status_received.connect(self._receive_hotkey_status)
        self.hotkey_toggle_received.connect(self._toggle_from_hotkey)
        self.hotkey_stop_received.connect(self._stop_from_hotkey)
        self.timer = QTimer(self)
        self.timer.setInterval(100)
        self.timer.timeout.connect(self._sync_run_state)
        self.timer.start()

    def _click_page(self) -> QWidget:
        page = QWidget()
        form = QFormLayout(page)
        form.setContentsMargins(18, 20, 18, 20)
        form.setSpacing(14)
        self.click_button = QComboBox()
        self.click_button.addItems(["left", "right", "middle"])
        self.click_count = QComboBox()
        self.click_count.addItem("Single click", 1)
        self.click_count.addItem("Double click", 2)
        self.fixed_position = QCheckBox("Use a fixed screen position")
        self.click_x = _number(-100_000, 100_000, 100)
        self.click_y = _number(-100_000, 100_000, 100)
        self.click_x.setEnabled(False)
        self.click_y.setEnabled(False)
        self.fixed_position.toggled.connect(self.click_x.setEnabled)
        self.fixed_position.toggled.connect(self.click_y.setEnabled)
        form.addRow("Mouse button", self.click_button)
        form.addRow("Click type", self.click_count)
        form.addRow("Position", self.fixed_position)
        form.addRow("Screen X", self.click_x)
        form.addRow("Screen Y", self.click_y)
        hint = QLabel("Without a fixed position, clicks follow the pointer. Coordinates use the desktop's screen coordinate system; "
                      "negative positions can address an additional screen.")
        hint.setWordWrap(True)
        hint.setStyleSheet("color:#A7AFBB")
        form.addRow(hint)
        return page

    def _macro_page(self) -> QWidget:
        page = QWidget()
        column = QVBoxLayout(page)
        column.setContentsMargins(16, 16, 16, 16)
        name_row = QHBoxLayout()
        self.macro_name = QLineEdit("Untitled macro")
        self.macro_name.setMaxLength(80)
        self.macro_name.setAccessibleName("Macro name")
        name_row.addWidget(self.macro_name, 1)
        load = QPushButton("Open…")
        save = QPushButton("Save…")
        load.clicked.connect(self.load_macro)
        save.clicked.connect(self.save_macro)
        name_row.addWidget(load)
        name_row.addWidget(save)
        column.addLayout(name_row)
        splitter = QSplitter(Qt.Orientation.Horizontal)
        list_panel = QWidget()
        list_column = QVBoxLayout(list_panel)
        list_column.setContentsMargins(0, 0, 8, 0)
        self.step_list = QListWidget()
        self.step_list.setAccessibleName("Macro steps")
        self.step_list.currentRowChanged.connect(self._select_step)
        list_column.addWidget(self.step_list, 1)
        ordering = QHBoxLayout()
        for title, handler in (("↑", lambda: self.move_step(-1)), ("↓", lambda: self.move_step(1)), ("Delete", self.delete_step)):
            button = QPushButton(title)
            button.setAccessibleName({"↑": "Move step up", "↓": "Move step down"}.get(title, title))
            button.clicked.connect(handler)
            ordering.addWidget(button)
        list_column.addLayout(ordering)
        splitter.addWidget(list_panel)
        edit_panel = QWidget()
        edit_form = QFormLayout(edit_panel)
        edit_form.setContentsMargins(8, 0, 0, 0)
        self.step_type = QComboBox()
        self.step_type.addItems(["click", "key", "wait"])
        self.step_type.currentTextChanged.connect(self._step_kind_changed)
        self.step_button = QComboBox()
        self.step_button.addItems(["left", "right", "middle"])
        self.step_clicks = QComboBox()
        self.step_clicks.addItem("Single click", 1)
        self.step_clicks.addItem("Double click", 2)
        self.step_fixed = QCheckBox("Fixed position")
        self.step_fixed.toggled.connect(self._step_kind_changed)
        self.step_x = _number(-100_000, 100_000, 100)
        self.step_y = _number(-100_000, 100_000, 100)
        self.step_key = QComboBox()
        self.step_key.addItems(KEY_NAMES)
        self.step_key.setCurrentText("space")
        self.step_wait = _number(1, 3_600_000, 100, " ms")
        for title, control in (("Step type", self.step_type), ("Mouse button", self.step_button),
                               ("Click type", self.step_clicks), ("Position", self.step_fixed), ("Screen X", self.step_x),
                               ("Screen Y", self.step_y), ("Key", self.step_key), ("Wait duration", self.step_wait)):
            edit_form.addRow(title, control)
        add = QPushButton("Add step")
        add.clicked.connect(self.add_step)
        self.update_step_button = QPushButton("Update selected step")
        self.update_step_button.clicked.connect(self.update_step)
        edit_form.addRow(add)
        edit_form.addRow(self.update_step_button)
        splitter.addWidget(edit_panel)
        splitter.setSizes([390, 380])
        column.addWidget(splitter, 1)
        help_text = QLabel("Build a sequence from clicks, single key taps and waits. Reorder the steps on the left. "
                           "Saving writes a portable .netvistamacro file, not executable code. No keystrokes are recorded.")
        help_text.setWordWrap(True)
        help_text.setStyleSheet("color:#A7AFBB;font-size:11px")
        column.addWidget(help_text)
        self._step_kind_changed()
        return page

    def _step_kind_changed(self, *_args) -> None:
        kind = self.step_type.currentText()
        for widget in (self.step_button, self.step_clicks, self.step_fixed):
            widget.setEnabled(kind == "click")
        for widget in (self.step_x, self.step_y):
            widget.setEnabled(kind == "click" and self.step_fixed.isChecked())
        self.step_key.setEnabled(kind == "key")
        self.step_wait.setEnabled(kind == "wait")

    def _editor_step(self) -> Step:
        kind = self.step_type.currentText()
        if kind == "click":
            return Step(kind="click", button=self.step_button.currentText(), clicks=self.step_clicks.currentData(),
                        x=self.step_x.value() if self.step_fixed.isChecked() else None,
                        y=self.step_y.value() if self.step_fixed.isChecked() else None)
        if kind == "key":
            return Step(kind="key", key=self.step_key.currentText())
        return Step(kind="wait", duration_ms=self.step_wait.value())

    @staticmethod
    def _step_label(index: int, step: Step) -> str:
        if step.kind == "click":
            position = "pointer" if step.x is None else f"({step.x}, {step.y})"
            detail = f"{step.button.capitalize()} {'double click' if step.clicks == 2 else 'click'} · {position}"
        elif step.kind == "key":
            detail = f"Tap {step.key}"
        else:
            detail = f"Wait {step.duration_ms:,} ms"
        return f"{index + 1:02d}   {detail}"

    def _refresh_steps(self, selected: int = -1) -> None:
        self.step_list.clear()
        self.step_list.addItems([self._step_label(i, step) for i, step in enumerate(self.steps)])
        self.step_list.setCurrentRow(selected)
        self.update_step_button.setEnabled(0 <= selected < len(self.steps))

    def _select_step(self, index: int) -> None:
        self.update_step_button.setEnabled(0 <= index < len(self.steps))
        if not 0 <= index < len(self.steps):
            return
        step = self.steps[index]
        self.step_type.setCurrentText(step.kind)
        self.step_button.setCurrentText(step.button)
        self.step_clicks.setCurrentIndex(1 if step.clicks == 2 else 0)
        self.step_fixed.setChecked(step.x is not None)
        if step.x is not None:
            self.step_x.setValue(int(step.x))
            self.step_y.setValue(int(step.y))
        self.step_key.setCurrentText(step.key)
        self.step_wait.setValue(step.duration_ms)
        self._step_kind_changed()

    def add_step(self) -> None:
        if len(self.steps) >= 1000:
            self.status.setText("A macro can contain up to 1,000 steps.")
            return
        try:
            step = self._editor_step()
        except ValueError as error:
            self.status.setText(str(error))
            return
        self.steps.append(step)
        self._refresh_steps(len(self.steps) - 1)

    def update_step(self) -> None:
        row = self.step_list.currentRow()
        if 0 <= row < len(self.steps):
            try:
                step = self._editor_step()
            except ValueError as error:
                self.status.setText(str(error))
                return
            self.steps[row] = step
            self._refresh_steps(row)

    def delete_step(self) -> None:
        row = self.step_list.currentRow()
        if 0 <= row < len(self.steps):
            del self.steps[row]
            self._refresh_steps(min(row, len(self.steps) - 1))

    def move_step(self, offset: int) -> None:
        row = self.step_list.currentRow()
        target = row + offset
        if 0 <= row < len(self.steps) and 0 <= target < len(self.steps):
            self.steps[row], self.steps[target] = self.steps[target], self.steps[row]
            self._refresh_steps(target)

    def load_macro(self) -> None:
        filename, _ = QFileDialog.getOpenFileName(self, "Open macro", str(Path.home() / "Downloads"),
                                                 "NetVista macro (*.netvistamacro);;JSON (*.json)")
        if not filename:
            return
        try:
            macro = read_macro(Path(filename))
            self.steps = list(macro.steps)
            self.macro_name.setText(macro.name)
            self._refresh_steps(0 if self.steps else -1)
            self.tabs.setCurrentIndex(1)
            self.status.setText(f"Opened {Path(filename).name}. Review it before pressing Start.")
        except (ValueError, OSError) as error:
            QMessageBox.warning(self, "Could not open macro", str(error))

    def save_macro(self) -> None:
        filename, _ = QFileDialog.getSaveFileName(self, "Save macro", str(Path.home() / "Downloads" / "Untitled.netvistamacro"),
                                                 "NetVista macro (*.netvistamacro)")
        if not filename:
            return
        if not Path(filename).suffix:
            filename += ".netvistamacro"
        try:
            write_macro(Path(filename), Macro(name=self.macro_name.text().strip() or "Untitled macro", steps=tuple(self.steps)))
            self.status.setText(f"Saved {Path(filename).name}.")
        except (ValueError, OSError) as error:
            QMessageBox.warning(self, "Could not save macro", str(error))

    def start_run(self) -> None:
        if self.controller.running:
            return
        try:
            if self.tabs.currentIndex() == 0:
                step = Step(kind="click", button=self.click_button.currentText(), clicks=self.click_count.currentData(),
                            x=self.click_x.value() if self.fixed_position.isChecked() else None,
                            y=self.click_y.value() if self.fixed_position.isChecked() else None)
                macro = Macro(name="Auto click", steps=(step,))
            else:
                if not self.steps:
                    self.status.setText("Add at least one macro step before pressing Start.")
                    return
                macro = Macro(name=self.macro_name.text().strip() or "Untitled macro", steps=tuple(self.steps))
            if self.hotkey_enabled.isChecked() and any(step.kind == "key" and step.key == self.hotkey_key.currentText().lower() for step in macro.steps):
                raise ValueError("A macro key step matches the enabled Start/Stop hotkey. Change that step or disable/reassign the hotkey before starting.")
            options = RunOptions(repeats=None if self.until_stopped.isChecked() else self.repeats.value(),
                                 interval_ms=self.interval_milliseconds(), start_delay_ms=self.delay.value() * 1000)
            started = self.controller.start(macro, options, notify=self.status_received.emit)
            if started:
                self.status.setText("Preparing… Escape always cancels this run.")
                self._sync_run_state()
        except (ValueError, RuntimeError) as error:
            self.status.setText(str(error))

    def stop_run(self) -> None:
        self.controller.stop()
        self.status.setText("Stop requested. No more steps will start.")
        self._sync_run_state()

    def _receive_status(self, message: str) -> None:
        self.status.setText(message)
        self._sync_run_state()

    def _sync_run_state(self) -> None:
        running = self.controller.running
        self.tabs.setEnabled(not running)
        self.run_group.setEnabled(not running)
        self.start_button.setEnabled(not running)
        self.stop_button.setEnabled(running)
        active = self.hotkey_controller.active
        self.hotkey_key.setEnabled(not active)
        for check in self.hotkey_modifiers.values():
            check.setEnabled(not active)

    def interval_milliseconds(self) -> float:
        # QDoubleSpinBox rounds displayed unit conversions. Clamp that final
        # rounding at the published bounds; the engine independently validates.
        return min(MAX_INTERVAL_MS, max(MIN_INTERVAL_MS, self.interval.value() * self._interval_factor))

    def _change_interval_unit(self) -> None:
        milliseconds = self.interval_milliseconds()
        self._interval_factor = float(self.interval_unit.currentData())
        previous = self.interval.blockSignals(True)
        self.interval.setDecimals(3 if self._interval_factor == 1 else 12)
        self.interval.setRange(MIN_INTERVAL_MS / self._interval_factor, MAX_INTERVAL_MS / self._interval_factor)
        self.interval.setValue(milliseconds / self._interval_factor)
        self.interval.setSingleStep(1 if self._interval_factor == 1 else 0.1)
        self.interval.blockSignals(previous)

    def _set_hotkey_enabled(self, enabled: bool) -> None:
        self._hotkey_generation += 1
        ticket = self._hotkey_generation
        if not enabled:
            self.hotkey_controller.disarm()
            self.controller.stop()
            self.hotkey_status.setText("Disabled. Re-enable explicitly to use the shortcut.")
            self._sync_run_state()
            return
        try:
            hotkey = Hotkey(self.hotkey_key.currentText().lower(), frozenset(name for name, check in self.hotkey_modifiers.items() if check.isChecked()))
            self.hotkey_status.setText("Enabling global shortcut… No clicks have started.")
            started = self.hotkey_controller.arm(hotkey,
                on_toggle=lambda: self.hotkey_toggle_received.emit(ticket),
                on_stop=lambda: self.hotkey_stop_received.emit(ticket), notify=lambda message: self.hotkey_status_received.emit(ticket, message))
            if not started:
                raise RuntimeError("The previous hotkey listener is still closing. Try again in a moment.")
        except (ValueError, RuntimeError) as error:
            self._clear_hotkey_checkbox()
            self.hotkey_status.setText(str(error))
        self._sync_run_state()

    def _save_hotkey_choice(self) -> None:
        key = self.hotkey_key.currentText().lower()
        modifiers = sorted(name for name, check in self.hotkey_modifiers.items() if check.isChecked())
        self.settings.setValue("hotkeyKey", key)
        self.settings.setValue("hotkeyModifiers", modifiers)

    def _clear_hotkey_checkbox(self) -> None:
        self._hotkey_generation += 1
        previous = self.hotkey_enabled.blockSignals(True)
        self.hotkey_enabled.setChecked(False)
        self.hotkey_enabled.blockSignals(previous)

    def _receive_hotkey_status(self, ticket: int, message: str) -> None:
        if ticket != self._hotkey_generation:
            return
        self.hotkey_status.setText(message)
        if message.startswith(("Hotkey unavailable", "Hotkey disabled")):
            self.controller.stop()
            self.hotkey_controller.disarm()
            self._clear_hotkey_checkbox()
        self._sync_run_state()

    def _toggle_from_hotkey(self, ticket: int) -> None:
        if ticket != self._hotkey_generation or not self.hotkey_enabled.isChecked() or not self.hotkey_controller.armed:
            return
        if self.controller.running:
            self.stop_run()
        else:
            self.start_run()

    def _stop_from_hotkey(self, ticket: int) -> None:
        if ticket == self._hotkey_generation:
            self.stop_run()

    def shutdown(self) -> bool:
        self._clear_hotkey_checkbox()
        self.hotkey_controller.disarm()
        self.controller.stop()
        self.controller.wait(2.0)
        self.hotkey_controller.wait(2.0)
        return not self.controller.running and not self.hotkey_controller.active

    def return_to_home(self) -> None:
        if not self.shutdown():
            self.status.setText("Waiting for Auto Clicker to stop before returning Home…")
            return
        self.hide()
        if self.on_show_home:
            self.on_show_home()

    def closeEvent(self, event: QCloseEvent) -> None:
        if not self.shutdown():
            self.status.setText("Waiting for the input worker to stop before closing…")
            event.ignore()
            return
        event.accept()
