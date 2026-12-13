import Foundation

struct GameRunnerBottle {
    let name: String
    let steamURL: URL?
    fileprivate let directory: URL
}

struct GameRunnerSteamGame {
    let appID: UInt32
    let name: String
}

enum GameRunnerTarget {
    case steam
    case steamLibrary
    case steamInstall(UInt32)
    case steamGame(UInt32)
    case executable(URL)

    /// Do not pass free-form Steam URLs, paths or flags from a text field to a client.
    func steamArguments(mac: Bool = false) throws -> [String] {
        switch self {
        // Starting the executable with no arguments can leave Steam running
        // in the background. Request the selected client's Library explicitly;
        // Steam itself presents sign-in when it needs a session.
        case .steam, .steamLibrary: return ["steam://open/games"]
        case .steamInstall(let id):
            guard id > 0 else { throw GameRunnerError.invalidAppID }
            return ["steam://install/\(id)"]
        case .steamGame(let id):
            guard id > 0 else { throw GameRunnerError.invalidAppID }
            return mac ? ["steam://rungameid/\(id)"] : ["-applaunch", String(id)]
        case .executable: throw GameRunnerError.invalidExecutable
        }
    }
}

enum GameRunnerError: LocalizedError {
    case missingRuntime, missingBottle, missingSteam, invalidAppID, invalidExecutable, invalidProfileName, duplicateProfile

    var errorDescription: String? {
        switch self {
        case .missingRuntime: return "Install or locate a macOS Wine build to use Game Runner."
        case .missingBottle: return "That Game Runner profile is unavailable. Refresh and select a profile."
        case .missingSteam: return "Install Windows Steam in the selected profile first."
        case .invalidAppID: return "Enter a valid Steam App ID."
        case .invalidExecutable: return "Choose an existing Windows .exe file."
        case .invalidProfileName: return "Use 1–48 letters, numbers, spaces, hyphens or underscores for the profile name. Start with a letter or number."
        case .duplicateProfile: return "A Game Runner profile with that name already exists."
        }
    }
}

struct GameRunnerCommand {
    let executable: URL
    let arguments: [String]
    let workingDirectory: URL
    let environment: [String: String]
}

struct GameRunnerRuntime {
    let engineURL: URL
    private let profilesRoot: URL
    private static let profileMarker = ".netvista-profile"

    init(engineURL: URL) throws {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try self.init(engineURL: engineURL, profilesRoot: support.appendingPathComponent("NetVista Studio/Game Runner/Profiles", isDirectory: true))
    }

    init(engineURL: URL, profilesRoot: URL) throws {
        guard engineURL.isFileURL else { throw GameRunnerError.missingRuntime }
        let selected = engineURL.pathExtension.lowercased() == "app"
            ? engineURL.appendingPathComponent("Contents/Resources/wine/bin/wine") : engineURL
        guard ["wine", "wine64"].contains(selected.lastPathComponent),
              Self.isFile(selected), FileManager.default.isExecutableFile(atPath: selected.path) else {
            throw GameRunnerError.missingRuntime
        }
        self.engineURL = selected.standardizedFileURL
        self.profilesRoot = profilesRoot.standardizedFileURL
    }

    static func detect(preferredURL: URL? = nil) -> GameRunnerRuntime? {
        let homeApps = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        let applications = URL(fileURLWithPath: "/Applications", isDirectory: true)
        let wineApps = ["Wine Stable.app", "Wine Staging.app", "Wine Devel.app", "Wine Development.app", "Wine.app"]
        let candidates = [preferredURL].compactMap { $0 } +
            [applications, homeApps].flatMap { folder in wineApps.map { folder.appendingPathComponent($0) } } +
            ["/opt/homebrew/bin/wine", "/usr/local/bin/wine", "/opt/local/bin/wine",
             "/opt/homebrew/bin/wine64", "/usr/local/bin/wine64"].map { URL(fileURLWithPath: $0) }
        return candidates.lazy.compactMap { try? GameRunnerRuntime(engineURL: $0) }.first
    }

    func createProfile(named input: String) throws -> GameRunnerBottle {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidProfileName(name) else { throw GameRunnerError.invalidProfileName }
        let manager = FileManager.default
        let attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        try manager.createDirectory(at: profilesRoot, withIntermediateDirectories: true, attributes: attributes)
        let siblings = try manager.contentsOfDirectory(atPath: profilesRoot.path)
        guard !siblings.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw GameRunnerError.duplicateProfile
        }
        let directory = profilesRoot.appendingPathComponent(name, isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false, attributes: attributes)
        try Data("NetVistaGameRunner 1\n".utf8).write(to: directory.appendingPathComponent(Self.profileMarker), options: .atomic)
        return GameRunnerBottle(name: name, steamURL: nil, directory: directory)
    }

    private static func isValidProfileName(_ name: String) -> Bool {
        func isAlphanumeric(_ byte: UInt8) -> Bool {
            (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
        }
        let bytes = name.utf8
        guard let first = bytes.first, isAlphanumeric(first), bytes.count <= 48 else { return false }
        return bytes.allSatisfy { isAlphanumeric($0) || $0 == 32 || $0 == 45 || $0 == 95 }
    }

    func bottles() -> [GameRunnerBottle] {
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey]
        let directories = (try? manager.contentsOfDirectory(at: profilesRoot, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
        let result: [GameRunnerBottle] = directories.compactMap { directory in
            let name = directory.lastPathComponent
            guard Self.isValidProfileName(name), let attributes = try? directory.resourceValues(forKeys: keys),
                  attributes.isDirectory == true, attributes.isSymbolicLink != true,
                  Self.isFile(directory.appendingPathComponent(Self.profileMarker)) else { return nil }
            // Recheck the profile boundary on every discovery, including the
            // fresh lookup immediately before handing sign-in to steam.exe.
            let profilePath = directory.resolvingSymlinksInPath().path + "/"
            let steamURL = ["drive_c/Program Files (x86)/Steam", "drive_c/Program Files/Steam"]
                .flatMap { folder in ["steam.exe", "Steam.exe"].map { directory.appendingPathComponent(folder + "/" + $0) } }
                .first { Self.isFile($0) && $0.resolvingSymlinksInPath().path.hasPrefix(profilePath) }
            return GameRunnerBottle(name: name, steamURL: steamURL, directory: directory)
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func steamAppID(from input: String) -> UInt32? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let identifier = positiveID(value) { return identifier }
        guard let parts = URLComponents(string: value), parts.scheme?.lowercased() == "https",
              parts.host?.lowercased() == "store.steampowered.com",
              parts.user == nil, parts.password == nil, parts.port == nil else { return nil }
        let path = parts.path.split(separator: "/")
        guard path.count >= 2, path[0] == "app" else { return nil }
        return positiveID(String(path[1]))
    }

    static let macSteamRoot = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Steam", isDirectory: true)

    // Only read installation metadata; Steam itself manages users and licences.
    static func installedMacSteamGames(at root: URL = macSteamRoot) -> [GameRunnerSteamGame] {
        guard root.isFileURL, (root.host ?? "").isEmpty else { return [] }
        return installedSteamGames(at: root) { path in
            guard path.hasPrefix("/"), !path.hasPrefix("//"),
                  !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return nil }
            return URL(fileURLWithPath: path, isDirectory: true)
        }
    }

    func installedSteamGames(in bottle: GameRunnerBottle) -> [GameRunnerSteamGame] {
        guard let steam = bottle.steamURL else { return [] }
        return Self.installedWindowsSteamGames(at: steam.deletingLastPathComponent(), prefix: bottle.directory)
    }

    static func installedWindowsSteamGames(at root: URL, prefix: URL) -> [GameRunnerSteamGame] {
        guard root.isFileURL, (root.host ?? "").isEmpty, prefix.isFileURL, (prefix.host ?? "").isEmpty else { return [] }
        return installedSteamGames(at: root) { libraryURL($0, prefix: prefix) }
    }

    private static func installedSteamGames(at root: URL, resolveLibrary: (String) -> URL?) -> [GameRunnerSteamGame] {
        let steamApps = root.appendingPathComponent("steamapps", isDirectory: true)
        var libraries = [steamApps]
        if let folders = readKeyValues(steamApps.appendingPathComponent("libraryfolders.vdf"), libraryPathsOnly: true) ??
            readKeyValues(root.appendingPathComponent("config/libraryfolders.vdf"), libraryPathsOnly: true) {
            for pair in folders {
                guard pair.value.utf8.count <= 4096,
                      pair.value.rangeOfCharacter(from: .controlCharacters) == nil else { continue }
                if let mapped = resolveLibrary(pair.value) {
                    libraries.append(mapped.appendingPathComponent("steamapps", isDirectory: true))
                }
                if libraries.count == 128 { break }
            }
        }
        var games: [UInt32: GameRunnerSteamGame] = [:]
        var visited = Set<String>()
        for library in libraries where visited.insert(library.resolvingSymlinksInPath().path).inserted {
            guard let manifests = FileManager.default.enumerator(at: library, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants, .skipsPackageDescendants]) else { continue }
            for (index, item) in manifests.enumerated() {
                if index >= 10_000 { break }
                guard let url = item as? URL, url.pathExtension == "acf" else { continue }
                let basename = url.deletingPathExtension().lastPathComponent
                guard basename.hasPrefix("appmanifest_"), let id = Self.positiveID(String(basename.dropFirst(12))),
                      id != 228980, // Steamworks Common Redistributables
                      games[id] == nil, let data = Self.readKeyValues(url),
                      data.first(where: { $0.key.lowercased() == "appid" })?.value == String(id),
                      let flag = data.first(where: { $0.key.lowercased() == "stateflags" })?.value,
                      let state = UInt32(flag), state & 4 != 0,
                      let name = data.first(where: { $0.key.lowercased() == "name" })?.value,
                      !name.isEmpty, name.rangeOfCharacter(from: .controlCharacters) == nil else { continue }
                games[id] = GameRunnerSteamGame(appID: id, name: String(name.prefix(160)))
            }
        }
        return games.values.sorted {
            let comparison = $0.name.localizedStandardCompare($1.name)
            return comparison == .orderedSame ? $0.appID < $1.appID : comparison == .orderedAscending
        }
    }

    func command(for target: GameRunnerTarget, in bottle: GameRunnerBottle) throws -> GameRunnerCommand {
        guard Self.isFile(engineURL), FileManager.default.isExecutableFile(atPath: engineURL.path) else {
            throw GameRunnerError.missingRuntime
        }
        guard let bottle = bottles().first(where: {
            $0.name == bottle.name &&
            $0.directory.resolvingSymlinksInPath().path == bottle.directory.resolvingSymlinksInPath().path
        }) else {
            throw GameRunnerError.missingBottle
        }
        let path: URL
        let extra: [String]
        switch target {
        case .steam, .steamLibrary, .steamInstall, .steamGame:
            guard let steam = bottle.steamURL else { throw GameRunnerError.missingSteam }
            path = steam
            extra = try target.steamArguments()
        case .executable(let url):
            guard url.isFileURL, url.pathExtension.lowercased() == "exe", Self.isFile(url) else {
                throw GameRunnerError.invalidExecutable
            }
            path = url.standardizedFileURL
            extra = []
        }
        var environment = ProcessInfo.processInfo.environment
        environment["WINEPREFIX"] = bottle.directory.path
        for key in ["WINEARCH", "WINELOADER", "WINESERVER", "WINEDLLPATH"] { environment.removeValue(forKey: key) }
        // When launched from Finder, PATH normally lacks the Wine distribution's tools.
        let wineBin = engineURL.resolvingSymlinksInPath().deletingLastPathComponent().path
        environment["PATH"] = wineBin + ":" + (environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        return GameRunnerCommand(executable: engineURL, arguments: [path.path] + extra,
                                 workingDirectory: path.deletingLastPathComponent(), environment: environment)
    }

    func launch(_ target: GameRunnerTarget, in bottle: GameRunnerBottle, onExit: @escaping (Int32) -> Void) throws {
        try Self.run(command(for: target, in: bottle), onExit: onExit)
    }

    static func run(_ command: GameRunnerCommand, onExit: @escaping (Int32) -> Void) throws {
        let process = Process()
        process.executableURL = command.executable
        process.arguments = command.arguments
        process.currentDirectoryURL = command.workingDirectory
        process.environment = command.environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { process in
            let status = process.terminationStatus
            DispatchQueue.main.async { onExit(status) }
        }
        try process.run()
    }

    private static func positiveID(_ value: String) -> UInt32? {
        guard !value.isEmpty, value.utf8.count <= 10,
              value.utf8.allSatisfy({ (48...57).contains($0) }),
              let number = UInt32(value), number > 0 else { return nil }
        return number
    }

    private static func isFile(_ url: URL) -> Bool {
        (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    private static func libraryURL(_ location: String, prefix: URL) -> URL? {
        let path = location.replacingOccurrences(of: "\\", with: "/")
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        guard let drive = parts.first?.lowercased(), drive.utf8.count == 2,
              let letter = drive.utf8.first, (97...122).contains(letter), drive.hasSuffix(":"),
              path.dropFirst(2).hasPrefix("/"),
              parts.dropFirst().allSatisfy({ $0 != "." && $0 != ".." && !$0.contains(":") }) else { return nil }
        let root = drive == "c:" ? prefix.appendingPathComponent("drive_c") :
            prefix.appendingPathComponent("dosdevices").appendingPathComponent(drive)
        guard isDirectory(root) else { return nil }
        return parts.dropFirst().reduce(root.resolvingSymlinksInPath()) {
            $0.appendingPathComponent(String($1), isDirectory: true)
        }
    }

    private static let steamPair = try! NSRegularExpression(pattern: #"^\s*"((?:[^"\\]|\\.)*)"\s*(?:"((?:[^"\\]|\\.)*)"|(\{)?)\s*(?://.*)?$"#)

    // Steam's on-disk manifests use one quoted key/value pair per line.
    private static func readKeyValues(_ url: URL, libraryPathsOnly: Bool = false) -> [(key: String, value: String)]? {
        guard isFile(url), let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let limit = 512 * 1024
        guard let data = try? handle.read(upToCount: limit + 1),
              data.count <= limit, let text = String(data: data, encoding: .utf8) else { return nil }
        func unescape(_ value: Substring) -> String {
            var output = ""
            var pendingSlash = false
            for character in value {
                if pendingSlash {
                    if character != "\\" && character != "\"" { output.append("\\") }
                    output.append(character)
                    pendingSlash = false
                } else if character == "\\" { pendingSlash = true }
                else { output.append(character) }
            }
            if pendingSlash { output.append("\\") }
            return output
        }
        func isIndex(_ key: String) -> Bool {
            !key.isEmpty && key.utf8.count <= 10 && key.utf8.allSatisfy { (48...57).contains($0) }
        }
        var sections: [String] = []
        var pending = ""
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            guard line.utf8.count <= 8192 else { return nil }
            let content = String(line)
            if libraryPathsOnly {
                switch content.trimmingCharacters(in: .whitespaces).first {
                case "{": sections.append(pending); pending = ""; return nil
                case "}": _ = sections.popLast(); pending = ""; return nil
                default: break
                }
            }
            guard let match = steamPair.firstMatch(in: content, range: NSRange(content.startIndex..., in: content)),
                  let keyRange = Range(match.range(at: 1), in: content) else { return nil }
            let key = unescape(content[keyRange])
            guard let value = Range(match.range(at: 2), in: content) else {
                if libraryPathsOnly {
                    pending = key.lowercased()
                    if match.range(at: 3).location != NSNotFound { sections.append(pending); pending = "" }
                }
                return nil
            }
            if libraryPathsOnly {
                // Legacy libraries are numbered values at the root. Modern entries
                // have a path one level down; never treat an apps table as paths.
                let depth = sections.first == "libraryfolders" ? 1 : 0
                let legacy = sections.count == depth && isIndex(key)
                let modern = sections.count == depth + 1 && isIndex(sections[depth]) && key.lowercased() == "path"
                guard legacy || modern else { return nil }
            }
            return (key, unescape(content[value]))
        }
    }
}
