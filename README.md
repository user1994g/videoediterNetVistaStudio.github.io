# NetVista Studio

NetVista Studio is a native creative editor. The macOS edition is built with Swift, Cocoa, AVFoundation, SceneKit, SpriteKit, Core Image, and VideoToolbox. A native Qt/FFmpeg Windows and Linux beta lives in [`cross_platform`](cross_platform/README.md). The first standalone mobile video editors live in [`mobile`](MOBILE_RELEASE.md). These are native apps, not website wrappers.

## Project website

The combined website is maintained separately in [netvistastudio.io](https://github.com/user1994g/netvistastudio.io), checked out locally at `/Volumes/Crucial X9/400.github.io`. Its editor pages live in `editor/`. This repository contains the desktop app source, packaging, and GitHub release downloads—not the public website.

## Public beta download

**Mac patch: [1.4 Beta 9 — Steam sign-in and library](RELEASE_NOTES_BETA_9.md).** Apple Silicon only. Check [Releases](https://github.com/user1994g/videoediterNetVistaStudio.github.io/releases) for published builds. The other platforms remain on Beta 7.

Download **NetVista Studio 1.4 Beta 7** from the [GitHub Releases page](https://github.com/user1994g/videoediterNetVistaStudio.github.io/releases/tag/v1.4.0-beta.7). Downloads include macOS, Windows and Linux packages, an iPad IPA for AltStore Classic, and an Android APK for Samsung and other compatible devices. This is early beta software: keep backups. The first mobile editions focus on importing, previewing, trimming/reordering, saving and exporting videos; they do not include the desktop photo, modelling, game or advanced grading tools. See [Beta 7 release notes](RELEASE_NOTES_BETA_7.md) and [mobile installation/build instructions](MOBILE_RELEASE.md).

The current macOS beta is ad-hoc signed and therefore triggers a Gatekeeper warning. The repository includes a secure Developer ID signing and Apple notarization workflow; see [`MACOS_RELEASE.md`](MACOS_RELEASE.md). After the Apple credentials are configured and that workflow publishes a replacement ZIP, macOS users can open the download normally.

## Open the app

Double-click `NetVista Studio.app` in Finder.

### Studio Home (macOS)

The native welcome screen has artwork-led Video Editor and Photo Editor launch
tiles, a persistent workspace sidebar, and real recent-project search with
All / Video / Photos filters. Editors keep their own windows and document state.
Use **Studio Home** to switch without closing a project. The main area scrolls
on smaller displays; artwork stays proportional and controls remain usable.
The [design specification, research and artwork prompts](design/STUDIO_HOME.md)
document the mockup-to-native implementation.

## Game Maker (macOS beta)

The native scene-building workspace now includes 3D move handles, grid snapping,
independent object dimensions and colours, floor/wall primitives, searchable
objects/assets, six editable behaviour recipes, and Pause/Step/Restart with live
game-state inspection. Version-six game saves also preserve multiple levels,
C++ source, character recipes and editable animation clips;
older projects migrate when opened. This is still a small engine, not Unreal-level
feature parity.

Studio Home → **Game Maker** opens an empty 2D or 3D scene. Import PNG/JPG
sprites or 3D models, place them from Assets, and connect draggable visual nodes
with wires. **Scenes…** manages levels; **Sprite library…** supplies local starter
artwork and a pixel sprite drawing tool. Objects can also use explicitly enabled
**C++17** behavior scripts with real compiler output and a separate worker player.
**Make person** opens Character Studio for customisable low-poly people,
fitted humanoid rigs, Idle/Walk/Run/Wave presets and per-joint animation keyframes.
Add sprite-sheet animation,
conditions and variables. Select a sprite or model and press **Make WASD player**
for editable keyboard movement with speed and follow-camera controls. **Nodes…**
and **C++ Code…** open that object's behavior; a C++ movement template uses the
one-line `out.move_with_keys(in, 4.0)` helper.
**＋ Game tools…** adds native drag-and-drop screen text/popup layouts, dialogue
triggered by time, area entry or game progress, placed WAV/MP3 speakers and quick
leaves/tree/grass scenery. Screens and audio are saved in the project; no HTML
execution is needed. These presentation features also export with the game.
**Popup controls…** adds editable open/close-key rules with a startup visibility
setting, without hand-wiring or duplicating controllers when the setup is reused.
Each object has its own graph and scene-layer order. Preview with Play/Stop,
save embedded assets and behaviours in `.netvistagame`, or export a playable
**Native C++ / raylib**, **Three.js** or **Python/Panda3D** source project.
This is a small beta game engine, not a complete Unity/Godot replacement.
Character rigs, saved animation clips and sprite sheets export with scene
transitions. The native C++ target also includes attached C++ behaviors; Web and
Python exports reject those attachments instead of silently dropping them.
The native exporter uses credited, pinned raylib 5.5 for its window, input and
rendering backend, while NetVista retains its own editor, project and gameplay
systems. Exporting does not automatically compile or run source. See
[Game Maker guide and limits](GAME_MAKER.md). These new interfaces are in the
macOS beta; they have not been ported to Windows,
Linux or the mobile interfaces in this change.

## Game Runner (macOS beta)

Open **Studio Home → Game Runner → Steam games**. No manual Wine setup is
needed to start with Steam.

1. On a new Mac, select **Windows games** or **Mac games**, then **Download &
   open Steam**. NetVista downloads the selected components and prepares Steam.
   Already have Steam? Use **Open Steam / Sign in** or **Locate Steam…**. Verify
   any third-party [Sikarugir](https://github.com/Sikarugir-App/Sikarugir)
   wrapper before approving it. Use **Add Windows games…** to add Windows
   support alongside native Steam.
2. Sign in and complete Steam Guard in the Steam
   client itself. If already signed in, Steam uses the active session. Switch
   accounts or sign out in Steam. NetVista does not ask for passwords, read
   Steam login files, or link the Steam account to a NetVista account.
3. To see titles inside Game Runner, use **Sync my games…**. You can also do
   this before installing Steam. Sign in on Steam Community in the temporary
   window, verify the profile, choose **All Games**, clear any filters, then
   select **Import games**. Only titles and app IDs shown there are imported.
   The Steam website and the Steam desktop client have separate sessions.
   **My games** is a snapshot, not proof of ownership. **Installed** shows
   games on disk for any account using that installation. Re-sync after an
   account change. **Clear list** or close Game Runner to forget the snapshot.
   To sign out of the desktop client, use Steam itself. If Steam changes its
   page layout or a game is missing, use **Open Steam / Sign in** to access
   the client library, or paste a Steam store link or app ID into search.
4. Click **Install…** and confirm in Steam. Return to Game Runner after
   installation or press **Refresh** (⌘R), then click **Play**. The same Steam
   client handles game access, downloads, updates and launch requests.

Game Runner does not convert a game into a native Mac port; its compatibility
depends on the game, graphics APIs, DRM, and anti-cheat. Use **Game Maker** to
open and edit `.netvistagame` projects.

### What gets installed

The Windows option fetches [Wine Staging 11.23](https://github.com/Gcenx/macOS_Wine_builds/releases/tag/11.23)
and Valve’s installer (about 231 MB before Steam updates). Set aside 4 GB
plus game storage. [Rosetta](https://support.apple.com/en-gb/102527) may be
required on Apple silicon. NetVista keeps this installation and its games in
`~/Library/Application Support/NetVista Studio/Game Runner/Managed`, separate
from the app and any manual profiles. The Mac option downloads Valve’s native
bootstrapper (4.8 MB) to install `~/Applications/NetVista Studio/Steam.app`.
Clients download their own updates. Downloads are size- and SHA-256-checked
before use; the native app must also pass Valve signature verification. If
a published package changes, NetVista must update its verified package details.

### Advanced: manual Wine profiles and standalone games

1. From the [WineHQ macOS packages](https://github.com/Gcenx/macOS_Wine_builds/releases),
   choose a build such as [Wine Stable 11.0_1](https://github.com/Gcenx/macOS_Wine_builds/releases/tag/11.0_1).
   Unpack `Wine Stable.app` into `/Applications`. That stable release also lists
   a separate GStreamer runtime requirement. The Intel build needs
   [Rosetta on Apple silicon](https://support.apple.com/en-us/102527).
   Return to **Advanced** and refresh, or locate an existing Wine installation.
2. Create or select a named Windows profile. Profiles hold separate Windows
   drives and settings under `~/Library/Application Support/NetVista Studio/Game Runner/Profiles`.
   A profile is not a security sandbox. Only run executables you trust.
3. To use Steam, get the **Windows** `SteamSetup.exe` from [Valve](https://store.steampowered.com/about/).
   Run the installer in your chosen profile, then sign in and install a game
   in Windows Steam. NetVista does not handle your Steam credentials or purchases.
4. Back in Game Runner, refresh, then click **Use this profile**. For a
   standalone title, choose its `.exe` and run it in the selected profile.

To run the macOS launcher checks without Wine or a Steam account:

```sh
runner_check_dir=$(mktemp -d)
xcrun swiftc -module-cache-path "$runner_check_dir" -target arm64-apple-macos11.0 \
    GameRunnerRuntime.swift Tests/GameRunnerChecks.swift -o "$runner_check_dir/GameRunnerChecks"
"$runner_check_dir/GameRunnerChecks"
xcrun swiftc -module-cache-path "$runner_check_dir" -target arm64-apple-macos11.0 \
    GameRunnerRuntime.swift GameRunnerSteam.swift Tests/GameRunnerSteamChecks.swift -o "$runner_check_dir/SteamChecks"
"$runner_check_dir/SteamChecks"
xcrun swiftc -module-cache-path "$runner_check_dir" -target arm64-apple-macos11.0 \
    GameRunnerRuntime.swift GameRunnerCatalog.swift Tests/GameRunnerCatalogChecks.swift -o "$runner_check_dir/CatalogChecks"
"$runner_check_dir/CatalogChecks"
xcrun swiftc -module-cache-path "$runner_check_dir" -target arm64-apple-macos11.0 \
    GameRunnerRuntime.swift GameRunnerSteam.swift GameRunnerCatalog.swift GameRunnerLibraryView.swift \
    Tests/GameRunnerLibraryChecks.swift -o "$runner_check_dir/LibraryChecks"
"$runner_check_dir/LibraryChecks"
xcrun swiftc -module-cache-path "$runner_check_dir" -target arm64-apple-macos11.0 \
    GameRunnerNativeSteam.swift Tests/GameRunnerNativeSteamChecks.swift -o "$runner_check_dir/NativeSteamChecks"
"$runner_check_dir/NativeSteamChecks"
xcrun swiftc -module-cache-path "$runner_check_dir" -target arm64-apple-macos11.0 \
    AppUpdateService.swift GameRunnerRuntime.swift GameRunnerSteam.swift GameRunnerNativeSteam.swift \
    GameRunnerSetup.swift Tests/GameRunnerSetupChecks.swift -o "$runner_check_dir/SetupChecks"
"$runner_check_dir/SetupChecks"
xcrun swiftc -module-cache-path "$runner_check_dir" -target arm64-apple-macos11.0 \
    AppUpdateService.swift GameRunnerRuntime.swift GameRunnerSteam.swift GameRunnerNativeSteam.swift \
    GameRunnerSetup.swift GameRunnerStartView.swift GameRunnerCatalog.swift GameRunnerLibraryView.swift \
    GameRunnerSteamGames.swift GameRunnerWindow.swift Tests/GameRunnerStartChecks.swift -o "$runner_check_dir/StartChecks"
"$runner_check_dir/StartChecks"
xcrun swiftc -module-cache-path "$runner_check_dir" -target arm64-apple-macos11.0 \
    GameRunnerRuntime.swift GameRunnerSteamGames.swift Tests/GameRunnerSyncChecks.swift -o "$runner_check_dir/SyncChecks"
"$runner_check_dir/SyncChecks"
xcrun swiftc -module-cache-path "$runner_check_dir" -target arm64-apple-macos11.0 \
    AppUpdateService.swift GameRunner*.swift Tests/GameRunnerFlowChecks.swift -o "$runner_check_dir/FlowChecks"
"$runner_check_dir/FlowChecks"
```

These checks cover launch arguments and local fixtures, not whether a specific
Steam game plays on a particular Mac.

## App updates

- On macOS, the app checks at startup and every six hours while open. A new release offers **Update** and **Not right now**. Offline startup checks stay quiet.
- Press **Update** on Studio Home, in the Video Editor, or **Check for Updates…** in the app menu to check manually.
- Beta and full releases are compared using their complete release tag, so each newer beta correctly replaces the prior beta and a final release correctly replaces any beta.
- The macOS updater downloads to a private cache, verifies the published SHA-256 and size, checks the ZIP, bundle identity, version, processor and app signature, then stages the replacement next to the installed app.
- Open video/3D and layered photo work is captured before restart. The helper waits for the old process to quit, replaces that exact app path and reopens it. The previous app is retained until the new app confirms startup; failed installs can roll back. No ZIP unpacking or second app copy is needed.
- Recovery copies stay in `~/Library/Application Support/NetVista Studio/Update Recovery`. Original project files are not overwritten by recovery. Undo history and temporary selections are not restored.
- Active exports/renders must finish before updating. A read-only or translocated app must first be moved to a writable folder. Updates cannot bypass macOS permissions or Gatekeeper.
- This install-and-restart flow is macOS-only; the Windows/Linux beta retains its existing package download flow. See [updater implementation and release checks](UPDATING.md).

## Editing

- Import one or many video and audio files through the native file picker, or drag files from Finder directly onto the timeline.
- Drag Media Pool items onto the timeline as many times as needed.
- Move clips smoothly to any time or onto as many video and audio layers as the edit needs. A fresh empty layer appears automatically above the current highest layer.
- The timeline has a pinned time ruler and pinned track names, frame-accurate edge trimming, marquee and Command-click multi-selection, an 8-point magnetic snap guide, edge auto-scroll, and linked video/audio movement.
- Zoom with the **− / + / Fit** controls, pinch on a trackpad, or Option-scroll beneath the pointer. Track height can be changed separately with **H− / H+**.
- Use **Selection: Linked** to select video and sound together. Use **Selection: Single**, or Option-click, to select only the video or sound.
- Delete the visible selection with **Delete Selected**, Delete, or Backspace. Linked, single, and Command-click multi-selections are supported, and Undo restores clips, links, selection, and playhead position.
- **Remove selected media** removes an unused item from the Media Pool without deleting the original file. Media used by a timeline or 3D scene is protected until those uses are removed.
- Detach selected audio and move it independently to any audio layer.
- Use the Select Tool to move clips and the Blade Tool or **Cut at playhead** to split them.
- The monitor plays the assembled timeline, fits the full video inside the viewer, and updates the red playhead during playback.

## Creative tools

- On macOS, **Studio Home → 3D Editor** opens a separate polygon-modelling and sculpting workspace. Use ten brushes including Clay, Crease, Scrape and Mask, X symmetry, smoother continuous strokes, persistent sculpt masks, Shift-click face regions, connected region extrusion, proportional vertex editing, and subdivision. Save editable `.netvistamodel` projects or export OBJ geometry. See [the modelling guide](MODELING.md) for controls and current limitations; this is not a full Blender replacement.
- Sparse meshes now gain optional automatic sculpt detail, so clicking a cube's side actually deforms it. Add an original 48-part dragon starter at Draft/Balanced/High detail, flat or smooth-subdivide with budget checks, and join visible geometry. Optional rigid-body physics offers Play/Pause/Step/Reset and explicit undoable Bake. The [local modeling helper](MODELING_AI.md) has a built-in CPU runtime and a separately approved ~491 MB model download directly in the app—no Ollama setup. It proposes reviewed modeling steps, not finished text-to-mesh assets. Nothing downloads automatically.

- The Color page opens a separate resizable native Color Studio with interactive Lift, Gamma/Midtones, and Gain wheels, master/luma controls, exact RGB values, primary sliders, and preset looks.
- The advanced Colour workspace also provides a reorderable node stack, editable Master/RGB and hue/luma curves, HSL qualifiers with softness/invert controls, waveform/parade/histogram/vectorscope scopes, and portable 17³/33³/65³ `.cube` export.
- Import 3D `.cube` LUT files, preview them live, adjust their mix from 0–100%, remove them non-destructively, and apply one grade to one or many selected video clips. Imported LUT data is embedded in the project save so the look survives if the original `.cube` file moves.
- The Effects page opens a separate resizable native Effects Studio for position, scale, rotation, opacity, blur, sharpen, vignette, monochrome, sepia, glow, vintage, and keyframes.
- **Effects → Ultra Key** has improved green/blue-screen edge handling, shadow keying, real spatial Choke/Soften and spill cleanup. Optional **Download Model…** installs Apple's approximately 4.3 MB DeepLabV3 person segmentation model; enable **AI-assisted person cutout** afterwards. Video processing stays local, with the same path for preview and export. This is a people-specific vision model, not an LLM or fine-hair matting system. Nothing is downloaded automatically. See [AI cutout setup and limitations](AI_MATTING.md).
- Add transform, opacity, or volume keyframes at the playhead with smooth, linear, or hold interpolation.
- The macOS 3D Scene page provides a native workspace with objects, materials, lighting, shadows, reflections, camera controls, video planes, and live green-screen removal.
- The 3D inspector separates **Object**, **Rig**, and **World** tools. Choose **Move**, **Rotate**, or **Scale** above the viewport and drag to transform the selected object; Shift changes the movement/rotation axis. Choose **Orbit** to navigate again, or press **F** to frame the selection.
- Duplicate and delete scene objects from the outliner, with scene Undo/Redo. Delete/Backspace also removes the selected object while the viewport has focus. Object drags update existing animation tracks at the playhead; **Auto key** also starts a new track.
- The Rig tab offers **Key whole pose**, previous/next key navigation, and automatic bone-rotation keys. Click a visible rig joint to select it. Rig guides are editor-only and do not appear in exported scenes.
- Import your own OBJ, ABC, PLY, STL, USD, USDA, USDC, USDZ, DAE, or SCN models by button or drag-and-drop, then position, rotate, scale, tint, rename, or remove them like built-in objects.
- Build an editable map from native terrain/stage presets, choose an environment, and give scene objects Off, Static, Dynamic, or Kinematic physics with mass, gravity, friction, and bounce controls.
- Animate object transforms and the scene camera with a dedicated scene playhead and smooth, linear, or hold keyframes. The same evaluator drives the live viewport and offline scene render.
- For imported models, **Create / bind humanoid rig** builds a starter 17-joint skeleton with distance-weighted mesh binding. Select hands, arms, legs, head, or any other joint, pose it, and store bone-rotation keyframes; authored rigs are saved in the scene and restored for offline renders. Complex production skinning is still best prepared in a modelling tool.
- Add a video plane, click it in the scene, and enable Chroma Key to remove its green screen while it remains part of the 3D world.
- **Save 3D Work…** stores an editable `.netvistascene` without making a movie. Unrendered scenes also stay inside the main project and can be reopened from the saved-scene list.
- **Render Clip…** is optional. Use it only when you want a timeline-compatible ProRes movie of the 3D scene.

## Mods

- **Create Mod…** opens a guided native creator for themes, tool pages, and preset catalog references. Pick a template, edit its settings, preview locally, then Export or Test Install. The app generates the manifest/hashes and runs normal validation; test installs stay disabled until you enable them. See [the creator guide](MODDING.md).
- Open the **Mods** page to install a `.netvistamod` package by button or drag-and-drop, open the persistent Mods folder, and enable, disable, update, or remove installed mods.
- Mods are saved in the operating system's per-user app-data folder, not inside the signed application, so replacing NetVista Studio with an update does not erase them.
- Mods v1 are data-only and can apply bounded themes, provide declarative pages, and display checked catalog entries for future 3D props/maps and effect presets. Catalog assets are not inserted into scenes or clips automatically in this beta. Mods cannot silently run Python, JavaScript, Swift, native libraries, shell scripts, or executables inside the editor.
- Package paths, sizes, declared capabilities, app compatibility, dependencies, and SHA-256 file hashes are checked before installation. A new mod stays disabled until the user switches it on.
- See [`MODDING.md`](MODDING.md) for the creator format and a complete package example.

## Save and export

- Save complete projects as `.netvistastudio` files and standalone editable 3D scenes as `.netvistascene` files. Save and export dialogs open in Downloads by default while still allowing any other folder.
- Existing `.swiftediter` projects and `.swiftscene` scenes remain openable for backwards compatibility; new saves use the NetVista Studio formats.
- The Export page supports 720p, 1080p, 1440p, 4K, 8K, 16K and custom frame sizes, MP4 or MOV, H.264 or HEVC, 24/25/30/60 fps, AAC audio, hardware capability checks, progress, and cancellation. The Windows/Linux beta also offers 6K/12K presets, AV1, ProRes and MKV through FFmpeg.
- Export includes timeline placement, trims, layered video, transforms, keyframes, per-clip colour grades and effects, and mixed audio.
- Exports and 3D renders use safe staging files so cancellation or encoder failure does not destroy an existing movie at the selected destination.
- Imported 3D assets are referenced in place; NetVista Studio does not copy, modify, or delete the original model. Keep OBJ material and texture files beside the OBJ when moving the set.

## Share on your local network

- Press **Share** to start a temporary server and pairing code. The Share window shows the Mac's private local IP address and stable port, such as `http://192.168.1.118:8787/` (fallbacks through 8796).
- Open that exact address on an iPad, phone, or computer connected to the same Wi-Fi or wired LAN, then enter the six-digit code.
- Sharing never publishes the project to the internet and does not advertise `localhost` as the device address. Connections outside the Mac's current private subnet are rejected.
- If the router uses guest/client isolation, devices on the same Wi-Fi name may still be blocked from one another; use the main trusted network instead.
- The paired browser companion supports concurrent **Colour** and **3D Scene** editing slots, graded/native-scene sampled previews, primary grades, object transforms and primitives. The Mac remains the native project authority; save there to retain remote edits. Full desktop timeline/mesh/rig editing is not remotely available yet. See [LAN_COLLABORATION.md](LAN_COLLABORATION.md) for setup, limitations and connection checks.

## Build it again

### Native photo editor

The macOS Photos workspace now includes blank documents and presets, pixel painting and retouching tools, selection-aware editing, masks, folders, adjustment layers, sampled ABR tip import, and self-contained `.netvistaphoto` projects. Its compact menu/toolbar layout keeps layer opacity and blending in the Layers dock. See [the photo editor guide](PHOTO_EDITOR.md) for workflows, compatibility boundaries and regression checks. These additions are not yet ported to the Windows/Linux editor.

Run `sh build_app.sh` from this folder. The native sources include `NetVistaStudio.swift`, `StudioHome.swift`, `PhotoEditor.swift`, `PhotoRaster.swift`, `ProfessionalTimelineView.swift`, `AdvancedGrade.swift`, `AdvancedColorStudio.swift`, `CubeLUT.swift`, `EffectsStudio.swift`, `SceneEditor.swift`, `SceneRigging.swift`, `NativeTimelineExportEngine.swift`, `ExportWorkspace.swift`, `ShareServer.swift`, `SharePanel.swift`, `AppUpdateService.swift`, and the `Mod*.swift`/`ModsStudio.swift`/`StudioTheme.swift` mod system.

For Windows and Linux source/build instructions, see [`cross_platform/README.md`](cross_platform/README.md). GitHub Actions builds downloadable native packages for both operating systems.
