import Foundation

struct GameLevelExitSettings: Equatable {
    var playerID: UUID
    var destinationID: UUID
    var minimumScore: Double?
}

/// Authors portable node graphs. No per-frame editor code or save migration is
/// needed for exits created here: the project already supports these events.
enum GameLevelExit {
    // Load Scene ignores its X field; its text is needed for the scene ID.
    // An otherwise unused, validated numeric field keeps ownership with the
    // action when it is saved or its whole level is duplicated.
    private static let managedActionX = 7831.02614
    // Whenever scene deletion removes Load Scene, retain ownership of the
    // disabled remnant so setup cannot silently accumulate duplicate rules.
    private static let managedInterval = 0.832614

    static func canUseMarker(_ object: GameObject) -> Bool {
        object.kind != .empty && object.screen == nil && object.speaker == nil && object.visible && !object.solid
    }

    static func settings(for object: GameObject) -> GameLevelExitSettings? {
        let rules = object.rules.filter(isManaged)
        guard rules.count == 1, let rule = rules.first else { return nil }
        return read(rule, owner: object.id)
    }

    @discardableResult
    static func configure(_ project: inout GameProject, objectID: UUID?, playerID: UUID, destinationID: UUID, minimumScore: Double?) throws -> UUID {
        var candidate = project
        GameLevelEditing.sync(&candidate)
        guard let currentID = candidate.activeSceneID, currentID != destinationID,
              GameLevelEditing.canonicalLevels(candidate).contains(where: { $0.id == destinationID }) else {
            throw GameProjectError.invalid("Choose a different existing level. Add another level in Scenes… first if needed.")
        }
        guard playerID != objectID, let player = candidate.objects.first(where: { $0.id == playerID }), player.kind != .empty, player.visible else {
            throw GameProjectError.invalid("Choose a visible player object in this level, different from the exit.")
        }
        guard minimumScore.map({ $0.isFinite && (-10000...10000).contains($0) }) ?? true else {
            throw GameProjectError.invalid("Minimum score must be a number from −10,000 to 10,000.")
        }
        let index = objectID.flatMap { id in candidate.objects.firstIndex(where: { $0.id == id }) }
        var marker: GameObject
        if objectID != nil {
            guard let index, canUseMarker(candidate.objects[index]) else {
                throw GameProjectError.invalid("Use a visible, non-solid world object for the exit, or create a new marker.")
            }
            marker = candidate.objects[index]
        } else {
            let distance = max(3, player.size * player.scaleX / 2 + 1.25)
            guard let x = [player.x + distance, player.x - distance].first(where: { (-10000...10000).contains($0) }) else {
                throw GameProjectError.invalid("This player is too wide for automatic placement. Place the exit marker manually and select it first.")
            }
            marker = GameObject(name: "Level exit", kind: .block, x: x, y: player.y, size: 1.5)
            marker.z = player.z
            marker.colour = "#20D6B1"
            marker.opacity = 0.75
        }

        let managed = marker.rules.indices.filter { isManaged(marker.rules[$0]) }
        guard managed.count <= 1 else {
            throw GameProjectError.invalid("This exit has multiple setup rules. Remove the extra exit rules in Nodes before reconfiguring it.")
        }
        let existing = managed.first.map { marker.rules[$0] }
        if let existing {
            guard read(existing, owner: marker.id) != nil else {
                throw GameProjectError.invalid("The exit rule was rewired, or its target was deleted. Edit that rule in Nodes, or remove it before running setup again.")
            }
        } else if marker.rules.count == 64 {
            throw GameProjectError.invalid("This object already has 64 events. Remove an unused event or create a separate exit marker.")
        }
        let rule = makeRule(existing: existing, playerID: playerID, destinationID: destinationID, minimumScore: minimumScore)
        if let managedIndex = managed.first { marker.rules[managedIndex] = rule }
        else { marker.rules.append(rule) }

        if let index { candidate.objects[index] = marker }
        else { candidate.objects.append(marker) }
        GameLevelEditing.sync(&candidate)
        try candidate.validate()
        project = candidate
        return marker.id
    }

    private static func isManaged(_ rule: GameRule) -> Bool {
        rule.interval == managedInterval || rule.actions.contains { $0.kind == .loadScene && $0.x == managedActionX }
    }

    private static func read(_ rule: GameRule, owner: UUID) -> GameLevelExitSettings? {
        guard let load = rule.actions.last, load.kind == .loadScene, load.x == managedActionX,
              load.targetID == nil || load.targetID == owner,
              let text = load.text, let destination = UUID(uuidString: text), let graph = rule.graph,
              graph.wires.count == rule.actions.count, (try? graph.validate(rule: rule)) != nil else { return nil }
        switch rule.event {
        case .touch:
            guard rule.actions.count == 1, let playerID = rule.otherID, playerID != owner,
                  graph.wires.contains(GameWire(from: rule.id, to: load.id)) else { return nil }
            return GameLevelExitSettings(playerID: playerID, destinationID: destination, minimumScore: nil)
        case .update:
            guard rule.otherID == nil, rule.actions.count == 3,
                  rule.actions[0].kind == .ifTouch, let playerID = rule.actions[0].targetID, playerID != owner,
                  rule.actions[1].kind == .ifScore,
                  rule.actions[1].targetID == nil || rule.actions[1].targetID == owner,
                  gateWires(rule).allSatisfy({ graph.wires.contains($0) }) else { return nil }
            return GameLevelExitSettings(playerID: playerID, destinationID: destination, minimumScore: rule.actions[1].value)
        default: return nil
        }
    }

    private static func gateWires(_ rule: GameRule) -> [GameWire] {
        [GameWire(from: rule.id, to: rule.actions[0].id),
         GameWire(from: rule.actions[0].id, port: .yes, to: rule.actions[1].id),
         GameWire(from: rule.actions[1].id, port: .yes, to: rule.actions[2].id)]
    }

    private static func makeRule(existing: GameRule?, playerID: UUID, destinationID: UUID, minimumScore: Double?) -> GameRule {
        var rule = existing ?? GameRule()
        rule.enabled = true
        rule.interval = managedInterval
        var load = existing?.actions.last ?? GameAction(kind: .loadScene, x: managedActionX)
        load.text = destinationID.uuidString
        if let minimumScore {
            var touch = existing?.actions.first(where: { $0.kind == .ifTouch }) ?? GameAction(kind: .ifTouch)
            var score = existing?.actions.first(where: { $0.kind == .ifScore }) ?? GameAction(kind: .ifScore)
            touch.targetID = playerID
            score.value = minimumScore
            rule.event = .update; rule.otherID = nil
            rule.actions = [touch, score, load]
        } else {
            rule.event = .touch; rule.otherID = playerID
            rule.actions = [load]
        }
        var graph = GameGraph.chain(rule)
        if minimumScore != nil { graph.wires = gateWires(rule) }
        let oldPositions = existing?.graph?.positions ?? []
        let retainedIDs = Set(graph.positions.map(\.id))
        let retained = oldPositions.filter { retainedIDs.contains($0.id) }
        // Keep dragged nodes where their author left them. If adding a new
        // branch collides with a preserved position, put it on a nearby row.
        var placed = retained
        for position in graph.positions where !retained.contains(where: { $0.id == position.id }) {
            var free = position
            while placed.contains(where: { abs($0.x - free.x) < 245 && abs($0.y - free.y) < 115 }) { free.y += 130 }
            placed.append(free)
        }
        graph.positions = placed
        rule.graph = graph
        return rule
    }
}
