import Foundation

/// No network calls, program launches or writes to the user's Applications folder.
/// Optionally pass the public pinned Valve archive to check real signatures in temp.
@main
struct GameRunnerNativeSteamChecks {
    static func main() throws {
        let fm = FileManager.default
        let scratch = fm.temporaryDirectory.appendingPathComponent("Steam install checks \(UUID())", isDirectory: true)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: scratch) }
        let bogus = scratch.appendingPathComponent("bad.zip")
        let destination = scratch.appendingPathComponent("Applications/NetVista Studio/Steam.app", isDirectory: true)
        let folder = destination.deletingLastPathComponent()
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)

        for bytes in [Data(), Data(count: Int(GameRunnerNativeSteam.size))] {
            try bytes.write(to: bogus)
            do {
                _ = try GameRunnerNativeSteam.install(verifiedArchive: bogus, to: destination)
                fatalError("Invalid Steam archive accepted")
            } catch GameRunnerNativeSteam.Failure.archive {}
            precondition(!fm.fileExists(atPath: destination.path))
        }
        let leftovers = try fm.contentsOfDirectory(atPath: folder.path)
        precondition(leftovers.isEmpty)
        try Data("keep".utf8).write(to: destination)
        do {
            _ = try GameRunnerNativeSteam.install(verifiedArchive: bogus, to: destination)
            fatalError("Existing file overwritten")
        } catch GameRunnerNativeSteam.Failure.existingApp {}
        let preserved = try Data(contentsOf: destination)
        precondition(preserved == Data("keep".utf8))
        try fm.removeItem(at: destination)

        if CommandLine.arguments.count == 2 {
            let archive = URL(fileURLWithPath: CommandLine.arguments[1])
            let app = try GameRunnerNativeSteam.install(verifiedArchive: archive, to: destination)
            precondition(app == destination)
            precondition(fm.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/steam_osx").path))
            let files = try fm.contentsOfDirectory(atPath: folder.path)
            precondition(files == ["Steam.app"])
            print("Valve package and Mac signature verified in a temporary folder.")
        }
        print("Game Runner native Steam checks passed.")
    }
}
