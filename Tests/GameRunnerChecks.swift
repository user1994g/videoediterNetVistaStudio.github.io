import Foundation
import Darwin

@main
struct GameRunnerChecks {
    static func main() throws {
        let manager = FileManager.default
        let base = manager.temporaryDirectory.appendingPathComponent("netvista-runner-\(UUID())", isDirectory: true)
        try manager.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: base) }

        func write(_ path: URL, _ contents: String) throws {
            try manager.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: path, atomically: true, encoding: .utf8)
        }

        func isSamePath(_ actual: String?, as expected: URL) -> Bool {
            // macOS directory enumeration can return /private/var instead of /var.
            guard let actual, let a = realpath(actual, nil) else { return false }
            defer { free(a) }
            guard let b = realpath(expected.path, nil) else { return false }
            defer { free(b) }
            return strcmp(a, b) == 0
        }

        let wine = base.appendingPathComponent("Wine Fixture/bin/wine")
        try manager.createDirectory(at: wine.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.createSymbolicLink(at: wine, withDestinationURL: URL(fileURLWithPath: "/usr/bin/true"))

        let roots = base.appendingPathComponent("Profiles")
        let runtime = try GameRunnerRuntime(engineURL: wine, profilesRoot: roots)
        precondition(runtime.bottles().isEmpty)
        let created = try runtime.createProfile(named: "Windows Games")
        precondition(created.name == "Windows Games" && created.steamURL == nil)
        _ = try runtime.createProfile(named: "No Steam")
        for name in ["../Escaped", "Nested/Profile", "Whitespace\nName", "-Option", String(repeating: "A", count: 49)] {
            do {
                _ = try runtime.createProfile(named: name)
                fatalError("Invalid profile name accepted: \(name.debugDescription)")
            } catch GameRunnerError.invalidProfileName {}
        }
        for name in ["Windows Games", "windows games"] {
            do {
                _ = try runtime.createProfile(named: name)
                fatalError("Duplicate profile name accepted: \(name)")
            } catch GameRunnerError.duplicateProfile {}
        }
        precondition(!manager.fileExists(atPath: base.appendingPathComponent("Escaped").path))
        precondition(!manager.fileExists(atPath: roots.appendingPathComponent("Nested").path))

        let bottlePath = roots.appendingPathComponent("Windows Games")
        let steam = bottlePath.appendingPathComponent("drive_c/Program Files (x86)/Steam/steam.exe")
        let steamApps = steam.deletingLastPathComponent().appendingPathComponent("steamapps")
        try write(steam, "test data, not a real executable")
        let otherBottle = roots.appendingPathComponent("No Steam")
        try manager.createDirectory(at: roots.appendingPathComponent("Incomplete/drive_c"), withIntermediateDirectories: true)
        try write(roots.appendingPathComponent("Incomplete/cxbottle.conf"), "Not a NetVista profile")
        try manager.createSymbolicLink(at: roots.appendingPathComponent("Alias"), withDestinationURL: bottlePath)
        let external = base.appendingPathComponent("Media/Steam Library")
        try manager.createDirectory(at: external, withIntermediateDirectories: true)
        let links = bottlePath.appendingPathComponent("dosdevices")
        try manager.createDirectory(at: links, withIntermediateDirectories: true)
        try manager.createSymbolicLink(at: links.appendingPathComponent("d:"), withDestinationURL: external.deletingLastPathComponent())
        try write(steamApps.appendingPathComponent("libraryfolders.vdf"), #"""
            "libraryfolders"
            {
                "1"
                {
                    "path" "D:\\Steam Library"
                }
                "2"
                {
                    "path" "D:\\..\\Windows"
                }
            }
            """#)
        func manifest(_ id: Int, name: String, state: Int = 4) -> String {
            """
            "AppState"
            {
                "appid" "\(id)"
                "name" "\(name)"
                "StateFlags" "\(state)"
            }
            """
        }
        try write(steamApps.appendingPathComponent("appmanifest_100.acf"), manifest(100, name: #"Puzzle \"Room\""#))
        try write(steamApps.appendingPathComponent("appmanifest_202.acf"), manifest(202, name: "Incomplete download", state: 2))
        try write(steamApps.appendingPathComponent("appmanifest_999.acf"), manifest(998, name: "Wrong id"))
        try write(steamApps.appendingPathComponent("appmanifest_228980.acf"), manifest(228980, name: "Steamworks Common Redistributables"))
        try write(external.appendingPathComponent("steamapps/appmanifest_200.acf"), manifest(200, name: "External Library", state: 6))
        try write(external.appendingPathComponent("steamapps/appmanifest_100.acf"), manifest(100, name: "Duplicate"))

        let bottles = runtime.bottles()
        precondition(bottles.map(\.name) == ["No Steam", "Windows Games"])
        let bottle = bottles[1]
        let games = runtime.installedSteamGames(in: bottle)
        precondition(games.map(\.appID) == [200, 100])
        precondition(games.map(\.name) == ["External Library", "Puzzle \"Room\""])
        precondition(runtime.installedSteamGames(in: bottles[0]).isEmpty)

        let wrapper = base.appendingPathComponent("Standalone.app/Contents/SharedSupport/prefix")
        let wrapperRoot = wrapper.appendingPathComponent("drive_c/Steam")
        try write(wrapperRoot.appendingPathComponent("steamapps/libraryfolders.vdf"), #"""
            "libraryfolders" {
                "0" {
                    "path" "C:\\Extra Games"
                    "apps" {
                        "111" "C:\\Not a library"
                        "path" "C:\\Not a library"
                    }
                }
            }
            """#)
        try write(wrapper.appendingPathComponent("drive_c/Extra Games/steamapps/appmanifest_400.acf"), manifest(400, name: "Wrapper game"))
        try write(wrapper.appendingPathComponent("drive_c/Not a library/steamapps/appmanifest_111.acf"), manifest(111, name: "Nested field"))
        let wrapped = GameRunnerRuntime.installedWindowsSteamGames(at: wrapperRoot, prefix: wrapper)
        precondition(wrapped.map(\.appID) == [400])

        // Native Steam and Windows Steam can have different games under the same App ID.
        let macRoot = base.appendingPathComponent("Mac Steam")
        let macApps = macRoot.appendingPathComponent("steamapps")
        let removable = base.appendingPathComponent("External drive/My Mac library")
        precondition(GameRunnerRuntime.installedMacSteamGames(at: macRoot).isEmpty)
        precondition(GameRunnerRuntime.installedMacSteamGames(at: URL(string: "https://example.com/Steam/")!).isEmpty)
        try write(macApps.appendingPathComponent("appmanifest_100.acf"), manifest(100, name: "Mac World"))
        try write(macApps.appendingPathComponent("appmanifest_228980.acf"), manifest(228980, name: "Steamworks Common Redistributables"))
        try write(macApps.appendingPathComponent("appmanifest_301.acf"), manifest(301, name: "Broken\tName"))
        try write(macApps.appendingPathComponent("appmanifest_302.acf"), manifest(302, name: "Downloading", state: 2))
        try write(macApps.appendingPathComponent("appmanifest_303.acf"), String(repeating: "X", count: 512 * 1024) + "\n" + manifest(303, name: "Oversized"))
        try write(macApps.appendingPathComponent("appmanifest_304.acf"), manifest(305, name: "Another ID"))
        try write(removable.appendingPathComponent("steamapps/appmanifest_100.acf"), manifest(100, name: "Duplicate"))
        try write(removable.appendingPathComponent("steamapps/appmanifest_300.acf"), manifest(300, name: "A second game"))
        try write(macApps.appendingPathComponent("libraryfolders.vdf"), """
            "libraryfolders"
            {
                "0"
                {
                    "path" "\(macRoot.path)"
                }
                "1"
                {
                    "path" "\(removable.path)"
                }
                "2"
                {
                    "path" "\(macRoot.path)/../Media/Steam Library"
                }
                "3"
                {
                    "path" "relative/path"
                }
            }
            """)
        let macGames = GameRunnerRuntime.installedMacSteamGames(at: macRoot)
        precondition(macGames.map(\.appID) == [300, 100])
        precondition(macGames.map(\.name) == ["A second game", "Mac World"])
        try manager.removeItem(at: macApps.appendingPathComponent("libraryfolders.vdf"))
        try write(macRoot.appendingPathComponent("config/libraryfolders.vdf"), #""1" "\#(removable.path)""#)
        precondition(GameRunnerRuntime.installedMacSteamGames(at: macRoot).map(\.appID) == [300, 100])
        try manager.removeItem(at: removable)
        precondition(GameRunnerRuntime.installedMacSteamGames(at: macRoot).map(\.appID) == [100])

        precondition(GameRunnerRuntime.steamAppID(from: " 100 ") == 100)
        precondition(GameRunnerRuntime.steamAppID(from: "https://store.steampowered.com/app/100/Puzzle/?utm_id=50") == 100)
        for invalid in ["0", "100; touch abc", "4294967296", "+100", "https://store.steampowered.com.other.example/app/100",
                        "https://x@store.steampowered.com/app/100", "steam://rungameid/100", "https://store.steampowered.com/bundle/100"] {
            precondition(GameRunnerRuntime.steamAppID(from: invalid) == nil, "Accepted invalid Steam ID: \(invalid)")
        }

        let steamCommand = try runtime.command(for: .steam, in: bottle)
        precondition(isSamePath(steamCommand.arguments.first, as: steam))
        precondition(steamCommand.arguments.dropFirst() == ["steam://open/games"])
        precondition(isSamePath(steamCommand.environment["WINEPREFIX"], as: bottlePath))
        let executable = Array(steamCommand.arguments.prefix(1))
        let library = try runtime.command(for: .steamLibrary, in: bottle)
        precondition(library.arguments == steamCommand.arguments)
        let install = try runtime.command(for: .steamInstall(100), in: bottle)
        precondition(install.arguments == executable + ["steam://install/100"])
        precondition(isSamePath(install.environment["WINEPREFIX"], as: bottlePath))
        let play = try runtime.command(for: .steamGame(100), in: bottle)
        precondition(play.arguments == executable + ["-applaunch", "100"])
        precondition(isSamePath(play.environment["WINEPREFIX"], as: bottlePath))
        precondition(isSamePath(play.workingDirectory.path, as: steam.deletingLastPathComponent()))
        let game = base.appendingPathComponent("A Windows game ; test.EXE")
        try write(game, "fixture")
        let run = try runtime.command(for: .executable(game), in: bottles[0])
        precondition(run.arguments.count == 1 && isSamePath(run.arguments.first, as: game))
        precondition(isSamePath(run.environment["WINEPREFIX"], as: otherBottle))
        do { _ = try runtime.command(for: .steam, in: bottles[0]); fatalError("Missing Steam accepted") }
        catch GameRunnerError.missingSteam {}
        do { _ = try runtime.command(for: .steamGame(0), in: bottle); fatalError("Zero ID accepted") }
        catch GameRunnerError.invalidAppID {}
        do { _ = try runtime.command(for: .steamInstall(0), in: bottle); fatalError("Zero install ID accepted") }
        catch GameRunnerError.invalidAppID {}
        do { _ = try runtime.command(for: .steamLibrary, in: bottles[0]); fatalError("Missing Steam library accepted") }
        catch GameRunnerError.missingSteam {}
        do { _ = try runtime.command(for: .executable(base), in: bottle); fatalError("Directory accepted") }
        catch GameRunnerError.invalidExecutable {}

        // Exercise asynchronous argv handoff with the harmless, system-supplied true utility.
        var status: Int32?
        try runtime.launch(.steamGame(100), in: bottle) { status = $0 }
        let deadline = Date().addingTimeInterval(4)
        while status == nil, Date() < deadline {
            _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        precondition(status == 0, "Process did not report completion")
        try manager.removeItem(at: otherBottle)
        do { _ = try runtime.command(for: .executable(game), in: bottles[0]); fatalError("Removed bottle accepted") }
        catch GameRunnerError.missingBottle {}
        print("Game Runner runtime checks passed.")
    }
}
