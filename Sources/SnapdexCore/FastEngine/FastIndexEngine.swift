import Darwin
import Foundation
import os

public struct FastSearchResponse: Sendable {
    public let items: [SearchResultItem]
    public let elapsedMilliseconds: Double
    public let totalIndexedCount: Int
}

/// Manages the in-memory `CompactIndexStore`, snapshot persistence, and incremental updates.
public final class FastIndexEngine: @unchecked Sendable {
    private enum IncrementalOp {
        case upsert(
            normalizedPath: String,
            name: String,
            parentPath: String,
            ext: String,
            size: Int64,
            modifiedAt: Int64,
            dev: Int32,
            ino: UInt64,
            isDir: Bool,
            isHidden: Bool,
            isPkg: Bool,
            localizedDisplayName: String?,
            searchAliases: [String]
        )
        case remove(normalizedPath: String)
    }

    private let storeLock = OSAllocatedUnfairLock(initialState: CompactIndexStore())
    private let snapshotURL: URL
    private let fsMonitor = FSEventsMonitor()

    public init(snapshotURL: URL = IndexSnapshotCodec.defaultSnapshotURL()) {
        self.snapshotURL = snapshotURL
    }

    public var indexedCount: Int {
        storeLock.withLock { $0.activeCount }
    }

    public var isAvailable: Bool {
        indexedCount > 0
    }

    public func replaceStore(_ newStore: CompactIndexStore) {
        storeLock.withLock { $0 = newStore }
    }

    @discardableResult
    public func loadSnapshotIfAvailable() -> Bool {
        guard FileManager.default.fileExists(atPath: snapshotURL.path) else { return false }
        do {
            let loaded = try IndexSnapshotCodec.load(from: snapshotURL)
            storeLock.withLock { $0 = loaded }
            return loaded.activeCount > 0
        } catch {
            return false
        }
    }

    public func saveSnapshot() {
        let current = storeLock.withLock { $0 }
        try? IndexSnapshotCodec.save(current, to: snapshotURL)
    }

    public func rebuildIndex(
        roots: [String],
        excludedDirectoryNames: Set<String> = FTSFileScanner.defaultExcludedDirectoryNames,
        onProgress: (@Sendable (Int) -> Void)? = nil
    ) -> FTSScanResult {
        let result = FTSFileScanner.scan(
            roots: roots,
            excludedDirectoryNames: excludedDirectoryNames,
            onProgress: onProgress
        )
        storeLock.withLock { $0 = result.store }
        try? IndexSnapshotCodec.save(result.store, to: snapshotURL)
        return result
    }

    public func startMonitoring(roots: [String], onUpdated: (@Sendable (Int) -> Void)? = nil) {
        fsMonitor.start(roots: roots) { [weak self] changedPaths in
            guard let self else { return }
            self.applyIncrementalPaths(changedPaths)
            onUpdated?(self.indexedCount)
        }
    }

    public func stopMonitoring() {
        fsMonitor.stop()
    }

    public func applyIncrementalPaths(_ rawPaths: [String]) {
        guard !rawPaths.isEmpty else { return }
        let uniquePaths = Set(rawPaths.map { PathNormalizer.normalize($0) })

        // Perform all lstat syscalls outside storeLock so searches are never blocked by disk I/O
        var ops: [IncrementalOp] = []
        ops.reserveCapacity(uniquePaths.count)

        for path in uniquePaths {
            var st = stat()
            if lstat(path, &st) == 0 {
                let (parentPath, name, ext) = PathNormalizer.splitParentAndName(path)
                if FTSFileScanner.defaultExcludedDirectoryNames.contains(name) { continue }
                let isDir = (st.st_mode & S_IFMT) == S_IFDIR
                let isPkg = isDir && FTSFileScanner.packageExtensions.contains(ext)
                let appAlias: AppAliasInfo? = (isPkg && ext == "app")
                    ? AppAliasExtractor.extract(forAppPath: path)
                    : nil
                ops.append(.upsert(
                    normalizedPath: path,
                    name: name,
                    parentPath: parentPath,
                    ext: ext,
                    size: isDir ? 0 : Int64(st.st_size),
                    modifiedAt: Int64(st.st_mtimespec.tv_sec),
                    dev: st.st_dev,
                    ino: UInt64(st.st_ino),
                    isDir: isDir,
                    isHidden: name.hasPrefix("."),
                    isPkg: isPkg,
                    localizedDisplayName: appAlias?.localizedDisplayName,
                    searchAliases: appAlias?.searchAliases ?? []
                ))
            } else {
                ops.append(.remove(normalizedPath: path))
            }
        }

        guard !ops.isEmpty else { return }
        let opsSnapshot = ops

        storeLock.withLock { store in
            for op in opsSnapshot {
                switch op {
                case .upsert(
                    let normalizedPath,
                    let name,
                    let parentPath,
                    let ext,
                    let size,
                    let modifiedAt,
                    let dev,
                    let ino,
                    let isDir,
                    let isHidden,
                    let isPkg,
                    let localizedDisplayName,
                    let searchAliases
                ):
                    store.upsert(
                        normalizedPath: normalizedPath,
                        name: name,
                        parentPath: parentPath,
                        fileExtension: ext,
                        size: size,
                        modifiedAt: modifiedAt,
                        dev: dev,
                        ino: ino,
                        isDirectory: isDir,
                        isHidden: isHidden,
                        isPackage: isPkg,
                        localizedDisplayName: localizedDisplayName,
                        searchAliases: searchAliases
                    )
                case .remove(let normalizedPath):
                    store.remove(normalizedPath: normalizedPath)
                }
            }
        }
    }

    public func search(
        ast: QueryAST,
        limit: Int = 200,
        isCancelled: (@Sendable () -> Bool)? = nil
    ) -> FastSearchResponse {
        let start = DispatchTime.now().uptimeNanoseconds
        let (items, count) = storeLock.withLock { store in
            (store.search(ast: ast, limit: limit, isCancelled: isCancelled), store.activeCount)
        }
        let end = DispatchTime.now().uptimeNanoseconds
        let elapsedMs = Double(end - start) / 1_000_000.0
        return FastSearchResponse(items: items, elapsedMilliseconds: elapsedMs, totalIndexedCount: count)
    }
}
