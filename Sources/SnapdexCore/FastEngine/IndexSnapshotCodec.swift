import Foundation

/// Compact binary persistence codec for `CompactIndexStore`.
/// Magic: `SDX1` (4 bytes) + version `UInt32` (1)
/// + DirectoryPool + ExtensionPool + Record count + Records.
public enum IndexSnapshotCodec {
    private static let magic: UInt32 = 0x53445831 // "SDX1"
    private static let formatVersion: UInt32 = 2

    public static func defaultSnapshotURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("Snapdex", isDirectory: true)
            .appendingPathComponent("index.snap")
    }

    public static func save(_ store: CompactIndexStore, to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var data = Data()
        data.reserveCapacity(max(4096, store.activeCount * 80))

        appendUInt32(magic, to: &data)
        appendUInt32(formatVersion, to: &data)

        // Directory Pool
        let dirs = store.directories.paths
        appendUInt32(UInt32(dirs.count), to: &data)
        for d in dirs {
            appendString(d, to: &data)
        }

        // Extension Pool
        let exts = store.extensions.extensions
        appendUInt32(UInt32(exts.count), to: &data)
        for e in exts {
            appendString(e, to: &data)
        }

        // Active records only (remap slots sequentially 0..<activeCount)
        appendUInt32(UInt32(store.activeCount), to: &data)
        var aliasEntries: [(slot: UInt32, displayName: String?, aliases: [String])] = []
        var compactSlot: UInt32 = 0

        for idx in store.records.indices {
            if store.tombstones[idx] { continue }
            let rec = store.records[idx]
            appendUInt32(rec.parentID, to: &data)
            appendUInt16(rec.extID, to: &data)
            data.append(rec.flags)
            appendInt64(rec.size, to: &data)
            appendInt64(rec.modifiedAt, to: &data)
            appendInt32(rec.dev, to: &data)
            appendUInt64(rec.ino, to: &data)
            appendString(rec.name, to: &data)

            let display = store.localizedDisplayNames[rec.slot]
            let aliases = store.searchAliasesBySlot[rec.slot] ?? []
            if display != nil || !aliases.isEmpty {
                aliasEntries.append((compactSlot, display, aliases))
            }
            compactSlot += 1
        }

        // Sparse app/bilingual alias table
        appendUInt32(UInt32(aliasEntries.count), to: &data)
        for entry in aliasEntries {
            appendUInt32(entry.slot, to: &data)
            appendString(entry.displayName ?? "", to: &data)
            appendUInt32(UInt32(entry.aliases.count), to: &data)
            for alias in entry.aliases {
                appendString(alias, to: &data)
            }
        }

        try data.write(to: url, options: .atomic)
    }

    public static func load(from url: URL) throws -> CompactIndexStore {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        var cursor = 0

        let fileMagic = try readUInt32(from: data, cursor: &cursor)
        guard fileMagic == magic else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let version = try readUInt32(from: data, cursor: &cursor)
        guard version == formatVersion else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let dirCount = Int(try readUInt32(from: data, cursor: &cursor))
        var dirs: [String] = []
        dirs.reserveCapacity(dirCount)
        for _ in 0..<dirCount {
            dirs.append(try readString(from: data, cursor: &cursor))
        }

        let extCount = Int(try readUInt32(from: data, cursor: &cursor))
        var exts: [String] = []
        exts.reserveCapacity(extCount)
        for _ in 0..<extCount {
            exts.append(try readString(from: data, cursor: &cursor))
        }

        let recordCount = Int(try readUInt32(from: data, cursor: &cursor))
        var rawRecords: [(parentID: UInt32, extID: UInt16, flags: UInt8, size: Int64, modifiedAt: Int64, dev: Int32, ino: UInt64, name: String)] = []
        rawRecords.reserveCapacity(recordCount)

        for _ in 0..<recordCount {
            let parentID = try readUInt32(from: data, cursor: &cursor)
            let extID = try readUInt16(from: data, cursor: &cursor)
            let flags = try readUInt8(from: data, cursor: &cursor)
            let size = try readInt64(from: data, cursor: &cursor)
            let modifiedAt = try readInt64(from: data, cursor: &cursor)
            let dev = try readInt32(from: data, cursor: &cursor)
            let ino = try readUInt64(from: data, cursor: &cursor)
            let name = try readString(from: data, cursor: &cursor)
            rawRecords.append((parentID, extID, flags, size, modifiedAt, dev, ino, name))
        }

        let aliasEntryCount = Int(try readUInt32(from: data, cursor: &cursor))
        var aliasBySlot: [UInt32: (display: String?, aliases: [String])] = [:]
        aliasBySlot.reserveCapacity(aliasEntryCount)
        for _ in 0..<aliasEntryCount {
            let slot = try readUInt32(from: data, cursor: &cursor)
            let displayRaw = try readString(from: data, cursor: &cursor)
            let count = Int(try readUInt32(from: data, cursor: &cursor))
            var aliases: [String] = []
            aliases.reserveCapacity(count)
            for _ in 0..<count {
                aliases.append(try readString(from: data, cursor: &cursor))
            }
            aliasBySlot[slot] = (displayRaw.isEmpty ? nil : displayRaw, aliases)
        }

        let dirPool = DirectoryPool(paths: dirs)
        let extPool = ExtensionPool(extensions: exts)
        let store = CompactIndexStore(directories: dirPool, extensions: extPool)
        store.reserveCapacity(recordCount)

        for (idx, raw) in rawRecords.enumerated() {
            let slot = UInt32(idx)
            let lowerName = raw.name.lowercased()
            var charMask = CompactIndexStore.computeCharMask(lowerName)
            let aliasInfo = aliasBySlot[slot]
            if let aliases = aliasInfo?.aliases {
                for alias in aliases {
                    charMask |= CompactIndexStore.computeCharMask(alias)
                }
            }

            let record = CompactFileRecord(
                slot: slot,
                parentID: raw.parentID,
                extID: raw.extID,
                flags: raw.flags,
                name: raw.name,
                lowerName: lowerName,
                charMask: charMask,
                size: raw.size,
                modifiedAt: raw.modifiedAt,
                dev: raw.dev,
                ino: raw.ino
            )
            let parent = dirPool.path(for: raw.parentID)
            let fullPath = parent == "/" ? "/" + raw.name : parent + "/" + raw.name
            store.appendFromSnapshot(
                record,
                fullPath: fullPath,
                localizedDisplayName: aliasInfo?.display,
                searchAliases: aliasInfo?.aliases ?? []
            )
        }

        return store
    }

    // MARK: - Binary Helpers

    private static func appendUInt32(_ value: UInt32, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func appendUInt16(_ value: UInt16, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func appendInt32(_ value: Int32, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func appendInt64(_ value: Int64, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func appendUInt64(_ value: UInt64, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func appendString(_ string: String, to data: inout Data) {
        let utf8 = Data(string.utf8)
        appendUInt32(UInt32(utf8.count), to: &data)
        data.append(utf8)
    }

    private static func readUInt8(from data: Data, cursor: inout Int) throws -> UInt8 {
        guard cursor + 1 <= data.count else { throw CocoaError(.fileReadCorruptFile) }
        let val = data[cursor]
        cursor += 1
        return val
    }

    private static func readUInt16(from data: Data, cursor: inout Int) throws -> UInt16 {
        guard cursor + 2 <= data.count else { throw CocoaError(.fileReadCorruptFile) }
        var val: UInt16 = 0
        _ = withUnsafeMutableBytes(of: &val) { data.copyBytes(to: $0, from: cursor..<(cursor + 2)) }
        cursor += 2
        return UInt16(littleEndian: val)
    }

    private static func readUInt32(from data: Data, cursor: inout Int) throws -> UInt32 {
        guard cursor + 4 <= data.count else { throw CocoaError(.fileReadCorruptFile) }
        var val: UInt32 = 0
        _ = withUnsafeMutableBytes(of: &val) { data.copyBytes(to: $0, from: cursor..<(cursor + 4)) }
        cursor += 4
        return UInt32(littleEndian: val)
    }

    private static func readInt32(from data: Data, cursor: inout Int) throws -> Int32 {
        guard cursor + 4 <= data.count else { throw CocoaError(.fileReadCorruptFile) }
        var val: Int32 = 0
        _ = withUnsafeMutableBytes(of: &val) { data.copyBytes(to: $0, from: cursor..<(cursor + 4)) }
        cursor += 4
        return Int32(littleEndian: val)
    }

    private static func readInt64(from data: Data, cursor: inout Int) throws -> Int64 {
        guard cursor + 8 <= data.count else { throw CocoaError(.fileReadCorruptFile) }
        var val: Int64 = 0
        _ = withUnsafeMutableBytes(of: &val) { data.copyBytes(to: $0, from: cursor..<(cursor + 8)) }
        cursor += 8
        return Int64(littleEndian: val)
    }

    private static func readUInt64(from data: Data, cursor: inout Int) throws -> UInt64 {
        guard cursor + 8 <= data.count else { throw CocoaError(.fileReadCorruptFile) }
        var val: UInt64 = 0
        _ = withUnsafeMutableBytes(of: &val) { data.copyBytes(to: $0, from: cursor..<(cursor + 8)) }
        cursor += 8
        return UInt64(littleEndian: val)
    }

    private static func readString(from data: Data, cursor: inout Int) throws -> String {
        let len = Int(try readUInt32(from: data, cursor: &cursor))
        guard len >= 0, cursor + len <= data.count else { throw CocoaError(.fileReadCorruptFile) }
        let sub = data[cursor..<(cursor + len)]
        cursor += len
        return String(decoding: sub, as: UTF8.self)
    }
}
