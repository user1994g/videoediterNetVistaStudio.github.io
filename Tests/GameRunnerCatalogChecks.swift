import Foundation

@main
struct GameRunnerCatalogChecks {
    // Small binary KeyValues records, constructed independently of the reader.
    private static func word(_ n: UInt32) -> Data {
        withUnsafeBytes(of: n.littleEndian) { Data($0) }
    }

    private static let keys = ["appinfo", "common", "name", "type", "oslist", "nested"]
    private static let names = Data((keys.joined(separator: "\0") + "\0").utf8)

    private static func game(_ name: String, _ os: String = "windows", type: String = "Game") -> Data {
        func pair(_ key: UInt32, _ value: String) -> Data {
            Data([1]) + word(key) + Data((value + "\0").utf8)
        }
        var data = Data([0]) + word(0) + Data([0]) + word(1)
        data += pair(2, name)
        data += Data([0]) + word(5) + pair(2, "Ignore nested name") + Data([8])
        data += pair(3, type) + pair(4, os) + Data([8, 8, 8])
        return data
    }

    private static func v41(_ games: [(UInt32, Data)]) -> Data {
        var records = Data()
        for (id, body) in games {
            records += word(id) + word(UInt32(body.count + 60))
            records += Data(count: 60) + body
        }
        records += word(0)
        let header = word(0x07564429) + word(1) + word(UInt32(16 + records.count)) + word(0)
        return header + records + word(UInt32(keys.count)) + names
    }

    private static func v42() -> Data {
        let payload = Data(count: 20) + game("Shard test")
        let index = word(10) + word(0) + word(UInt32(payload.count)) + word(68) + Data(count: 68)
        let fields: [UInt32] = [0x0756442a, 1, 14, 256, 1, UInt32(index.count), UInt32(keys.count),
                                UInt32(names.count), UInt32(payload.count), 0, 0]
        return fields.reduce(Data()) { $0 + word($1) } + index + names + payload
    }

    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("netvista-catalog-\(UUID())")
        let cache = root.appendingPathComponent("appcache")
        let single = cache.appendingPathComponent("appinfo.vdf")
        let shard = cache.appendingPathComponent("appinfo/appinfo_0e.vdf")
        try fm.createDirectory(at: shard.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        func art(_ path: String) throws {
            let file = cache.appendingPathComponent("librarycache/\(path)")
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: file)
        }
        func games(_ platform: String = "windows") -> [GameRunnerSteamGame] {
            GameRunnerCatalog.cachedGames(at: root, platform: platform)
        }
        precondition(games().isEmpty)
        try art("1/header.jpg")
        try art("1/library_header.jpg")
        try art("2_library_hero.jpg")
        try art("3/\(String(repeating: "a", count: 40))/header.jpg")
        for id in [4, 5, 6, 7, 10] { try art("\(id)/library_600x900.jpg") }
        precondition(GameRunnerCatalog.artwork(at: root, appID: 1)?.lastPathComponent == "library_header.jpg")
        let fixture = v41([
            (1, game("Álpha", "windows, macos,linux")), (2, game("Beta", "macos")),
            (3, game("Gamma")), (4, game("Not a game", type: "DLC")),
            (5, game("Invisible\ncharacter")), (6, Data([0]) + word(.max)),
            (7, game("Unrelated OS", "linux")), (8, game("Missing artwork")), (1, game("Álpha", "windows,macos"))
        ])
        try fixture.write(to: single)
        precondition(games().map(\.name) == ["Álpha", "Gamma"])
        precondition(games("macos").map(\.appID) == [1, 2])
        precondition(games("linux").isEmpty)
        for invalid in [Data(), fixture.prefix(15), fixture.dropLast(1), word(0x07564429) + word(1) + word(.max) + word(0)] {
            try invalid.write(to: single)
            precondition(games().isEmpty)
        }
        try v42().write(to: shard)
        precondition(games().map(\.name) == ["Shard test"])
        try v42().dropLast().write(to: shard)
        precondition(games().isEmpty)
        print("Game Runner cached title checks passed.")

        if CommandLine.arguments.count == 2 {
            let steam = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            for platform in ["windows", "macos"] {
                print("\(platform) cached suggestions: \(GameRunnerCatalog.cachedGames(at: steam, platform: platform).count)")
            }
        }
    }
}
