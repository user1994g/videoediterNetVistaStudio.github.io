import Foundation

/// One private Windows installation per macOS user. Kept independent of the
/// optional user-managed profiles and of the NetVista app bundle (updates).
struct GameRunnerManagedSteam {
    static let shared = Self(directory: FileManager.default.urls(for: .applicationSupportDirectory,
        in: .userDomainMask)[0].appendingPathComponent("NetVista Studio/Game Runner/Managed", isDirectory: true))
    let directory: URL
    private var wineFolder: URL { directory.appendingPathComponent("Wine-11.23") }
    private static let appName = "Wine Staging.app"
    private var profiles: URL { directory.appendingPathComponent("Profiles") }
    private let profileName = "Steam"

    private var hasLocalDirectories: Bool {
        [directory, profiles, wineFolder].allSatisfy { url in
            (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true
        }
    }

    struct SetupError: LocalizedError {
        let reason: String
        init(_ reason: String) { self.reason = reason }
        var errorDescription: String? { reason }
    }

    func runtime() -> GameRunnerRuntime? {
        let app = wineFolder.appendingPathComponent(Self.appName)
        guard hasLocalDirectories,
              app.resolvingSymlinksInPath().path.hasPrefix(directory.resolvingSymlinksInPath().path + "/"),
              let runtime = try? GameRunnerRuntime(engineURL: app, profilesRoot: profiles),
              runtime.engineURL.resolvingSymlinksInPath().path.hasPrefix(app.resolvingSymlinksInPath().path + "/")
        else { return nil }
        return runtime
    }

    func client() -> GameRunnerSteamClient? {
        guard let runtime = runtime(),
              let bottle = runtime.bottles().first(where: { $0.name == profileName }),
              let steam = bottle.steamURL,
              steam.resolvingSymlinksInPath().path.hasPrefix(profiles.resolvingSymlinksInPath().path + "/"),
              FileManager.default.fileExists(atPath: directory.appendingPathComponent("steam-ready").path)
        else { return nil }
        return GameRunnerSteamClient(kind: .wine(runtime, bottle), root: steam.deletingLastPathComponent(),
                                     title: "Windows games", managed: true)
    }

    func prepare() throws {
        guard hasLocalDirectories else { throw SetupError("The Game Runner folder points to another location. Nothing was installed.") }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                              attributes: [.posixPermissions: 0o700])
        if let available = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
           available < 4_000_000_000 {
            throw SetupError("Free at least 4 GB for Windows support and Steam, then try again. Games need additional space.")
        }
    }

    // Never unpack data until the complete, pinned release has been verified.
    func unpackWine(verifiedArchive: URL) throws {
        let fm = FileManager.default
        let staging = directory.appendingPathComponent("extract-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xf", verifiedArchive.path, "-C", staging.path, "--no-same-owner", Self.appName]
        tar.standardInput = FileHandle.nullDevice
        try tar.run()
        tar.waitUntilExit()
        let app = staging.appendingPathComponent(Self.appName)
        guard tar.terminationStatus == 0,
              let wine = try? GameRunnerRuntime(engineURL: app, profilesRoot: profiles),
              wine.engineURL.resolvingSymlinksInPath().path.hasPrefix(staging.resolvingSymlinksInPath().path + "/")
        else { throw SetupError("Couldn’t unpack Windows support. Check available space and try again.") }
        try fm.moveItem(at: staging, to: wineFolder)
    }

    func installerCommand(for file: URL) throws -> GameRunnerCommand {
        guard let runtime = runtime() else { throw GameRunnerError.missingRuntime }
        let bottle = try runtime.bottles().first(where: { $0.name == profileName })
            ?? runtime.createProfile(named: profileName)
        let command = try runtime.command(for: .executable(file), in: bottle)
        return GameRunnerCommand(executable: command.executable, arguments: command.arguments + ["/S"],
                                 workingDirectory: command.workingDirectory, environment: command.environment)
    }

    func finishInstallation(exitCode: Int32) throws -> GameRunnerSteamClient {
        guard exitCode == 0,
              runtime()?.bottles().contains(where: { $0.name == profileName && $0.steamURL != nil }) == true else {
            throw SetupError("Steam didn’t finish installing (code \(exitCode)). Retry to resume without deleting your games.")
        }
        try Data("1\n".utf8).write(to: directory.appendingPathComponent("steam-ready"), options: .atomic)
        guard let installed = client() else { throw GameRunnerError.missingSteam }
        return installed
    }
}

/// Only started from the explicit Download & open button. No self-update keys,
/// credentials or Steam licences are exchanged with a NetVista server.
final class GameRunnerSetup {
    enum Mode { case windows, mac }
    enum Package {
        case wine, steam, native
        var url: URL {
            switch self {
            case .wine: return URL(string: "https://github.com/Gcenx/macOS_Wine_builds/releases/download/11.23/wine-staging-11.23-macos-x64.tar.xz")!
            case .steam: return URL(string: "https://cdn.fastly.steamstatic.com/client/installer/SteamSetup.exe")!
            case .native: return GameRunnerNativeSteam.url
            }
        }
        var size: Int64 {
            switch self {
            case .wine: return 228_346_412
            case .steam: return 2_380_800
            case .native: return GameRunnerNativeSteam.size
            }
        }
        var digest: String {
            switch self {
            case .wine: return "a0ed1eb91bdb90e255c62c4ad60521ac4b7b88bbb8759775c61d8921ef5eed63"
            case .steam: return "7d3654531c32d941b8cae81c4137fc542172bfa9635f169cb392f245a0a12bcb"
            case .native: return GameRunnerNativeSteam.sha256
            }
        }
        var title: String {
            switch self {
            case .wine: return "Windows support"
            case .steam: return "Steam for Windows"
            case .native: return "Steam for Mac"
            }
        }
        func verify(_ url: URL) throws {
            do {
                try AppUpdateService.verifyDownload(url, size: size, expected: digest)
            } catch {
                throw SetupError("\(title) didn't match the verified release. Nothing from this download was run. Retry or update NetVista.")
            }
        }
    }

    typealias SetupError = GameRunnerManagedSteam.SetupError
    typealias Completion = (Result<GameRunnerSteamClient, Error>) -> Void
    typealias Progress = (_ message: String, _ fraction: Double?, _ canCancel: Bool) -> Void
    private let managed: GameRunnerManagedSteam
    private let work = DispatchQueue(label: "studio.runner.setup", qos: .userInitiated)
    private var transfer: NetVistaUpdateDownload?
    private var session: UUID?
    private var completion: Completion?
    private var progress: Progress?
    var busy: Bool { session != nil }

    init(managed: GameRunnerManagedSteam = .shared) {
        self.managed = managed
    }

    func start(_ mode: Mode, progress: @escaping Progress, completion: @escaping Completion) {
        guard !busy else { return }
        self.completion = completion
        self.progress = progress
        let token = UUID()
        session = token
        if mode == .mac {
            download(.native, token)
            return
        }
        if let existing = managed.client() { finish(.success(existing)); return }
        progress("Preparing Windows games…", nil, false)
        work.async { [self] in
            do {
                try managed.prepare()
                let package: Package = managed.runtime() == nil ? .wine : .steam
                DispatchQueue.main.async { self.download(package, token) }
            } catch {
                DispatchQueue.main.async { self.finish(.failure(error)) }
            }
        }
    }

    func cancel() {
        guard let transfer else { return }
        transfer.cancel()
        finish(.failure(URLError(.cancelled)))
    }

    private func finish(_ result: Result<GameRunnerSteamClient, Error>) {
        let done = completion
        session = nil
        transfer = nil
        completion = nil
        progress = nil
        done?(result)
    }

    private func download(_ package: Package, _ token: UUID) {
        guard session == token else { return }
        let title = "Downloading \(package.title)…"
        var lastPercent = -1
        let task = NetVistaUpdateDownload(expectedSize: package.size, progress: { [weak self] fraction in
            let percent = Int(fraction * 100)
            guard lastPercent != percent else { return }
            lastPercent = percent
            DispatchQueue.main.async { [weak self] in
                guard self?.session == token, self?.transfer != nil else { return }
                self?.progress?("\(title) \(percent)%", fraction, true)
            }
        }, completion: { [self] result in
            // The URLSession temporary file is only valid inside this callback.
            let staged = Result { () throws -> URL in
                let temporary = try result.get()
                let fm = FileManager.default
                let directory = fm.temporaryDirectory.appendingPathComponent("netvista-steam-\(UUID())", isDirectory: true)
                try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                do {
                    let file = directory.appendingPathComponent(package.url.lastPathComponent)
                    try fm.moveItem(at: temporary, to: file)
                    return file
                } catch { try? fm.removeItem(at: directory); throw error }
            }
            DispatchQueue.main.async {
                guard self.session == token else {
                    if let file = try? staged.get() { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
                    return
                }
                self.transfer = nil
                switch staged {
                case .success(let file): self.install(package, file: file, token)
                case .failure(let error):
                    self.finish(.failure(SetupError("Couldn’t download \(package.title). \(error.localizedDescription)")))
                }
            }
        })
        transfer = task
        progress?(title, 0, true)
        var request = URLRequest(url: package.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 45)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        task.start(request)
    }

    private func install(_ package: Package, file: URL, _ token: UUID) {
        progress?("Verifying \(package.title)…", nil, false)
        work.async { [self] in
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            do {
                try package.verify(file)
                DispatchQueue.main.async {
                    self.progress?("Installing \(package.title)…", nil, false)
                }
                switch package {
                case .wine:
                    try managed.unpackWine(verifiedArchive: file)
                    DispatchQueue.main.async { self.download(.steam, token) }
                case .native:
                    let app = try GameRunnerNativeSteam.install(verifiedArchive: file)
                    guard let client = GameRunnerSteamClient.application(at: app) else { throw GameRunnerError.missingSteam }
                    DispatchQueue.main.async { self.finish(.success(client)) }
                case .steam:
                    let command = try managed.installerCommand(for: file)
                    let code = try Self.runInstaller(command)
                    let client = try managed.finishInstallation(exitCode: code)
                    DispatchQueue.main.async { self.finish(.success(client)) }
                }
            } catch {
                DispatchQueue.main.async { self.finish(.failure(error)) }
            }
        }
    }

    // This step runs only after explicit user consent and pinned verification.
    // Steam performs its own first update and sign-in in a separate process.
    static func runInstaller(_ command: GameRunnerCommand) throws -> Int32 {
        let process = Process()
        process.executableURL = command.executable
        process.arguments = command.arguments
        process.currentDirectoryURL = command.workingDirectory
        process.environment = command.environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do { try process.run() }
        catch {
            throw SetupError("macOS couldn’t start Windows support. On Apple silicon, check Rosetta is installed. \(error.localizedDescription)")
        }
        guard exited.wait(timeout: .now() + 300) == .success else {
            if process.isRunning { process.terminate() }
            throw SetupError("Steam setup took too long. Close any remaining installer prompts, then retry.")
        }
        return process.terminationStatus
    }
}
