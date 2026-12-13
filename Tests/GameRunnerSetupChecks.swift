import Foundation

/// No network, Wine or Steam execution. Optional arguments: verified Wine
/// archive and SteamSetup.exe to additionally exercise real package extraction.
@main
struct GameRunnerSetupChecks {
    typealias Package = GameRunnerSetup.Package

    static func main() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("NetVista setup \(UUID())", isDirectory: true)
            .resolvingSymlinksInPath()
        try fm.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: base) }

        func fixture(_ path: URL, bytes: Data = Data("fixture".utf8)) throws {
            try fm.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: path)
        }

        // macOS can enumerate /var/folders/... using its /private/var/... alias.
        func matches(_ value: String?, _ url: URL) -> Bool {
            guard let value else { return false }
            return URL(fileURLWithPath: value).resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path
        }

        let managed = GameRunnerManagedSteam(directory: base.appendingPathComponent("Managed"))
        let installer = base.appendingPathComponent("SteamSetup.exe")
        try fixture(installer)
        precondition(managed.runtime() == nil && managed.client() == nil)
        do { _ = try managed.installerCommand(for: installer); fatalError("Missing runtime accepted") }
        catch GameRunnerError.missingRuntime {}

        for package in [Package.steam, .wine, .native] {
            do { try package.verify(installer); fatalError("Incorrect package size accepted") }
            catch is GameRunnerSetup.SetupError {}
        }
        try fixture(installer, bytes: Data(count: Int(Package.steam.size)))
        do { try Package.steam.verify(installer); fatalError("Unverified installer accepted") }
        catch is GameRunnerSetup.SetupError {}

        // Even a manual profile with the identical name must remain independent.
        try managed.prepare()
        let attributes = try fm.attributesOfItem(atPath: managed.directory.path)
        precondition(attributes[.posixPermissions] as? Int == 0o700)
        let engine = managed.directory.appendingPathComponent("Wine-11.23/Wine Staging.app/Contents/Resources/wine/bin/wine")
        try fixture(engine)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: engine.path)
        let manualProfiles = base.appendingPathComponent("Profiles")
        let manual = try GameRunnerRuntime(engineURL: engine, profilesRoot: manualProfiles)
        _ = try manual.createProfile(named: "Steam")
        let location = "drive_c/Program Files (x86)/Steam/steam.exe"
        let manualSteam = manualProfiles.appendingPathComponent("Steam/\(location)")
        try fixture(manualSteam)
        let manualClient = GameRunnerSteamClient.profile(manual.bottles()[0], using: manual)!
        precondition(managed.client() == nil)

        let profile = managed.directory.appendingPathComponent("Profiles/Steam")
        let command = try managed.installerCommand(for: installer)
        precondition(matches(command.executable.path, engine))
        precondition(matches(command.arguments.first, installer) && command.arguments.dropFirst() == ["/S"])
        precondition(matches(command.environment["WINEPREFIX"], profile))
        do { _ = try managed.finishInstallation(exitCode: 0); fatalError("Missing Steam accepted") }
        catch is GameRunnerSetup.SetupError {}

        let steam = profile.appendingPathComponent(location)
        let savedGame = profile.appendingPathComponent("drive_c/Game/save.data")
        try fixture(steam)
        try fixture(savedGame)
        precondition(managed.client() == nil, "Partial install incorrectly became available")
        do { _ = try managed.finishInstallation(exitCode: 1); fatalError("Failed install accepted") }
        catch is GameRunnerSetup.SetupError {}
        precondition(managed.client() == nil)

        let retry = try managed.installerCommand(for: installer)
        precondition(matches(retry.environment["WINEPREFIX"], profile))
        precondition(managed.runtime()?.bottles().count == 1)
        let client = try managed.finishInstallation(exitCode: 0)
        precondition(client.managed && client.identifier != manualClient.identifier)
        precondition(client.identifier == managed.client()?.identifier)
        precondition(fm.contents(atPath: savedGame.path) == Data("fixture".utf8))
        guard case .process(let signIn) = try client.launchPlan(for: .steam),
              case .process(let play) = try client.launchPlan(for: .steamGame(101)),
              case .process(let other) = try manualClient.launchPlan(for: .steamGame(101)) else {
            fatalError("Expected a Windows Steam command")
        }
        precondition(matches(signIn.arguments.first, steam) && signIn.arguments.dropFirst() == ["steam://open/games"])
        precondition(matches(signIn.environment["WINEPREFIX"], profile))
        precondition(matches(play.arguments.first, steam) && play.arguments.dropFirst() == ["-applaunch", "101"])
        precondition(matches(play.environment["WINEPREFIX"], profile))
        precondition(matches(other.arguments.first, manualSteam) && other.arguments.dropFirst() == ["-applaunch", "101"])
        precondition(other.environment["WINEPREFIX"] != play.environment["WINEPREFIX"])
        try fm.removeItem(at: steam)
        precondition(managed.client() == nil, "A stale receipt should not make Steam playable")
        try fm.createSymbolicLink(at: steam, withDestinationURL: manualSteam)
        precondition(managed.client() == nil, "Steam redirected outside the managed profile")
        do {
            _ = try client.launchPlan(for: .steam)
            fatalError("A stale sign-in button followed Steam into a different profile")
        } catch GameRunnerError.missingSteam {}
        print("Game Runner managed setup fixture checks passed.")

        if CommandLine.arguments.count == 3 {
            let archive = URL(fileURLWithPath: CommandLine.arguments[1])
            let setup = URL(fileURLWithPath: CommandLine.arguments[2])
            try Package.wine.verify(archive)
            try Package.steam.verify(setup)
            let actual = GameRunnerManagedSteam(directory: base.appendingPathComponent("Fresh install"))
            try actual.prepare()
            try actual.unpackWine(verifiedArchive: archive)
            let install = try actual.installerCommand(for: setup)
            precondition(install.executable.resolvingSymlinksInPath().path.hasPrefix(actual.directory.resolvingSymlinksInPath().path + "/"))
            precondition(matches(install.arguments.first, setup) && install.arguments.dropFirst() == ["/S"])
            precondition(actual.client() == nil)
            print("Game Runner live archive checks passed. No installer or game was launched.")
        }
    }
}
