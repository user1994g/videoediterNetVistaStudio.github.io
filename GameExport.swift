import Foundation

enum GameExportTarget: String { case threeJS = "Three.js (JavaScript)", python = "Python (Panda3D)" }

enum GameExporter {
    /// Export into a new directory only. Stage first so failed exports leave no partial game.
    static func export(_ project: GameProject, to destination: URL, target: GameExportTarget) throws {
        try project.validate()
        let levels = GameLevelEditing.canonicalLevels(project)
        let allObjects = levels.flatMap(\.objects)
        guard !allObjects.contains(where: { $0.scriptID != nil }) else {
            throw GameProjectError.invalid("C++ scripts currently run in macOS Game Maker. JavaScript/Python export does not yet compile them. Remove script attachments before exporting, or save the native project to keep all code and scenes.")
        }
        let fm = FileManager.default
        guard !fm.fileExists(atPath: destination.path) else { throw GameProjectError.invalid("Choose a new folder name. Export never replaces an existing game folder.") }
        let stage = destination.deletingLastPathComponent().appendingPathComponent(".netvista-export-" + UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: stage) }
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as! [String: Any]
        json["scenes"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(levels))
        json["activeSceneID"] = (project.activeSceneID ?? levels[0].id).uuidString
        var meshes: [String: Any] = [:]
        var compiledMeshes: [UUID: GameMesh] = [:]
        for id in Set(allObjects.compactMap(\.modelID)) {
            guard let asset = project.assets.first(where: { $0.id == id }) else { continue }
            let mesh = try GameMesh.read(asset); compiledMeshes[id] = mesh
            meshes[id.uuidString] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(mesh))
        }
        json["meshes"] = meshes
        var bindings: [String: Any] = [:]
        for object in allObjects {
            if let rig = object.rig, let modelID = object.modelID, let mesh = compiledMeshes[modelID] {
                bindings[object.id.uuidString] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(GameSkinBinding.make(mesh:mesh,rig:rig)))
            }
        }
        json["skinBindings"] = bindings
        json["assets"] = project.assets.map { ["id": $0.id.uuidString, "path": "assets/" + $0.path] }
        try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]).write(to: stage.appendingPathComponent("game.json"))
        for asset in project.assets {
            let url = stage.appendingPathComponent("assets/" + asset.path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try asset.data.write(to: url)
        }
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("game-runtime")
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("assets/game-runtime")
        let templates = bundled.flatMap { fm.fileExists(atPath: $0.path) ? $0 : nil } ?? source
        let files = target == .threeJS ? ["index.html","main.js","runtime.mjs","animation.mjs","skin-three.mjs","package.json","serve.mjs"] : ["game.py","engine.py","animation.py","requirements.txt"]
        for name in files { try fm.copyItem(at: templates.appendingPathComponent(name), to: stage.appendingPathComponent(name)) }
        let instructions = target == .threeJS ? "Install Node.js, then in this folder run:\n\n    npm install\n    npm start\n\nOpen http://localhost:8080 in a WebGL2-capable browser. Do not double-click index.html. The server binds to this computer only. To publish, upload this folder including node_modules/three/build (no server code is needed on static hosting)." : "Install Python 3.10–3.13, then in this folder run:\n\n    python3 -m venv .venv\n    # macOS/Linux: source .venv/bin/activate\n    # Windows: .venv\\Scripts\\activate\n    python -m pip install -r requirements.txt\n    python game.py\n\nOn Windows, use `py` if `python3` is unavailable. This is editable source, not a packaged executable."
        let readme = """
        # \(project.name) — exported from NetVista Studio Game Maker

        \(instructions)

        The scene, imported asset bytes and event/action rules are included. No NetVista installation is required.
        Start, every-frame, held-key, key-press, timer and contact-entry events run in object/rule order. Connected nodes follow wire order; conditions take only their Yes or No branch. Disconnected nodes never run.
        Move/rotate rates use seconds. Opacity uses 0–1. In 3D, Y is height and WASD moves on X/Z.
        Size multiplies the object's independent width, height and depth. Imported models start unit-normalized. Colours tint textures. Colliders use the scaled axis-aligned box, even when artwork is rotated.
        Camera: fixed at (0, 15, 17) looking at origin in 3D; 21 × 13 world-unit view in 2D.
        Variables and key/score/contact/variable branches, skinned character rigs, saved animation clips and sprite sheets are included. Character animation uses the selected clip; stopping returns to Idle when present. Animation restarts from its first frame when triggered again. No automatic player, score logic, floor, gravity or multiplayer is added.
        Screen Builder text and popup panels remain screen-space in both dimensions. Text is literal, not executable HTML. Show/Hide nodes control them. Say / show dialogue displays the target object's name and a timed message. Once after N seconds fires once per scene (including if enabled after its deadline); contact-entry events fire again after leaving and re-entering an area.
        Embedded WAV/MP3 speakers support autoplay, looping, volume, distance attenuation and left/right stereo pan from the first visible keyboard-controlled player (origin if none). This is simple positional audio, not HRTF/acoustic simulation. Play speaker is idempotent while playing; stop then play retriggers. One-shot completion permits another trigger. Restart and scene changes stop old voices. \(target == .threeJS ? "Browsers require the Enable game audio button before playback; gameplay can continue silently until you press it." : "The audio output device and a Panda3D audio backend must be available for sound.")
        All levels share the embedded asset library. Load scene nodes replace the active level at the end of a frame: score and variables carry over; level time, contacts, objects and animations restart. Restart returns to the initially exported level and clears gameplay state. C++ script execution currently runs only inside macOS Game Maker and attached C++ scripts must be removed before these source exports.
        Add the blocks you need in the editor. Stop/Play or restart the exported game to reset state.

        Third-party runtime: \(target == .threeJS ? "Three.js (MIT), https://threejs.org/" : "Panda3D (Modified BSD), https://www.panda3d.org/"). Dependencies download during installation.
        You are responsible for the rights to assets you import and distribute. Opening project files never runs imported scripts.
        """
        try Data(readme.utf8).write(to: stage.appendingPathComponent("README.md"))
        try fm.moveItem(at: stage, to: destination)
    }
}
