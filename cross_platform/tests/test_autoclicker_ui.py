"""No live input: the native UI runs exclusively against a fake controller."""
from __future__ import annotations

import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

try:
    from PySide6.QtCore import QCoreApplication, QEvent
    from PySide6.QtWidgets import QApplication
    from netvista.autoclicker_ui import AutoClickerWindow
    from netvista.autoclicker import Macro, Step
except ImportError:
    QApplication = None


class FakeController:
    def __init__(self):
        self.running = False
        self.calls = []

    def start(self, macro, options, **kwargs):
        if self.running:
            return False
        self.calls.append((macro, options, kwargs))
        self.running = True
        return True

    def stop(self):
        self.running = False

    def wait(self, timeout=None):
        return not self.running


class FakeHotkeyController:
    def __init__(self):
        self.active = self.armed = False
        self.calls = []
    def arm(self, hotkey, on_toggle, on_stop, notify):
        self.calls.append(hotkey)
        self.on_toggle, self.on_stop = on_toggle, on_stop
        self.active = self.armed = True
        notify(f"Enabled · {hotkey.label}")
        return True
    def disarm(self): self.active = self.armed = False
    def wait(self, timeout=None): return not self.active


class MemorySettings:
    def __init__(self): self.values = {}
    def value(self, key, default=None): return self.values.get(key, default)
    def setValue(self, key, value): self.values[key] = value


@unittest.skipIf(QApplication is None, "Qt dependencies not installed")
class AutoClickerUITests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.app = QApplication.instance() or QApplication([])

    def setUp(self):
        self.controller = FakeController()
        self.hotkeys = FakeHotkeyController()
        self.settings = MemorySettings()
        self.window = AutoClickerWindow(controller=self.controller,hotkey_controller=self.hotkeys,settings=self.settings)

    def tearDown(self):
        self.window.close()
        self.window.deleteLater()
        QCoreApplication.sendPostedEvents(None, QEvent.Type.DeferredDelete)
        self.app.processEvents()
        self.window = None

    def test_open_is_inert_and_finite_defaults_are_visible(self):
        self.assertFalse(self.controller.running)
        self.assertEqual(self.controller.calls, [])
        self.assertEqual(self.window.repeats.value(), 100)
        self.assertEqual(self.window.interval.value(), 100)
        self.assertEqual(self.window.delay.value(), 3)
        self.assertFalse(self.window.until_stopped.isChecked())
        self.assertFalse(self.window.stop_button.isEnabled())
        self.assertEqual(self.window.macro_name.maxLength(), 80)

    def test_click_start_snapshots_values_and_stop_unlocks_editor(self):
        self.window.fixed_position.setChecked(True)
        self.window.click_x.setValue(444)
        self.window.click_y.setValue(555)
        self.window.click_button.setCurrentText("right")
        self.window.click_count.setCurrentIndex(1)
        self.window.start_run()
        macro, options, _ = self.controller.calls[0]
        self.assertEqual(macro.steps, (Step(kind="click", button="right", clicks=2, x=444, y=555),))
        self.assertEqual(options.start_delay_ms, 3000)
        self.assertFalse(self.window.tabs.isEnabled())
        self.assertFalse(self.window.start_button.isEnabled())
        self.assertTrue(self.window.stop_button.isEnabled())
        self.window.start_run()
        self.assertEqual(len(self.controller.calls), 1)
        self.window.stop_run()
        self.assertTrue(self.window.tabs.isEnabled())
        self.assertFalse(self.controller.running)

    def test_macro_builder_edits_reorders_and_removes_steps(self):
        self.window.step_type.setCurrentText("wait")
        self.window.step_wait.setValue(250)
        self.window.add_step()
        self.window.step_type.setCurrentText("key")
        self.window.step_key.setCurrentText("a")
        self.window.add_step()
        self.assertEqual([step.kind for step in self.window.steps], ["wait", "key"])
        self.window.move_step(-1)
        self.assertEqual([step.kind for step in self.window.steps], ["key", "wait"])
        self.window.step_key.setCurrentText("space")
        self.window.update_step()
        self.assertEqual(self.window.steps[0].key, "space")
        self.window.delete_step()
        self.assertEqual(self.window.steps, [Step(kind="wait", duration_ms=250)])

    def test_empty_macro_and_reserved_corner_never_start(self):
        self.window.tabs.setCurrentIndex(1)
        self.window.start_run()
        self.assertEqual(self.controller.calls, [])
        self.assertIn("at least one", self.window.status.text())
        self.window.tabs.setCurrentIndex(0)
        self.window.fixed_position.setChecked(True)
        self.window.click_x.setValue(0)
        self.window.click_y.setValue(0)
        self.window.start_run()
        self.assertEqual(self.controller.calls, [])
        self.assertIn("emergency stop", self.window.status.text())

    def test_invalid_macro_step_does_not_change_the_list(self):
        self.window.step_fixed.setChecked(True)
        self.window.step_x.setValue(0)
        self.window.step_y.setValue(0)
        self.window.add_step()
        self.assertEqual(self.window.steps, [])
        self.assertIn("emergency stop", self.window.status.text())

    def test_native_roundtrip_preserves_steps_without_execution(self):
        self.window.steps = [Step(kind="key", key="f2"), Step(kind="wait", duration_ms=500)]
        self.window.macro_name.setText("Inventory loop")
        with tempfile.TemporaryDirectory(prefix="netvista-macro-ui-") as folder:
            filename = str(Path(folder) / "example.netvistamacro")
            with patch("netvista.autoclicker_ui.QFileDialog.getSaveFileName", return_value=(filename, "")):
                self.window.save_macro()
            self.window.steps = []
            with patch("netvista.autoclicker_ui.QFileDialog.getOpenFileName", return_value=(filename, "")):
                self.window.load_macro()
            self.assertEqual(self.window.macro_name.text(), "Inventory loop")
            self.assertEqual([step.kind for step in self.window.steps], ["key", "wait"])
            self.assertEqual(self.window.tabs.currentIndex(), 1)
            self.assertEqual(self.controller.calls, [])

    def test_until_stopped_is_explicit_and_close_stops(self):
        self.window.until_stopped.setChecked(True)
        self.assertFalse(self.window.repeats.isEnabled())
        self.window.start_run()
        self.assertIsNone(self.controller.calls[0][1].repeats)
        self.window.close()
        self.assertFalse(self.controller.running)

    def test_studio_home_stops_input_and_returns_without_new_process(self):
        homes = []
        self.window.on_show_home = lambda: homes.append("studio")
        self.window.show()
        self.window.start_run()
        self.assertTrue(self.controller.running)
        self.window.home_button.click()
        self.assertFalse(self.controller.running)
        self.assertFalse(self.window.isVisible())
        self.assertEqual(homes, ["studio"])

    def test_speed_units_preserve_requested_timing_and_allow_extremes(self):
        self.window.interval.setValue(0.1)
        self.window.start_run()
        self.assertAlmostEqual(self.controller.calls[-1][1].interval_ms,0.1)
        self.window.stop_run()
        self.window.interval.setValue(250)
        self.window.interval_unit.setCurrentText("seconds")
        self.assertAlmostEqual(self.window.interval.value(),0.25)
        self.window.interval.setValue(2.5)
        self.window.start_run()
        self.assertAlmostEqual(self.controller.calls[-1][1].interval_ms,2500)
        self.window.stop_run()
        self.window.interval_unit.setCurrentText("hours")
        self.window.interval.setValue(24)
        self.window.start_run()
        self.assertAlmostEqual(self.controller.calls[-1][1].interval_ms,86_400_000)

    def test_hotkey_requires_explicit_arming_and_toggles_once(self):
        self.assertFalse(self.window.hotkey_enabled.isChecked())
        self.assertEqual(self.hotkeys.calls,[])
        self.window.hotkey_key.setCurrentText("A")
        self.window.hotkey_modifiers["ctrl"].setChecked(True)
        self.window.hotkey_enabled.setChecked(True)
        self.assertEqual(self.hotkeys.calls[0].key,"a")
        self.assertEqual(self.hotkeys.calls[0].modifiers,frozenset(("ctrl",)))
        self.assertEqual(self.controller.calls,[])
        self.hotkeys.on_toggle()
        self.assertTrue(self.controller.running)
        self.hotkeys.on_toggle()
        self.assertFalse(self.controller.running)
        self.window.hotkey_enabled.setChecked(False)
        self.hotkeys.on_toggle()
        self.assertFalse(self.controller.running)

    def test_home_disarms_shortcut_and_late_callbacks_cannot_restart(self):
        self.window.hotkey_enabled.setChecked(True)
        toggle = self.hotkeys.on_toggle
        self.window.return_to_home()
        self.assertFalse(self.window.hotkey_enabled.isChecked())
        self.assertFalse(self.hotkeys.active)
        toggle()
        self.assertFalse(self.controller.running)

    def test_hotkey_permission_failure_is_visible_and_not_enabled(self):
        def failed_arm(hotkey, on_toggle, on_stop, notify):
            notify("Hotkey unavailable · Permission denied")
            return True
        self.hotkeys.arm = failed_arm
        self.window.hotkey_enabled.setChecked(True)
        self.assertFalse(self.window.hotkey_enabled.isChecked())
        self.assertIn("Permission denied",self.window.hotkey_status.text())
        self.assertFalse(self.controller.running)

    def test_only_shortcut_choice_is_remembered_not_armed_state(self):
        self.window.hotkey_key.setCurrentText("F2")
        self.window.hotkey_modifiers["shift"].setChecked(True)
        self.window.hotkey_enabled.setChecked(True)
        self.assertEqual(set(self.settings.values), {"hotkeyKey", "hotkeyModifiers"})
        other = AutoClickerWindow(controller=FakeController(),hotkey_controller=FakeHotkeyController(),settings=self.settings)
        try:
            self.assertEqual(other.hotkey_key.currentText(),"F2")
            self.assertTrue(other.hotkey_modifiers["shift"].isChecked())
            self.assertFalse(other.hotkey_enabled.isChecked())
            self.assertFalse(other.hotkey_controller.active)
        finally:
            other.close(); other.deleteLater()
            QCoreApplication.sendPostedEvents(None,QEvent.Type.DeferredDelete)

    def test_macro_cannot_emit_its_enabled_toggle_key(self):
        self.window.hotkey_enabled.setChecked(True)
        self.window.tabs.setCurrentIndex(1)
        self.window.steps = [Step(kind="key",key="f6")]
        self.window.start_run()
        self.assertEqual(self.controller.calls,[])
        self.assertIn("matches", self.window.status.text())

    def test_stale_hotkey_callbacks_cannot_affect_a_new_arming(self):
        self.window.hotkey_enabled.setChecked(True)
        stale_toggle, stale_stop = self.hotkeys.on_toggle, self.hotkeys.on_stop
        stale_ticket = self.window._hotkey_generation
        self.window.hotkey_enabled.setChecked(False)
        self.window.hotkey_enabled.setChecked(True)
        stale_toggle()
        self.assertFalse(self.controller.running)
        self.hotkeys.on_toggle()
        self.assertTrue(self.controller.running)
        stale_stop()
        self.window._receive_hotkey_status(stale_ticket, "Hotkey unavailable · old callback")
        self.assertTrue(self.controller.running)
        self.assertTrue(self.window.hotkey_enabled.isChecked())

    def test_hotkey_and_speed_controls_fit_small_desktop(self):
        self.window.resize(720,610)
        self.window.show()
        self.app.processEvents()
        self.assertLessEqual(self.window.minimumSizeHint().width(),720)
        self.assertLessEqual(self.window.start_button.geometry().right(),self.window.width())
        self.assertLessEqual(self.window.stop_button.geometry().right(),self.window.width())


if __name__ == "__main__":
    unittest.main()
