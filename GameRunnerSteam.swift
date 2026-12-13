import Foundation

/// Always route a request back to the exact Steam installation whose library is
/// on screen. A default steam:// handler can belong to a different platform.
enum GameRunnerSteamLaunch {
    case mac(application: URL, link: URL?)
    case process(GameRunnerCommand)
}

struct GameRunnerSteamClient {
    enum Kind {
        case mac(URL)
        case wrapper(app: URL, prefix: URL, steam: URL)
        case wine(GameRunnerRuntime, GameRunnerBottle)
    }

    let kind: Kind
    let root: URL
    let title: String
    var managed = false

    var platform: String {
        if case .mac = kind { return "macos" }
        return "windows"
    }

    var identifier: String {
        if managed { return "managed:windows-steam" }
        switch kind {
        case .mac(let app): return "mac:\(app.path)"
        case .wrapper(let app, _, _): return "wrapper:\(app.path)"
        case .wine(_, let profile): return "wine:\(profile.name)"
        }
    }

    var location: String {
        switch kind {
        case .mac(let app), .wrapper(let app, _, _): return app.path
        case .wine: return root.path
        }
    }

    static func profile(_ bottle: GameRunnerBottle, using runtime: GameRunnerRuntime) -> Self? {
        guard let steam = bottle.steamURL else { return nil }
        return Self(kind: .wine(runtime, bottle), root: steam.deletingLastPathComponent(),
                    title: "Windows · \(bottle.name) (Wine)")
    }

    static func discover(macApp: URL?, customApp: URL?) -> [Self] {
        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        var candidates = [customApp, macApp].compactMap { $0 }
        for directory in [URL(fileURLWithPath: "/Applications"), home] {
            for name in ["Steam.app", "Sikarugir/Steam.app", "NetVista Studio/Steam.app"] {
                candidates.append(directory.appendingPathComponent(name))
            }
        }
        var seen = Set<String>()
        return candidates.compactMap { url in
            guard seen.insert(url.resolvingSymlinksInPath().path).inserted else { return nil }
            return application(at: url)
        }
    }

    // Check structure, not just the filename. Never execute a program or read
    // loginusers.vdf, browser cookies or Steam Guard data during discovery.
    static func application(at url: URL) -> Self? {
        guard url.isFileURL, url.host?.isEmpty != false, url.pathExtension.lowercased() == "app" else { return nil }
        let app = url.resolvingSymlinksInPath().standardizedFileURL
        let contents = app.appendingPathComponent("Contents")
        let plist = contents.appendingPathComponent("Info.plist")
        guard let size = try? plist.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 1_048_576,
              let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let id = (info["CFBundleIdentifier"] as? String)?.lowercased(),
              let executable = info["CFBundleExecutable"] as? String,
              ["steam_osx", "launcher", "Sikarugir"].contains(executable) else { return nil }

        func valid(_ file: URL, executable: Bool = false) -> Bool {
            let resolved = file.resolvingSymlinksInPath()
            return resolved.path.hasPrefix(app.path + "/")
                && (try? resolved.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
                && (!executable || FileManager.default.isExecutableFile(atPath: resolved.path))
        }
        guard valid(contents.appendingPathComponent("MacOS/\(executable)"), executable: true) else { return nil }
        if id == "com.valvesoftware.steam", executable == "steam_osx" {
            return Self(kind: .mac(app), root: GameRunnerRuntime.macSteamRoot, title: "Steam for Mac")
        }
        guard id.hasPrefix("com.sikarugir."), valid(contents.appendingPathComponent("MacOS/Sikarugir"), executable: true)
        else { return nil }
        let prefix = contents.appendingPathComponent("SharedSupport/prefix")
        for dir in ["Program Files (x86)", "Program Files"] {
            let root = prefix.appendingPathComponent("drive_c/\(dir)/Steam")
            for name in ["steam.exe", "Steam.exe"] {
                let steam = root.appendingPathComponent(name)
                if valid(steam) {
                    return Self(kind: .wrapper(app: app, prefix: prefix, steam: steam), root: root,
                                title: "Windows · \(app.lastPathComponent) (Sikarugir)")
                }
            }
        }
        return nil
    }

    func installedGames() -> [GameRunnerSteamGame] {
        switch kind {
        case .mac: return GameRunnerRuntime.installedMacSteamGames(at: root)
        case .wrapper(_, let prefix, _): return GameRunnerRuntime.installedWindowsSteamGames(at: root, prefix: prefix)
        case .wine(let runtime, let bottle): return runtime.installedSteamGames(in: bottle)
        }
    }

    func launchPlan(for target: GameRunnerTarget) throws -> GameRunnerSteamLaunch {
        let arguments = try target.steamArguments(mac: platform == "macos")
        switch kind {
        case .mac(let app):
            guard Self.application(at: app)?.identifier == identifier else { throw GameRunnerError.missingSteam }
            return .mac(application: app, link: arguments.first.flatMap { URL(string: $0) })
        case .wrapper(let app, _, let steam):
            guard let checked = Self.application(at: app), checked.identifier == identifier,
                  case .wrapper(_, _, let current) = checked.kind, current == steam else {
                throw GameRunnerError.missingSteam
            }
            // The "launcher" symlink uses legacy Wineskin semantics and can drop flags.
            let launcher = app.appendingPathComponent("Contents/MacOS/Sikarugir")
            var environment = ProcessInfo.processInfo.environment
            for key in ["WINEPREFIX", "WINEARCH", "WINELOADER", "WINESERVER", "WINEDLLPATH"] {
                environment.removeValue(forKey: key)
            }
            return .process(GameRunnerCommand(executable: launcher, arguments: ["run", steam.path] + arguments,
                                              workingDirectory: launcher.deletingLastPathComponent(),
                                              environment: environment))
        case .wine(let runtime, let bottle):
            return .process(try runtime.command(for: target, in: bottle))
        }
    }
}

/// Cached titles can include store visits or other Steam users. They are not a
/// licence list. Installed manifests take precedence over the read-only cache.
struct GameRunnerEntry {
    let game: GameRunnerSteamGame
    let installed: Bool

    static func library(installed: [GameRunnerSteamGame], cached: [GameRunnerSteamGame]) -> [Self] {
        var seen = Set<UInt32>()
        func entries(_ games: [GameRunnerSteamGame], installed: Bool) -> [Self] {
            games.compactMap { game in
                guard seen.insert(game.appID).inserted else { return nil }
                return Self(game: game, installed: installed)
            }
        }
        return entries(installed, installed: true) + entries(cached, installed: false)
    }

    func matches(_ query: String, installedOnly: Bool) -> Bool {
        if installedOnly && !installed { return false }
        return query.isEmpty || game.name.localizedStandardContains(query) || String(game.appID).contains(query)
    }
}
