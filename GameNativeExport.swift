import Foundation

/// A real C++/raylib source game, not a renamed web export or an editor worker.
/// Export writes inert source only; it never builds or runs attached C++ code.
enum GameNativeExporter {
    static let raylibCommit = "c1ab645ca298a2801097931d1079b10ff7eb9df8"
    static func export(_ project:GameProject,to destination:URL) throws {
        try project.validate()
        let levels = GameLevelEditing.canonicalLevels(project), objects = levels.flatMap(\.objects)
        let scripts = project.scripts ?? []
        guard objects.filter({ $0.scriptID != nil }).count <= 64 else { throw GameProjectError.invalid("Native C++ source export supports up to 64 scripted objects. Reduce script attachments before exporting.") }
        let fm = FileManager.default
        guard !fm.fileExists(atPath:destination.path) else { throw GameProjectError.invalid("Choose a new export folder. Native game export never overwrites an existing folder.") }
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("game-native-runtime")
        let source = URL(fileURLWithPath:#filePath).deletingLastPathComponent().appendingPathComponent("assets/game-native-runtime")
        let templates = bundled.flatMap { fm.fileExists(atPath:$0.path) ? $0 : nil } ?? source
        let required = ["runtime.hpp","main.cpp","state_check.cpp","CMakeLists.txt","THIRD_PARTY_NOTICES.md","licenses/raylib-LICENSE.txt"]
        for file in required { guard fm.fileExists(atPath:templates.appendingPathComponent(file).path) else { throw GameProjectError.invalid("The native export runtime is missing \(file). Reinstall the complete NetVista app.") } }
        var meshes: [UUID:GameMesh] = [:], meshOrder: [UUID] = []
        for id in Set(objects.compactMap(\.modelID)).sorted(by:{ $0.uuidString<$1.uuidString }) {
            guard let asset = project.assets.first(where:{ $0.id == id }) else { throw GameProjectError.invalid("A native export model is missing.") }
            meshes[id] = try GameMesh.read(asset); meshOrder.append(id)
        }
        // Generate everything first so an unsupported source cannot leave a partial export.
        let data = try projectSource(project,levels:levels,meshes:meshes,order:meshOrder)
        let stage = destination.deletingLastPathComponent().appendingPathComponent(".netvista-native-"+UUID().uuidString)
        try fm.createDirectory(at:stage,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:stage) }
        for file in required {
            let target = stage.appendingPathComponent(file)
            try fm.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true)
            try fm.copyItem(at:templates.appendingPathComponent(file),to:target)
        }
        try fm.createDirectory(at:stage.appendingPathComponent("assets"),withIntermediateDirectories:true)
        for asset in project.assets {
            let target = stage.appendingPathComponent("assets/"+asset.path)
            try fm.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true)
            try asset.data.write(to:target)
        }
        try Data(data.utf8).write(to:stage.appendingPathComponent("project_data.cpp"))
        try Data(GameScriptSDK.header.utf8).write(to:stage.appendingPathComponent("netvista.hpp"))
        try fm.createDirectory(at:stage.appendingPathComponent("scripts"),withIntermediateDirectories:true)
        var callbacks = "#include \"runtime.hpp\"\n"
        for (index,object) in objects.filter({ $0.scriptID != nil }).enumerated() {
            guard let script = scripts.first(where:{ $0.id == object.scriptID }) else { throw GameProjectError.invalid("A script attachment is missing its source.") }
            let file = "script_\(index).cpp", wrapper = "wrapper_\(index).cpp", namespace = "nv_attached_\(index)"
            try Data(script.source.utf8).write(to:stage.appendingPathComponent("scripts/"+file))
            let wrapped = standardHeaders+"\n#include \"netvista.hpp\"\nnamespace \(namespace) {\n#include \"\(file)\"\n}\nextern \"C\" void nv_start_\(index)(const nv::Input& in,nv::Commands& out) { \(namespace)::on_start(in,out); }\nextern \"C\" void nv_update_\(index)(const nv::Input& in,nv::Commands& out) { \(namespace)::on_update(in,out); }\n"
            try Data(wrapped.utf8).write(to:stage.appendingPathComponent("scripts/"+wrapper))
            callbacks += "extern \"C\" void nv_start_\(index)(const nv::Input&,nv::Commands&);\nextern \"C\" void nv_update_\(index)(const nv::Input&,nv::Commands&);\n"
        }
        callbacks += "namespace netvista { std::map<std::string,Script> makeScripts() { return {"
        callbacks += objects.filter({ $0.scriptID != nil }).enumerated().map { "{\(cpp($0.element.id.uuidString)),{nv_start_\($0.offset),nv_update_\($0.offset)}}" }.joined(separator:",")
        callbacks += "}; } }\n"
        // CMake always includes this wrapper even for games with no C++ scripts.
        try Data(callbacks.utf8).write(to:stage.appendingPathComponent("scripts/wrapper_callbacks.cpp"))
        try Data(readme(project.name).utf8).write(to:stage.appendingPathComponent("README.md"))
        try fm.moveItem(at:stage,to:destination)
    }

    private static func number(_ value:Double) -> String { value == 0 ? "0.0" : String(value) }
    private static func vector(_ x:Double,_ y:Double,_ z:Double)->String { "{\(number(x)),\(number(y)),\(number(z))}" }
    /// Fixed-width octal UTF-8 escaping cannot terminate literals or swallow
    /// following hex digits. Names and paths never become executable C++ syntax.
    static func cpp(_ text:String)->String {
        "\""+text.utf8.map { byte -> String in
            if byte == 34 { return "\\\"" }; if byte == 92 { return "\\\\" }; if byte == 63 { return "\\?" }
            if (32...126).contains(byte) { return String(UnicodeScalar(byte)) }
            return "\\"+String(repeating:"0",count:3-String(byte,radix:8).count)+String(byte,radix:8)
        }.joined()+"\""
    }
    private static func projectSource(_ project:GameProject,levels:[GameLevel],meshes:[UUID:GameMesh],order:[UUID]) throws -> String {
        let meshIndices = Dictionary(uniqueKeysWithValues:order.enumerated().map { ($0.element,$0.offset) })
        func action(_ a:GameAction)->String { "{\(cpp(a.id.uuidString)),\(cpp(a.kind.rawValue)),\(cpp(a.targetID?.uuidString ?? "")),\(number(a.x)),\(number(a.y)),\(number(a.z)),\(number(a.value)),\(cpp(a.text ?? ""))}" }
        func rule(_ r:GameRule)->String {
            let actions = r.actions.map(action).joined(separator:",")
            let wires = (r.graph?.wires ?? []).map { "{\(cpp($0.from.uuidString)),\(cpp($0.port.rawValue)),\(cpp($0.to.uuidString))}" }.joined(separator:",")
            return "{\(cpp(r.id.uuidString)),\(cpp(r.event.rawValue)),\(cpp(r.key)),\(cpp(r.otherID?.uuidString ?? "")),\(number(r.interval)),\(r.enabled),\(r.graph != nil),{\(actions)},{\(wires)}}"
        }
        func rig(_ r:GameCharacterRig?)->String {
            guard let r else { return "{}" }
            let joints = r.joints.map { "{\(cpp($0.name)),\($0.parent ?? -1),\(vector($0.x,$0.y,$0.z))}" }.joined(separator:",")
            let clips = (r.clips ?? []).map { clip in
                let keys = clip.keyframes.map { "{\($0.joint),\(number($0.time)),\(vector($0.x,$0.y,$0.z))}" }.joined(separator:",")
                return "{\(cpp(clip.id.uuidString)),\(cpp(clip.name)),\(number(clip.duration)),\(clip.loop),{\(keys)}}"
            }.joined(separator:",")
            return "{{\(joints)},\(number(r.speed)),\(number(r.stride)),{\(clips)},\(cpp(r.activeClipID?.uuidString ?? ""))}"
        }
        func object(_ o:GameObject)->String {
            let image = o.imageID.flatMap { id in project.assets.first(where:{ $0.id == id }) }.map { "assets/"+$0.path } ?? ""
            let sheet = o.spriteSheet ?? GameSpriteSheet()
            var skin = "{}"
            if let r=o.rig,let id=o.modelID,let mesh=meshes[id] {
                let binding=GameSkinBinding.make(mesh:mesh,rig:r)
                skin="{{"+binding.indices.map(String.init).joined(separator:",")+"},{"+binding.weights.map { number(Double($0))+"f" }.joined(separator:",")+"}}"
            }
            let s = o.screen ?? GameScreenElement(), speaker = o.speaker ?? GameSpeaker()
            let audio = speaker.assetID.flatMap { id in project.assets.first(where:{ $0.id == id }) }.map { "assets/"+$0.path } ?? ""
            let screen = "{\(cpp(s.text)),\(number(s.x)),\(number(s.y)),\(number(s.width)),\(number(s.height)),\(number(s.fontSize)),\(cpp(s.textColour)),\(cpp(s.backgroundColour)),\(number(s.backgroundOpacity))}"
            let sound = "{\(cpp(audio)),\(number(speaker.volume)),\(number(speaker.radius)),\(speaker.loop),\(speaker.autoplay),\(speaker.spatial)}"
            return "{\(cpp(o.id.uuidString)),\(cpp(o.name)),\(cpp(o.kind.rawValue)),\(vector(o.x,o.y,o.z)),\(number(o.size)),\(vector(o.scaleX,o.scaleY,o.scaleZ)),\(number(o.rotation)),\(number(o.opacity)),\(o.visible),\(o.solid),\(cpp(o.colour ?? "")),\(cpp(image)),\(o.modelID.flatMap { meshIndices[$0] } ?? -1),{\(o.rules.map(rule).joined(separator:","))},\(rig(o.rig)),{\(sheet.columns),\(sheet.rows),\(sheet.frames),\(number(sheet.fps))},\(o.spriteSheet != nil),\(skin),\(o.screen != nil),\(screen),\(o.speaker != nil),\(sound)}"
        }
        var result="#include \"runtime.hpp\"\nnamespace netvista { Project makeProject() { Project p; p.name=\(cpp(project.name));p.threeD=\(project.dimension == .threeD);p.active=\(cpp(project.activeSceneID?.uuidString ?? levels[0].id.uuidString));\n"
        for id in order { let mesh=meshes[id]!
            result += "p.meshes.push_back({{"+mesh.positions.map { number(Double($0))+"f" }.joined(separator:",")+"},{"+mesh.uv.map { number(Double($0))+"f" }.joined(separator:",")+"}});\n"
        }
        for level in levels { result += "p.levels.push_back({\(cpp(level.id.uuidString)),\(cpp(level.name)),{\(level.objects.map(object).joined(separator:","))}});\n" }
        return result+"return p; } }\n"
    }

    private static let standardHeaders = ["algorithm","any","array","atomic","bitset","cassert","cctype","cerrno","cfenv","cfloat","charconv","chrono","cinttypes","ciso646","climits","clocale","cmath","codecvt","complex","condition_variable","csetjmp","csignal","cstdalign","cstdarg","cstdbool","cstddef","cstdint","cstdio","cstdlib","cstring","ctime","cuchar","cwchar","cwctype","deque","exception","execution","filesystem","forward_list","fstream","functional","future","iomanip","initializer_list","ios","iosfwd","iostream","istream","iterator","limits","list","locale","map","memory","memory_resource","mutex","new","numeric","optional","ostream","queue","random","ratio","regex","scoped_allocator","set","shared_mutex","sstream","stack","stdexcept","streambuf","string","string_view","system_error","thread","tuple","type_traits","typeindex","typeinfo","unordered_map","unordered_set","utility","valarray","variant","vector"].map { "#if __has_include(<\($0)>)\n#include <\($0)>\n#endif" }.joined(separator:"\n")

    private static func readme(_ name:String)->String {
        """
        # \(name) — NetVista native C++ game

        This is a real standalone C++17 game using raylib for rendering, windowing,
        textures and keyboard input. NetVista supplies its own scene model, node
        interpreter, skeletal animation and behaviour SDK. raylib is not NetVista's
        original work: see THIRD_PARTY_NOTICES.md and licenses/raylib-LICENSE.txt.

        ## Build

        Install a C++17 compiler and CMake 3.24 or newer. On macOS, install Apple's
        Command Line Tools. Windows can use Visual Studio's C++ tools; Linux needs
        its graphics/window development packages. In this folder run:

            cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
            cmake --build build --config Release -j 4

        The first configure downloads the exact pinned raylib 5.5 source archive
        from its official GitHub repository and checks its SHA-256. It is not a
        moving branch, shell installer or automatic app download. To build offline,
        provide an extracted matching source with
        `-DFETCHCONTENT_SOURCE_DIR_RAYLIB=/path/to/raylib`.

        Run `build/netvista_game` (Windows multi-configuration builds commonly put
        `netvista_game.exe` in `build/Release`). Keep its adjacent `assets` folder
        when moving/distributing it. This exports source, not a signed installer.
        The executable uses WASD/arrows, C to toggle player-follow camera, R to
        restart and Esc to quit. Follow finds the first visible object with its
        own keyboard movement nodes or an attached C++ script.

        ## Code and behavior

        Your attached C++ sources are in `scripts/`. They compile into the game;
        no NetVista app or separate worker is required at runtime. Each attached
        object receives a separate wrapper namespace so same-named globals in
        different objects do not collide. C++17 standard headers are preincluded
        outside those namespaces. Custom external headers/build dependencies must
        be supplied and configured by the game author. `on_start` and `on_update`
        use `netvista.hpp`. Nodes run first and C++ callbacks then run synchronously.
        Reset your own persistent/static values in `on_start`: a scene/restart
        reruns that callback but does not unload/reinitialize C++ global storage.

        Unlike the editor's crash-isolated workers, this game's callbacks run in
        its main process. Native C++ can read/write files, use the network, crash
        or hang the game. Only compile/run code you wrote or trust. Merely exporting
        the source does not compile or execute it.

        All authored levels, supported model geometry, embedded image bytes, node
        graphs, score/variables, sprites and saved rig animation clips are retained.
        Screen Builder labels and panels render in viewport coordinates. Text is
        literal, not HTML. Say / show dialogue supports timed messages; Once after
        N seconds fires once per scene. Contact-entry events can trigger messages
        again after leaving and re-entering an area.
        Embedded WAV/MP3 speakers stream independently, with optional looping,
        autoplay, volume, distance attenuation and stereo pan from the first visible
        keyboard-controlled actor (origin if none). This is not full HRTF/acoustic
        simulation. Play speaker does not restart an already-playing voice; Stop
        then Play retriggers it. Restart and scene changes stop old audio streams.
        Collision uses NetVista's scaled axis-aligned boxes; no gravity or physics
        simulation is invented. Imported source model skeletons are not retained
        by the importer; authored NetVista rigs are supported. Fixed exported
        camera mode remains available with C. This is not Unreal parity.

        `netvista_state` is a graphics-free diagnostic build target. Its optional
        arguments are frame count and held-key bitmask (W A S D Up Down Left Right
        Space E map to bits 0–9). It executes attached trusted C++ just like the game.
        """
    }
}
