import Foundation

/// Optional, offline suggestions. Steam caches store visits as well as library
/// entries, so this list is neither proof of ownership nor a list of installs.
enum GameRunnerCatalog {
    static func artwork(at root: URL, appID: UInt32) -> URL? {
        guard root.isFileURL, appID > 0 else { return nil }
        let library = root.appendingPathComponent("appcache/librarycache")
        let folder = library.appendingPathComponent(String(appID))
        let headers = ["library_header.jpg", "header.jpg"]
        let covers = ["library_hero.jpg", "library_600x900.jpg"]
        for name in headers {
            let file = folder.appendingPathComponent(name)
            if regularFile(file, limit: 12 << 20) { return file }
        }
        // Steam also uses hash-named subdirectories and a legacy flat layout.
        if let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil,
                                                     options: [.skipsSubdirectoryDescendants, .skipsHiddenFiles]) {
            for case let subfolder as URL in files.prefix(32) {
                let hash = subfolder.lastPathComponent
                guard hash.utf8.count == 40, hash.allSatisfy(\.isHexDigit),
                      (try? subfolder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                for name in headers {
                    let file = subfolder.appendingPathComponent(name)
                    if regularFile(file, limit: 12 << 20) { return file }
                }
            }
        }
        for name in covers {
            let file = folder.appendingPathComponent(name)
            if regularFile(file, limit: 12 << 20) { return file }
        }
        return (headers + covers).lazy.map { library.appendingPathComponent("\(appID)_\($0)") }
            .first { regularFile($0, limit: 12 << 20) }
    }

    static func cachedGames(at root: URL, platform: String) -> [GameRunnerSteamGame] {
        guard root.isFileURL, ["macos", "windows"].contains(platform) else { return [] }
        let cache = root.appendingPathComponent("appcache")
        let singleFile = cache.appendingPathComponent("appinfo.vdf")
        var paths = [singleFile]
        if let shards = FileManager.default.enumerator(at: cache.appendingPathComponent("appinfo"),
            includingPropertiesForKeys: nil, options: [.skipsSubdirectoryDescendants, .skipsHiddenFiles]) {
            for case let file as URL in shards.prefix(512) {
                let name = file.lastPathComponent.lowercased()
                if name.hasPrefix("appinfo_"), name.hasSuffix(".vdf"), name.count == 14,
                   UInt8(name.dropFirst(8).prefix(2), radix: 16) != nil { paths.append(file) }
            }
        }
        var remaining = 128 << 20
        var titles: [UInt32: String] = [:]
        for path in paths where remaining > 0 {
            guard regularFile(path, limit: remaining), let file = try? FileHandle(forReadingFrom: path) else { continue }
            defer { try? file.close() }
            guard let data = try? file.read(upToCount: remaining + 1) else { continue }
            remaining -= data.count
            guard remaining >= 0 else { break }
            var reader = Reader(data: data, end: data.count)
            try? reader.catalog(platform: platform, titles: &titles)
        }
        return titles.compactMap { id, name in
            guard artwork(at: root, appID: id) != nil else { return nil }
            return GameRunnerSteamGame(appID: id, name: name)
        }.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.appID < $1.appID : order == .orderedAscending
        }
    }

    private static func regularFile(_ url: URL, limit: Int) -> Bool {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, let size = info.fileSize else { return false }
        return size > 0 && size <= limit
    }

    // Binary layout: https://github.com/xPaw/SteamAppInfo#file-format
    // Only decode the common game description, never Steam account data.
    private enum Key: String { case appinfo, common, type, name, oslist, other }
    private enum Invalid: Error { case data }
    private struct Reader {
        let data: Data
        var offset = 0
        var end: Int

        mutating func take(_ count: Int) throws -> Reader {
            guard count >= 0, count <= end - offset else { throw Invalid.data }
            defer { offset += count }
            return Reader(data: data, offset: offset, end: offset + count)
        }

        mutating func integer() throws -> Int {
            guard end - offset >= 4 else { throw Invalid.data }
            defer { offset += 4 }
            return Int(data[offset]) | Int(data[offset + 1]) << 8 |
                Int(data[offset + 2]) << 16 | Int(data[offset + 3]) << 24
        }

        mutating func string() throws -> String {
            guard let stop = data[offset..<min(offset + 65_536, end)].firstIndex(of: 0) else { throw Invalid.data }
            defer { offset = stop + 1 }
            return String(decoding: data[offset..<stop], as: UTF8.self)
        }

        mutating func keys(count: Int) throws -> [Key] {
            guard count <= 500_000, count <= end - offset else { throw Invalid.data }
            return try (0..<count).map { _ in Key(rawValue: try string()) ?? .other }
        }

        mutating func catalog(platform: String, titles: inout [UInt32: String]) throws {
            let magic = try integer()
            guard try integer() == 1 else { throw Invalid.data }
            switch magic {
            case 0x07564429: // v41: the shared key table follows all the records.
                let tableOffset = try integer()
                guard try integer() == 0, tableOffset >= offset, tableOffset <= end else { throw Invalid.data }
                var table = Reader(data: data, offset: tableOffset, end: end)
                let keys = try table.keys(count: table.integer())
                end = tableOffset
                while offset < end, titles.count < 10_000 {
                    let id = UInt32(try integer())
                    if id == 0 { break }
                    var record = try take(integer())
                    guard record.end - record.offset > 60 else { continue }
                    record.offset += 60 // fixed metadata preceding the KeyValues payload
                    if let title = try? record.title(keys: keys, platform: platform) { titles[id] = title }
                }
            case 0x0756442a: // v42: index, key table and packed data in each shard.
                guard try integer() < 256, try integer() == 256 else { throw Invalid.data }
                let count = try integer(), indexSize = try integer(), keyCount = try integer()
                let tableSize = try integer(), dataSize = try integer()
                _ = try take(8) // checksums
                var index = try take(indexSize), table = try take(tableSize)
                let keys = try table.keys(count: keyCount)
                let payload = try take(dataSize)
                var budget = dataSize
                guard count <= 100_000 else { throw Invalid.data }
                for _ in 0..<count {
                    let id = UInt32(try index.integer()), start = try index.integer(), length = try index.integer()
                    _ = try index.take(index.integer())
                    // Bound total work even for overlapping index entries.
                    guard id > 0, length >= 20, length <= budget, start + length <= dataSize,
                          titles.count < 10_000 else { throw Invalid.data }
                    budget -= length
                    let base = payload.offset + start
                    var record = Reader(data: data, offset: base + 20, end: base + length)
                    if let title = try? record.title(keys: keys, platform: platform) { titles[id] = title }
                }
            default: throw Invalid.data
            }
        }

        mutating func title(keys: [Key], platform: String) throws -> String? {
            var path: [Key] = []
            var name = "", type = "", systems = ""
            while offset < end {
                let tag = data[offset]
                offset += 1
                if tag == 8 {
                    if path == [.appinfo, .common] {
                        guard type.lowercased() == "game", !name.isEmpty,
                              name.rangeOfCharacter(from: .controlCharacters) == nil,
                              systems.lowercased().split(separator: ",").contains(where: {
                                  $0.trimmingCharacters(in: .whitespaces) == platform
                              }) else { return nil }
                        return String(name.prefix(160))
                    }
                    guard path.popLast() != nil else { return nil }
                    continue
                }
                let index = try integer()
                guard keys.indices.contains(index), path.count < 32 else { throw Invalid.data }
                let key = keys[index]
                switch tag {
                case 0: path.append(key)
                case 1:
                    let value = try string()
                    if path == [.appinfo, .common] {
                        switch key {
                        case .name: name = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        case .type: type = value
                        case .oslist: systems = value
                        default: break
                        }
                    }
                case 2, 3, 4, 6: _ = try take(4)
                case 7, 10: _ = try take(8)
                default: throw Invalid.data
                }
            }
            return nil
        }
    }
}
