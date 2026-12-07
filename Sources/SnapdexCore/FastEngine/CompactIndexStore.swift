import Foundation

/// Interns parent directory paths to compact `UInt32` IDs and precomputes path depths
/// to avoid storing redundant prefix strings or splitting paths on the search hot path.
public final class DirectoryPool: @unchecked Sendable {
    public private(set) var paths: [String] = []
    private var depths: [UInt8] = []
    private var pathToID: [String: UInt32] = [:]

    public init() {}

    public init(paths: [String]) {
        self.paths = paths
        self.depths.reserveCapacity(paths.count)
        self.pathToID.reserveCapacity(paths.count)
        for (idx, p) in paths.enumerated() {
            self.pathToID[p] = UInt32(idx)
            self.depths.append(Self.computeDepth(p))
        }
    }

    public func intern(_ path: String) -> UInt32 {
        if let existing = pathToID[path] {
            return existing
        }
        let id = UInt32(paths.count)
        paths.append(path)
        depths.append(Self.computeDepth(path))
        pathToID[path] = id
        return id
    }

    public func path(for id: UInt32) -> String {
        let idx = Int(id)
        guard idx >= 0 && idx < paths.count else { return "/" }
        return paths[idx]
    }

    @inline(__always)
    public func depth(for id: UInt32) -> UInt8 {
        let idx = Int(id)
        guard idx >= 0 && idx < depths.count else { return 0 }
        return depths[idx]
    }

    private static func computeDepth(_ path: String) -> UInt8 {
        var slashes: UInt8 = 0
        for b in path.utf8 where b == 47 {
            if slashes < UInt8.max {
                slashes &+= 1
            }
        }
        return slashes
    }
}

/// Interns lowercase file extensions to compact `UInt16` IDs (0 = no extension).
public final class ExtensionPool: @unchecked Sendable {
    public private(set) var extensions: [String] = [""]
    private var extToID: [String: UInt16] = ["": 0]

    public init() {}

    public init(extensions: [String]) {
        if extensions.isEmpty {
            self.extensions = [""]
            self.extToID = ["": 0]
        } else {
            self.extensions = extensions
            self.extToID.reserveCapacity(extensions.count)
            for (idx, ext) in extensions.enumerated() {
                self.extToID[ext] = UInt16(idx)
            }
        }
    }

    public func intern(_ ext: String) -> UInt16 {
        let lower = ext.lowercased()
        if let existing = extToID[lower] {
            return existing
        }
        guard extensions.count < Int(UInt16.max) else { return 0 }
        let id = UInt16(extensions.count)
        extensions.append(lower)
        extToID[lower] = id
        return id
    }

    public func lookupID(_ ext: String) -> UInt16? {
        extToID[ext.lowercased()]
    }

    public func extensionString(for id: UInt16) -> String {
        let idx = Int(id)
        guard idx >= 0 && idx < extensions.count else { return "" }
        return extensions[idx]
    }
}

/// Lightweight metadata record stored in the fast in-memory index.
/// Heavy attributes (dimensions, duration, page count, Finder tags, text content) are never stored here.
public struct CompactFileRecord: Sendable {
    public static let flagDirectory: UInt8 = 1 << 0
    public static let flagHidden: UInt8 = 1 << 1
    public static let flagPackage: UInt8 = 1 << 2

    public let slot: UInt32
    public let parentID: UInt32
    public let extID: UInt16
    public let flags: UInt8
    public let name: String
    public let lowerName: String
    public let charMask: UInt64
    public let size: Int64
    public let modifiedAt: Int64
    public let dev: Int32
    public let ino: UInt64

    public init(
        slot: UInt32,
        parentID: UInt32,
        extID: UInt16,
        flags: UInt8,
        name: String,
        lowerName: String,
        charMask: UInt64,
        size: Int64,
        modifiedAt: Int64,
        dev: Int32,
        ino: UInt64
    ) {
        self.slot = slot
        self.parentID = parentID
        self.extID = extID
        self.flags = flags
        self.name = name
        self.lowerName = lowerName
        self.charMask = charMask
        self.size = size
        self.modifiedAt = modifiedAt
        self.dev = dev
        self.ino = ino
    }

    public var isDirectory: Bool { (flags & Self.flagDirectory) != 0 }
    public var isHidden: Bool { (flags & Self.flagHidden) != 0 }
    public var isPackage: Bool { (flags & Self.flagPackage) != 0 }
}

/// In-memory fast index featuring UTF-8 byte 3-gram inverted lists, first-byte prefix buckets,
/// 64-bit character presence bitmasks, and extension buckets for 1~10ms search across 270k+ files.
public final class CompactIndexStore: @unchecked Sendable {
    private struct ScoredSlot {
        let slot: UInt32
        let score: Float
    }

    public let directories: DirectoryPool
    public let extensions: ExtensionPool
    public private(set) var records: ContiguousArray<CompactFileRecord> = []
    public private(set) var tombstones: [Bool] = []
    public private(set) var activeCount: Int = 0

    private var pathToSlot: [String: UInt32] = [:]
    private var trigramMap: [UInt32: [UInt32]] = [:]
    private var extBuckets: [UInt16: [UInt32]] = [:]
    private var prefixBuckets: [[UInt32]] = Array(repeating: [], count: 256)
    private var seenTrigramScratch: Set<UInt32> = []
    public private(set) var localizedDisplayNames: [UInt32: String] = [:]
    public private(set) var searchAliasesBySlot: [UInt32: [String]] = [:]
    private var appExtID: UInt16 = 0

    public init(
        directories: DirectoryPool = DirectoryPool(),
        extensions: ExtensionPool = ExtensionPool()
    ) {
        self.directories = directories
        self.extensions = extensions
        self.seenTrigramScratch.reserveCapacity(64)
    }

    public func reserveCapacity(_ count: Int) {
        records.reserveCapacity(count)
        tombstones.reserveCapacity(count)
        pathToSlot.reserveCapacity(count)
        trigramMap.reserveCapacity(min(80_000, max(1024, count / 4)))
    }

    /// Inserts or replaces a record by canonical normalized path.
    @discardableResult
    public func upsert(
        normalizedPath: String,
        name: String,
        parentPath: String,
        fileExtension: String,
        size: Int64,
        modifiedAt: Int64,
        dev: Int32,
        ino: UInt64,
        isDirectory: Bool,
        isHidden: Bool,
        isPackage: Bool,
        localizedDisplayName: String? = nil,
        searchAliases: [String] = []
    ) -> UInt32 {
        if let existingSlot = pathToSlot[normalizedPath] {
            let idx = Int(existingSlot)
            if idx < tombstones.count && !tombstones[idx] {
                tombstones[idx] = true
                activeCount -= 1
            }
            localizedDisplayNames.removeValue(forKey: existingSlot)
            searchAliasesBySlot.removeValue(forKey: existingSlot)
        }

        let slot = UInt32(records.count)
        let parentID = directories.intern(parentPath)
        let extID = extensions.intern(fileExtension)
        if fileExtension.lowercased() == "app" {
            appExtID = extID
        }
        var flags: UInt8 = 0
        if isDirectory { flags |= CompactFileRecord.flagDirectory }
        if isHidden { flags |= CompactFileRecord.flagHidden }
        if isPackage { flags |= CompactFileRecord.flagPackage }

        let lowerName = name.lowercased()
        let lowerAliases = searchAliases.map { $0.lowercased() }.filter { !$0.isEmpty }
        var charMask = Self.computeCharMask(lowerName)
        for alias in lowerAliases {
            charMask |= Self.computeCharMask(alias)
        }

        let record = CompactFileRecord(
            slot: slot,
            parentID: parentID,
            extID: extID,
            flags: flags,
            name: name,
            lowerName: lowerName,
            charMask: charMask,
            size: size,
            modifiedAt: modifiedAt,
            dev: dev,
            ino: ino
        )
        records.append(record)
        tombstones.append(false)
        activeCount += 1
        pathToSlot[normalizedPath] = slot

        if let localizedDisplayName, !localizedDisplayName.isEmpty {
            localizedDisplayNames[slot] = localizedDisplayName
        }
        if !lowerAliases.isEmpty {
            searchAliasesBySlot[slot] = lowerAliases
        }

        extBuckets[extID, default: []].append(slot)
        indexNameAndAliases(lowerName: lowerName, aliases: lowerAliases, slot: slot)
        return slot
    }

    /// Appends a prebuilt record during snapshot deserialization.
    public func appendFromSnapshot(
        _ record: CompactFileRecord,
        fullPath: String,
        localizedDisplayName: String? = nil,
        searchAliases: [String] = []
    ) {
        records.append(record)
        tombstones.append(false)
        activeCount += 1
        pathToSlot[fullPath] = record.slot
        if extensions.extensionString(for: record.extID) == "app" {
            appExtID = record.extID
        }
        if let localizedDisplayName, !localizedDisplayName.isEmpty {
            localizedDisplayNames[record.slot] = localizedDisplayName
        }
        if !searchAliases.isEmpty {
            searchAliasesBySlot[record.slot] = searchAliases
        }
        extBuckets[record.extID, default: []].append(record.slot)
        indexNameAndAliases(lowerName: record.lowerName, aliases: searchAliases, slot: record.slot)
    }

    public func remove(normalizedPath: String) {
        guard let slot = pathToSlot.removeValue(forKey: normalizedPath) else { return }
        let idx = Int(slot)
        if idx < tombstones.count && !tombstones[idx] {
            tombstones[idx] = true
            activeCount -= 1
        }
    }

    public func fullPath(for record: CompactFileRecord) -> String {
        let parent = directories.path(for: record.parentID)
        if parent == "/" {
            return "/" + record.name
        }
        return parent + "/" + record.name
    }

    // MARK: - Search (Two-Stage: Lightweight UTF-8 Scoring -> Top-K Materialization)

    public func search(
        ast: QueryAST,
        limit: Int = 200,
        isCancelled: (() -> Bool)? = nil
    ) -> [SearchResultItem] {
        guard !ast.isEmpty, activeCount > 0, limit > 0 else { return [] }

        let lowerKeywords = ast.keywords.map { $0.lowercased() }.filter { !$0.isEmpty }
        let keywordBytes = lowerKeywords.map { Array($0.utf8) }
        var combinedMask: UInt64 = 0
        for kb in keywordBytes {
            combinedMask |= kb.withUnsafeBufferPointer { Self.computeCharMask($0) }
        }

        let fastFilters = ast.fastFilters
        let nowTimestamp = Int64(Date().timeIntervalSince1970)
        var scored: [ScoredSlot] = []
        scored.reserveCapacity(min(limit * 2, 512))

        // Fast path for 1~2 byte English single-keyword searches with no filters
        if keywordBytes.count == 1 && keywordBytes[0].count < 3 && fastFilters.isEmpty {
            let qBytes = keywordBytes[0]
            let firstByte = Int(qBytes[0])
            let bucket = prefixBuckets[firstByte]
            var seenPrefixSlots = Set<UInt32>()
            seenPrefixSlots.reserveCapacity(min(bucket.count, limit * 2))

            for slot in bucket {
                let idx = Int(slot)
                if tombstones[idx] { continue }
                let rec = records[idx]
                if (rec.charMask & combinedMask) != combinedMask { continue }
                if let score = evaluateScore(
                    record: rec,
                    keywordBytes: keywordBytes,
                    combinedMask: combinedMask,
                    fastFilters: fastFilters,
                    nowTimestamp: nowTimestamp,
                    allowFuzzy: false
                ) {
                    scored.append(ScoredSlot(slot: slot, score: score))
                    seenPrefixSlots.insert(slot)
                }
            }

            // Supplement with substring hits only if prefix hits are fewer than `limit`
            if scored.count < limit {
                let scanCap = limit * 8
                for idx in records.indices {
                    if (idx & 4095) == 0, isCancelled?() == true { return [] }
                    if tombstones[idx] { continue }
                    let slot = UInt32(idx)
                    if seenPrefixSlots.contains(slot) { continue }
                    let rec = records[idx]
                    if (rec.charMask & combinedMask) != combinedMask { continue }
                    if let score = evaluateScore(
                        record: rec,
                        keywordBytes: keywordBytes,
                        combinedMask: combinedMask,
                        fastFilters: fastFilters,
                        nowTimestamp: nowTimestamp,
                        allowFuzzy: false
                    ) {
                        scored.append(ScoredSlot(slot: slot, score: score))
                        if scored.count >= scanCap { break }
                    }
                }
            }
        } else {
            let candidates = narrowCandidateSlots(keywordBytes: keywordBytes, fastFilters: fastFilters)

            if let slots = candidates {
                for (iter, slot) in slots.enumerated() {
                    if (iter & 4095) == 0, isCancelled?() == true { return [] }
                    let idx = Int(slot)
                    if tombstones[idx] { continue }
                    let rec = records[idx]
                    if (rec.charMask & combinedMask) != combinedMask { continue }
                    if let score = evaluateScore(
                        record: rec,
                        keywordBytes: keywordBytes,
                        combinedMask: combinedMask,
                        fastFilters: fastFilters,
                        nowTimestamp: nowTimestamp,
                        allowFuzzy: false
                    ) {
                        scored.append(ScoredSlot(slot: slot, score: score))
                    }
                }
            } else {
                for idx in records.indices {
                    if (idx & 4095) == 0, isCancelled?() == true { return [] }
                    if tombstones[idx] { continue }
                    let rec = records[idx]
                    if (rec.charMask & combinedMask) != combinedMask { continue }
                    if let score = evaluateScore(
                        record: rec,
                        keywordBytes: keywordBytes,
                        combinedMask: combinedMask,
                        fastFilters: fastFilters,
                        nowTimestamp: nowTimestamp,
                        allowFuzzy: false
                    ) {
                        scored.append(ScoredSlot(slot: UInt32(idx), score: score))
                    }
                }
            }
        }

        // Optional fuzzy subsequence fallback for 3+ byte single keywords when exact/substring hits are empty
        if scored.isEmpty && keywordBytes.count == 1 && keywordBytes[0].count >= 3 {
            let fuzzyCap = limit * 2
            for idx in records.indices {
                if (idx & 4095) == 0, isCancelled?() == true { return [] }
                if tombstones[idx] { continue }
                let rec = records[idx]
                if (rec.charMask & combinedMask) != combinedMask { continue }
                if let score = evaluateScore(
                    record: rec,
                    keywordBytes: keywordBytes,
                    combinedMask: combinedMask,
                    fastFilters: fastFilters,
                    nowTimestamp: nowTimestamp,
                    allowFuzzy: true
                ) {
                    scored.append(ScoredSlot(slot: UInt32(idx), score: score))
                    if scored.count >= fuzzyCap { break }
                }
            }
        }

        if isCancelled?() == true { return [] }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            let rL = records[Int(lhs.slot)]
            let rR = records[Int(rhs.slot)]
            if rL.modifiedAt != rR.modifiedAt {
                return rL.modifiedAt > rR.modifiedAt
            }
            return rL.name.utf8.count < rR.name.utf8.count
        }

        let topCount = min(limit, scored.count)
        var results: [SearchResultItem] = []
        results.reserveCapacity(topCount)
        for i in 0..<topCount {
            let entry = scored[i]
            results.append(
                materializeResult(
                    record: records[Int(entry.slot)],
                    score: Double(entry.score),
                    lowerKeywords: lowerKeywords
                )
            )
        }
        return results
    }

    // MARK: - Candidate Narrowing

    private func narrowCandidateSlots(keywordBytes: [[UInt8]], fastFilters: [QueryFilter]) -> [UInt32]? {
        var postingLists: [[UInt32]] = []

        for kb in keywordBytes where kb.count >= 3 {
            for i in 0...(kb.count - 3) {
                let tg = (UInt32(kb[i]) << 16) | (UInt32(kb[i + 1]) << 8) | UInt32(kb[i + 2])
                guard let list = trigramMap[tg], !list.isEmpty else {
                    return []
                }
                postingLists.append(list)
            }
        }

        for filter in fastFilters {
            if case .extensions(let exts) = filter, exts.count == 1 {
                if let extID = extensions.lookupID(exts[0]) {
                    let bucket = extBuckets[extID] ?? []
                    if bucket.isEmpty { return [] }
                    postingLists.append(bucket)
                } else {
                    return []
                }
            }
        }

        guard !postingLists.isEmpty else { return nil }
        postingLists.sort { $0.count < $1.count }

        var current = postingLists[0]
        for i in 1..<postingLists.count {
            current = Self.intersectSorted(current, postingLists[i])
            if current.isEmpty { return [] }
        }
        return current
    }

    private static func intersectSorted(_ lhs: [UInt32], _ rhs: [UInt32]) -> [UInt32] {
        var result: [UInt32] = []
        result.reserveCapacity(min(lhs.count, rhs.count))
        var i = 0
        var j = 0
        while i < lhs.count && j < rhs.count {
            let a = lhs[i]
            let b = rhs[j]
            if a == b {
                result.append(a)
                i += 1
                j += 1
            } else if a < b {
                i += 1
            } else {
                j += 1
            }
        }
        return result
    }

    // MARK: - Lightweight Scoring (Zero String Allocation)

    private func evaluateScore(
        record: CompactFileRecord,
        keywordBytes: [[UInt8]],
        combinedMask: UInt64,
        fastFilters: [QueryFilter],
        nowTimestamp: Int64,
        allowFuzzy: Bool
    ) -> Float? {
        for filter in fastFilters {
            if !matchesFastFilter(filter, record: record, nowTimestamp: nowTimestamp) {
                return nil
            }
        }

        var score: Float = 0
        if keywordBytes.isEmpty {
            score = 300
        } else {
            let aliases = searchAliasesBySlot[record.slot]
            var totalScore: Float = 0

            for kb in keywordBytes {
                var bestForKeyword = Self.matchBytes(kb, in: record.lowerName, allowFuzzy: allowFuzzy)
                if let aliases {
                    for alias in aliases {
                        if let aliasScore = Self.matchBytes(kb, in: alias, allowFuzzy: allowFuzzy) {
                            if bestForKeyword == nil || aliasScore > bestForKeyword! {
                                bestForKeyword = aliasScore
                            }
                        }
                    }
                }
                guard let matchedScore = bestForKeyword else {
                    return nil
                }
                totalScore += matchedScore
            }
            score = totalScore
        }

        // Boost `.app` bundles when searching by keyword so launchers surface apps first
        if !keywordBytes.isEmpty && record.isPackage && appExtID != 0 && record.extID == appExtID {
            score += 150
        }

        // Recency boost (0..80)
        let ageSeconds = max(0, nowTimestamp - record.modifiedAt)
        let ageDays = Float(ageSeconds) / 86_400.0
        score += max(0, 80.0 - min(80.0, ageDays * 0.5))

        // Precomputed shallow path boost (0..30)
        let depth = Int(directories.depth(for: record.parentID))
        score += max(0, 30.0 - Float(depth) * 2.0)

        if record.isHidden {
            score -= 60
        }

        return score
    }

    @inline(__always)
    private static func matchBytes(_ needle: [UInt8], in target: String, allowFuzzy: Bool) -> Float? {
        let result = target.utf8.withContiguousStorageIfAvailable { haystack -> Float? in
            if let matchPos = utf8FindBytes(needle, in: haystack) {
                if matchPos == 0 {
                    return (haystack.count == needle.count) ? 1000 : 750
                }
                let prev = haystack[matchPos - 1]
                return isASCIIAlphaNumeric(prev) ? 400 : 550
            }
            if allowFuzzy {
                return utf8SubsequenceScore(query: needle, in: haystack)
            }
            return nil
        }
        if let resolved = result {
            return resolved
        }
        let bytes = Array(target.utf8)
        return bytes.withUnsafeBufferPointer { haystack in
            if let matchPos = utf8FindBytes(needle, in: haystack) {
                if matchPos == 0 {
                    return (haystack.count == needle.count) ? 1000 : 750
                }
                let prev = haystack[matchPos - 1]
                return isASCIIAlphaNumeric(prev) ? 400 : 550
            }
            if allowFuzzy {
                return utf8SubsequenceScore(query: needle, in: haystack)
            }
            return nil
        }
    }

    private func materializeResult(
        record: CompactFileRecord,
        score: Double,
        lowerKeywords: [String]
    ) -> SearchResultItem {
        let displayName = localizedDisplayNames[record.slot]
        let highlightTarget = (displayName ?? record.name).lowercased()
        var highlights: [UTF16HighlightRange] = []
        if !lowerKeywords.isEmpty {
            highlights.reserveCapacity(lowerKeywords.count)
            for kw in lowerKeywords {
                if let range = highlightTarget.range(of: kw) {
                    let lowerUTF16 = highlightTarget.utf16.distance(from: highlightTarget.startIndex, to: range.lowerBound)
                    let upperUTF16 = highlightTarget.utf16.distance(from: highlightTarget.startIndex, to: range.upperBound)
                    highlights.append(UTF16HighlightRange(lowerBound: lowerUTF16, upperBound: upperUTF16))
                }
            }
        }

        let parentPath = directories.path(for: record.parentID)
        let ext = extensions.extensionString(for: record.extID)
        let fullPath = parentPath == "/" ? "/" + record.name : parentPath + "/" + record.name
        let fileID: FileIdentifier? = (record.dev != 0 && record.ino != 0)
            ? FileIdentifier(dev: record.dev, ino: record.ino)
            : nil

        return SearchResultItem(
            fileID: fileID,
            normalizedPath: fullPath,
            name: record.name,
            localizedDisplayName: displayName,
            parentPath: parentPath,
            fileExtension: ext,
            size: record.size,
            modifiedAt: Date(timeIntervalSince1970: TimeInterval(record.modifiedAt)),
            isDirectory: record.isDirectory,
            source: .fast,
            score: score,
            nameHighlights: highlights
        )
    }

    private func matchesFastFilter(_ filter: QueryFilter, record: CompactFileRecord, nowTimestamp: Int64) -> Bool {
        switch filter {
        case .extensions(let exts):
            let recExt = extensions.extensionString(for: record.extID)
            return exts.contains(recExt)

        case .size(let sizeFilter):
            return sizeFilter.matches(record.size)

        case .modified(let dateFilter):
            return dateFilter.matches(record.modifiedAt, now: Date(timeIntervalSince1970: TimeInterval(nowTimestamp)))

        case .pathPrefix(let prefix):
            let fullPath = fullPath(for: record)
            return fullPath.hasPrefix(prefix)

        case .builtinKind(let kind):
            if kind == .folder {
                return record.isDirectory && !record.isPackage
            }
            let recExt = extensions.extensionString(for: record.extID)
            return kind.extensions.contains(recExt)

        case .customKind, .content, .tag:
            return true
        }
    }

    // MARK: - UTF-8 Byte Helpers

    @inline(__always)
    private static func isASCIIAlphaNumeric(_ b: UInt8) -> Bool {
        (b >= 97 && b <= 122) || (b >= 65 && b <= 90) || (b >= 48 && b <= 57)
    }

    @inline(__always)
    private static func utf8FindBytes(_ needle: [UInt8], in haystack: UnsafeBufferPointer<UInt8>) -> Int? {
        let nLen = needle.count
        let hLen = haystack.count
        if nLen == 0 { return 0 }
        if nLen > hLen { return nil }
        let first = needle[0]
        let limit = hLen - nLen
        var i = 0
        while i <= limit {
            if haystack[i] == first {
                var j = 1
                while j < nLen && haystack[i + j] == needle[j] {
                    j += 1
                }
                if j == nLen { return i }
            }
            i += 1
        }
        return nil
    }

    @inline(__always)
    private static func utf8SubsequenceScore(query: [UInt8], in haystack: UnsafeBufferPointer<UInt8>) -> Float? {
        let qLen = query.count
        let hLen = haystack.count
        guard qLen > 0, qLen <= hLen else { return nil }
        var qi = 0
        var hi = 0
        var consecutive = 0
        var totalConsecutive = 0

        while qi < qLen && hi < hLen {
            if query[qi] == haystack[hi] {
                consecutive += 1
                totalConsecutive += consecutive
                qi += 1
            } else {
                consecutive = 0
            }
            hi += 1
        }
        guard qi == qLen else { return nil }
        return 150.0 + Float(totalConsecutive * 5)
    }

    // MARK: - Feature Indexing & Bitmask

    private func indexNameAndAliases(lowerName: String, aliases: [String], slot: UInt32) {
        seenTrigramScratch.removeAll(keepingCapacity: true)
        var seenFirstBytes = Set<UInt8>()
        seenFirstBytes.reserveCapacity(4)

        func processString(_ s: String) {
            let didContiguous: Bool = s.utf8.withContiguousStorageIfAvailable { buf in
                indexUTF8Features(buf, slot: slot, seenFirstBytes: &seenFirstBytes)
                return true
            } ?? false

            if !didContiguous {
                let bytes = Array(s.utf8)
                bytes.withUnsafeBufferPointer { buf in
                    indexUTF8Features(buf, slot: slot, seenFirstBytes: &seenFirstBytes)
                }
            }
        }

        processString(lowerName)
        for alias in aliases {
            processString(alias)
        }
    }

    private func indexUTF8Features(
        _ buf: UnsafeBufferPointer<UInt8>,
        slot: UInt32,
        seenFirstBytes: inout Set<UInt8>
    ) {
        if let first = buf.first, seenFirstBytes.insert(first).inserted {
            prefixBuckets[Int(first)].append(slot)
        }
        guard buf.count >= 3 else { return }
        for i in 0...(buf.count - 3) {
            let tg = (UInt32(buf[i]) << 16) | (UInt32(buf[i + 1]) << 8) | UInt32(buf[i + 2])
            if seenTrigramScratch.insert(tg).inserted {
                trigramMap[tg, default: []].append(slot)
            }
        }
    }

    public static func computeCharMask(_ lowerString: String) -> UInt64 {
        if let mask = lowerString.utf8.withContiguousStorageIfAvailable({ computeCharMask($0) }) {
            return mask
        }
        let bytes = Array(lowerString.utf8)
        return bytes.withUnsafeBufferPointer { computeCharMask($0) }
    }

    @inline(__always)
    public static func computeCharMask(_ bytes: UnsafeBufferPointer<UInt8>) -> UInt64 {
        var mask: UInt64 = 0
        for b in bytes {
            if b >= 97 && b <= 122 {
                mask |= (1 as UInt64) << UInt64(b - 97)
            } else if b >= 48 && b <= 57 {
                mask |= (1 as UInt64) << UInt64(26 + (b - 48))
            } else {
                mask |= (1 as UInt64) << UInt64(36 + (b % 28))
            }
        }
        return mask
    }

    public static func extractUTF8Trigrams(_ lowerString: String) -> [UInt32] {
        let bytes = Array(lowerString.utf8)
        guard bytes.count >= 3 else { return [] }
        var seen = Set<UInt32>()
        seen.reserveCapacity(bytes.count - 2)
        var result: [UInt32] = []
        result.reserveCapacity(bytes.count - 2)

        for i in 0...(bytes.count - 3) {
            let tg = (UInt32(bytes[i]) << 16) | (UInt32(bytes[i + 1]) << 8) | UInt32(bytes[i + 2])
            if seen.insert(tg).inserted {
                result.append(tg)
            }
        }
        return result
    }
}
