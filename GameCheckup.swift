import Foundation

enum GameCheckupSeverity: Int, CaseIterable, Equatable {
    case error, warning, tip

    var title:String {
        switch self { case .error: return "Error"; case .warning: return "Warning"; case .tip: return "Tip" }
    }
}

struct GameCheckupIssue: Equatable {
    let severity:GameCheckupSeverity
    let title:String
    let detail:String
    let sceneID:UUID
    let objectID:UUID?
    let location:String
}

struct GameCheckupReport: Equatable {
    let issues:[GameCheckupIssue]
    let omittedCount:Int
    let levelCount:Int
    let objectCount:Int
}

/// A static preflight, not a promise that a game can be completed. No scripts,
/// audio or game simulation run, and this report never mutates the document.
enum GameCheckup {
    static let issueLimit = 120

    static func inspect(_ project:GameProject,scriptsReady:Bool) -> GameCheckupReport {
        let levels = GameLevelEditing.canonicalLevels(project)
        let objectCount = levels.reduce(0) { $0+$1.objects.count }
        let current = project.activeSceneID.flatMap { id in levels.first { $0.id == id } } ?? levels[0]
        var rows = [[GameCheckupIssue]](repeating:[],count:GameCheckupSeverity.allCases.count)
        var issueCount = 0

        func add(_ severity:GameCheckupSeverity,_ title:String,_ detail:String,level:GameLevel,object:GameObject? = nil) {
            issueCount += 1
            guard rows[severity.rawValue].count < issueLimit else { return }
            let location = String(level.name.prefix(80)) + (object.map { " / " + String($0.name.prefix(80)) } ?? "")
            rows[severity.rawValue].append(GameCheckupIssue(severity:severity,title:title,detail:detail,sceneID:level.id,objectID:object?.id,location:location))
        }
        func report() -> GameCheckupReport {
            let visible = Array(rows.joined().prefix(issueLimit))
            return GameCheckupReport(issues:visible,omittedCount:issueCount-visible.count,levelCount:levels.count,objectCount:objectCount)
        }

        // Protect the checkup even when handed an oversized, unsaved draft.
        guard levels.count <= GameLevelEditing.levelLimit,objectCount <= 2000,project.assets.count <= 5000 else {
            add(.error,"Project exceeds its size limits","Use at most 32 levels, 2,000 objects and 5,000 assets. Reduce the project size before running a detailed check.",level:current)
            return report()
        }
        do { try project.validate() }
        catch { add(.error,"Project validation failed",error.localizedDescription,level:current) }

        let levelIDs = Set(levels.map(\.id))
        let scripts = Set((project.scripts ?? []).prefix(32).map(\.id))
        let audioAssets = Set(project.assets.lazy.filter {
            !$0.data.isEmpty && ["wav","mp3"].contains(URL(fileURLWithPath:$0.path).pathExtension.lowercased())
        }.map(\.id))
        var linked = Set<UUID>()
        var hasControls = Set<UUID>()
        var scannedActions = 0

        // Put the currently edited level first without changing stored order.
        let ordered = [current]+levels.filter { $0.id != current.id }
        for level in ordered {
            var objects:[UUID:GameObject] = [:]
            for object in level.objects where objects[object.id] == nil { objects[object.id] = object }
            var audioTriggers = Set<UUID>()
            var firstScript:GameObject?
            for object in level.objects {
                if let id = object.scriptID,scripts.contains(id) {
                    if firstScript == nil { firstScript = object }
                    // Saved custom code may move a player by itself. Don't call
                    // it missing controls just because it has no WASD node.
                    hasControls.insert(level.id)
                }
                var disconnected = Set<GameActionKind>()
                var inactiveMovement = false
                for rule in object.rules.prefix(64) {
                    let actions = rule.actions.prefix(64)
                    scannedActions += actions.count
                    if scannedActions > GameProject.actionLimit {
                        add(.warning,"Detailed check stopped at the node limit","Reduce the number of action nodes and run Checkup again to inspect the remaining levels.",level:level)
                        return report()
                    }
                    guard rule.enabled else {
                        inactiveMovement = inactiveMovement || actions.contains { $0.kind == .keyboard }
                        continue
                    }
                    let reachable = reachableIDs(in:rule)
                    if rule.event == .touch {
                        let contact = rule.otherID.flatMap { objects[$0] }
                        if contact == nil || contact?.id == object.id {
                            add(contact == nil && rule.otherID != nil ? .error : .warning,"Contact event has no usable target","In Nodes, choose a different object in this level as the contact target.",level:level,object:object)
                        } else if !object.visible || contact?.visible == false {
                            add(.tip,"Contact starts with a hidden object","Contact events don't fire until both objects are visible. If that's intentional, make sure other gameplay shows them later.",level:level,object:object)
                        }
                    }
                    for action in actions {
                        guard reachable.contains(action.id) else {
                            if [.keyboard,.loadScene,.dialogue,.playSound,.score,.show,.hide].contains(action.kind) { disconnected.insert(action.kind) }
                            continue
                        }
                        guard let target = objects[action.targetID ?? object.id] else {
                            add(.error,"Node target no longer exists","The \(action.kind.title) node points to a missing object. Choose a target in this level.",level:level,object:object)
                            continue
                        }
                        switch action.kind {
                        case .keyboard:
                            if target.kind != .empty,target.visible,target.opacity > 0,action.value.isFinite,action.value != 0 {
                                hasControls.insert(level.id)
                            } else {
                                add(.warning,"WASD has no visible movement at start","Check the movement speed and target. Choose a visible sprite, character or shape with nonzero speed. Hidden actors can be shown later via nodes.",level:level,object:object)
                            }
                        case .move:
                            // Also recognize a custom movement system built with
                            // events and regular Move nodes rather than WASD.
                            if target.kind != .empty,target.visible,(action.x != 0 || action.y != 0 || (project.dimension == .threeD && action.z != 0)) { hasControls.insert(level.id) }
                        case .loadScene:
                            if let id = action.text.flatMap(UUID.init(uuidString:)),levelIDs.contains(id) {
                                linked.insert(id)
                                if id == level.id,rule.event == .start,actions.first?.id == action.id,rule.graph == nil || rule.graph?.wires.first(where:{ $0.from == rule.id })?.to == action.id {
                                    add(.warning,"Level loads itself at startup","A direct startup transition back to the same level can restart it repeatedly. Change the destination or move the transition behind a player trigger.",level:level,object:object)
                                }
                            } else {
                                add(action.text?.isEmpty == false ? .error : .warning,"Level exit needs a destination","Set this Load scene / level node to an existing level.",level:level,object:object)
                            }
                        case .ifTouch:
                            if target.id == object.id {
                                add(.warning,"Touch condition targets itself","An object can't touch itself. Choose the other object in the If touching target node.",level:level,object:object)
                            }
                        case .playSound,.stopSound:
                            if let speaker = target.speaker {
                                if action.kind == .playSound {
                                    audioTriggers.insert(target.id)
                                    if speaker.assetID == nil {
                                        add(.error,"Play speaker has no sound","Attach an embedded WAV or MP3 to \(String(target.name.prefix(80))).",level:level,object:target)
                                    }
                                }
                            } else {
                                add(.error,"Audio node targets a non-speaker","Set the \(action.kind.title) node to a speaker object.",level:level,object:object)
                            }
                        default: break
                        }
                    }
                }
                if !disconnected.isEmpty {
                    let names = GameActionKind.allCases.filter { disconnected.contains($0) }.map(\.title).joined(separator:", ")
                    add(.warning,"Some nodes are disconnected","These nodes can't run because they're not connected to an enabled event: \(names). Connect or remove them in Nodes.",level:level,object:object)
                }
                if inactiveMovement,!object.rules.contains(where:{ $0.enabled && $0.actions.prefix(64).contains(where:{ $0.kind == .keyboard }) }) {
                    add(.tip,"Movement is disabled","Enable its event in Nodes if you want this movement controller to run.",level:level,object:object)
                }
            }
            if !scriptsReady,let firstScript {
                add(.warning,"C++ isn't enabled for preview","The project has saved C++ attachments, but Play won't run them yet. Open C++ Code and use Build & Enable only if you trust the source.",level:level,object:firstScript)
            }
            for object in level.objects {
                guard let speaker = object.speaker else { continue }
                if let assetID = speaker.assetID {
                    if !audioAssets.contains(assetID) {
                        add(.error,"Speaker audio is missing or unsupported","Import a non-empty WAV or MP3 and select it in the speaker's properties.",level:level,object:object)
                    } else if !speaker.autoplay,!audioTriggers.contains(object.id) {
                        add(.tip,"Speaker has no playback trigger","Turn on Play at level start or connect a Play speaker node to an event.",level:level,object:object)
                    }
                } else if !audioTriggers.contains(object.id) {
                    add(.warning,"Speaker has no audio file","Select an embedded WAV or MP3 in the speaker's properties.",level:level,object:object)
                }
            }
        }

        for level in ordered where level.id == current.id || linked.contains(level.id) {
            if level.objects.isEmpty {
                add(.tip,"This level is empty","Add objects when you're ready to build here. Empty scenes are fine while planning a project.",level:level)
            } else if !hasControls.contains(level.id),level.objects.contains(where:{ $0.kind != .empty }) {
                add(.tip,"No player movement found","If this is a playable level, select a visible actor and use Make WASD player, or wire up your own movement. Menus and scenery don't need a player.",level:level)
            }
        }
        return report()
    }

    private static func reachableIDs(in rule:GameRule) -> Set<UUID> {
        let ids = Set(rule.actions.prefix(64).map(\.id))
        guard let graph = rule.graph else { return ids }
        var outputs:[UUID:[UUID]] = [:]
        for wire in graph.wires.prefix(256) where ids.contains(wire.to) {
            outputs[wire.from,default:[]].append(wire.to)
        }
        var pending = [rule.id], visited:Set<UUID> = [rule.id]
        while let id = pending.popLast() {
            for target in outputs[id] ?? [] where visited.insert(target).inserted { pending.append(target) }
        }
        return visited
    }
}
