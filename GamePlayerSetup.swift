import Foundation

/// A view of the portable node controller, not a second runtime component.
/// The inspector can expose speed without making the user edit graph wiring.
struct GamePlayerMovementSettings: Equatable {
    var speed: Double
    var enabled: Bool
    var keyboardCount: Int
    var hasCustomController: Bool
}

enum GamePlayerSetup {
    static let speedRange = 0.1...100.0

    static func settings(for object: GameObject) -> GamePlayerMovementSettings? {
        let controllers = object.rules.compactMap { info($0, owner:object.id) }
        guard !controllers.isEmpty else { return nil }
        let active = controllers.filter(\.active)
        let preferred = active.first ?? controllers[0]
        return GamePlayerMovementSettings(speed:preferred.keyboards[0].value,
                                          enabled:!active.isEmpty,
                                          keyboardCount:controllers.reduce(0) { $0+$1.keyboards.count },
                                          hasCustomController:controllers.contains { !$0.canonical })
    }

    /// Idempotent one-click setup using the engine's existing keyboard and
    /// animation nodes. It never detaches C++ source or deletes authored rules.
    /// Existing enabled custom movement graphs keep their topology and gates;
    /// only their speed values change. Disabled custom rules stay disabled.
    @discardableResult
    static func configure(_ object: inout GameObject, speed: Double = 4) throws -> GamePlayerMovementSettings {
        guard speed.isFinite, speedRange.contains(speed) else {
            throw GameProjectError.invalid("Movement speed must be 0.1–100 world units per second.")
        }
        guard object.kind != .empty else {
            throw GameProjectError.invalid("Select a sprite, model or visible shape for player movement. Empty objects are for game logic.")
        }
        var candidate = object
        let controllers = candidate.rules.enumerated().compactMap { index, rule in
            info(rule,owner:candidate.id).map { (index,$0) }
        }
        let activeCustom = controllers.filter { $0.1.active && !$0.1.canonical }
        if !activeCustom.isEmpty {
            // Do not add a new unconditional controller on top of an authored
            // graph. Keep its conditions, targets, node positions and IDs.
            for (index, _) in activeCustom {
                for action in candidate.rules[index].actions.indices where isOwnKeyboard(candidate.rules[index].actions[action],owner:candidate.id) {
                    candidate.rules[index].actions[action].value = speed
                }
            }
            // Plain starter controllers would otherwise double custom motion.
            // Disable rather than delete them so the graph remains recoverable.
            for (index, controller) in controllers where controller.active && controller.canonical {
                candidate.rules[index].enabled = false
            }
        } else {
            let canonical = controllers.filter { $0.1.canonical }
            let primary = canonical.first(where: { $0.1.active }) ?? canonical.first
            if let (index, _) = primary {
                candidate.rules[index] = controller(for:candidate,speed:speed,reusing:candidate.rules[index])
                for (other, controller) in canonical where other != index && controller.active {
                    candidate.rules[other].enabled = false
                }
            } else {
                guard candidate.rules.count < 64 else {
                    throw GameProjectError.invalid("This object already has 64 events. Remove an unused event before adding a player controller.")
                }
                candidate.rules.append(controller(for:candidate,speed:speed,reusing:nil))
            }
        }
        for rule in candidate.rules { try rule.graph?.validate(rule:rule) }
        object = candidate
        return settings(for:object)!
    }

    private struct ControllerInfo {
        var keyboards: [GameAction]
        var active: Bool
        var canonical: Bool
    }

    private static func isOwnKeyboard(_ action: GameAction, owner: UUID) -> Bool {
        action.kind == .keyboard && (action.targetID == nil || action.targetID == owner)
    }

    private static func info(_ rule: GameRule, owner: UUID) -> ControllerInfo? {
        let keyboards = rule.actions.filter { isOwnKeyboard($0,owner:owner) }
        guard !keyboards.isEmpty else { return nil }
        let reachable: Set<UUID>
        if let graph = rule.graph {
            var visited: Set<UUID> = [rule.id], pending = [rule.id]
            while let source = pending.popLast() {
                for wire in graph.wires where wire.from == source {
                    if visited.insert(wire.to).inserted { pending.append(wire.to) }
                }
            }
            reachable = visited
        } else { reachable = Set(rule.actions.map(\.id)) }
        return ControllerInfo(keyboards:keyboards,
                              active:rule.enabled && keyboards.contains { reachable.contains($0.id) },
                              canonical:isCanonical(rule,owner:owner))
    }

    private static func isCanonical(_ rule: GameRule, owner: UUID) -> Bool {
        guard rule.event == .update, rule.otherID == nil,
              rule.actions.allSatisfy({ $0.targetID == nil || $0.targetID == owner }),
              let keyboard = rule.actions.first(where: { isOwnKeyboard($0,owner:owner) }) else { return false }
        if rule.actions.count == 1 {
            guard let graph = rule.graph else { return true }
            return graph.wires == [GameWire(from:rule.id,to:keyboard.id)]
        }
        guard rule.actions.count == 4,
              rule.actions.filter({ $0.kind == .keyboard }).count == 1,
              let condition = rule.actions.first(where: { $0.kind == .ifKey && $0.text == "movement" }),
              let animation = rule.actions.first(where: { $0.kind == .walk || $0.kind == .spriteAnimation }),
              let stop = rule.actions.first(where: { $0.kind == .stopAnimation }),
              let graph = rule.graph else { return false }
        let expected = [GameWire(from:rule.id,to:keyboard.id),GameWire(from:keyboard.id,to:condition.id),
                        GameWire(from:condition.id,port:.yes,to:animation.id),GameWire(from:condition.id,port:.no,to:stop.id)]
        return graph.wires.count == expected.count && expected.allSatisfy { graph.wires.contains($0) }
    }

    private static func controller(for object: GameObject, speed: Double, reusing old: GameRule?) -> GameRule {
        var keyboard = old?.actions.first(where: { isOwnKeyboard($0,owner:object.id) }) ?? GameAction(kind:.keyboard)
        keyboard.value = speed
        var rule = old ?? GameRule()
        rule.enabled = true
        if object.rig != nil || object.spriteSheet != nil {
            let condition = old?.actions.first(where: { $0.kind == .ifKey && $0.text == "movement" }) ?? GameAction(kind:.ifKey,value:1,text:"movement")
            var animation = old?.actions.first(where: { $0.kind == .walk || $0.kind == .spriteAnimation }) ?? GameAction(kind:.walk,value:1)
            animation.kind = object.rig != nil ? .walk : .spriteAnimation
            let stop = old?.actions.first(where: { $0.kind == .stopAnimation }) ?? GameAction(kind:.stopAnimation,value:1)
            rule.actions = [keyboard,condition,animation,stop]
            rule.graph = GameGraph(wires:[GameWire(from:rule.id,to:keyboard.id),GameWire(from:keyboard.id,to:condition.id),GameWire(from:condition.id,port:.yes,to:animation.id),GameWire(from:condition.id,port:.no,to:stop.id)],positions:[GameNodePosition(id:rule.id,x:30,y:100),GameNodePosition(id:keyboard.id,x:300,y:100),GameNodePosition(id:condition.id,x:570,y:100),GameNodePosition(id:animation.id,x:840,y:35),GameNodePosition(id:stop.id,x:840,y:190)])
        } else {
            rule.actions = [keyboard]; rule.graph = GameGraph.chain(rule)
        }
        // Existing hand-arranged nodes do not jump when changing the speed.
        if let positions = old?.graph?.positions {
            for index in rule.graph!.positions.indices {
                if let previous = positions.first(where: { $0.id == rule.graph!.positions[index].id }) {
                    rule.graph!.positions[index] = previous
                }
            }
        }
        return rule
    }
}
