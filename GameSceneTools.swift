import Foundation

/// Levels share project assets and code but have independent scene objects.
/// `project.objects` is the live editor scene; use canonicalLevels when saving
/// or exporting so an inactive copy can never replace unsaved live edits.
struct GameLevel: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var objects: [GameObject] = []
}

enum GameLevelEditing {
    static let legacyID = UUID(uuidString:"F75C6A24-1D8A-4A3F-BB97-B406DC74CF11")!
    static let levelLimit = 32

    static func canonicalLevels(_ project: GameProject) -> [GameLevel] {
        guard var levels = project.scenes, !levels.isEmpty else {
            return [GameLevel(id:project.activeSceneID ?? legacyID,name:"Level 1",objects:project.objects)]
        }
        if let active = project.activeSceneID, let index = levels.firstIndex(where:{ $0.id == active }) {
            levels[index].objects = project.objects
        }
        return levels
    }

    /// Call before dirty comparisons and encoding. Old single-scene projects are
    /// represented by the same stable ID until the first real level edit.
    static func sync(_ project: inout GameProject) {
        if project.scenes == nil || project.scenes!.isEmpty {
            let level = GameLevel(id:project.activeSceneID ?? legacyID,name:"Level 1",objects:project.objects)
            project.scenes = [level]; project.activeSceneID = level.id
        } else if let active = project.activeSceneID, let index = project.scenes!.firstIndex(where:{ $0.id == active }) {
            project.scenes![index].objects = project.objects
        }
    }

    static func validateMetadata(_ project: GameProject) throws {
        if project.scenes == nil {
            guard project.activeSceneID == nil else { throw GameProjectError.invalid("This project's active level is missing.") }
            return
        }
        let levels = canonicalLevels(project)
        guard !levels.isEmpty, levels.count <= levelLimit,
              Set(levels.map(\.id)).count == levels.count,
              let active = project.activeSceneID, levels.contains(where:{ $0.id == active }),
              levels.allSatisfy({ !$0.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && $0.name.count <= 80 }) else {
            throw GameProjectError.invalid("Use 1–32 uniquely identified levels with names up to 80 characters, and choose an existing active level.")
        }
        let ids = levels.flatMap { $0.objects.map(\.id) }
        guard ids.count <= 2000, Set(ids).count == ids.count else {
            throw GameProjectError.invalid("Use up to 2,000 objects across all levels. Object IDs must be unique between levels.")
        }
    }

    @discardableResult static func add(to project: inout GameProject, name: String = "New level") throws -> UUID {
        var candidate = project; sync(&candidate)
        guard candidate.scenes!.count < levelLimit else { throw GameProjectError.invalid("This project already has 32 levels.") }
        let level = GameLevel(name:try validName(name))
        candidate.scenes!.append(level); candidate.activeSceneID = level.id; candidate.objects = []
        try candidate.validate(); project = candidate; return level.id
    }

    static func switchLevel(in project: inout GameProject, to id: UUID) throws {
        var candidate = project; sync(&candidate)
        guard let level = candidate.scenes?.first(where:{ $0.id == id }) else { throw GameProjectError.invalid("The selected level no longer exists.") }
        candidate.activeSceneID = id; candidate.objects = level.objects
        try candidate.validate(); project = candidate
    }

    static func rename(in project: inout GameProject, id: UUID, name: String) throws {
        var candidate = project; sync(&candidate)
        guard let index = candidate.scenes?.firstIndex(where:{ $0.id == id }) else { throw GameProjectError.invalid("The selected level no longer exists.") }
        candidate.scenes![index].name = try validName(name)
        try candidate.validate(); project = candidate
    }

    @discardableResult static func duplicate(in project: inout GameProject, id: UUID) throws -> UUID {
        var candidate = project; sync(&candidate)
        guard candidate.scenes!.count < levelLimit, let source = candidate.scenes!.first(where:{ $0.id == id }) else {
            throw GameProjectError.invalid("Select an existing level and use fewer than 32 levels.")
        }
        var level = GameLevel(name:String((source.name+" copy").prefix(80)),objects:duplicateObjects(source.objects))
        // Self-references to this level (Load scene nodes) follow its duplicate.
        for object in level.objects.indices { for rule in level.objects[object].rules.indices { for action in level.objects[object].rules[rule].actions.indices {
            if level.objects[object].rules[rule].actions[action].kind.rawValue == "loadScene",
               level.objects[object].rules[rule].actions[action].text == source.id.uuidString {
                level.objects[object].rules[rule].actions[action].text = level.id.uuidString
            }
        } } }
        candidate.scenes!.append(level); candidate.activeSceneID = level.id; candidate.objects = level.objects
        try candidate.validate(); project = candidate; return level.id
    }

    static func remove(in project: inout GameProject, id: UUID) throws {
        var candidate = project; sync(&candidate)
        guard candidate.scenes!.count > 1 else { throw GameProjectError.invalid("Keep at least one level in a game.") }
        guard candidate.scenes!.contains(where:{ $0.id == id }) else { throw GameProjectError.invalid("The selected level no longer exists.") }
        candidate.scenes!.removeAll { $0.id == id }
        // A removed scene is no longer a valid destination. Disable matching
        // rules rather than leaving dangling Load scene nodes in the project.
        for level in candidate.scenes!.indices { for object in candidate.scenes![level].objects.indices { for rule in candidate.scenes![level].objects[object].rules.indices {
            if candidate.scenes![level].objects[object].rules[rule].actions.contains(where:{ $0.kind.rawValue == "loadScene" && $0.text == id.uuidString }) {
                candidate.scenes![level].objects[object].rules[rule].enabled = false
                candidate.scenes![level].objects[object].rules[rule].actions.removeAll { $0.kind.rawValue == "loadScene" && $0.text == id.uuidString }
                let kept = Set([candidate.scenes![level].objects[object].rules[rule].id] + candidate.scenes![level].objects[object].rules[rule].actions.map(\.id))
                candidate.scenes![level].objects[object].rules[rule].graph?.wires.removeAll { !kept.contains($0.from) || !kept.contains($0.to) }
                candidate.scenes![level].objects[object].rules[rule].graph?.positions.removeAll { !kept.contains($0.id) }
            }
        } } }
        if candidate.activeSceneID == id { candidate.activeSceneID = candidate.scenes![0].id }
        candidate.objects = candidate.scenes!.first(where:{ $0.id == candidate.activeSceneID })!.objects
        try candidate.validate(); project = candidate
    }

    static func duplicateObjects(_ objects: [GameObject]) -> [GameObject] {
        let objectIDs = Dictionary(uniqueKeysWithValues:objects.map { ($0.id,UUID()) })
        return objects.map { original in
            var object = original; object.id = objectIDs[original.id]!
            for ruleIndex in object.rules.indices {
                let oldRule = object.rules[ruleIndex]
                var nodes: [UUID:UUID] = [oldRule.id:UUID()]
                for action in oldRule.actions { nodes[action.id] = UUID() }
                object.rules[ruleIndex].id = nodes[oldRule.id]!
                object.rules[ruleIndex].otherID = oldRule.otherID.flatMap { objectIDs[$0] }
                if oldRule.otherID != nil && object.rules[ruleIndex].otherID == nil { object.rules[ruleIndex].enabled = false }
                for actionIndex in object.rules[ruleIndex].actions.indices {
                    let action = oldRule.actions[actionIndex]
                    object.rules[ruleIndex].actions[actionIndex].id = nodes[action.id]!
                    object.rules[ruleIndex].actions[actionIndex].targetID = action.targetID.flatMap { objectIDs[$0] }
                    if let text = action.text, text.hasPrefix("patrol_"), let oldID = UUID(uuidString:String(text.dropFirst(7))), let replacement = objectIDs[oldID] {
                        object.rules[ruleIndex].actions[actionIndex].text = "patrol_"+replacement.uuidString
                    }
                    // Dialogue recipes use a per-event progress latch. It must
                    // follow the event's new ID, not suppress another level's
                    // independently duplicated line through shared variables.
                    if action.text == "dialogue_"+oldRule.id.uuidString,
                       action.kind == .ifVariable || action.kind == .setVariable {
                        object.rules[ruleIndex].actions[actionIndex].text = "dialogue_"+object.rules[ruleIndex].id.uuidString
                    }
                }
                if let graph = oldRule.graph {
                    object.rules[ruleIndex].graph = GameGraph(wires:graph.wires.compactMap { wire in
                        guard let from = nodes[wire.from], let to = nodes[wire.to] else { return nil }
                        return GameWire(from:from,port:wire.port,to:to)
                    },positions:graph.positions.compactMap { position in
                        nodes[position.id].map { GameNodePosition(id:$0,x:position.x,y:position.y) }
                    })
                }
            }
            return object
        }
    }

    private static func validName(_ name: String) throws -> String {
        let clean = name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 80 else { throw GameProjectError.invalid("Level names need 1–80 characters.") }
        return clean
    }
}

enum GameBuiltInSprite: String, CaseIterable {
    case player = "Pixel adventurer", coin = "Gold coin", crate = "Wooden crate", grass = "Grass tile", tree = "Tree", leaves = "Leaves", cloud = "Cloud"
    var detail: String {
        switch self {
        case .player: return "Four walking frames · keyboard-ready starter"
        case .coin: return "Collectible art · add your own score behaviour"
        case .crate: return "Stack scenery or turn on its collider"
        case .grass: return "A reusable ground tile"
        case .tree: return "Transparent foliage for 2D or 3D sprite planes"
        case .leaves: return "Leaf cluster for decorating your scene"
        case .cloud: return "A soft-edged pixel cloud for the background"
        }
    }
}
