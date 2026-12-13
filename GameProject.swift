import Foundation

enum GameDimension: String, Codable { case twoD = "2D", threeD = "3D" }
enum GameObjectKind: String, Codable, CaseIterable { case sprite, model, block, coin, player, empty }

enum GameEvent: String, Codable, CaseIterable {
    case start, update, keyHeld, timer, touch, keyPressed, once
    var title: String { switch self { case .start: return "When game starts"; case .update: return "Every frame"; case .keyHeld: return "While key is held"; case .keyPressed: return "When key is pressed"; case .timer: return "Every N seconds"; case .touch: return "When entering object / area"; case .once: return "Once after N seconds" } }
}
enum GameActionKind: String, Codable, CaseIterable {
    case keyboard, move, position, rotate, scale, opacity, show, hide, destroy, score, ifKey, ifScore, ifTouch, setVariable, addVariable, ifVariable, walk, stopAnimation, spriteAnimation, loadScene, dialogue, playSound, stopSound
    var isCondition: Bool { [.ifKey,.ifScore,.ifTouch,.ifVariable].contains(self) }
    var title: String { switch self { case .keyboard: return "WASD / arrow movement"; case .move: return "Move per second"; case .position: return "Set position"; case .rotate: return "Rotate per second"; case .scale: return "Set size"; case .opacity: return "Set opacity"; case .show: return "Show"; case .hide: return "Hide"; case .destroy: return "Destroy"; case .score: return "Add to score"; case .ifKey: return "If key is held"; case .ifScore: return "If score ≥ value"; case .ifTouch: return "If touching target"; case .setVariable: return "Set variable"; case .addVariable: return "Add to variable"; case .ifVariable: return "If variable ≥ value"; case .walk: return "Play character animation"; case .stopAnimation: return "Stop animation"; case .spriteAnimation: return "Animate sprite sheet"; case .loadScene: return "Load scene / level"; case .dialogue: return "Say / show dialogue"; case .playSound: return "Play speaker"; case .stopSound: return "Stop speaker" } }
}

/// A native/exportable screen-space element, laid out relative to the viewport.
/// Coordinates use a top-left origin independently of the 2D/3D world camera.
struct GameScreenElement: Codable, Equatable {
    var text = "New text"
    var x: Double = 0.06
    var y: Double = 0.06
    var width: Double = 0.4
    var height: Double = 0.14
    var fontSize: Double = 28
    var textColour = "#FFFFFF"
    var backgroundColour = "#161B24"
    /// Zero makes a text-only HUD label; a nonzero value makes a popup panel.
    var backgroundOpacity: Double = 0

    func validate() throws {
        guard [x,y,width,height,fontSize,backgroundOpacity].allSatisfy(\.isFinite),
              (0...1).contains(x), (0...1).contains(y),
              (0.02...1).contains(width), (0.02...1).contains(height),
              x+width <= 1.000001, y+height <= 1.000001,
              (8...160).contains(fontSize), (0...1).contains(backgroundOpacity),
              text.count <= 2000, Self.validColour(textColour), Self.validColour(backgroundColour) else {
            throw GameProjectError.invalid("Screen text must fit inside the canvas, use an 8–160 point font, valid colours and up to 2,000 characters.")
        }
    }
    private static func validColour(_ value: String) -> Bool {
        value.range(of:"^#[0-9a-fA-F]{6}$",options:.regularExpression) != nil
    }
}

/// An embedded sound emitter. World position comes from the owning object.
/// Volume and radius are portable; renderers apply attenuation and stereo pan.
struct GameSpeaker: Codable, Equatable {
    var assetID: UUID?
    var volume: Double = 1
    var radius: Double = 15
    var loop = false
    var autoplay = false
    var spatial = true

    func validate(assets: [GameAsset]) throws {
        guard volume.isFinite, radius.isFinite, (0...1).contains(volume),
              (0.1...10000).contains(radius), !autoplay || assetID != nil else {
            throw GameProjectError.invalid("Speaker volume must be 0–1 and its range must be 0.1–10,000 world units.")
        }
        if let assetID {
            guard let sound = assets.first(where:{ $0.id == assetID }),
                  ["wav","mp3"].contains(URL(fileURLWithPath:sound.path).pathExtension.lowercased()),
                  !sound.data.isEmpty else {
                throw GameProjectError.invalid("A speaker needs an existing, non-empty WAV or MP3 audio asset.")
            }
        }
    }
}
struct GameAction: Codable, Equatable, Identifiable {
    var id = UUID()
    var kind: GameActionKind = .keyboard
    var targetID: UUID?
    var x: Double = 0
    var y: Double = 0
    var z: Double = 0
    var value: Double = 4
    var text: String?
}
struct GameRule: Codable, Equatable, Identifiable {
    var id = UUID()
    var event: GameEvent = .update
    var key = "space"
    var interval: Double = 1
    var otherID: UUID?
    var enabled = true
    var actions: [GameAction] = []
    var graph: GameGraph?
}

struct GameObject: Codable, Equatable {
    var id = UUID()
    var name: String
    var kind: GameObjectKind
    var x: Double
    var y: Double
    var size: Double = 1
    var scaleX: Double = 1
    var scaleY: Double = 1
    var scaleZ: Double = 1
    var colour: String?
    var imageID: UUID?
    var z: Double = 0
    var rotation: Double = 0
    var opacity: Double = 1
    var visible = true
    var solid = false
    var modelID: UUID?
    var rules: [GameRule] = []
    var rig: GameCharacterRig?
    /// Present only for people made in Character Studio; imported meshes remain untouched.
    var characterSettings: GameCharacterSettings?
    var spriteSheet: GameSpriteSheet?
    var scriptID: UUID?
    var screen: GameScreenElement?
    var speaker: GameSpeaker?

    enum CodingKeys: String, CodingKey { case id, name, kind, x, y, size, scaleX, scaleY, scaleZ, colour, imageID, z, rotation, opacity, visible, solid, modelID, rules, rig, characterSettings, spriteSheet, scriptID, screen, speaker }
    init(name: String, kind: GameObjectKind, x: Double = 0, y: Double = 0, size: Double = 1, imageID: UUID? = nil) {
        self.name = name; self.kind = kind; self.x = x; self.y = y; self.size = size; self.imageID = imageID
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); name = try c.decode(String.self, forKey: .name)
        kind = try c.decode(GameObjectKind.self, forKey: .kind)
        x = try c.decode(Double.self, forKey: .x); y = try c.decode(Double.self, forKey: .y)
        size = try c.decode(Double.self, forKey: .size); imageID = try c.decodeIfPresent(UUID.self, forKey: .imageID)
        scaleX = try c.decodeIfPresent(Double.self, forKey: .scaleX) ?? 1
        scaleY = try c.decodeIfPresent(Double.self, forKey: .scaleY) ?? 1
        scaleZ = try c.decodeIfPresent(Double.self, forKey: .scaleZ) ?? 1
        colour = try c.decodeIfPresent(String.self, forKey: .colour)
        z = try c.decodeIfPresent(Double.self, forKey: .z) ?? 0
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        visible = try c.decodeIfPresent(Bool.self, forKey: .visible) ?? true
        solid = try c.decodeIfPresent(Bool.self, forKey: .solid) ?? (kind == .block)
        modelID = try c.decodeIfPresent(UUID.self, forKey: .modelID)
        rules = try c.decodeIfPresent([GameRule].self, forKey: .rules) ?? []
        rig = try c.decodeIfPresent(GameCharacterRig.self, forKey: .rig)
        characterSettings = try c.decodeIfPresent(GameCharacterSettings.self, forKey: .characterSettings)
        spriteSheet = try c.decodeIfPresent(GameSpriteSheet.self, forKey: .spriteSheet)
        scriptID = try c.decodeIfPresent(UUID.self, forKey: .scriptID)
        screen = try c.decodeIfPresent(GameScreenElement.self, forKey: .screen)
        speaker = try c.decodeIfPresent(GameSpeaker.self, forKey: .speaker)
    }
}

struct GameAsset: Codable, Equatable {
    var id = UUID()
    var path: String
    var data: Data
}

enum GameProjectError: LocalizedError {
    case invalid(String)
    var errorDescription: String? { if case .invalid(let reason) = self { return reason }; return nil }
}

/// Assets are embedded bytes, never references to files outside the project.
/// Paths preserve imported folder structure; opening a game executes no code.
struct GameProject: Codable, Equatable {
    var format = "netvista-game"
    var version = 7
    var name: String
    var dimension: GameDimension
    var objects: [GameObject]
    var assets: [GameAsset] = []
    var scenes: [GameLevel]?
    var activeSceneID: UUID?
    var scripts: [GameScript]?
    static let assetLimit = 128 * 1024 * 1024
    static let actionLimit = 10000

    static func starter(_ dimension: GameDimension) -> Self {
        Self(name: "Untitled \(dimension.rawValue) Game", dimension: dimension, objects: [])
    }

    func validate(checkScenes: Bool = true) throws {
        guard format == "netvista-game", version == 7 else { throw GameProjectError.invalid("This game format or version is not supported.") }
        let code = scripts ?? []
        guard code.count <= 32, code.reduce(0,{ $0+$1.source.utf8.count }) <= 512*1024,
              Set(code.map(\.id)).count == code.count else { throw GameProjectError.invalid("Use up to 32 unique C++ scripts and 512 KB of combined source.") }
        for script in code { try script.validate() }
        let levels = scenes ?? []
        guard levels.count <= 32, Set(levels.map(\.id)).count == levels.count,
              levels.allSatisfy({ !$0.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && $0.name.count <= 80 }),
              levels.isEmpty ? activeSceneID == nil : levels.contains(where:{ $0.id == activeSceneID }) else {
            throw GameProjectError.invalid("Use up to 32 named scenes and select an existing scene.")
        }
        if checkScenes {
            try GameLevelEditing.validateMetadata(self)
            // The active editor scene may be newer than its stored scene copy.
            // Count canonical levels once, not a separate allowance per scene.
            let projectActions = GameLevelEditing.canonicalLevels(self).reduce(0) { total, level in
                total + level.objects.reduce(0) { count, object in
                    count + object.rules.reduce(0) { $0 + $1.actions.count }
                }
            }
            guard projectActions <= Self.actionLimit else {
                throw GameProjectError.invalid("Use up to 10,000 action blocks across all levels in one game project.")
            }
            for level in levels where level.id != activeSceneID {
                var scene = self; scene.objects = level.objects
                try scene.validate(checkScenes:false)
            }
        }
        guard objects.count <= 2000,
              Set(objects.map(\.id)).count == objects.count,
              Set(assets.map(\.id)).count == assets.count, Set(assets.map(\.path)).count == assets.count,
              assets.count <= 5000 else { throw GameProjectError.invalid("Use up to 2,000 objects and 5,000 assets with unique IDs and paths.") }
        var bytes = 0
        for asset in assets {
            bytes += asset.data.count
            let parts = asset.path.split(separator: "/", omittingEmptySubsequences: false)
            guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                  !asset.path.contains("\\"), !asset.path.contains("\0"), bytes <= Self.assetLimit else {
                throw GameProjectError.invalid("Game files have an invalid path or exceed the 128 MB embedded asset limit.")
            }
        }
        var totalActions = 0
        var rigMeshes: [UUID: GameMesh] = [:]
        for object in objects {
            if object.screen != nil || object.speaker != nil {
                guard object.kind == .empty, !(object.screen != nil && object.speaker != nil),
                      !object.solid, object.modelID == nil, object.imageID == nil,
                      object.rig == nil, object.spriteSheet == nil, object.characterSettings == nil else {
                    throw GameProjectError.invalid("Use separate empty objects for screen elements and speakers; they cannot also be solid sprites or models.")
                }
                try object.screen?.validate()
                try object.speaker?.validate(assets:assets)
            }
            guard [object.scaleX,object.scaleY,object.scaleZ].allSatisfy({ $0.isFinite && (0.01...1000).contains($0) }),
                  object.colour == nil || object.colour!.range(of:"^#[0-9a-fA-F]{6}$",options:.regularExpression) != nil else {
                throw GameProjectError.invalid("Object dimensions must be 0.01–1,000 and colours must be six-digit hex values.")
            }
            guard [object.x, object.y, object.z, object.size, object.rotation, object.opacity].allSatisfy(\.isFinite),
                  abs(object.x) <= 10000, abs(object.y) <= 10000, abs(object.z) <= 10000,
                  (0.01...1000).contains(object.size), (0...1).contains(object.opacity), abs(object.rotation) <= 360000,
                  object.imageID == nil || assets.contains(where: { $0.id == object.imageID }),
                  object.modelID == nil || assets.contains(where: { $0.id == object.modelID }),
                  object.kind != .model || (object.modelID != nil && dimension == .threeD) else {
                throw GameProjectError.invalid("An object has an invalid position, size, or missing image.")
            }
            if let rig = object.rig {
                try rig.validate()
                guard dimension == .threeD, let modelID = object.modelID, let asset = assets.first(where:{ $0.id == modelID }) else { throw GameProjectError.invalid("A character rig needs a 3D model.") }
                let mesh: GameMesh
                if let cached = rigMeshes[modelID] { mesh = cached }
                else { mesh = try GameMesh.read(asset); rigMeshes[modelID] = mesh }
                guard mesh.jointIndices?.allSatisfy({ rig.joints.indices.contains($0) }) ?? true else {
                    throw GameProjectError.invalid("The character mesh references a missing rig joint.")
                }
            }
            if let settings = object.characterSettings {
                try settings.validate()
                guard object.kind == .model, object.rig != nil, dimension == .threeD else {
                    throw GameProjectError.invalid("A generated person needs a rigged 3D model.")
                }
            }
            try object.spriteSheet?.validate()
            guard object.scriptID == nil || code.contains(where:{ $0.id == object.scriptID }) else { throw GameProjectError.invalid("An object references a missing C++ script.") }
            guard object.rules.count <= 64, Set(object.rules.map(\.id)).count == object.rules.count else { throw GameProjectError.invalid("Use up to 64 unique behaviour rules per object.") }
            for rule in object.rules {
                try rule.graph?.validate(rule: rule)
                totalActions += rule.actions.count
                guard totalActions <= Self.actionLimit else { throw GameProjectError.invalid("Use up to 10,000 action blocks in one game project.") }
                guard rule.interval.isFinite, (0.02...3600).contains(rule.interval),
                      ["w","a","s","d","up","down","left","right","space","e"].contains(rule.key),
                      rule.otherID == nil || objects.contains(where: { $0.id == rule.otherID }),
                      rule.actions.count <= 64, Set(rule.actions.map(\.id)).count == rule.actions.count else { throw GameProjectError.invalid("A behaviour has invalid timing, key, target or actions.") }
                for action in rule.actions {
                    if action.kind == .dialogue {
                        guard let text = action.text, !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                              text.count <= 1000, (0.1...3600).contains(action.value) else {
                            throw GameProjectError.invalid("Dialogue needs 1–1,000 characters and a display time of 0.1–3,600 seconds.")
                        }
                    }
                    if action.kind == .playSound || action.kind == .stopSound {
                        guard let target = objects.first(where:{ $0.id == (action.targetID ?? object.id) }), target.speaker != nil else {
                            throw GameProjectError.invalid("Play / Stop speaker nodes must target a speaker object.")
                        }
                        if action.kind == .playSound {
                            guard target.speaker?.assetID != nil else {
                                throw GameProjectError.invalid("Choose a WAV or MP3 file for the speaker before adding a Play speaker node.")
                            }
                        }
                    }
                    if action.kind == .loadScene, let text = action.text, !text.isEmpty {
                        guard let id = UUID(uuidString:text), levels.contains(where:{ $0.id == id }) else { throw GameProjectError.invalid("A Load scene node references a missing scene.") }
                    }
                    guard (action.text?.count ?? 0) <= (action.kind == .dialogue ? 1000 : 128), [action.x,action.y,action.z,action.value].allSatisfy({ $0.isFinite && abs($0) <= 10000 }),
                          action.targetID == nil || objects.contains(where: { $0.id == action.targetID }) else { throw GameProjectError.invalid("A block contains an invalid value or target.") }
                }
            }
        }
    }

    func save(to url: URL) throws {
        try validate()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    static func open(_ url: URL) throws -> Self {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 190 * 1024 * 1024 else { throw GameProjectError.invalid("This game exceeds the starter editor's file size limit.") }
        var project = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        if project.version == 1 {
            // Make the old demo's implicit rules explicit, without seeding new projects.
            let player = project.objects.first(where: { $0.kind == .player })?.id
            for index in project.objects.indices {
                if project.dimension == .threeD { project.objects[index].z = -project.objects[index].y; project.objects[index].y = project.objects[index].size / 2 }
                if project.objects[index].kind == .player { project.objects[index].rules = [GameRule(actions: [GameAction(kind: .keyboard)])] }
                if project.objects[index].kind == .coin, let player {
                    project.objects[index].rules = [GameRule(event: .touch, otherID: player, actions: [GameAction(kind: .score, value: 1),GameAction(kind: .destroy)])]
                }
            }
            project.version = 2
        }
        if project.version == 2 { project.version = 3 }
        if project.version == 3 { project.version = 4 }
        if project.version == 4 { project.version = 5 }
        if project.version == 5 { project.version = 6 }
        if project.version == 6 { project.version = 7 }
        try project.validate(); return project
    }

    /// Build the complete import first so a missing/unreadable file cannot leave a partial import.
    mutating func importFiles(_ urls: [URL]) throws {
        let fm = FileManager.default
        var additions: [GameAsset] = []
        var bytes = assets.reduce(0) { $0 + $1.data.count }
        for requestedURL in urls {
            // Directory enumeration may canonicalize /var to /private/var on macOS.
            // Use one canonical base for both enumeration and relative-path slicing.
            let original = try requestedURL.resourceValues(forKeys: [.isSymbolicLinkKey])
            guard original.isSymbolicLink != true else { throw GameProjectError.invalid("Import the original file instead of a symbolic link.") }
            let url = requestedURL.standardizedFileURL.resolvingSymlinksInPath()
            let prefix = UUID().uuidString + "/"
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isSymbolicLink != true else { throw GameProjectError.invalid("Import the original file instead of a symbolic link: \(url.lastPathComponent)") }
            var files = [url]
            if values.isDirectory == true {
                var enumerationError: Error?
                guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [], errorHandler: { _, error in enumerationError = error; return false }) else { throw GameProjectError.invalid("Could not read the selected folder.") }
                files = []
                for case let child as URL in enumerator {
                    let info = try child.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                    guard info.isSymbolicLink != true else { throw GameProjectError.invalid("The folder contains a symbolic link: \(child.lastPathComponent). Import its original files instead.") }
                    if info.isRegularFile == true { files.append(child) }
                }
                if let error = enumerationError { throw error }
            }
            for file in files.sorted(by: { $0.path < $1.path }) {
                let info = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard info.isRegularFile == true, bytes + (info.fileSize ?? 0) <= Self.assetLimit,
                      additions.count + assets.count < 5000 else { throw GameProjectError.invalid("Import regular files up to a total of 128 MB and 5,000 files.") }
                let data = try Data(contentsOf: file)
                bytes += data.count
                guard bytes <= Self.assetLimit else { throw GameProjectError.invalid("Game assets exceed 128 MB.") }
                let canonicalFile = file.standardizedFileURL.resolvingSymlinksInPath().path
                let base = url.deletingLastPathComponent().path + "/"
                guard values.isDirectory != true || canonicalFile.hasPrefix(base) else { throw GameProjectError.invalid("An imported file is outside the selected folder.") }
                let relative = values.isDirectory == true ? String(canonicalFile.dropFirst(base.count)) : file.lastPathComponent
                additions.append(GameAsset(path: prefix + relative, data: data))
            }
        }
        var candidate = self; candidate.assets += additions; try candidate.validate(); self = candidate
    }
}
