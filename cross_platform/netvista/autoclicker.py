"""Bounded, local-only macros. Importing this module never monitors or sends input.

The runner accepts an injected backend so tests cannot click the user's desktop.
Only an explicit Start constructs the real OS backend and temporary Escape hook.
"""
from __future__ import annotations

import json
import math
import os
import sys
import tempfile
import threading
import time
from dataclasses import dataclass, replace
from pathlib import Path
from typing import Callable

MAX_BYTES = 1024 * 1024
MAX_STEPS = 1000
LISTENER_READY_TIMEOUT = 3.0
MIN_INTERVAL_MS = 0.1
MAX_INTERVAL_MS = 86_400_000.0
HOTKEY_KEYS = tuple("abcdefghijklmnopqrstuvwxyz0123456789") + ("space",) + tuple(f"f{i}" for i in range(1, 13) if i != 8)
HOTKEY_MODIFIERS = frozenset(("ctrl", "alt", "shift", "cmd"))
KEYS = tuple("abcdefghijklmnopqrstuvwxyz0123456789") + (
    "space", "enter", "escape", "tab", "arrowup", "arrowdown", "arrowleft", "arrowright",
) + tuple(f"f{i}" for i in range(1, 13))


def _integer(value, low: int, high: int, label: str) -> int:
    if type(value) is not int or not low <= value <= high:
        raise ValueError(f"{label} must be a whole number from {low} to {high}.")
    return value


@dataclass(frozen=True)
class Step:
    kind: str
    button: str = "left"
    clicks: int = 1
    x: int | None = None
    y: int | None = None
    key: str = "space"
    duration_ms: int = 100

    def __post_init__(self):
        if self.kind not in ("click", "key", "wait"):
            raise ValueError("Choose click, key or wait; scripts are not supported.")
        if self.kind == "click":
            if self.button not in ("left", "right", "middle"):
                raise ValueError("Choose the left, right or middle mouse button.")
            _integer(self.clicks, 1, 2, "Click count")
            if (self.x is None) != (self.y is None):
                raise ValueError("A fixed position needs both X and Y.")
            if self.x is not None:
                _integer(self.x, -100000, 100000, "X")
                _integer(self.y, -100000, 100000, "Y")
                if 0 <= self.x <= 3 and 0 <= self.y <= 3:
                    raise ValueError("The top-left corner is reserved for emergency stop.")
        elif self.kind == "key":
            if self.key not in KEYS:
                raise ValueError("This key is not in the supported key list.")
        else:
            _integer(self.duration_ms, 1, 3600000, "Wait")

    def to_dict(self) -> dict:
        if self.kind == "click":
            return dict(type="click", button=self.button, clicks=self.clicks, x=self.x, y=self.y)
        if self.kind == "key":
            return dict(type="key", key=self.key)
        return dict(type="wait", duration_ms=self.duration_ms)


@dataclass(frozen=True)
class Macro:
    name: str
    steps: tuple[Step, ...]

    def __post_init__(self):
        if not isinstance(self.name, str) or not self.name.strip() or len(self.name) > 80:
            raise ValueError("Give the macro a name of 1–80 characters.")
        if any(ord(c) < 32 for c in self.name):
            raise ValueError("The macro name cannot contain control characters.")
        if not isinstance(self.steps, tuple) or not 1 <= len(self.steps) <= MAX_STEPS:
            raise ValueError(f"A macro needs 1–{MAX_STEPS} steps.")
        if not all(isinstance(step, Step) for step in self.steps):
            raise ValueError("Each macro step must be a supported action.")

    def to_json(self) -> str:
        return json.dumps(dict(format="netvista-macro", version=1, name=self.name,
                               steps=[step.to_dict() for step in self.steps]), indent=2, ensure_ascii=False)

    @classmethod
    def from_json(cls, source: str) -> Macro:
        if not isinstance(source, str) or len(source.encode("utf-8")) > MAX_BYTES:
            raise ValueError("Macro files must be smaller than 1 MB.")
        def pairs(items):
            out = {}
            for key, value in items:
                if key in out:
                    raise ValueError("Duplicate macro fields are not allowed.")
                out[key] = value
            return out
        try:
            data = json.loads(source, object_pairs_hook=pairs)
        except (json.JSONDecodeError, RecursionError) as error:
            raise ValueError("This is not a valid NetVista macro JSON file.") from error
        if not isinstance(data, dict) or data.get("format") != "netvista-macro" or type(data.get("version")) is not int or data["version"] != 1:
            raise ValueError("This is not a supported NetVista macro version.")
        if set(data) != {"format", "version", "name", "steps"}:
            raise ValueError("Unexpected macro fields; scripts and commands are not supported.")
        items = data["steps"]
        if not isinstance(items, list) or not 1 <= len(items) <= MAX_STEPS:
            raise ValueError(f"A macro needs 1–{MAX_STEPS} steps.")
        steps = []
        fields = {"click": {"type", "button", "clicks", "x", "y"}, "key": {"type", "key"}, "wait": {"type", "duration_ms"}}
        for item in items:
            if not isinstance(item, dict) or not isinstance(item.get("type"), str) or item["type"] not in fields:
                raise ValueError("Unknown macro action; only click, key and wait are supported.")
            if not set(item) <= fields[item["type"]]:
                raise ValueError("Unexpected macro action fields.")
            required = fields[item["type"]] - ({"x", "y"} if item["type"] == "click" else set())
            if not required <= set(item):
                raise ValueError("A macro action is missing its settings.")
            steps.append(Step(kind=item["type"], **{k: v for k, v in item.items() if k != "type"}))
        return cls(data["name"], tuple(steps))


def read_macro(path: str | Path) -> Macro:
    with open(path, "rb") as handle:
        source = handle.read(MAX_BYTES + 1)
    if len(source) > MAX_BYTES:
        raise ValueError("Macro files must be smaller than 1 MB.")
    try:
        return Macro.from_json(source.decode("utf-8"))
    except UnicodeError as error:
        raise ValueError("Macro files must be UTF-8 JSON.") from error


def write_macro(path: str | Path, macro: Macro) -> None:
    path = Path(path)
    encoded = macro.to_json().encode("utf-8")
    if len(encoded) > MAX_BYTES:
        raise ValueError("Macro files must be smaller than 1 MB.")
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(dir=path.parent, prefix=".netvista-macro-", delete=False) as handle:
            temporary = Path(handle.name)
            handle.write(encoded)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temporary, path)
    finally:
        if temporary and temporary.exists():
            temporary.unlink()


@dataclass(frozen=True)
class RunOptions:
    repeats: int | None = 100
    interval_ms: float = 100
    start_delay_ms: int = 3000

    def __post_init__(self):
        if self.repeats is not None:
            _integer(self.repeats, 1, 1000000, "Repeat count")
        if type(self.interval_ms) not in (int, float) or not math.isfinite(self.interval_ms) or not MIN_INTERVAL_MS <= self.interval_ms <= MAX_INTERVAL_MS:
            raise ValueError("Cycle interval must be between 0.1 ms and 24 hours.")
        _integer(self.start_delay_ms, 1000, 30000, "Start delay")


def _check_desktop_support():
    if sys.platform.startswith("linux"):
        if os.environ.get("XDG_SESSION_TYPE", "").lower() == "wayland" or os.environ.get("WAYLAND_DISPLAY"):
            raise RuntimeError("Global automation is unavailable on Wayland. Use an X11 desktop session; NetVista will not bypass Wayland security.")
        if not os.environ.get("DISPLAY"):
            raise RuntimeError("Auto Clicker needs an active X11 desktop, not a headless or SSH session.")
    if sys.platform == "darwin":
        import ctypes
        services = ctypes.CDLL("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices")
        services.AXIsProcessTrusted.restype = ctypes.c_bool
        if not services.AXIsProcessTrusted():
            raise RuntimeError("Enable Accessibility for this app in System Settings → Privacy & Security, then start again. No permission is requested on launch.")


def create_desktop_backend(stop: Callable[[], None]):
    """Called only inside an explicitly started run. Never requests elevation."""
    _check_desktop_support()
    try:
        from pynput import mouse, keyboard
    except ImportError as error:
        raise RuntimeError("Desktop input support is missing. Install the Auto Clicker dependencies or use a complete desktop build.") from error
    return _PynputBackend(mouse, keyboard, stop)


class _PynputBackend:
    def __init__(self, mouse, keyboard, stop):
        self.mouse_module, self.keyboard_module = mouse, keyboard
        self.mouse, self.keyboard = mouse.Controller(), keyboard.Controller()
        self.stop = stop
        self.listener = None

    def begin(self):
        def on_press(key, injected=False):
            # Observe only Escape while a run is armed. Never retain/type/log input.
            if not injected and key in (self.keyboard_module.Key.esc, self.keyboard_module.Key.f8):
                self.stop()
        ready = threading.Event()
        # pynput 1.8.2's wait() has no timeout. Its backend readiness hook is
        # bridged into a bounded Event so a denied/broken hook cannot hang Start.
        class ReadyListener(self.keyboard_module.Listener):
            def _mark_ready(self):
                super()._mark_ready()
                ready.set()
        self.listener = ReadyListener(on_press=on_press)
        if not getattr(self.listener, "IS_TRUSTED", True):
            raise RuntimeError("Emergency-stop keyboard access is not permitted. Enable Input Monitoring for this app before starting.")
        self.listener.start()
        if not ready.wait(LISTENER_READY_TIMEOUT) or not self.listener.is_alive():
            raise RuntimeError("Emergency-stop keyboard hook could not start. No clicks were sent; check desktop input permissions.")

    def check_safety(self):
        x, y = self.mouse.position
        if 0 <= x <= 3 and 0 <= y <= 3:
            raise RuntimeError("Emergency stop: cursor moved to the top-left corner.")
        if self.listener is not None and not self.listener.is_alive():
            raise RuntimeError("Emergency-stop listener stopped. Automation has been cancelled.")

    def execute(self, step: Step):
        if step.kind == "click":
            if step.x is not None:
                self.mouse.position = (step.x, step.y)
            button = getattr(self.mouse_module.Button, step.button)
            # Press/release always paired, including errors and cancellation.
            try:
                self.mouse.press(button)
            finally:
                self.mouse.release(button)
        elif step.kind == "key":
            aliases = {"escape": "esc", "enter": "enter", "arrowup": "up", "arrowdown": "down", "arrowleft": "left", "arrowright": "right"}
            key = step.key if len(step.key) == 1 else getattr(self.keyboard_module.Key, aliases.get(step.key, step.key))
            try:
                self.keyboard.press(key)
            finally:
                self.keyboard.release(key)

    def close(self):
        if self.listener:
            self.listener.stop()
            if self.listener.ident is not None:
                self.listener.join(timeout=1)
            self.listener = None


@dataclass(frozen=True)
class Hotkey:
    key: str = "f6"
    modifiers: frozenset[str] = frozenset()

    def __post_init__(self):
        if self.key not in HOTKEY_KEYS:
            raise ValueError("Choose a letter, number, Space or F1–F12. Escape and F8 are reserved for emergency stop.")
        if not isinstance(self.modifiers, frozenset) or not self.modifiers <= HOTKEY_MODIFIERS:
            raise ValueError("Choose Ctrl, Alt, Shift or Command modifiers.")

    @property
    def label(self):
        return "+".join([name.title() for name in ("ctrl", "alt", "shift", "cmd") if name in self.modifiers] + [self.key.upper() if self.key != "space" else "Space"])


class HotkeyState:
    """Data-only physical-key edge matcher. It never records text or sends input."""
    def __init__(self, hotkey: Hotkey):
        self.hotkey = hotkey
        self.down: set[str] = set()

    @staticmethod
    def modifier(name):
        for value in HOTKEY_MODIFIERS:
            if name in (value, value + "_l", value + "_r"):
                return value
        return None

    def press(self, name: str | None, injected=False):
        if injected or name is None or name in self.down:
            return None
        if name not in (self.hotkey.key, "escape", "f8") and self.modifier(name) is None:
            return None
        self.down.add(name)
        if name in ("escape", "f8"):
            return "stop"
        modifiers = frozenset(self.modifier(value) for value in self.down if self.modifier(value))
        if name == self.hotkey.key and modifiers == self.hotkey.modifiers:
            return "toggle"
        return None

    def release(self, name: str | None, injected=False):
        if not injected:
            self.down.discard(name)


def _key_name(key):
    name = getattr(key, "name", None)
    if name:
        return {"esc": "escape", "alt_gr": "alt_r"}.get(name, name)
    character = getattr(key, "char", None)
    if character and len(character) == 1:
        if 1 <= ord(character) <= 26:
            return chr(ord(character) + 96)
        value = character.lower()
        return "space" if value == " " else value if value in HOTKEY_KEYS else None
    vk = getattr(key, "vk", None)
    if type(vk) is int and (48 <= vk <= 57 or 65 <= vk <= 90):
        return chr(vk).lower()
    return None


def create_hotkey_backend(on_press, on_release):
    # This path is entered only after the user explicitly enables the shortcut.
    # It creates a keyboard hook, never a mouse/keyboard input controller.
    _check_desktop_support()
    try:
        from pynput import keyboard
    except ImportError as error:
        raise RuntimeError("Hotkey support is missing. Use a complete NetVista desktop build.") from error
    return _PynputHotkeyBackend(keyboard, on_press, on_release)


class _PynputHotkeyBackend:
    def __init__(self, keyboard, on_press, on_release):
        self.keyboard, self.on_press, self.on_release = keyboard, on_press, on_release
        self.listener = None

    def begin(self):
        ready = threading.Event()
        class ReadyListener(self.keyboard.Listener):
            def _mark_ready(self):
                super()._mark_ready()
                ready.set()
        self.listener = ReadyListener(
            on_press=lambda key, injected=False: self.on_press(_key_name(key), injected),
            on_release=lambda key, injected=False: self.on_release(_key_name(key), injected))
        if not getattr(self.listener, "IS_TRUSTED", True):
            raise RuntimeError("Hotkey access is not permitted. Enable desktop input permission before arming the shortcut.")
        self.listener.start()
        if not ready.wait(LISTENER_READY_TIMEOUT) or not self.listener.is_alive():
            raise RuntimeError("The global hotkey could not start. It is not enabled.")

    @property
    def alive(self):
        return self.listener is not None and self.listener.is_alive()

    def close(self):
        if self.listener:
            self.listener.stop()
            if self.listener.ident is not None:
                self.listener.join(timeout=1)
            self.listener = None


class HotkeyController:
    """A temporary opt-in global shortcut; inert until arm() is called."""
    def __init__(self):
        self._stop = threading.Event()
        self._lock = threading.Lock()
        self._thread = None
        self._armed = False

    @property
    def armed(self):
        with self._lock:
            return self._armed and not self._stop.is_set()

    @property
    def active(self):
        with self._lock:
            return self._thread is not None and self._thread.is_alive()

    def disarm(self):
        self._stop.set()

    def wait(self, timeout=None):
        with self._lock:
            thread = self._thread
        if thread and thread is not threading.current_thread():
            thread.join(timeout)
        return not self.active

    def arm(self, hotkey: Hotkey, on_toggle, on_stop, notify=lambda message: None, backend_factory=None):
        if not isinstance(hotkey, Hotkey):
            raise ValueError("Choose a valid hotkey first.")
        with self._lock:
            if self._thread and self._thread.is_alive():
                return False
            self._stop.clear()
            self._thread = threading.Thread(target=self._run, args=(hotkey, on_toggle, on_stop, notify, backend_factory or create_hotkey_backend), daemon=True, name="NetVista hotkey")
            self._thread.start()
        return True

    def _run(self, hotkey, on_toggle, on_stop, notify, factory):
        backend = None
        state = HotkeyState(hotkey)
        state_lock = threading.Lock()
        def press(name, injected=False):
            if not self.armed:
                return
            with state_lock:
                action = state.press(name, injected)
            if action == "stop": on_stop()
            elif action == "toggle": on_toggle()
        def release(name, injected=False):
            with state_lock:
                state.release(name, injected)
        try:
            backend = factory(press, release)
            backend.begin()
            if self._stop.is_set(): return
            with self._lock:
                self._armed = True
            notify(f"Enabled · {hotkey.label} toggles Start/Stop. Escape or F8 stops.")
            while not self._stop.wait(0.05):
                if not backend.alive:
                    raise RuntimeError("The global shortcut listener stopped. Re-enable the hotkey before using it.")
        except Exception as error:
            self._stop.set()
            on_stop()
            notify(f"Hotkey unavailable · {error}")
        finally:
            with self._lock:
                self._armed = False
            if backend:
                try: backend.close()
                except Exception: notify("Hotkey disabled. Quit NetVista before trying again; its listener did not close cleanly.")


class RunController:
    def __init__(self):
        self._stop = threading.Event()
        self._lock = threading.Lock()
        self._thread: threading.Thread | None = None

    @property
    def running(self) -> bool:
        with self._lock:
            return self._thread is not None and self._thread.is_alive()

    def stop(self) -> None:
        self._stop.set()

    def wait(self, timeout: float | None = None) -> bool:
        with self._lock:
            thread = self._thread
        if thread and thread is not threading.current_thread():
            thread.join(timeout)
        return not self.running

    def start(self, macro: Macro, options: RunOptions, backend_factory=None,
              notify: Callable[[str], None] = lambda message: None) -> bool:
        if not isinstance(macro, Macro) or not isinstance(options, RunOptions):
            raise ValueError("Choose a valid macro and run settings first.")
        with self._lock:
            if self._thread and self._thread.is_alive():
                return False
            self._stop.clear()
            self._thread = threading.Thread(target=self._run, args=(macro, options, backend_factory or create_desktop_backend, notify), daemon=True, name="NetVista Auto Clicker")
            self._thread.start()
        return True

    def _run(self, macro: Macro, options: RunOptions, factory, notify):
        backend = None
        failed = False
        def report(message):
            try:
                notify(message)
            except Exception:
                self._stop.set()
        def pause(seconds):
            end = time.monotonic() + seconds
            while not self._stop.is_set():
                backend.check_safety()
                if self._stop.is_set():
                    return False
                left = end - time.monotonic()
                if left <= 0:
                    return True
                self._stop.wait(min(left, 0.05))
            return False
        try:
            backend = factory(self.stop)
            backend.begin()
            for second in range(math.ceil(options.start_delay_ms / 1000), 0, -1):
                report(f"Starting in {second}… Press Escape or move to the top-left corner to stop.")
                if not pause(min(1, options.start_delay_ms / 1000 - (math.ceil(options.start_delay_ms / 1000) - second))):
                    return
            cycle = 0
            last_progress = 0.0
            while not self._stop.is_set() and (options.repeats is None or cycle < options.repeats):
                for step in macro.steps:
                    if not pause(step.duration_ms / 1000 if step.kind == "wait" else 0):
                        return
                    if step.kind != "wait":
                        for index in range(step.clicks if step.kind == "click" else 1):
                            if not pause(0.05 if index else 0):
                                return
                            if self._stop.is_set():
                                return
                            backend.execute(replace(step, clicks=1))
                cycle += 1
                progress_time = time.monotonic()
                if cycle == 1 or progress_time - last_progress >= 0.1 or cycle == options.repeats:
                    report(f"Running · {cycle:,}" + (f" / {options.repeats:,}" if options.repeats else "") + " cycles")
                    last_progress = progress_time
                if options.repeats is not None and cycle == options.repeats:
                    break
                if not pause(options.interval_ms / 1000):
                    return
            if not self._stop.is_set():
                report("Complete. No automation is active.")
        except Exception as error:
            failed = True
            self._stop.set()
            report(f"Stopped · {error}")
        finally:
            if backend:
                try:
                    backend.close()
                except Exception:
                    failed = True
                    report("Stopped. The input listener could not close cleanly; quit the app before trying again.")
            if self._stop.is_set() and not failed:
                report("Stopped. No automation is active.")
