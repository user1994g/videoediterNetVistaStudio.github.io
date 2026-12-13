import Foundation

/// Exercises discovery and request construction only. Never opens an app or a Steam link.
@main
struct GameRunnerSteamChecks {
    static func main() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("Steam fixtures \(UUID())", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let base = folder.resolvingSymlinksInPath()

        func write(_ url: URL, _ data: Data = Data("fixture".utf8), executable: Bool = false) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            if executable { try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path) }
        }
        func metadata(_ app: URL, id: String, executable: String) throws {
            let plist = ["CFBundleIdentifier": id, "CFBundleExecutable": executable]
            try write(app.appendingPathComponent("Contents/Info.plist"),
                      PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0))
        }

        let mac = base.appendingPathComponent("Mac/Steam.app", isDirectory: true)
        let binary = mac.appendingPathComponent("Contents/MacOS/steam_osx")
        try write(binary, executable: true)
        try metadata(mac, id: "example.steam", executable: "steam_osx")
        precondition(GameRunnerSteamClient.application(at: mac) == nil)
        try metadata(mac, id: "com.valvesoftware.steam", executable: "../steam_osx")
        precondition(GameRunnerSteamClient.application(at: mac) == nil)
        try metadata(mac, id: "com.valvesoftware.steam", executable: "steam_osx")

        let app = base.appendingPathComponent("Windows games/Steam.app", isDirectory: true)
        let launcher = app.appendingPathComponent("Contents/MacOS/Sikarugir")
        let prefix = app.appendingPathComponent("Contents/SharedSupport/prefix")
        let root = prefix.appendingPathComponent("drive_c/Program Files (x86)/Steam")
        let steam = root.appendingPathComponent("steam.exe")
        try metadata(app, id: "com.sikarugir.fixture", executable: "launcher")
        try write(launcher, executable: true)
        try fm.createSymbolicLink(at: launcher.deletingLastPathComponent().appendingPathComponent("launcher"),
                                  withDestinationURL: launcher)
        precondition(GameRunnerSteamClient.application(at: app) == nil, "Missing Windows Steam")
        try write(steam)
        let clients = GameRunnerSteamClient.discover(macApp: mac, customApp: app)
        guard let native = clients.first(where: { $0.location == mac.path }),
              let wrapper = clients.first(where: { $0.location == app.path }) else {
            fatalError("Failed to discover Steam fixtures")
        }
        precondition(native.platform == "macos" && native.root == GameRunnerRuntime.macSteamRoot)
        precondition(wrapper.platform == "windows" && wrapper.root.path == root.path)
        precondition(native.identifier != wrapper.identifier)
        let alias = base.appendingPathComponent("Alias.app")
        try fm.createSymbolicLink(at: alias, withDestinationURL: mac)
        let duplicates = GameRunnerSteamClient.discover(macApp: mac, customApp: alias)
        precondition(duplicates.filter { $0.identifier == native.identifier }.count == 1)

        let requests: [(GameRunnerTarget, String?, [String])] = [
            (.steam, "steam://open/games", ["steam://open/games"]),
            (.steamLibrary, "steam://open/games", ["steam://open/games"]),
            (.steamInstall(101), "steam://install/101", ["steam://install/101"]),
            (.steamGame(101), "steam://rungameid/101", ["-applaunch", "101"])
        ]
        for (target, expectedLink, arguments) in requests {
            guard case .mac(let application, let link) = try native.launchPlan(for: target) else {
                fatalError("Wrong Steam target for Mac")
            }
            precondition(application.path == mac.path && link?.absoluteString == expectedLink)
            guard case .process(let plan) = try wrapper.launchPlan(for: target) else {
                fatalError("Wrong Steam target for Windows")
            }
            precondition(plan.executable.path == launcher.path)
            precondition(plan.arguments == ["run", steam.path] + arguments)
            precondition(plan.workingDirectory.path == launcher.deletingLastPathComponent().path)
            for key in ["WINEPREFIX", "WINEARCH", "WINELOADER", "WINESERVER", "WINEDLLPATH"] {
                precondition(plan.environment[key] == nil)
            }
        }
        for client in [native, wrapper] {
            for target in [GameRunnerTarget.steamGame(0), .steamInstall(0)] {
                do { _ = try client.launchPlan(for: target); fatalError("Accepted invalid ID") }
                catch GameRunnerError.invalidAppID {}
            }
            do { _ = try client.launchPlan(for: .executable(steam)); fatalError("Accepted arbitrary EXE") }
            catch GameRunnerError.invalidExecutable {}
        }

        // A client may have disappeared or changed after the picker was populated.
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: binary.path)
        do { _ = try native.launchPlan(for: .steam); fatalError("Accepted non-executable Mac client") }
        catch GameRunnerError.missingSteam {}
        try fm.removeItem(at: steam)
        let external = base.appendingPathComponent("outside.exe")
        try write(external)
        try fm.createSymbolicLink(at: steam, withDestinationURL: external)
        do { _ = try wrapper.launchPlan(for: .steamGame(101)); fatalError("Followed symlink outside app") }
        catch GameRunnerError.missingSteam {}

        let installed = GameRunnerSteamGame(appID: 101, name: "Moon Circuit")
        let stale = GameRunnerSteamGame(appID: 101, name: "Outdated title")
        let cached = GameRunnerSteamGame(appID: 202, name: "Island Walk")
        let entries = GameRunnerEntry.library(installed: [installed, installed], cached: [cached, stale, cached])
        precondition(entries.map(\.game.name) == ["Moon Circuit", "Island Walk"])
        precondition(entries.map(\.installed) == [true, false])
        precondition(entries[0].matches("circuit", installedOnly: true))
        precondition(entries[1].matches("202", installedOnly: false))
        precondition(!entries[1].matches("", installedOnly: true))
        precondition(!entries[0].matches("Outdated", installedOnly: false))
        print("Game Runner Steam client checks passed.")
    }
}
