"""No real input controllers/listeners in these tests."""
import json
import os
import sys
import tempfile
import threading
import time
import unittest
from types import SimpleNamespace
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from netvista.autoclicker import (Macro, Step, RunOptions, RunController, read_macro, write_macro,
                                create_desktop_backend, _PynputBackend, Hotkey, HotkeyState,
                                HotkeyController, create_hotkey_backend, _key_name)


class FakeBackend:
    def __init__(self, stop, actions=None):
        self.stop, self.actions = stop, [] if actions is None else actions
        self.closed, self.began, self.safety = False, False, False

    def begin(self): self.began = True
    def check_safety(self):
        if self.safety: raise RuntimeError("Synthetic emergency stop")
    def execute(self, step): self.actions.append(step)
    def close(self): self.closed = True


class MacroTests(unittest.TestCase):
    def test_round_trip_all_steps(self):
        macro = Macro("Test macro", (Step("click", clicks=2), Step("click", x=-200, y=300), Step("key", key="f8"), Step("wait", duration_ms=500)))
        self.assertEqual(Macro.from_json(macro.to_json()), macro)
        with tempfile.TemporaryDirectory() as folder:
            target = Path(folder) / "safe.netvistamacro"
            write_macro(target, macro)
            self.assertEqual(read_macro(target), macro)
            self.assertEqual(len(list(Path(folder).iterdir())), 1)

    def test_bad_steps(self):
        for action in [lambda: Step("shell"), lambda: Step("click", clicks=True), lambda: Step("key", key="ctrl+alt+delete"),
                       lambda: Step("click", x=100), lambda: Step("wait", duration_ms=0), lambda: Step("click", x=0, y=0),
                       lambda: Step("click", x=float("nan"), y=1), lambda: Step("click", button="extra")]:
            with self.subTest(action=action), self.assertRaises(ValueError): action()

    def test_bad_macros_and_options(self):
        for action in [lambda: Macro("", (Step("click"),)), lambda: Macro("x", ()), lambda: Macro("x", (Step("click"),)*1001),
                       lambda: Macro("x\n", (Step("click"),)), lambda: RunOptions(repeats=0), lambda: RunOptions(repeats=True),
                       lambda: RunOptions(interval_ms=0), lambda: RunOptions(start_delay_ms=0)]:
            with self.subTest(action=action), self.assertRaises(ValueError): action()

    def test_import_is_data_not_code(self):
        valid = json.loads(Macro("Literal", (Step("click"),)).to_json())
        cases = ["not json", "[]", '{"format":"netvista-macro","version":1,"version":1}', "x"*1048577]
        for change in [dict(version=True), dict(version=2), dict(steps=[dict(type="shell", command="echo injected")]),
                       dict(steps=[dict(type="wait", duration_ms="100")]), dict(steps=[dict(type="click")]), dict(code="print(1)")]:
            cases.append(json.dumps({**valid, **change}))
        for source in cases:
            with self.subTest(source=source[:80]), self.assertRaises(ValueError): Macro.from_json(source)
        self.assertEqual(Macro.from_json(Macro("<script>alert(1)</script>", (Step("click"),)).to_json()).name, "<script>alert(1)</script>")

    def test_no_backend_constructed_by_controller(self):
        with patch("netvista.autoclicker.create_desktop_backend", side_effect=AssertionError("Unexpected input")):
            controller = RunController()
            self.assertFalse(controller.running)
            controller.stop()
            self.assertTrue(controller.wait(0))

    def test_finite_run(self):
        events, messages = [], []
        runner = RunController()
        backend = FakeBackend(runner.stop, events)
        self.assertTrue(runner.start(Macro("Test", (Step("click", clicks=2), Step("key", key="a"))), RunOptions(2,10,1000), lambda stop: backend, messages.append))
        self.assertTrue(runner.wait(4))
        self.assertEqual([s.kind for s in events], ["click","click","key"]*2)
        self.assertTrue(backend.began and backend.closed)
        self.assertTrue(messages[-1].startswith("Complete"))

    def test_stop_during_countdown_and_overlapping_start(self):
        runner = RunController()
        backend = FakeBackend(runner.stop)
        macro = Macro("Test", (Step("click"),))
        runner.start(macro, RunOptions(), lambda stop: backend)
        self.assertFalse(runner.start(macro, RunOptions(), lambda stop: backend))
        runner.stop()
        self.assertTrue(runner.wait(1))
        self.assertEqual(backend.actions, [])
        self.assertTrue(backend.closed)

    def test_long_wait_is_interruptible(self):
        runner = RunController()
        backend = FakeBackend(runner.stop)
        ready = threading.Event()
        def notify(message):
            if "Starting" in message: ready.set()
        runner.start(Macro("Wait", (Step("wait", duration_ms=3600000), Step("click"))), RunOptions(1,10,1000), lambda stop: backend, notify)
        ready.wait(1)
        time.sleep(1.1)
        runner.stop()
        self.assertTrue(runner.wait(0.5))
        self.assertEqual(backend.actions, [])

    def test_stop_between_double_clicks(self):
        runner = RunController()
        backend = FakeBackend(runner.stop)
        def execute(step):
            backend.actions.append(step)
            runner.stop()
        backend.execute = execute
        runner.start(Macro("Double", (Step("click", clicks=2),)), RunOptions(1,10,1000), lambda stop: backend)
        self.assertTrue(runner.wait(3))
        self.assertEqual(len(backend.actions), 1)

    def test_failed_safety_closes_and_preserves_reason(self):
        runner = RunController()
        backend = FakeBackend(runner.stop)
        backend.safety = True
        messages = []
        runner.start(Macro("Corner", (Step("click"),)), RunOptions(), lambda stop: backend, messages.append)
        self.assertTrue(runner.wait(1))
        self.assertTrue(backend.closed)
        self.assertEqual(backend.actions, [])
        self.assertIn("Synthetic emergency stop", messages[-1])

    def test_wayland_refused_before_import_or_input(self):
        with patch("netvista.autoclicker.sys.platform", "linux"), patch.dict(os.environ, {"XDG_SESSION_TYPE":"wayland"}):
            with self.assertRaisesRegex(RuntimeError, "Wayland"):
                create_desktop_backend(lambda: None)

    def test_keyboard_hook_failure_is_bounded(self):
        class FailedListener(threading.Thread):
            IS_TRUSTED = True
            def __init__(self, **kwargs): super().__init__()
            def run(self): pass
            def stop(self): pass
            def _mark_ready(self): pass
        controller = SimpleNamespace(position=(100,100))
        backend = _PynputBackend(SimpleNamespace(Controller=lambda:controller),
                                  SimpleNamespace(Controller=lambda:controller, Listener=FailedListener), lambda:None)
        with patch("netvista.autoclicker.LISTENER_READY_TIMEOUT", 0.01):
            with self.assertRaisesRegex(RuntimeError, "hook could not start"): backend.begin()
        backend.close()

    def test_stop_raised_by_safety_check_prevents_next_action(self):
        runner = RunController()
        backend = FakeBackend(runner.stop)
        backend.check_safety = runner.stop
        runner.start(Macro("Cancel", (Step("click"),)), RunOptions(), lambda stop: backend)
        self.assertTrue(runner.wait(1))
        self.assertEqual(backend.actions, [])

    def test_untrusted_listener_cleanup_does_not_join_unstarted_thread(self):
        class UntrustedListener(threading.Thread):
            IS_TRUSTED = False
            def __init__(self, **kwargs): super().__init__()
            def stop(self): pass
        controller = SimpleNamespace(position=(100,100))
        backend = _PynputBackend(SimpleNamespace(Controller=lambda:controller),
                                  SimpleNamespace(Controller=lambda:controller, Listener=UntrustedListener), lambda:None)
        with self.assertRaisesRegex(RuntimeError, "not permitted"): backend.begin()
        backend.close()

    def test_decimal_speed_bounds_and_nonfinite_values(self):
        self.assertEqual(RunOptions(interval_ms=0.1).interval_ms, 0.1)
        self.assertEqual(RunOptions(interval_ms=86_400_000).interval_ms, 86_400_000)
        self.assertEqual(RunOptions(interval_ms=0.125).interval_ms, 0.125)
        for value in (0, 0.01, -1, True, float("nan"), float("inf"), 86_400_001, "1"):
            with self.subTest(value=value), self.assertRaises(ValueError): RunOptions(interval_ms=value)

    def test_fast_run_progress_is_throttled_and_long_interval_cancels(self):
        runner = RunController()
        backend = FakeBackend(runner.stop)
        messages = []
        progress_times = []
        def notify(message):
            messages.append(message)
            if message.startswith("Running"): progress_times.append(time.monotonic())
        runner.start(Macro("Fast", (Step("click"),)), RunOptions(100,0.1,1000), lambda stop:backend, notify)
        self.assertTrue(runner.wait(6))
        self.assertEqual(len(backend.actions), 100)
        # Scheduling resolution differs across OSs. Test notification spacing,
        # not a promised execution rate; the first/final updates are immediate.
        for before, after in zip(progress_times, progress_times[1:-1]):
            self.assertGreaterEqual(after-before,0.09)
        runner = RunController()
        clicked = threading.Event()
        backend = FakeBackend(runner.stop)
        backend.execute = lambda step: clicked.set()
        runner.start(Macro("Slow", (Step("click"),)), RunOptions(2,86_400_000,1000), lambda stop:backend)
        self.assertTrue(clicked.wait(3))
        runner.stop()
        self.assertTrue(runner.wait(0.5))


class HotkeyTests(unittest.TestCase):
    def test_hotkeys_are_bounded_and_emergency_keys_reserved(self):
        self.assertEqual(Hotkey().label, "F6")
        self.assertEqual(Hotkey("a",frozenset(("ctrl","shift"))).label, "Ctrl+Shift+A")
        for key in ("escape","f8","f13","ctrl+a", ""):
            with self.subTest(key=key), self.assertRaises(ValueError): Hotkey(key)
        with self.assertRaises(ValueError): Hotkey("a",frozenset(("supersecret",)))

    def test_debounce_release_and_injected_events(self):
        state = HotkeyState(Hotkey())
        self.assertIsNone(state.press("f6", injected=True))
        self.assertEqual(state.press("f6"), "toggle")
        self.assertIsNone(state.press("f6"))
        state.release("f6", injected=True)
        self.assertIsNone(state.press("f6"))
        state.release("f6")
        self.assertEqual(state.press("f6"), "toggle")
        self.assertEqual(state.press("escape"), "stop")
        self.assertIsNone(state.press("escape"))
        self.assertEqual(state.press("f8"), "stop")

    def test_modifier_matching_keeps_left_and_right_separate(self):
        state = HotkeyState(Hotkey("a",frozenset(("ctrl","shift"))))
        self.assertIsNone(state.press("a")); state.release("a")
        state.press("ctrl_l"); state.press("ctrl_r"); state.release("ctrl_l")
        state.press("shift_l")
        self.assertEqual(state.press("a"), "toggle")
        state.release("a"); state.press("alt_l")
        self.assertIsNone(state.press("a"))
        state.press("z")
        self.assertNotIn("z", state.down, "Unrelated keys must not be retained")

    def test_key_names_normalize_without_text_capture(self):
        self.assertEqual(_key_name(SimpleNamespace(name="esc")), "escape")
        self.assertEqual(_key_name(SimpleNamespace(name="ctrl_l")), "ctrl_l")
        self.assertEqual(_key_name(SimpleNamespace(char="A")), "a")
        self.assertEqual(_key_name(SimpleNamespace(char="\x01")), "a")
        self.assertEqual(_key_name(SimpleNamespace(char=None,vk=65)), "a")
        self.assertIsNone(_key_name(SimpleNamespace(char="£")))

    def test_arming_is_explicit_and_callbacks_stop_after_disarm(self):
        controller = HotkeyController()
        self.assertFalse(controller.active)
        self.assertFalse(controller.armed)
        actions, made = [], []
        ready = threading.Event()
        class Hook:
            alive = False
            closed = False
            def begin(self): self.alive = True
            def close(self): self.alive = False; self.closed = True
        def factory(press, release):
            hook = Hook(); hook.press, hook.release = press, release; made.append(hook); return hook
        def notify(message):
            if message.startswith("Enabled"): ready.set()
        self.assertTrue(controller.arm(Hotkey(),lambda:actions.append("toggle"),lambda:actions.append("stop"),notify,factory))
        self.assertTrue(ready.wait(1))
        self.assertTrue(controller.armed)
        self.assertFalse(controller.arm(Hotkey(),lambda:None,lambda:None,backend_factory=factory))
        hook = made[0]
        hook.press("f6"); hook.press("f6"); hook.release("f6"); hook.press("f6",True)
        hook.press("escape"); hook.press("f8")
        self.assertEqual(actions, ["toggle","stop","stop"])
        controller.disarm(); self.assertTrue(controller.wait(1)); hook.release("f6"); hook.press("f6")
        self.assertEqual(actions, ["toggle","stop","stop"])
        self.assertTrue(hook.closed)
        self.assertFalse(controller.armed)

    def test_permission_failure_and_wayland_are_not_reported_as_armed(self):
        controller = HotkeyController()
        messages, stops = [], []
        def factory(*args): raise RuntimeError("Permission denied")
        controller.arm(Hotkey(),lambda:self.fail("Must not toggle"),lambda:stops.append(True),messages.append,factory)
        self.assertTrue(controller.wait(1))
        self.assertFalse(controller.armed)
        self.assertIn("Permission denied", messages[-1])
        self.assertEqual(stops,[True])
        with patch("netvista.autoclicker.sys.platform","linux"), patch.dict(os.environ,{"XDG_SESSION_TYPE":"wayland"}):
            with self.assertRaisesRegex(RuntimeError,"Wayland"): create_hotkey_backend(lambda:None,lambda:None)


if __name__ == "__main__": unittest.main()
