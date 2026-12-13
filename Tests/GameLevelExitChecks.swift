import Foundation

@main struct GameLevelExitChecks {
    static func main() throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("netvista-exits-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        for dimension in [GameDimension.twoD, .threeD] {
            var project = GameProject.starter(dimension)
            GameLevelEditing.sync(&project)
            let first = project.activeSceneID!
            let second = try GameLevelEditing.add(to: &project, name: "Forest")
            let arriving = GameObject(name: "Player spawn", kind: .block, x: -4, y: 0)
            project.objects = [arriving]
            try GameLevelEditing.switchLevel(in: &project, to: first)
            var player = GameObject(name: "Player", kind: .block, x: 0, y: 0.5)
            player.z = dimension == .twoD ? 0 : 3
            try GamePlayerSetup.configure(&player)
            project.objects = [player]
            let markerID = try GameLevelExit.configure(&project, objectID: nil, playerID: player.id, destinationID: second, minimumScore: 3)
            let marker = project.objects[1]
            precondition(marker.id == markerID && marker.visible && !marker.solid && marker.y == player.y && marker.z == player.z)
            var state = GamePlayState(objects: project.objects, dimension: dimension)
            precondition(!state.overlaps(marker, player), "Automatic exit must not overlap the spawn point")
            state.step(keys: [], seconds: 0.016)
            precondition(state.requestedSceneID == nil)
            for _ in 0..<15 { state.step(keys: ["d"], seconds: 0.05) }
            precondition(state.overlaps(state.objects[0], marker) && state.requestedSceneID == nil, "Score gate must block an underqualified player already inside")
            state.score = 3; state.variables["keys"] = 1
            state.step(keys: [], seconds: 0.016)
            precondition(state.requestedSceneID == second, "The gate must reevaluate while the player is still inside")
            let switched = state.consumeSceneRequest(levels: GameLevelEditing.canonicalLevels(project))
            precondition(switched && state.objects == [arriving] && state.score == 3 && state.variables["keys"] == 1)

            // Reapplying the same settings is a true no-op, and existing
            // customized layout/unrelated action rules survive reconfiguration.
            let original = project
            try GameLevelExit.configure(&project, objectID: markerID, playerID: player.id, destinationID: second, minimumScore: 3)
            precondition(project == original)
            let custom = GameRule(event: .start, actions: [GameAction(kind: .opacity, value: 0.4)])
            project.objects[1].rules.append(custom)
            project.objects[1].rules[0].graph!.positions[1].y = 250
            let originalRules = project.objects[1].rules
            try GameLevelExit.configure(&project, objectID: markerID, playerID: player.id, destinationID: second, minimumScore: 2)
            let rules = project.objects[1].rules
            precondition(rules.count == 2 && rules[1] == custom && rules[0].id == originalRules[0].id && rules[0].graph?.positions == originalRules[0].graph?.positions)
            try GameLevelExit.configure(&project, objectID: markerID, playerID: player.id, destinationID: second, minimumScore: nil)
            precondition(project.objects[1].rules[0].event == .touch, "Ungated exits should use the portable contact-entry event")
            state = GamePlayState(objects: project.objects, dimension: dimension)
            for _ in 0..<15 { state.step(keys: ["d"], seconds: 0.05); if state.requestedSceneID != nil { break } }
            precondition(state.requestedSceneID == second && state.score == 0)
            if dimension == .threeD {
                var displaced = player; displaced.z += 4
                state = GamePlayState(objects: [displaced, project.objects[1]], dimension: dimension)
                for _ in 0..<15 { state.step(keys: ["d"], seconds: 0.05) }
                precondition(state.requestedSceneID == nil, "3D contact also checks depth")
            }

            let url = scratch.appendingPathComponent("\(dimension.rawValue).netvistagame")
            try project.save(to: url)
            let reopened = try GameProject.open(url)
            precondition(reopened == project && GameLevelExit.settings(for: reopened.objects[1])?.destinationID == second)
            var copied = project
            try GameLevelEditing.duplicate(in: &copied, id: first)
            precondition(GameLevelExit.settings(for: copied.objects[1])?.playerID == copied.objects[0].id)
            precondition(GameLevelExit.settings(for: copied.objects[1])?.destinationID == second)
            try checkInvalid(project, markerID: markerID, playerID: player.id, first: first, second: second)
            print("PASS: \(dimension.rawValue) exit entry, live score gate, preserved runtime progress, idempotence, layout, save/reopen, duplicate level and rejection atomicity")
        }
    }

    static func checkInvalid(_ baseline: GameProject, markerID: UUID, playerID: UUID, first: UUID, second: UUID) throws {
        func rejects(_ source: GameProject, marker: UUID? = nil, player: UUID, destination: UUID, score: Double? = nil) {
            var draft = source
            do {
                try GameLevelExit.configure(&draft, objectID: marker, playerID: player, destinationID: destination, minimumScore: score)
                preconditionFailure("Invalid exit was accepted")
            } catch { precondition(draft == source, "A rejected setup must not mutate its project") }
        }
        rejects(baseline, player: playerID, destination: first)
        rejects(baseline, player: playerID, destination: UUID())
        rejects(baseline, player: UUID(), destination: second)
        rejects(baseline, marker: playerID, player: playerID, destination: second)
        rejects(baseline, player: playerID, destination: second, score: .nan)
        rejects(baseline, player: playerID, destination: second, score: 10001)
        var solid = baseline; solid.objects[1].solid = true
        rejects(solid, marker: markerID, player: playerID, destination: second)
        var hidden = baseline; hidden.objects[1].visible = false
        rejects(hidden, marker: markerID, player: playerID, destination: second)
        var rewired = baseline; rewired.objects[1].rules[0].graph?.wires.removeAll()
        rejects(rewired, marker: markerID, player: playerID, destination: second)
        var orphan = baseline
        try GameLevelEditing.remove(in: &orphan, id: second)
        let newTarget = try GameLevelEditing.add(to: &orphan, name: "New target")
        try GameLevelEditing.switchLevel(in: &orphan, to: first)
        rejects(orphan, marker: markerID, player: playerID, destination: newTarget)
    }
}
