import Foundation

struct GamePopupControlSettings: Equatable {
    var openKey: String
    var closeKey: String
    var startsVisible: Bool
}

/// A small authoring convenience over the existing portable event/node system.
/// The tags identify only the rules this setup owns; no new save schema or
/// renderer instruction is needed, and custom gameplay rules stay untouched.
enum GamePopupControls {
    static let keys = ["e","space","w","a","s","d","up","down","left","right"]
    private static let tags = ["netvista.popup.start","netvista.popup.open","netvista.popup.close"]

    static func settings(for object: GameObject) -> GamePopupControlSettings? {
        guard object.kind == .empty, object.screen != nil else { return nil }
        let groups = tags.map { tag in object.rules.filter { $0.actions.contains { $0.text == tag } } }
        guard groups.allSatisfy({ $0.count == 1 }) else { return nil }
        let rules = groups.map { $0[0] }
        guard rules.enumerated().allSatisfy({ canonical($0.element,role:$0.offset,owner:object.id) }),
              keys.contains(rules[1].key), keys.contains(rules[2].key), rules[1].key != rules[2].key else { return nil }
        return GamePopupControlSettings(openKey:rules[1].key,closeKey:rules[2].key,startsVisible:rules[0].actions[0].kind == .show)
    }

    static func configure(_ object: inout GameObject, openKey: String = "e", closeKey: String = "space", startsVisible: Bool = false, preserveEnabled:Bool = false) throws {
        guard object.kind == .empty, let screen = object.screen, object.speaker == nil else {
            throw GameProjectError.invalid("Select a screen text or popup card from Screen Designer before setting popup controls.")
        }
        try screen.validate()
        guard keys.contains(openKey), keys.contains(closeKey), openKey != closeKey else {
            throw GameProjectError.invalid("Choose two different supported keys for opening and closing the popup.")
        }
        var candidate = object
        var owned: [Int?] = []
        for (role,tag) in tags.enumerated() {
            let matches = candidate.rules.indices.filter { index in candidate.rules[index].actions.contains { $0.text == tag } }
            guard matches.count <= 1 else {
                throw GameProjectError.invalid("This popup has duplicate setup rules. Remove the duplicates in Nodes before using Popup Controls.")
            }
            if let index = matches.first {
                guard canonical(candidate.rules[index],role:role,owner:candidate.id) else {
                    throw GameProjectError.invalid("These popup controls were customised in Nodes. Keep editing those nodes, or remove their setup rules before creating new controls.")
                }
            }
            owned.append(matches.first)
        }
        guard candidate.rules.count+owned.filter({ $0 == nil }).count <= 64 else {
            throw GameProjectError.invalid("This popup needs room for three control events. Remove unused events before adding popup controls.")
        }
        for role in tags.indices {
            var rule = owned[role].map { candidate.rules[$0] } ?? GameRule()
            let isNew = owned[role] == nil
            if isNew || !preserveEnabled { rule.enabled = true }
            rule.event = role == 0 ? .start : .keyPressed
            if role == 1 { rule.key = openKey }
            if role == 2 { rule.key = closeKey }
            var action = rule.actions.first ?? GameAction()
            action.kind = role == 2 || (role == 0 && !startsVisible) ? .hide : .show
            action.text = tags[role]
            rule.actions = [action]
            if isNew { rule.graph = .chain(rule) }
            if let index = owned[role] { candidate.rules[index] = rule }
            else { candidate.rules.append(rule) }
        }
        candidate.visible = startsVisible
        guard Set(candidate.rules.map(\.id)).count == candidate.rules.count else {
            throw GameProjectError.invalid("This popup contains repeated event IDs. Fix its nodes before changing popup controls.")
        }
        for rule in candidate.rules { try rule.graph?.validate(rule:rule) }
        object = candidate
    }

    static func keyTitle(_ key: String) -> String {
        switch key {
        case "space": return "Space"
        case "up": return "Arrow Up"
        case "down": return "Arrow Down"
        case "left": return "Arrow Left"
        case "right": return "Arrow Right"
        default: return key.uppercased()
        }
    }

    private static func canonical(_ rule: GameRule, role: Int, owner: UUID) -> Bool {
        guard rule.actions.count == 1, rule.otherID == nil,
              rule.event == (role == 0 ? .start : .keyPressed) else { return false }
        let action = rule.actions[0]
        guard action.text == tags[role], action.targetID == nil || action.targetID == owner,
              role == 0 ? [.show,.hide].contains(action.kind) : action.kind == (role == 1 ? .show : .hide) else { return false }
        if let graph = rule.graph {
            guard graph.wires == [GameWire(from:rule.id,to:action.id)], (try? graph.validate(rule:rule)) != nil else { return false }
        }
        return true
    }
}
