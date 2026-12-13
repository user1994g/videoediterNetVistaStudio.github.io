# Game Maker — scene building, visual logic and play testing

Studio Home → **Game Maker** → **2D Game** or **3D Game** opens an empty scene.
This is a native macOS development feature. Other editor windows remain open.

## Start with a playable game

In the Game Maker chooser, select **Starter Adventure · Mosswood Signal**,
then choose **2D Game** or **3D Game**. You can also open it from **Game tools**
inside an editor. It opens as a new, unsaved project; it never replaces the
game you already have open.

Press **Play**. Collect three gold markers with WASD or the arrow keys, walk
around the fallen stone, then enter the teal gate. In the lookout, reach the
amber beacon to complete the game. **E** opens the field guide; **Space** closes
it. **Stop** returns to editing. All movement, scenery, objectives, dialogue,
popups and links are editable with the same tools as your own project. There
are no script or asset downloads. Use **Save As** to make your own version.

## Make something move first

1. Open a **2D Game** or **3D Game**. Select your sprite/model, or leave the
   scene empty to create a starter player.
2. Press **Make WASD player** above the viewport. Set **Speed · units/sec**
   under Player Controls if needed. The setup creates ordinary editable nodes;
   it does not require compiling code, and repeating setup does not stack movement.
3. Press **Play**, click the game window and use **WASD or the arrow keys**.
   Release them to stop walking. **Follow player** keeps the native preview
   centred on your player; **Game camera** shows the fixed framing instead.
4. Press **Nodes…** to inspect or change the movement graph. For your own C++,
   press **C++ Code…** and choose the WASD example. Movement is now one line:

   ```cpp
   out.move_with_keys(in, 4.0);
   ```

   The helper handles dimension-specific axes, normalized diagonals and walking
   animation. It returns whether input is moving; an optional third argument
   `false` disables automatic animation. C++ still requires explicit Build & Enable.

**Add asset & write C++…** places an imported sprite/model and opens its source
directly. The source editor identifies which object its commands control. Code
on an empty logic object is useful for score/game rules; use a visible sprite or
model for movement you want to see. Do not add both a node movement controller
and a C++ movement controller unless you want their motions to add together.

## Scenes and levels

Use the **Scene** picker to switch the level you are editing. **Scenes…** opens
a draft manager to add empty levels, rename, duplicate or delete them. Apply
commits the changes in one undo step; Cancel discards the draft. A project can
have up to 32 levels and 2,000 objects in total. Assets and C++ source are shared.
Duplicating a level remaps its object IDs and node connections, including patrol
variables. Removing a level disables rules that referenced that destination.

Add a **Load scene / level** action node and choose its destination in the node's
settings. It can follow a contact, key press, timer or any other event. During
Play, the first transition ends the old frame, loads the new level and runs its
Start events on its next frame. Score and named variables carry across; local
time, destroyed objects, animation clocks and contacts reset. Stop restores the
level you were editing; Restart starts from that level again. These transitions
also work in Three.js and Python source exports.

**Level exit…** creates a walk-through link without hand-wiring. First make at
least two levels and put a player in each. In the source level, select the
player who triggers the exit and its destination. Use the turquoise marker
or choose an existing non-solid world object. You can require a minimum score.
Finish with **Apply level exit**, then place the marker where the player should
enter it. The rules are ordinary nodes; a score-gated exit still checks its
requirement while the player stands inside it. Place each destination's spawn
away from its own exits to avoid accidental transitions.

**Checkup…** looks for unfinished destinations, disconnected or disabled nodes,
and missing player or speaker setup. Select a result and use **Locate** to
jump to its level or object. Suggestions are optional; a game built without a
moving player is still valid. Checkup never repairs the project or runs code.

## Sprites and pixel art

**Sprite library…** offers original local artwork: a four-frame walking pixel
adventurer, coin, crate, grass, tree, leaf cluster and cloud. Add these to a 2D
level or use them as sprite planes in 3D. The adventurer includes an editable
movement/animation node graph; scenery has no hidden gameplay behavior.

The **Draw** tab creates transparent 16×16, 32×32 or 64×64 pixel sprites with a
pencil, eraser, colour picker and multiple-step undo/redo. Adding embeds its PNG
in the project. You can still import your own PNG/JPG images and sprite sheets.

**＋ Game tools…** also has direct **Add leaves**, **Add tree**, and **Add grass
tile** shortcuts. They place real editable scenery objects, not a background
image. Move or duplicate them in either dimension. **Scenes & levels…** opens
the same level manager; it does not create a second level system.

## Screen Designer: text and popup cards

Open **＋ Game tools… → Screen Designer · text & popups…**. Add **Text** for HUD
labels or a **Popup card** for a panel with a background. Drag to position it;
drag the bottom-right handle to resize. Its position and dimensions are relative
to the game window, not the world camera. Edit the message, font, colours,
background opacity and visibility in Properties. Reorder elements to control
which draws on top, or use local Undo/Redo. Apply commits one editor undo step;
Cancel leaves the project untouched.

Each element appears as an object in the Outliner. For a popup that opens later,
hide it initially, then target it with a **Show** node; a **Hide** node closes it.
For example, show it on level start and hide it when E is pressed. These are
native labels/panels, not an embedded website: text is literal and cannot run
HTML or JavaScript. They do not intercept the viewport's movement input. This
first screen tool does not include interactive form widgets or HTML imports.

For the quick route, select a screen element and press **Open / close keys…** in
Properties, or choose **＋ Game tools… → Popup controls · open / close keys…**.
Choose its open key, close key and startup visibility. **E to open / Space to
close** are useful defaults; WASD movement continues to work. Apply creates
three ordinary Show/Hide events, not a hidden UI system. Reopening this setup
updates those same rules and preserves their IDs/layout. Unrelated gameplay is
untouched. If you customise its wiring or add extra actions, keep editing it in
Nodes; setup will refuse to overwrite those changes. Changing startup visibility
in Properties or Screen Designer also updates its managed start rule.
Visibility-only edits retain any managed key events you have manually disabled;
explicitly applying Popup Controls enables that setup again.

These controls show and hide the card; they do not automatically pause the game
or turn the card into a mouse-driven menu.

## Dialogue, area triggers and game progress

Select a character, NPC, or empty trigger and choose **＋ Dialogue / timed text…**
in Properties, or use **＋ Game tools… → Dialogue…**. With no selected object,
the tool creates a Narrator logic object. Choose a message, display duration and
one of these triggers:

- Level start, once after a delay, or every N seconds.
- A chosen player entering the speaking object's box area. Position/resize the
  object to define the area. Leave and re-enter to trigger it again.
- A named progress variable reaching a threshold. This recipe speaks once and
  stores its own gate variable, so it does not restart the message every frame.

The result is ordinary editable event/action nodes. Double-click the event or
**Say / show dialogue** node to change it. Dialogue displays the target object's
name, expires after its duration and clears on level changes or restart. Text
dialogue is not automatic text-to-speech. A **Play speaker** node can trigger a
recorded voice at the same event. The existing **Add to variable**, score and
condition nodes let you build more detailed quest/progression rules.

## Place speakers and background sound

Choose **＋ Game tools… → Add speaker**, then import or select an embedded WAV or
MP3 in Properties. Alternatively, import a sound in Assets and double-click it
to place a speaker. Move the blue marker using the normal scene handles/numeric
X/Y/Z controls. Markers are editor guides, not visible game meshes.

Set volume, looping, audible radius and **Play at level start**. Distance mode
uses a linear fade and pans left/right around the first visible keyboard- or
C++-controlled actor, or the world origin if there is no controlled actor. Global mode is useful for
background music. This is positional stereo, not HRTF or an acoustic simulator.
**Play speaker / Stop speaker** nodes can target any configured speaker. Play
does not restart a voice that is already playing; Stop then Play retriggers it.
Audio pauses with the native preview or when its window loses focus, and stops
on restart, scene changes and close. Assets stay inside the `.netvistagame`.
Hiding a speaker mutes its voice without rewinding it; showing it restores sound
at the current playback position. An unreadable audio asset is reported without
stopping the game. Failed assets are cached for that session so repeating a Play
speaker node does not repeatedly decode the same broken file.
Web exports have an **Enable game audio** button to respect browser autoplay
rules. The native and Python exports do not need that browser permission step.

## C++ alongside nodes

Select an object → **Add C++ script…**. C++ Script Studio has syntax highlighting,
line numbers, templates, source import, compiler output and a quick API guide.
Write ordinary C++17 in `on_start` and `on_update`. Examples cover WASD movement,
rotation and bobbing. `nv::Input` exposes time, delta, object transforms and held
keys; `nv::Commands` changes the owning object, uses box-collision-aware movement,
updates score and triggers character/sprite animation. Node graphs run first;
asynchronous C++ results are applied on following native-player frames.

**Save source** only saves text. **Build & Enable C++…** asks for explicit trust,
compiles through Apple's Command Line Tools and enables that exact source for
this open editor session. Opening a project never enables or runs C++. Editing
source revokes its build authorization. Play creates separate worker programs;
Stop/restart/level changes end them. A hung or crashed worker is stopped and
reported in Live Game State. Rendering never waits on a C++ update.

**Important:** separate processes protect editor stability, not your computer's
security. C++ runs with your normal file and network access. Only enable code
you wrote or trust. The feature currently requires macOS and an installed C++
compiler; it is not available on the mobile interfaces. Limits: 32 scripts,
128 KB per file, 512 KB combined, and eight scripted objects playing at once.

**Export C++ source…** saves a new folder containing your `.cpp`, the NetVista
SDK header, worker source and instructions. This is behavior source, not a
standalone game. For a standalone game with attached C++ behaviors, choose
**Export game… → Native C++ · raylib**. Three.js/Python exports reject attached
C++ scripts before writing anything, because those targets do not run native
C++ behavior. Save `.netvistagame` to retain code, scenes and attachments.

## Build a scene

- **+ Object** adds a cube/rectangle, sphere/circle, empty object, floor/platform,
  or wall. Floors and walls include a solid box collider; nothing is added to a
  new scene until you choose it.
- **World Outliner** and **Content Browser** have independent search fields.
  Filtering the list does not delete or hide objects in the scene. A lightning
  indicator marks objects with behaviours.
- **Properties** has position, uniform Size, separate Width/Height/Depth,
  rotation, opacity, visibility, collision, texture and colour. Dimensions are
  multiplied by Size. Colour also tints an assigned texture.
- **Snap** and the grid-size selector control drag placement in both 2D and 3D.
  Choose 0.1, 0.5, 1 or 2 world units, or turn snapping off. Numeric fields allow
  exact positioning. One complete drag is one undo step.
- In 3D, select an object and drag its **red X, green Y or blue Z** handle.
  Drag the background to orbit, Option-drag to orbit over a handle, and scroll
  to zoom. An axis viewed end-on cannot be dragged; orbit to see it first.
- **F / Focus** frames the selected object; **Frame scene** includes all visible
  objects and their dimensions. **Game camera** returns to the export camera.
  2D scenes display the camera frame. Editing camera movement does not change
  the Web/Python export camera. Native preview and the C++ export offer player
  following as well as a fixed camera. Adding objects and rebuilding the scene preserve
  your editing view; Stop restores the view you had before Play.
- **Hide logic** gives the scene more room; **Show logic** brings back the graph.
- **⌘D** duplicates the selected object; Delete/Backspace removes it when the
  outliner or viewport has keyboard focus. Graph Delete removes only a node.
  Text fields retain ordinary text-editing shortcuts.

## Behaviour recipes

Select an object → **+ Behaviour recipe…**. Each recipe adds connected, editable
nodes instead of hidden scripts:

- **Player movement:** WASD / arrow movement at 4 units/second.
- **Continuous spin:** 60 degrees/second.
- **Patrol left / right:** move along X and reverse every 2 seconds. Each
  object's patrol has a separate variable, including duplicated objects.
- **Collect for score:** choose the collecting object; contact awards one point
  and destroys the pickup.
- **Hide when E is pressed:** a key-press event, not a repeating held-key action.
- **Return to spawn on Space:** return to the position recorded when you add it.

Recipes append to existing behaviours. Adding two movement recipes intentionally
adds two movement actions. **Make WASD player** instead reuses a standard
controller when present. All six recipes work in all three source export targets.

## Import and arrange

- **Import sprites / models…** accepts individual files or folders. Choose the
  whole asset folder to include all textures, material files and supporting files
  in your game save. PNG/JPG images appear as sprites;
  other imported files remain embedded as supporting assets.
- 3D model geometry: OBJ and ASCII/binary STL, plus DAE/SCN and ModelIO-supported
  PLY/USD/USDA/USDC/USDZ formats available on the Mac. Models are triangulated,
  centered, and normalized to one unit. FBX and glTF are not currently supported.
- Select an imported asset, then **Add asset to scene**. The source bytes and a
  portable normalized mesh are embedded; no original file is needed to reopen.
- Models currently use one material. UV coordinates are retained; assign an
  imported image in **Texture**. Source material files are stored when you import
  their folder, but multi-material shading and imported animation clips/skin
  weights are not retained. The Character Rig tools create a new rig.
- **World Outliner** selects the object to edit. Duplicate, delete, and ↑/↓ reorder
  objects. Later 2D entries draw in front. Reordering also changes runtime object
  execution order. Each object retains its own node graphs.
- 2D: drag sprites to place them, scroll to pan, Option-scroll to zoom. 3D: use
  the coloured handles or numeric Properties to place objects.

## Connect visual nodes

1. Select an object and press **+ Event** in the bottom graph panel.
2. Double-click the event (or select it and press **Edit**) to choose Start,
   Every frame, While key held, When key pressed, Timer, or Contact entry.
3. Press **+ Node** to add an action or condition. Ordinary actions connect after
   the selected regular node (or the end of an unbranched chain), preserving its
   continuation. Conditions require explicit Yes/No wiring when the branch is
   ambiguous; the hint under the graph explains whether the new node connected.
4. Drag a coloured output dot on the right of one node onto the left input dot
   of another. The wire now controls execution. Drag a node body to reposition
   it; double-click to edit its values and target object.
5. Conditions have green **Yes** and red **No** outputs. Connect each to its own
   action chain. Option-click an input dot to remove its incoming wires. Select
   a node and press **Delete** to remove it; deleting the event removes its graph.
6. Scroll to navigate the canvas; pinch to zoom. **Fit** zooms and scrolls to show the graph. The event picker switches between graphs on the selected object.

Actions include keyboard movement, scene/level changes, move/rotate per second, set position/size/
opacity, show, hide, destroy, add score, set/add a named variable, walk animation,
stop animation, and animate a sprite sheet. Branches test a held key (including
any movement key), score ≥ value, contact with a target, or named variable ≥ value.
Variables are shared game values, start at zero, and reset on Stop/Play.

Graphs execute in event order, following outgoing wires in creation order,
depth-first. A node executes at most once per event firing; disconnected nodes
never run. Cycles are rejected: use Every frame or Timer for repeating logic.
A target of **This object** acts on the graph's owner. Contact conditions compare
that owner with the chosen target. Contact-entry events fire once on entry;
key-press events fire once per press rather than every frame a key stays down.

Legacy ordered chains retain their behaviour and appear with wires automatically.
Moving nodes, wiring, changing values, deleting and duplicating participate in
Undo/Redo. Graph positions and connections are saved with the object.

## Rig and animate a character

In a **3D Game**, press **Make person…** in the World Outliner. Character Studio
opens a separate, resizable draft with three tabs:

- **Person:** change height, build, head size, arm/leg lengths and skin, shirt,
  trousers and hair colours. This generates an original, stylised low-poly person
  locally, including its mesh, palette texture and 16-joint skeleton. No account,
  model download or paid character service is needed.
- **Rig:** choose a joint (or click its guide) and fit its X/Y/Z bind position.
  For your own imported model, select it in the scene and choose **Rig & animate…**.
  Imported meshes should be upright, front-facing T-pose humanoids; their existing
  skeletons and animation clips are not imported.
- **Animate:** choose **Idle, Walk, Run or Wave**, or make a custom clip. Select a
  body joint, scrub the timeline, change its X/Y/Z rotation and add/update a pose
  key. Diamonds show saved poses; scrub, visit previous/next keys or delete a key.
  Edit duration and looping, then preview with Play. Keys interpolate linearly.

**Add person / Apply** commits the draft in one undo step. Cancel leaves your
scene unchanged. Edit an existing generated person to keep its recipe and clips.
Duplicated people can be edited independently. Body edits regenerate the mesh;
manual rig fitting should follow body proportion edits.

New people include an editable keyboard movement → moving-key branch → character
animation / stop graph. Press **Play** and use WASD or arrows; the selected
**Movement clip** plays while moving. Stopping returns to Idle when that clip
exists. **Add movement + walking** adds the same graph to imported characters and
does not duplicate an existing combined movement/animation recipe. Animation
clocks restart locally rather than jumping to the game's global elapsed time.

Generated people have explicit per-part bone assignments. Imported meshes use
four nearest bone-segment weights per vertex. Both deform actual geometry, not
just the whole object. This is a useful starter character workflow, not Unreal's
MetaHuman system: no facial rig, IK, motion retargeting, custom weight painting,
root-motion controller or photorealistic character generation is included.

## Animate a sprite

Import and place a sprite-sheet image. In Properties choose **Set up sprite
sheet**, then enter Columns, Rows, Frames and Frames / sec. Frames run left to
right, then top to bottom. **Add movement + animation** creates the same graph
layout as 3D characters, using the Animate sprite sheet node. Releasing the
movement keys stops the animation and restores its first frame. Sprite sheets
also work on sprite planes in a 3D scene.

## Save, play and export

**Save** writes one `.netvistagame` file with scene objects, embedded imported
files, portable model geometry, fitted rigs, sprite-sheet settings, node positions,
and all connections. Saves are atomic. Play owns separate state, so saving during
Play preserves your edited scene. Version-one and version-two projects migrate
when opened. Version-three projects also open with their original unit dimensions
and colours. Version-four, version-five and version-six projects also migrate.
New saves use **version seven**, so older app builds cannot silently discard
screens, speakers, dialogue, levels, C++ source, character recipes or animations.
Keep a separate copy if you need an old build.

**Play** runs the authored scene without changing your project. **Pause / Resume**
controls simulation; **Step** advances a paused game by exactly 1/60 second (with
no keys held). **Restart** resets time, score, variables and objects while staying
in the player. The **Live Game State** panel displays time, score, object count,
variables and the selected object's live transform. Stop or Escape restores the
authored objects and editor camera. Live state refreshes at a lower rate than
the viewport so it does not rebuild the inspector every frame.

**Export game…** asks for **Native C++ · raylib**, **Web · Three.js**, or
**Python · Panda3D**, then creates a new source folder.
Static models, sprites, event graphs, conditions, variables, authored character
rigs/clips and sprite-sheet animations export. Three.js uses a skinned mesh;
Panda3D uses native transform-blend skinning. The exported animation helpers use
the same bind data, keyframe interpolation and clip-local clocks as the editor.
The native C++ renderer uses the same rig data and interpolated joint poses.
Save the `.netvistagame` to preserve the editable project, not just its export.

The native target uses raylib 5.5, pinned to an exact upstream commit and archive
checksum, for window creation, input, textures and rendering. NetVista's project,
node runtime and script SDK remain its own; the export includes raylib's license
and attribution. CMake downloads that dependency on the first build. A C++17
compiler and CMake are required, and the generated README has platform commands.
Exporting never automatically builds or runs user code. Only compile trusted
scripts: exported callbacks run inside the game process and can hang or crash it.
Up to 64 C++ attachments can export. Initialize script state in `on_start`:
unlike the preview worker, native export global/static storage persists across
scene reloads. The native player follows a controlled actor by default; **C**
toggles the fixed camera and **R** restarts.

The exported README contains setup commands. Three.js requires Node.js; Python
requires its pinned Panda3D dependency. Exports are editable source, not installers.
The local web server binds to 127.0.0.1. Stop/Play or restart resets runtime state.

## Limits and checks

Up to 32 scenes. Web/Python use a fixed game camera; native preview and the C++
export also support following a player. Colliders are axis-aligned boxes; Set position
teleports. No automatic floor, gravity or multiplayer. Speakers require an
authored audio asset and an autoplay setting or node trigger. Up to 2,000 objects,
5,000 embedded files / 128 MB, 100,000 model triangles, 64 events and 64 nodes per
event, 256 wires per event, and 10,000 total action nodes. Undo retains 30 changes.

- `Tests/GameProjectChecks.swift`: portable assets, old-project migration,
  gameplay/collision, malformed data, atomic save/import and source export.
- `Tests/GameGraphChecks.swift`: wire traversal, branches, disconnected nodes,
  variables, key edges, animation commands, invalid graphs/rigs and save/reopen.
- `Tests/GameCanvasChecks.swift`: real mouse-event wiring, node dragging and
  input disconnection.
- `Tests/GameModelChecks.swift`: OBJ/STL import, saved geometry after source
  deletion, real skeletal binding, walking and rest pose.
- `Tests/GameEditorChecks.swift`: both native editors, graph duplication,
  Undo/Redo, filtered deletion, mouse-driven 3D handles, snapping, Pause/Step/Restart,
  camera restoration, Play isolation, character animation and viewport renders.
- `Tests/GameWorkflowChecks.swift`: recipes, version-three migration, dimensions,
  colour validation, stretched colliders, node insertion and source-export fixtures.
- `Tests/GameAnimationClockChecks.swift`: held-action continuity, clip restart,
  invalid delta times and bounded simulation steps.
- `Tests/GameSceneToolsChecks.swift` / `GameSceneToolsUIChecks.swift`: scene
  transactions, remapped graphs, sprite artwork, pixel strokes and draft behavior.
- `Tests/GameScriptingChecks.swift` / `GameScriptEditorChecks.swift`: real C++
  compilation, worker execution/timeouts, source revocation, diagnostics and UI.
- `Tests/GamePlayerSetupChecks.swift`: one-click WASD, diagonal normalization,
  repeated setup, custom-graph preservation and invalid-input rejection.
- `Tests/GamePresentationChecks.swift` / `GameDialogueRecipeChecks.swift`: saved
  screen/speaker components, migration, timings, area re-entry, progress latches,
  independent duplicates and state resets.
- `Tests/GameScreenBuilderChecks.swift` / `GameAudioChecks.swift`: real mouse
  layout dragging, draft Apply/Cancel, pointer passthrough, WAV decode/playback,
  pause/resume/stop and distance/stereo calculations.
- `Tests/GameDialogueSetupChecks.swift`: all five trigger form layouts, multiline
  messages, inline validation, missing-player errors, rejected commits and Cancel.
- `Tests/GamePopupControlsChecks.swift` / `GamePopupSetupChecks.swift`: keyboard
  edge events, startup visibility, idempotent setup, custom-rule protection,
  save/reopen, independent duplication and native Apply/Cancel recovery.
- `Tests/GameProjectLimitChecks.swift`: the global node limit counts all levels,
  including the live active scene rather than stale scene snapshots.
- `Tests/GameRuntimePlanChecks.swift`: prepared graph semantics, live collision
  candidates, replacement/reordering and a 1,500-actor simulation stress test.
- `Tests/GameStarterAdventureChecks.swift`: play the starter adventure using
  movement input, save/reopen it, and verify the portable export targets.
- `Tests/GameSpeakerNativeChecks.cpp`, `GameSpeakerPandaChecks.py` and
  `GameSpeakerWebChecks.mjs`: failed-asset isolation, correct pan/fade, hidden
  voice continuity, completion, pause/resume, restart and scene cleanup.
- `Tests/GameNativeExportChecks.swift` / `GameNativeRuntimeChecks.cpp`: native
  C++ source export, per-object scripts, node parity, scene changes, restart,
  hidden collisions and skeletal deformation matching the Swift runtime.
- `Tests/GameScenesExportChecks.*`: level transitions and all-level asset export.
- `Tests/GameExportChecks.mjs` / `.py`: existing source-runtime behaviour parity.
