import Foundation

struct GameDialogueState: Equatable {
    var text: String
    var expiresAt: Double
}
struct GameSoundPlayback: Equatable {
    var generation: Int
    var playing: Bool
}

/// Compile the scene's static topology once per play session, rather than
/// scanning all objects and wire lists again for every action at 60 Hz.
private struct GameFramePlan {
    struct RuleKey: Hashable { var owner: UUID; var event: UUID }
    struct Rule {
        let key: RuleKey
        let owner: Int
        let contact: Int?
        let event: GameEvent
        let input: String
        let interval: Double
        let entry: [Int]
        let actions: [Action]
        let wired: Bool
    }
    struct Action {
        let value: GameAction
        let target: Int?
        let destination: UUID?
        var next: [GamePort:[Int]] = [:]
    }
    let indices: [UUID:Int]
    let solids: [Int]
    let autoplay: [Int]
    let rules: [Rule]
    init(_ objects: [GameObject]) {
        var indices: [UUID:Int] = [:]
        for (i, object) in objects.enumerated() where indices[object.id] == nil { indices[object.id] = i }
        self.indices = indices
        solids = objects.indices.filter { objects[$0].solid }
        autoplay = objects.indices.filter { objects[$0].speaker?.autoplay == true && objects[$0].speaker?.assetID != nil }
        rules = objects.enumerated().flatMap { ownerIndex, owner in
            owner.rules.compactMap { rule in
                guard rule.enabled, !rule.actions.isEmpty || rule.event == .once || rule.event == .touch else { return nil }
                var ids: [UUID:Int] = [:]
                for (i, action) in rule.actions.enumerated() where ids[action.id] == nil { ids[action.id] = i }
                var actions = rule.actions.map { action in
                    Action(value:action,target:indices[action.targetID ?? owner.id],
                           destination:action.kind == .loadScene ? action.text.flatMap(UUID.init(uuidString:)) : nil)
                }
                var entry: [Int] = []
                if let graph = rule.graph {
                    for wire in graph.wires {
                        guard let to = ids[wire.to] else { continue }
                        if wire.from == rule.id { entry.append(to) }
                        else if let from = ids[wire.from] { actions[from].next[wire.port,default:[]].append(to) }
                    }
                } else { entry = rule.actions.compactMap { ids[$0.id] } }
                guard !entry.isEmpty || rule.event == .once || rule.event == .touch else { return nil }
                return Rule(key:RuleKey(owner:owner.id,event:rule.id),owner:ownerIndex,contact:rule.otherID.flatMap { indices[$0] },
                            event:rule.event,input:rule.key,interval:rule.interval,entry:entry,actions:actions,wired:rule.graph != nil)
            }
        }
    }
}

/// Ordered event → action chains. No scripts from project files are executed.
/// The exporter implements this deliberately small instruction set verbatim.
struct GamePlayState {
    private var liveObjects: [GameObject]
    private var cachedPlan: GameFramePlan?
    /// External test/host edits invalidate topology. Ordinary gameplay only
    /// changes live transforms/visibility, leaving the cached plan valid.
    var objects: [GameObject] {
        get { liveObjects }
        set { liveObjects = newValue; cachedPlan = nil }
        _modify { cachedPlan = nil; yield &liveObjects }
    }
    var dimension: GameDimension = .twoD
    var score: Double = 0
    var elapsed: Double = 0
    var destroyed = Set<UUID>()
    var variables: [String: Double] = [:]
    var animations: [UUID: String] = [:]
    var animationSpeeds: [UUID: Double] = [:]
    /// Clip-local time: starting a walk must not jump to the game's global clock.
    var animationTimes: [UUID: Double] = [:]
    var dialogues: [UUID: GameDialogueState] = [:]
    var sounds: [UUID: GameSoundPlayback] = [:]
    var activeSceneID: UUID?
    var requestedSceneID: UUID?
    private var previousKeys = Set<String>()
    private var started = false
    private var contacts = Set<GameFramePlan.RuleKey>()
    private var onceFired = Set<GameFramePlan.RuleKey>()
    init(objects: [GameObject], dimension: GameDimension = .twoD) { liveObjects = objects; self.dimension = dimension }
    private mutating func framePlan() -> GameFramePlan {
        if let cachedPlan { return cachedPlan }
        let plan = GameFramePlan(liveObjects); cachedPlan = plan; return plan
    }

    func overlaps(_ a: GameObject, _ b: GameObject) -> Bool {
        let rx = (a.size*a.scaleX + b.size*b.scaleX)/2
        let ry = (a.size*a.scaleY + b.size*b.scaleY)/2
        let rz = (a.size*a.scaleZ + b.size*b.scaleZ)/2
        return abs(a.x-b.x) < rx && abs(a.y-b.y) < ry && (dimension == .twoD || abs(a.z-b.z) < rz)
    }
    mutating func step(keys: Set<String>, seconds: Double) {
        let plan = framePlan()
        let dt = seconds.isFinite ? min(max(seconds, 0), 0.05) : 0
        let oldTime = elapsed; elapsed += dt
        dialogues = dialogues.filter { $0.value.expiresAt > elapsed && !destroyed.contains($0.key) }
        sounds = sounds.filter { !destroyed.contains($0.key) }
        if !started {
            for index in plan.autoplay { playSound(index) }
        }
        for id in Array(animationTimes.keys) { animationTimes[id, default: 0] += dt }
        var nextContacts = Set<GameFramePlan.RuleKey>()
        var pending: [Int] = []
        for rule in plan.rules {
            let owner = rule.owner
            let token = rule.key
            guard !destroyed.contains(token.owner) else { continue }
            let fire: Bool
            switch rule.event {
            case .start: fire = !started
            case .update: fire = true
            case .keyHeld: fire = keys.contains(rule.input)
            case .keyPressed: fire = keys.contains(rule.input) && !previousKeys.contains(rule.input)
            case .timer: fire = floor(elapsed / rule.interval) > floor(oldTime / rule.interval)
            case .once:
                fire = elapsed+1e-9 >= rule.interval && !onceFired.contains(token)
                if fire { onceFired.insert(token) }
            case .touch:
                let touching = rule.contact.map { index in
                    let current = liveObjects[owner], other = liveObjects[index]
                    return other.id != current.id && !destroyed.contains(other.id) && current.visible && other.visible && overlaps(current,other)
                } ?? false
                if touching { nextContacts.insert(token) }; fire = touching && !contacts.contains(token)
            }
            guard fire, !rule.entry.isEmpty else { continue }
            pending.append(contentsOf:rule.entry.reversed())
            var visited: UInt64 = 0
            var overflow = Set<Int>() // defensive for a host's unvalidated draft
            while let node = pending.popLast() {
                if node < 64 {
                    let bit = UInt64(1) << node
                    guard visited & bit == 0 else { continue }; visited |= bit
                } else { guard overflow.insert(node).inserted else { continue } }
                let compiled = rule.actions[node], action = compiled.value
                var branch: Bool?
                guard let index = compiled.target, !destroyed.contains(liveObjects[index].id) else { continue }
                switch action.kind {
                case .keyboard:
                    let dx = (keys.contains("d") || keys.contains("right") ? 1.0 : 0) - (keys.contains("a") || keys.contains("left") ? 1.0 : 0)
                    let dy = (keys.contains("w") || keys.contains("up") ? 1.0 : 0) - (keys.contains("s") || keys.contains("down") ? 1.0 : 0)
                    let distance = action.value * dt / max(1, hypot(dx, dy))
                    move(index, x: dx*distance, y: dimension == .twoD ? dy*distance : 0, z: dimension == .threeD ? -dy*distance : 0, solids:plan.solids)
                case .move: move(index, x: action.x*dt, y: action.y*dt, z: action.z*dt, solids:plan.solids)
                case .position: liveObjects[index].x = action.x; liveObjects[index].y = action.y; liveObjects[index].z = action.z
                case .rotate: liveObjects[index].rotation = (liveObjects[index].rotation + action.value*dt).truncatingRemainder(dividingBy: 360)
                case .scale: liveObjects[index].size = max(0.01, min(1000, action.value))
                case .opacity: liveObjects[index].opacity = max(0, min(1, action.value))
                case .show: liveObjects[index].visible = true
                case .hide: liveObjects[index].visible = false
                case .destroy:
                    let id = liveObjects[index].id
                    destroyed.insert(id); dialogues.removeValue(forKey:id); sounds.removeValue(forKey:id)
                case .score: score += action.value
                case .ifKey: branch = action.text == "movement" ? !keys.isDisjoint(with:["w","a","s","d","up","down","left","right"]) : keys.contains(action.text ?? "space")
                case .ifScore: branch = score >= action.value
                case .ifTouch:
                    let a = liveObjects[owner], b = liveObjects[index]
                    branch = a.id != b.id && a.visible && b.visible && overlaps(a,b)
                case .setVariable: variables[action.text ?? "health"] = action.value
                case .addVariable: variables[action.text ?? "health",default:0] += action.value
                case .ifVariable: branch = variables[action.text ?? "health",default:0] >= action.value
                case .walk, .spriteAnimation:
                    let id = liveObjects[index].id, animation = action.kind == .walk ? "walk" : "sprite"
                    if animations[id] != animation { animationTimes[id] = dt }
                    animations[id] = animation; animationSpeeds[id] = max(0.01,min(10,action.value))
                case .stopAnimation:
                    let id = liveObjects[index].id
                    animations.removeValue(forKey:id); animationSpeeds.removeValue(forKey:id); animationTimes.removeValue(forKey:id)
                case .dialogue:
                    if let text = action.text, !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                        dialogues[liveObjects[index].id] = GameDialogueState(text:String(text.prefix(1000)),expiresAt:elapsed+max(0.1,min(3600,action.value)))
                    }
                case .playSound: playSound(index)
                case .stopSound:
                    if sounds[liveObjects[index].id] != nil { sounds[liveObjects[index].id]!.playing = false }
                case .loadScene:
                    if let id = compiled.destination {
                        requestedSceneID = id
                        previousKeys = keys; started = true
                        return
                    }
                }
                if rule.wired {
                    let port: GamePort = branch.map { $0 ? .yes : .no } ?? .next
                    if let next = compiled.next[port] { pending.append(contentsOf:next.reversed()) }
                }
            }
        }
        contacts = nextContacts; started = true; previousKeys = keys
    }
    /// A transition resets scene-local simulation but retains game-wide progress.
    mutating func consumeSceneRequest(levels:[GameLevel]) -> Bool {
        guard let id = requestedSceneID else { return false }
        requestedSceneID = nil
        guard let level = levels.first(where:{ $0.id == id }) else { return false }
        let oldScore = score, oldVariables = variables
        self = Self(objects:level.objects,dimension:dimension)
        activeSceneID = id; score = oldScore; variables = oldVariables
        return true
    }
    mutating func applyScriptOutput(_ output:GameScriptOutput) {
        let plan = framePlan()
        guard let index = plan.indices[output.objectID], !destroyed.contains(output.objectID) else { return }
        let dt = output.seconds.isFinite ? max(0,min(0.1,output.seconds)) : 0
        for command in output.commands.prefix(128) {
            guard [command.x,command.y,command.z,command.value].allSatisfy({ $0.isFinite && abs($0) <= 10000 }) else { continue }
            switch command.kind {
            case .move: move(index,x:command.x*dt,y:command.y*dt,z:command.z*dt,solids:plan.solids)
            case .position: liveObjects[index].x = command.x; liveObjects[index].y = command.y; liveObjects[index].z = command.z
            case .rotate: liveObjects[index].rotation = (liveObjects[index].rotation+command.value*dt).truncatingRemainder(dividingBy:360)
            case .scale: liveObjects[index].size = max(0.01,min(1000,command.value))
            case .opacity: liveObjects[index].opacity = max(0,min(1,command.value))
            case .show: liveObjects[index].visible = true
            case .hide: liveObjects[index].visible = false
            case .destroy:
                destroyed.insert(output.objectID); dialogues.removeValue(forKey:output.objectID); sounds.removeValue(forKey:output.objectID); return
            case .score: score += command.value
            case .walk, .spriteAnimation:
                let name = command.kind == .walk ? "walk" : "sprite"
                if animations[output.objectID] != name { animationTimes[output.objectID] = dt }
                animations[output.objectID] = name; animationSpeeds[output.objectID] = max(0.01,min(10,command.value))
            case .stopAnimation:
                animations.removeValue(forKey:output.objectID); animationTimes.removeValue(forKey:output.objectID); animationSpeeds.removeValue(forKey:output.objectID)
            default: continue
            }
        }
    }
    /// Audio backends report one-shot completion using the generation that they
    /// started. A stale completion must never stop a newly restarted sound.
    mutating func completeSound(_ id: UUID, generation: Int) {
        guard sounds[id]?.generation == generation else { return }
        sounds[id]?.playing = false
    }
    mutating func dismissDialogue(_ id: UUID) { dialogues.removeValue(forKey:id) }
    private mutating func playSound(_ index: Int) {
        let owner = liveObjects[index], id = owner.id
        guard owner.speaker?.assetID != nil,
              !destroyed.contains(id), sounds[id]?.playing != true else { return }
        let generation = sounds[id].map { $0.generation == Int.max ? 1 : $0.generation+1 } ?? 1
        sounds[id] = GameSoundPlayback(generation:generation,playing:true)
    }
    private mutating func move(_ index: Int, x: Double, y: Double, z: Double, solids: [Int]) {
        // Axis-separated box collisions; deliberately not a rigid-body physics engine.
        for (key, delta) in [(\GameObject.x,x),(\GameObject.y,y),(\GameObject.z,z)] {
            if delta == 0 || (key == \GameObject.z && dimension == .twoD) { continue }
            var candidate = liveObjects[index]; candidate[keyPath: key] = max(-10000,min(10000,candidate[keyPath: key]+delta))
            if !solids.contains(where: { i in
                let other = liveObjects[i]
                return other.id != candidate.id && other.visible && !destroyed.contains(other.id) && overlaps(candidate,other)
            }) { liveObjects[index] = candidate }
        }
    }
}

/// A bounded OBJ triangle reader shared by the native renderer and both exports.
/// Materials/rigs are not read; a sprite asset can be assigned as the model texture.
struct GameMesh: Codable {
    var positions: [Float] = []
    var uv: [Float] = []
    /// Optional rigid skin assignments, one joint per vertex. Procedural people
    /// use these to keep fingers, faces and separated limbs from cross-binding.
    /// Imported meshes without assignments use automatic four-bone skinning.
    var jointIndices: [Int]?
    static func read(_ asset: GameAsset) throws -> Self {
        if asset.path.hasSuffix(".nvmesh") {
            let mesh = try JSONDecoder().decode(Self.self,from:asset.data)
            guard !mesh.positions.isEmpty, mesh.positions.count <= 900000, mesh.positions.count % 9 == 0,
                  mesh.uv.count == mesh.positions.count / 3 * 2,
                  mesh.positions.allSatisfy({ $0.isFinite && abs($0) <= 10 }), mesh.uv.allSatisfy({ $0.isFinite }),
                  mesh.jointIndices.map({ $0.count == mesh.positions.count/3 && $0.allSatisfy { (0..<64).contains($0) } }) ?? true else { throw GameProjectError.invalid("Invalid compiled model geometry or skin assignments.") }
            return mesh
        }
        return try obj(asset.data)
    }
    static func stl(_ data: Data) throws -> Self {
        guard data.count <= 32*1024*1024 else { throw GameProjectError.invalid("Use an STL model under 32 MB.") }
        var mesh = Self()
        if data.count >= 84 {
            let count = Int(data.subdata(in:80..<84).withUnsafeBytes { UInt32(littleEndian:$0.loadUnaligned(as:UInt32.self)) })
            if count > 0, count <= 100000, 84+count*50 == data.count {
                for triangle in 0..<count {
                    for vertex in 0..<3 {
                        let offset = 84+triangle*50+12+vertex*12
                        for axis in 0..<3 {
                            let bytes = data.subdata(in:offset+axis*4..<offset+axis*4+4)
                            mesh.positions.append(bytes.withUnsafeBytes { Float(bitPattern:UInt32(littleEndian:$0.loadUnaligned(as:UInt32.self))) })
                        }
                    }
                }
            }
        }
        if mesh.positions.isEmpty, let text = String(data:data,encoding:.utf8) {
            for line in text.split(whereSeparator:\.isNewline) {
                let fields = line.split(whereSeparator:\.isWhitespace)
                if fields.first?.lowercased() == "vertex" {
                    let coordinates = fields.dropFirst().compactMap { Float($0) }
                    guard coordinates.count == 3 else { throw GameProjectError.invalid("Invalid STL vertex.") }
                    mesh.positions += coordinates
                    guard mesh.positions.count <= 900000 else { throw GameProjectError.invalid("Use up to 100,000 triangles.") }
                }
            }
        }
        guard !mesh.positions.isEmpty, mesh.positions.count % 9 == 0, mesh.positions.allSatisfy({ $0.isFinite && abs($0) <= 1e9 }) else { throw GameProjectError.invalid("The STL contains no valid triangles.") }
        mesh.uv = [Float](repeating:0,count:mesh.positions.count/3*2)
        var low = [Float](repeating:.greatestFiniteMagnitude,count:3), high = [Float](repeating: -.greatestFiniteMagnitude,count:3)
        for i in mesh.positions.indices { low[i%3] = min(low[i%3],mesh.positions[i]); high[i%3] = max(high[i%3],mesh.positions[i]) }
        let span = max(0.00001,(0..<3).map { high[$0]-low[$0] }.max()!)
        for i in mesh.positions.indices { mesh.positions[i] = (mesh.positions[i]-(low[i%3]+high[i%3])/2)/span }
        return mesh
    }
    static func obj(_ data: Data) throws -> Self {
        guard data.count <= 32*1024*1024, let text = String(data: data, encoding: .utf8) else { throw GameProjectError.invalid("Use a UTF-8 OBJ model under 32 MB.") }
        var vertices: [[Float]] = [], textures: [[Float]] = [], mesh = Self()
        func index(_ text: Substring, count: Int) -> Int? {
            guard let n = Int(text), n != 0 else { return nil }; let value = n > 0 ? n-1 : count+n
            return (0..<count).contains(value) ? value : nil
        }
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)[0].split(whereSeparator: \.isWhitespace)
            guard let type = fields.first else { continue }
            if type == "v" || type == "vt" {
                let count = type == "v" ? 3 : 2
                let values = fields.dropFirst().prefix(count).compactMap { Float($0) }
                guard values.count == count, values.allSatisfy({ $0.isFinite && abs($0) <= 1e9 }), vertices.count + textures.count < 1000000 else { throw GameProjectError.invalid("The OBJ has invalid or too many vertices.") }
                if type == "v" { vertices.append(values) } else { textures.append(values) }
            } else if type == "f" {
                let face = Array(fields.dropFirst())
                guard (3...256).contains(face.count) else { throw GameProjectError.invalid("OBJ faces must have 3–256 vertices.") }
                for i in 1..<(face.count-1) {
                    for value in [face[0],face[i],face[i+1]] {
                        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
                        guard let vi = parts.first.flatMap({ index($0, count: vertices.count) }) else { throw GameProjectError.invalid("The OBJ references a missing vertex.") }
                        mesh.positions += vertices[vi]
                        if parts.count > 1, !parts[1].isEmpty {
                            guard let ti = index(parts[1], count: textures.count) else { throw GameProjectError.invalid("The OBJ references a missing texture coordinate.") }
                            mesh.uv += textures[ti]
                        } else { mesh.uv += [0,0] }
                    }
                    guard mesh.positions.count <= 900000 else { throw GameProjectError.invalid("Use models with no more than 100,000 triangles.") }
                }
            }
        }
        guard !mesh.positions.isEmpty else { throw GameProjectError.invalid("The OBJ has no polygon faces.") }
        var low = [Float](repeating: .greatestFiniteMagnitude,count: 3), high = [Float](repeating: -.greatestFiniteMagnitude,count: 3)
        for i in mesh.positions.indices { low[i%3] = min(low[i%3],mesh.positions[i]); high[i%3] = max(high[i%3],mesh.positions[i]) }
        let span = max(0.00001, (0..<3).map { high[$0]-low[$0] }.max()!)
        for i in mesh.positions.indices { let axis = i%3; mesh.positions[i] = (mesh.positions[i]-(low[axis]+high[axis])/2)/span }
        return mesh
    }
}
