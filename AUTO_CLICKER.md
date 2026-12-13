# Auto Clicker — inside NetVista Studio

A native desktop workspace inside the same NetVista Studio application as the
video, photo, game and modelling tools. Open **Studio Home → Auto Clicker** or
**Studio → Auto Clicker** on Mac. Windows/Linux have an Auto Clicker button on
Studio Home. It uses a tool window in the same application/process, not another
app or download. **Studio Home** stops automation before returning to the menu.
No iPad, iPhone or Android edition is included. Video projects are unchanged.

## Clicks and macros

- Pick left/right/middle, single/double click and current or fixed position.
- Set a decimal pause between cycles (**0.1 milliseconds–24 hours**) using
  milliseconds, seconds, minutes or hours. Small pauses request a speed, not a
  guarantee: OS scheduling, input processing and the target app limit throughput.
- Choose a repeat count (up to 1,000,000) or **Until stopped**,
  and 1–30 second countdown. The default is 100 clicks, 100 ms apart, after 3 s.
- Choose a **start/stop hotkey** (F6 by default), with optional modifiers, then
  explicitly tick **Enable hotkey**. Press it once to start and again
  to stop, including while the target app is focused. The chosen binding is
  remembered; its enabled/armed state is never restored on launch.
- **Escape and F8 are reserved emergency stops.** Holding the toggle key does
  not repeatedly restart the run. Returning Home, closing the tool or quitting
  Studio disarms it. A macro cannot use its own toggle key while that hotkey is
  enabled; choose another key or turn the hotkey off first.
- Build explicit click/key/wait sequences; add, edit, delete and reorder steps.
  A cycle replays all steps; wait steps add their own delays.
- Save/open `.netvistamacro` JSON files. This version accepts up to 1,000 steps
  and 1 MB. Files contain settings only, never executable scripts or commands.
- Press **Start** deliberately, then switch to the target app during countdown.
  **Stop**, physical **Escape**, moving the cursor into the primary screen's
  top-left corner, closing the utility or quitting Studio cancels the run.

The utility has no telemetry, cloud sync, credential storage or input recording.
It does not start with your computer. On Mac, explicit hotkey arming reserves
one shortcut with the OS. On Windows/X11 Linux, an explicitly armed listener
matches the selected key/modifiers and emergency keys without retaining text.
No global listener or shortcut is installed merely by opening the tool.
Function keys or modified shortcuts avoid interfering with ordinary game keys;
some Mac keyboards require Fn with function keys. Some shortcuts may already be
reserved by another application; choose a different one when registration fails.
Review imported macros before pressing Start: even plain click/key instructions
can act on whichever application has focus. Do not aim it at payment, account
or deletion controls. Never leave an active macro unattended.

## Platform support and limits

- **macOS:** native AppKit/CoreGraphics workspace in the regular Studio bundle.
  Use the dedicated Mac setup sheet to allow input control in System Settings;
  it does not request permission on launch. **Start** and hotkey arming stay
  disabled until macOS reports that this running app is allowed to send input.
  Permission belongs to NetVista Studio; no second app needs permission.
- **Windows:** native Qt Widgets and OS input through pynput. Run as a normal
  user. Elevated applications or games may reject synthetic events; the utility
  never tries to elevate, inject into a process or bypass anti-cheat.
- **Linux:** native Qt Widgets on an active **X11 desktop**. Global input and
  emergency keys are not supported under Wayland. Start fails closed with an
  explanation; do not run as root or disable system security to work around it.

Some games forbid automation. Only use macros where the game's rules permit it.
Compatibility with every game, keyboard layout or display arrangement is not
guaranteed. Fixed positions are desktop coordinates; test in a harmless target.

### Mac setup

The setup sheet provides **Open Mac Settings**, **Show App in Finder** and
**Check Again**. Reveal the running copy to avoid granting access to an old
download or backup instead. Follow the Mac's Privacy & Security controls to
enable NetVista Studio, then return to the app and check its status. Settings
labels can vary between macOS versions.

The Mac gate uses Core Graphics' `CGPreflightPostEventAccess()` to check the
specific permission for posting synthetic clicks and keystrokes, rather than
using broader Accessibility-client trust as a substitute. The explicit setup
action uses `CGRequestPostEventAccess()`; passive checks do not request access.
It does not request Input Monitoring or create an event tap for setup.

Permission is checked again when returning to the app, as well as while the
tool is open. Losing permission stops automation and disarms the hotkey.
Granting permission never starts a run or re-arms a shortcut: choose your
settings and start deliberately. Setup does not reset the Mac's permission
database, grant access automatically or change other apps' permissions.

This local beta is **ad-hoc signed and not notarized**. Rebuilding it can change
its code identity, so macOS may require approval again even when an old entry
still looks enabled. Consistent signing with a real Developer ID and Apple
notarization is the proper public-distribution path; the app cannot guarantee
that permissions will survive a local rebuild. Do not disable Mac security to
work around a stale entry.

Automated checks do not prove that a physical keyboard's background stop keys
or hotkey work on a particular Mac. Verify those with a short, finite run in a
harmless target before relying on background automation. Real website click
count and CPS measurements have not yet been completed for this build.

Apple references: [event-synthesizing permission](https://developer.apple.com/documentation/coregraphics/cgpreflightposteventaccess%28%29),
[Core Graphics versus Accessibility permissions](https://developer.apple.com/forums/thread/744440)
and [code identity and privacy choices](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements).

## Run or build

Mac native build:

```sh
sh build_app.sh
```

Windows/Linux source and build (Python 3.10+):

```sh
cd cross_platform
python -m venv .build-env
# Activate .build-env (Scripts/activate on Windows, bin/activate on Linux).
python -m pip install -r requirements-build.txt
python app.py
# Package the complete Studio app: sh build_linux.sh, or build_windows.ps1.
```

The portable build writes `cross_platform/dist/NetVistaStudio`. Extract the
whole packaged folder, not just its executable. The existing Studio build
workflow includes this workspace; there is no separate Auto Clicker package.
Local Mac builds are ad-hoc signed, not Apple-notarized public installers.

For local incremental builds only, `NETVISTA_BUILD_APP_PATH` can point to an
isolated `.app` staging copy and `NETVISTA_REUSE_MODELING_RUNTIME=1` reuses its
code-signature-checked helper after verifying the pinned source revision.
Release builds continue building the pinned helper from source by default.

Tests use injected fake input backends, never the actual mouse or keyboard:

```sh
QT_QPA_PLATFORM=offscreen python -m unittest discover -s cross_platform/tests -p 'test_autoclicker*.py' -v
```

## Shared macro format

Version 1 is data-only JSON:

```json
{
  "format": "netvista-macro",
  "version": 1,
  "name": "Example",
  "steps": [
    {"type": "click", "button": "left", "clicks": 1, "x": null, "y": null},
    {"type": "wait", "duration_ms": 250},
    {"type": "key", "key": "space"}
  ]
}
```

Both coordinates null means the current pointer. Fixed X/Y must be paired.
Supported keys are a–z, 0–9, space, enter, escape, tab, arrowup/down/left/right
and f1–f12. No arbitrary command execution or global recording is supported.

Implementation references: [pynput platform limitations](https://pynput.readthedocs.io/en/latest/limitations.html)
and [PyInstaller build configuration](https://pyinstaller.org/en/stable/spec-files.html).
