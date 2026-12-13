import Foundation
import CryptoKit
import Darwin

/// Fetch from Valve on request; no Steam binaries are bundled with NetVista.
/// Pin the complete archive (including Valve's 20-byte header). To update,
/// check client-update.steamstatic.com/steam_client_osx and verify the new
/// SHA-256 against Homebrew's steam cask and Valve's signed application.
enum GameRunnerNativeSteam {
    static let url = URL(string: "https://client-update.steamstatic.com/appdmg_osx.zip.984652b88a9737e3f4e77c656d9ffa67d5042c2c")!
    static let size: Int64 = 4_825_452
    static let sha256 = "8bf4ce8b4bcbc50f642988c955559f605e7a877372116e7a2b3fd1355004bedb"
    static let destination = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Applications/NetVista Studio/Steam.app", isDirectory: true)

    enum Failure: LocalizedError {
        case archive, extraction, signature, existingApp

        var errorDescription: String? {
            switch self {
            case .archive: return "The Steam download didn’t match the expected Valve package. Nothing was installed."
            case .extraction: return "Couldn’t unpack Steam. Check the available disk space and try again."
            case .signature: return "macOS couldn’t verify Valve’s signed Steam app. Nothing was installed."
            case .existingApp: return "An item already exists at the Steam destination. Refresh or use Locate Steam. Nothing was replaced."
            }
        }
    }

    static func install(verifiedArchive: URL) throws -> URL {
        try install(verifiedArchive: verifiedArchive, to: destination)
    }

    // An explicit destination lets tests exercise the real archive entirely in a temporary directory.
    static func install(verifiedArchive archive: URL, to target: URL) throws -> URL {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: target.path) else { throw Failure.existingApp }
        let source = archive.standardizedFileURL
        guard source.isFileURL, let metadata = try? source.resourceValues(forKeys: [
            .isRegularFileKey, .fileSizeKey, .quarantinePropertiesKey
        ]), metadata.isRegularFile == true, metadata.fileSize == Int(size) else { throw Failure.archive }
        let folder = target.deletingLastPathComponent()
        let attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: attributes)
        let stage = folder.appendingPathComponent(".steam-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: attributes)
        defer { try? fm.removeItem(at: stage) }

        // Check the private copy, so the path used by the extractor is precisely the verified input.
        let zip = stage.appendingPathComponent("steam.zip")
        try fm.copyItem(at: source, to: zip)
        let bytes = try Data(contentsOf: zip)
        guard bytes.count == Int(size),
              SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == sha256
        else { throw Failure.archive }

        // ditto -x -k rejects the prefix on Valve's zip. The built-in unzip
        // reads its central directory; the only application is in the nested tar.
        try run("/usr/bin/unzip", ["-q", zip.path, "SteamMacBootstrapper.tar.gz", "-d", stage.path], failure: .extraction)
        let tar = stage.appendingPathComponent("SteamMacBootstrapper.tar.gz")
        try run("/usr/bin/tar", ["-xzf", tar.path, "-C", stage.path], failure: .extraction)
        var app = stage.appendingPathComponent("Steam.app", isDirectory: true)
        if let quarantine = metadata.quarantineProperties {
            var attributes = URLResourceValues()
            attributes.quarantineProperties = quarantine
            try app.setResourceValues(attributes)
        }
        let requirement = #"anchor apple generic and identifier "com.valvesoftware.steam" and certificate leaf[subject.OU] = "MXGJJ98X76" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"#
        try run("/usr/bin/codesign", ["--verify", "--strict", "--deep", "--all-architectures", "-R=" + requirement, app.path],
                failure: .signature)
        // Publish on the same volume, without replacing even a racing install or a dangling symlink.
        guard renamex_np(app.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
            if errno == EEXIST { throw Failure.existingApp }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return target
    }

    private static func run(_ tool: String, _ arguments: [String], failure: Failure) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { throw failure }
    }
}
