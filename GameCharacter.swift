import Foundation

/// Portable, data-only character recipes. All geometry is generated locally;
/// no external avatar service, executable scripts or downloaded assets are used.
struct GameCharacterSettings: Codable, Equatable {
    var height: Double = 1.8
    var build: Double = 1
    var headSize: Double = 1
    var armLength: Double = 1
    var legLength: Double = 1
    var skinColour = "#C88E6A"
    var shirtColour = "#5479BE"
    var trousersColour = "#303B52"
    var hairColour = "#28212B"

    var palette: [String] { [skinColour,shirtColour,trousersColour,hairColour] }
    func validate() throws {
        guard height.isFinite, (0.5...3).contains(height),
              [build,headSize].allSatisfy({ $0.isFinite && (0.6...1.6).contains($0) }),
              [armLength,legLength].allSatisfy({ $0.isFinite && (0.7...1.3).contains($0) }),
              palette.allSatisfy({ $0.range(of:"^#[0-9a-fA-F]{6}$",options:.regularExpression) != nil }) else {
            throw GameProjectError.invalid("Character height must be 0.5–3 m, build/head size 0.6–1.6, arm/leg length 0.7–1.3, and colours six-digit hex values.")
        }
    }
}

/// Degrees, local to a joint's bind orientation. Euler rotations deliberately
/// retain full turns (0 → 360) instead of taking a shortest-angle shortcut.
struct GameJointRotation: Codable, Equatable {
    var x: Double = 0
    var y: Double = 0
    var z: Double = 0
}

struct GameJointKeyframe: Codable, Equatable, Identifiable {
    var id = UUID()
    var joint: Int
    var time: Double
    var x: Double = 0
    var y: Double = 0
    var z: Double = 0
    var rotation: GameJointRotation { GameJointRotation(x:x,y:y,z:z) }
}

struct GameAnimationClip: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String = "Animation"
    var duration: Double = 1
    var loop = true
    var keyframes: [GameJointKeyframe] = []

    func validate(jointCount: Int) throws {
        guard (1...64).contains(jointCount), !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, name.count <= 80,
              duration.isFinite, (0.1...60).contains(duration), keyframes.count <= 8192,
              Set(keyframes.map(\.id)).count == keyframes.count else {
            throw GameProjectError.invalid("Animation clips need a name, a duration of 0.1–60 seconds and at most 8,192 unique keys.")
        }
        // Validate before sorting so NaN cannot violate the sort comparator's
        // ordering contract when untrusted project files are checked.
        for key in keyframes {
            guard (0..<jointCount).contains(key.joint), key.time.isFinite, (0...duration).contains(key.time),
                  [key.x,key.y,key.z].allSatisfy({ $0.isFinite && abs($0) <= 3600 }) else {
                throw GameProjectError.invalid("A keyframe has an invalid joint, time, rotation, or duplicates another key on that joint.")
            }
        }
        var lastTimes: [Int:Double] = [:]
        for key in keyframes.sorted(by: { $0.time < $1.time }) {
            guard lastTimes[key.joint].map({ key.time-$0 > 0.000001 }) ?? true else { throw GameProjectError.invalid("A joint has duplicate keyframes at the same time.") }
            lastTimes[key.joint] = key.time
        }
    }

    /// A single slider commit creates/replaces one key, rather than adding an
    /// unbounded stack of keys at effectively the same frame.
    mutating func setKeyframe(joint: Int, time: Double, rotation: GameJointRotation) {
        guard time.isFinite, duration.isFinite else { return }
        let clamped = max(0,min(duration,time))
        if let index = keyframes.firstIndex(where: { $0.joint == joint && abs($0.time-clamped) <= 0.000001 }) {
            keyframes[index].x = rotation.x; keyframes[index].y = rotation.y; keyframes[index].z = rotation.z
        } else if keyframes.count < 8192 {
            keyframes.append(GameJointKeyframe(joint:joint,time:clamped,x:rotation.x,y:rotation.y,z:rotation.z))
        }
        keyframes.sort { $0.time == $1.time ? $0.joint < $1.joint : $0.time < $1.time }
    }
    mutating func removeKeyframe(joint: Int, time: Double) {
        keyframes.removeAll { $0.joint == joint && abs($0.time-time) <= 0.000001 }
    }

    /// Looping tracks blend over the end/start boundary. Non-looping clips hold
    /// their first/last pose; joints without keys stay at their bind rotation.
    func sample(time: Double, jointCount: Int) -> [GameJointRotation] {
        guard jointCount > 0, jointCount <= 64 else { return [] }
        var result = [GameJointRotation](repeating:GameJointRotation(),count:jointCount)
        guard duration.isFinite, duration > 0 else { return result }
        let safeTime = time.isFinite ? time : 0
        let position: Double
        if loop { position = ((safeTime.truncatingRemainder(dividingBy:duration))+duration).truncatingRemainder(dividingBy:duration) }
        else { position = max(0,min(duration,safeTime)) }
        let tracks = Dictionary(grouping:keyframes,by:\.joint)
        for (joint,keys) in tracks where (0..<jointCount).contains(joint) {
            let sorted = keys.sorted { $0.time < $1.time }
            guard let first = sorted.first, let last = sorted.last else { continue }
            if sorted.count == 1 { result[joint] = first.rotation; continue }
            var a = first, b = last, start = first.time, end = last.time, at = position
            if position < first.time {
                if !loop { result[joint] = first.rotation; continue }
                a = last; b = first; start = last.time-duration; end = first.time
            } else if position > last.time {
                if !loop { result[joint] = last.rotation; continue }
                a = last; b = first; start = last.time; end = first.time+duration
            } else if let next = sorted.firstIndex(where: { $0.time >= position }) {
                if next == 0 { result[joint] = first.rotation; continue }
                a = sorted[next-1]; b = sorted[next]; start = a.time; end = b.time
            }
            if end-start <= 0.000001 { result[joint] = b.rotation; continue }
            at = max(0,min(1,(at-start)/(end-start)))
            result[joint] = GameJointRotation(x:a.x+(b.x-a.x)*at,y:a.y+(b.y-a.y)*at,z:a.z+(b.z-a.z)*at)
        }
        return result
    }
}

extension GameCharacterRig {
    var selectedClip: GameAnimationClip? { clips?.first(where: { $0.id == activeClipID }) ?? clips?.first }
    mutating func ensureAnimationLibrary() {
        if clips?.isEmpty != false {
            clips = GameAnimationPreset.allCases.map { $0.makeClip(rig:self) }
            activeClipID = clips?.first(where: { $0.name == GameAnimationPreset.walk.rawValue })?.id
        } else if !clips!.contains(where: { $0.id == activeClipID }) { activeClipID = clips?.first?.id }
    }
    func samplePose(time: Double, clipID: UUID? = nil) -> [GameJointRotation] {
        let clip = clipID.flatMap { id in clips?.first { $0.id == id } } ?? selectedClip
        return clip?.sample(time:time,jointCount:joints.count) ?? [GameJointRotation](repeating:GameJointRotation(),count:joints.count)
    }
}

enum GameAnimationPreset: String, CaseIterable {
    case idle = "Idle", walk = "Walk", run = "Run", wave = "Wave"
    var title: String { rawValue }
    func makeClip(rig: GameCharacterRig) -> GameAnimationClip {
        let duration: Double = self == .idle ? 2.4 : self == .walk ? 1 : self == .run ? 0.65 : 2
        var clip = GameAnimationClip(name:rawValue,duration:duration,loop:true)
        // Nine sampled poses remain ordinary editable keys. No hidden animation
        // solver or downloaded motion data is needed for these starter cycles.
        for frame in 0...8 {
            let phase = Double(frame)/8 * .pi * 2
            for (index,joint) in rig.joints.enumerated() {
                let name = joint.name.lowercased(), sign = name.hasPrefix("left") ? 1.0 : -1.0
                var rotation = GameJointRotation()
                if name.contains("arm") { rotation.z = -sign*78 }
                if name.contains("elbow") { rotation.y = sign*6 }
                switch self {
                case .idle:
                    if name == "chest" { rotation.x = sin(phase)*1.5 }
                    if name == "head" { rotation.y = sin(phase)*2 }
                case .walk, .run:
                    let amplitude = self == .walk ? 28.0 : 48.0
                    let swing = sin(phase)*sign
                    if name.contains("thigh") { rotation.x = swing*amplitude }
                    if name.contains("knee") { rotation.x = -max(0,-swing)*(self == .walk ? 34 : 70) }
                    // Arms bind along ±X. Swing about their local Y before the
                    // relaxed Z rotation; X would merely twist a T-pose arm.
                    if name.contains("arm") { rotation.y = -sin(phase)*amplitude*0.8; rotation.z = -sign*82 }
                    if name.contains("elbow") { rotation.y = sign*(self == .run ? 65 : 12) }
                    if name == "chest" { rotation.y = sin(phase)*3; rotation.x = self == .run ? -7 : 0 }
                case .wave:
                    if name == "right arm" { rotation.z = -30 }
                    if name == "right elbow" { rotation.z = -70+sin(phase*2)*20; rotation.y = 0 }
                    if name == "right hand" { rotation.z = sin(phase*2)*12 }
                    if name == "head" { rotation.z = -5 }
                }
                clip.keyframes.append(GameJointKeyframe(joint:index,time:Double(frame)/8*duration,x:rotation.x,y:rotation.y,z:rotation.z))
            }
        }
        return clip
    }
}

/// Original low-poly, articulated person. Separate limbs have deterministic
/// rigid assignments; imported organic models use smooth auto-binding instead.
/// Mesh and joints share a normalized one-unit height, centred on the origin.
enum GameCharacterBuilder {
    static func build(settings: GameCharacterSettings) throws -> (mesh: GameMesh, rig: GameCharacterRig) {
        try settings.validate()
        let width = settings.build, head = settings.headSize
        let hipY = 0.49*settings.legLength, shoulderY = hipY+0.30
        let neckY = shoulderY+0.035, headY = neckY+0.105*head
        let top = headY+0.115*head, hipX = 0.075*width
        let shoulderX = 0.14*width, elbowX = shoulderX+0.16*settings.armLength
        let handX = elbowX+0.14*settings.armLength
        let armY = shoulderY-0.025, kneeY = 0.25*settings.legLength
        var rig = GameCharacterRig(joints:[
            .init(name:"Hips",parent:nil,x:0,y:hipY,z:0),
            .init(name:"Spine",parent:0,x:0,y:hipY+0.10,z:0),
            .init(name:"Chest",parent:1,x:0,y:hipY+0.23,z:0),
            .init(name:"Head",parent:2,x:0,y:neckY,z:0),
            .init(name:"Left arm",parent:2,x:shoulderX,y:armY,z:0),
            .init(name:"Left elbow",parent:4,x:elbowX,y:armY,z:0),
            .init(name:"Left hand",parent:5,x:handX,y:armY,z:0),
            .init(name:"Right arm",parent:2,x:-shoulderX,y:armY,z:0),
            .init(name:"Right elbow",parent:7,x:-elbowX,y:armY,z:0),
            .init(name:"Right hand",parent:8,x:-handX,y:armY,z:0),
            .init(name:"Left thigh",parent:0,x:hipX,y:hipY-0.025,z:0),
            .init(name:"Left knee",parent:10,x:hipX,y:kneeY,z:0),
            .init(name:"Left foot",parent:11,x:hipX,y:0.05,z:0),
            .init(name:"Right thigh",parent:0,x:-hipX,y:hipY-0.025,z:0),
            .init(name:"Right knee",parent:13,x:-hipX,y:kneeY,z:0),
            .init(name:"Right foot",parent:14,x:-hipX,y:0.05,z:0)
        ])
        var builder = CharacterGeometry()
        // Tailored torso and pelvis, not a single deforming box.
        builder.ellipsoid(center:[0,hipY,0],radius:[0.115*width,0.07,0.073],joint:0,colour:2)
        builder.tube(from:[0,hipY+0.025,0],to:[0,hipY+0.14,0],start:0.105*width,end:0.115*width,depth:0.62,joint:1,colour:1)
        builder.tube(from:[0,hipY+0.14,0],to:[0,shoulderY-0.01,0],start:0.115*width,end:0.145*width,depth:0.58,joint:2,colour:1)
        builder.tube(from:[0,shoulderY-0.015,0],to:[0,neckY+0.045,0],start:0.037,end:0.034,depth:1,joint:3,colour:0)
        builder.ellipsoid(center:[0,headY,0],radius:[0.078*head,0.105*head,0.078*head],joint:3,colour:0,slices:12,rings:10)
        builder.ellipsoid(center:[0,headY+0.022*head,-0.006*head],radius:[0.081*head,0.093*head,0.083*head],joint:3,colour:3,slices:12,rings:5,angle:1.45)
        for sign in [-1.0,1.0] {
            builder.ellipsoid(center:[sign*0.077*head,headY-0.005*head,0],radius:[0.012*head,0.025*head,0.014*head],joint:3,colour:0,slices:6,rings:4)
            builder.ellipsoid(center:[sign*0.029*head,headY+0.012*head,0.072*head],radius:[0.008*head,0.009*head,0.006*head],joint:3,colour:3,slices:6,rings:4)
        }
        builder.ellipsoid(center:[0,headY-0.006*head,0.078*head],radius:[0.012*head,0.019*head,0.017*head],joint:3,colour:0,slices:6,rings:4)
        builder.box(center:[0,headY-0.044*head,0.071*head],size:[0.035*head,0.006*head,0.006*head],joint:3,colour:3)
        for (sign,arm,leg) in [(1.0,4,10),(-1.0,7,13)] {
            let shoulder: SIMD3<Double> = [sign*shoulderX,armY,0]
            let sleeve: SIMD3<Double> = [sign*(shoulderX+0.06*settings.armLength),armY,0]
            let elbow: SIMD3<Double> = [sign*elbowX,armY,0], wrist: SIMD3<Double> = [sign*handX,armY,0]
            builder.ellipsoid(center:shoulder,radius:[0.043*width,0.046*width,0.044*width],joint:arm,colour:1)
            builder.tube(from:shoulder,to:sleeve,start:0.045*width,end:0.038*width,depth:1,joint:arm,colour:1)
            builder.tube(from:sleeve,to:elbow,start:0.033*width,end:0.027*width,depth:1,joint:arm,colour:0)
            builder.ellipsoid(center:elbow,radius:[0.028*width,0.028*width,0.028*width],joint:arm+1,colour:0)
            builder.tube(from:elbow,to:wrist,start:0.028*width,end:0.019*width,depth:1,joint:arm+1,colour:0)
            builder.ellipsoid(center:[sign*(handX+0.027),armY,0],radius:[0.038,0.022*width,0.013*width],joint:arm+2,colour:0,slices:8,rings:6)
            let thigh: SIMD3<Double> = [sign*hipX,hipY-0.025,0], knee: SIMD3<Double> = [sign*hipX,kneeY,0]
            let ankle: SIMD3<Double> = [sign*hipX,0.045,0]
            builder.tube(from:thigh,to:knee,start:0.060*width,end:0.042*width,depth:1,joint:leg,colour:2)
            builder.ellipsoid(center:knee,radius:[0.042*width,0.043,0.042*width],joint:leg+1,colour:2)
            builder.tube(from:knee,to:ankle,start:0.041*width,end:0.031*width,depth:1,joint:leg+1,colour:2)
            builder.box(center:[sign*hipX,0.027,0.025],size:[0.081*width,0.054,0.15],joint:leg+2,colour:3)
        }
        var mesh = builder.mesh
        for index in mesh.positions.indices {
            mesh.positions[index] = Float(Double(mesh.positions[index])/top - (index%3 == 1 ? 0.5 : 0))
        }
        for index in rig.joints.indices {
            rig.joints[index].x /= top; rig.joints[index].y = rig.joints[index].y/top-0.5; rig.joints[index].z /= top
        }
        rig.ensureAnimationLibrary(); try rig.validate()
        return (mesh,rig)
    }
}

private struct CharacterGeometry {
    var mesh = GameMesh(jointIndices:[])
    mutating func triangle(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>, joint: Int, colour: Int) {
        for p in [a,b,c] {
            mesh.positions += [Float(p.x),Float(p.y),Float(p.z)]
            mesh.uv += [Float(Double(colour)+0.5)/4,0.5]
            mesh.jointIndices!.append(joint)
        }
    }
    mutating func box(center: SIMD3<Double>, size: SIMD3<Double>, joint: Int, colour: Int) {
        let vertices = (0..<8).map { i in center + SIMD3<Double>(i&1 == 0 ? -size.x/2 : size.x/2,i&2 == 0 ? -size.y/2 : size.y/2,i&4 == 0 ? -size.z/2 : size.z/2) }
        for face in [[0,2,3,1],[4,5,7,6],[0,1,5,4],[2,6,7,3],[0,4,6,2],[1,3,7,5]] {
            triangle(vertices[face[0]],vertices[face[1]],vertices[face[2]],joint:joint,colour:colour)
            triangle(vertices[face[0]],vertices[face[2]],vertices[face[3]],joint:joint,colour:colour)
        }
    }
    mutating func ellipsoid(center: SIMD3<Double>, radius: SIMD3<Double>, joint: Int, colour: Int, slices: Int = 8, rings: Int = 6, angle: Double = .pi) {
        func point(_ row: Int,_ col: Int) -> SIMD3<Double> {
            let a = Double(row)/Double(rings)*angle, b = Double(col)/Double(slices)*2*Double.pi
            return center + radius*SIMD3(sin(a)*cos(b),cos(a),sin(a)*sin(b))
        }
        for row in 0..<rings { for col in 0..<slices {
            if row > 0 { triangle(point(row,col),point(row,col+1),point(row+1,col),joint:joint,colour:colour) }
            if row < rings-1 || angle < .pi { triangle(point(row,col+1),point(row+1,col+1),point(row+1,col),joint:joint,colour:colour) }
        } }
    }
    mutating func tube(from a: SIMD3<Double>, to b: SIMD3<Double>, start: Double, end: Double, depth: Double, joint: Int, colour: Int) {
        let delta = b-a, length = sqrt(delta.x*delta.x+delta.y*delta.y+delta.z*delta.z)
        guard length > 0.000001 else { return }
        let axis = delta/length
        let side = abs(axis.y) > 0.9 ? SIMD3<Double>(1,0,0) : SIMD3<Double>(0,1,0)
        let cross = SIMD3<Double>(axis.y*side.z-axis.z*side.y,axis.z*side.x-axis.x*side.z,axis.x*side.y-axis.y*side.x)
        func point(_ center: SIMD3<Double>,_ radius: Double,_ index: Int) -> SIMD3<Double> {
            let angle = Double(index)/8*2*Double.pi
            return center + side*(cos(angle)*radius) + cross*(sin(angle)*radius*depth)
        }
        for i in 0..<8 {
            let p = point(a,start,i), q = point(a,start,i+1), r = point(b,end,i), s = point(b,end,i+1)
            triangle(p,q,r,joint:joint,colour:colour); triangle(q,s,r,joint:joint,colour:colour)
            triangle(a,q,p,joint:joint,colour:colour); triangle(b,r,s,joint:joint,colour:colour)
        }
    }
}

/// Same deterministic binding is used for the native skinner and exported games.
/// The arrays are flat four-influence rows and remain small for generated people.
struct GameSkinBinding: Codable {
    var indices: [UInt16]
    var weights: [Float]

    static func make(mesh: GameMesh, rig: GameCharacterRig) -> Self {
        var indices: [UInt16] = [], weights: [Float] = []
        guard !rig.joints.isEmpty, rig.joints.count <= 64 else { return Self(indices:[],weights:[]) }
        let points = rig.joints.map { SIMD3<Double>($0.x,$0.y,$0.z) }
        let children = rig.joints.indices.map { parent in rig.joints.indices.filter { rig.joints[$0].parent == parent } }
        func dot(_ a:SIMD3<Double>,_ b:SIMD3<Double>) -> Double { a.x*b.x+a.y*b.y+a.z*b.z }
        for vertex in 0..<mesh.positions.count/3 {
            if let assigned = mesh.jointIndices, assigned.indices.contains(vertex), rig.joints.indices.contains(assigned[vertex]) {
                indices += [UInt16(assigned[vertex]),0,0,0]; weights += [1,0,0,0]; continue
            }
            let start = vertex*3, p = SIMD3<Double>(Double(mesh.positions[start]),Double(mesh.positions[start+1]),Double(mesh.positions[start+2]))
            var distances: [(Int,Double)] = []
            for i in rig.joints.indices {
                let a = points[i]
                var distance = Double.greatestFiniteMagnitude
                for child in children[i] {
                    let vector = points[child]-a
                    let t = max(0,min(1,dot(p-a,vector)/max(0.000001,dot(vector,vector))))
                    let delta = p-(a+vector*t); distance = min(distance,dot(delta,delta))
                }
                if children[i].isEmpty { let delta = p-a; distance = dot(delta,delta) }
                distances.append((i,distance))
            }
            distances.sort { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 < $1.1 }
            let nearest = Array(distances.prefix(4)), raw = nearest.map { 1/pow(max(0.00001,$0.1),2) }, sum = raw.reduce(0,+)
            indices += nearest.map { UInt16($0.0) }; weights += raw.map { Float($0/sum) }
            for _ in nearest.count..<4 { indices.append(0); weights.append(0) }
        }
        return Self(indices:indices,weights:weights)
    }

    /// CPU reference for export parity tests, not the native per-frame renderer.
    /// Matches SCNNode's measured local Euler transform: apply X, then Y, then Z
    /// to a point (Rz * Ry * Rx for column vectors), then local translation.
    func deformedPositions(mesh: GameMesh, rig: GameCharacterRig, rotations: [GameJointRotation]) -> [Float] {
        guard indices.count == mesh.positions.count/3*4, weights.count == indices.count, rotations.count == rig.joints.count else { return mesh.positions }
        func rotate(_ p: SIMD3<Double>,_ r: GameJointRotation) -> SIMD3<Double> {
            let x = r.x * .pi/180, y = r.y * .pi/180, z = r.z * .pi/180
            let a = SIMD3<Double>(p.x,p.y*cos(x)-p.z*sin(x),p.y*sin(x)+p.z*cos(x))
            let b = SIMD3<Double>(a.x*cos(y)+a.z*sin(y),a.y,-a.x*sin(y)+a.z*cos(y))
            return SIMD3<Double>(b.x*cos(z)-b.y*sin(z),b.x*sin(z)+b.y*cos(z),b.z)
        }
        let bind = rig.joints.map { SIMD3<Double>($0.x,$0.y,$0.z) }
        var result: [Float] = []
        for vertex in 0..<mesh.positions.count/3 {
            let i = vertex*3, source = SIMD3<Double>(Double(mesh.positions[i]),Double(mesh.positions[i+1]),Double(mesh.positions[i+2]))
            var output = SIMD3<Double>.zero
            for influence in 0..<4 where weights[vertex*4+influence] > 0 {
                let bone = Int(indices[vertex*4+influence]); guard rig.joints.indices.contains(bone) else { continue }
                var point = source-bind[bone], current: Int? = bone
                while let index = current {
                    let parent = rig.joints[index].parent
                    point = rotate(point,rotations[index]) + bind[index] - (parent.map { bind[$0] } ?? .zero)
                    current = parent
                }
                output += point*Double(weights[vertex*4+influence])
            }
            result += [Float(output.x),Float(output.y),Float(output.z)]
        }
        return result
    }
}
