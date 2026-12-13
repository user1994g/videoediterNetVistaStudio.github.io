import Foundation

enum GameDialogueTrigger:String,CaseIterable {
    case start = "When level starts"
    case afterDelay = "After a delay · once"
    case repeating = "Every N seconds"
    case contact = "When player enters this area"
    case progress = "When progress reaches a value"
}

/// Quick authoring creates ordinary editable nodes, not hidden behavior.
enum GameDialogueRecipe {
    static func rule(text:String,duration:Double,trigger:GameDialogueTrigger,delay:Double = 3,otherID:UUID? = nil,variable:String = "progress",threshold:Double = 1) throws -> GameRule {
        let clean = text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 1000, duration.isFinite, (0.1...3600).contains(duration),
              delay.isFinite, (0.02...3600).contains(delay), threshold.isFinite, abs(threshold) <= 10000 else {
            throw GameProjectError.invalid("Use 1–1,000 text characters, a 0.1–3,600 second duration, and valid timing/progress values.")
        }
        var rule = GameRule(actions:[GameAction(kind:.dialogue,value:duration,text:clean)])
        switch trigger {
        case .start: rule.event = .start
        case .afterDelay: rule.event = .once; rule.interval = delay
        case .repeating: rule.event = .timer; rule.interval = delay
        case .contact:
            guard let otherID else { throw GameProjectError.invalid("Choose the player who can enter this area.") }
            rule.event = .touch; rule.otherID = otherID
        case .progress:
            let name = variable.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 128 else { throw GameProjectError.invalid("Give the progress variable a name, up to 128 characters.") }
            let token = "dialogue_"+rule.id.uuidString
            let condition = GameAction(kind:.ifVariable,value:threshold,text:name)
            let already = GameAction(kind:.ifVariable,value:1,text:token)
            let spoken = GameAction(kind:.setVariable,value:1,text:token)
            let say = rule.actions[0]
            rule.actions = [condition,already,say,spoken]
            rule.graph = GameGraph(wires:[GameWire(from:rule.id,to:condition.id),GameWire(from:condition.id,port:.yes,to:already.id),GameWire(from:already.id,port:.no,to:say.id),GameWire(from:say.id,to:spoken.id)])
        }
        if rule.graph == nil { rule.graph = .chain(rule) }
        try rule.graph?.validate(rule:rule)
        return rule
    }
}
