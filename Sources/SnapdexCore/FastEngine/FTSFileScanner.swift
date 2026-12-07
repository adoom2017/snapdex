import Foundation
import Darwin

public struct FTSScanResult: Sendable {
    public let store: CompactIndexStore
    public let scannedCount: Int
    public let permissionDeniedCount: Int
    public let elapsedMilliseconds: Double
}

/// High-speed POSIX `fts_open` filesystem scanner.
/// Reads `fts_path` (never `fts_name` flexible array) and normalizes `/System/Volumes/Data` prefixes.
public enum FTSFileScanner {
    public static let defaultExcludedDirectoryNames: Set<String> = [
        ".git",
        ".svn",
        ".hg",
        "node_modules",
        ".build",
        "DerivedData",
        ".Spotlight-V100",
        ".fseventsd",
        ".Trashes",
        ".Trash",
        "Caches"
    ]

    public static let packageExtensions: Set<String> = [
        "app", "framework", "bundle", "xcodeproj", "xcworkspace", "photoslibrary", "playground", "kext", "appex"
    ]

    public static func scan(
        roots: [String],
        excludedDirectoryNames: Set<String> = defaultExcludedDirectoryNames,
        onProgress: (@Sendable (Int) -> Void)? = nil
    ) -> FTSScanResult {
        let start = DispatchTime.now().uptimeNanoseconds
        let store = CompactIndexStore()
        var scannedCount = 0
        var permissionDeniedCount = 0

        let validRoots = roots
            .map { PathNormalizer.normalize($0) }
            .filter { FileManager.default.fileExists(atPath: $0) }

        guard !validRoots.isEmpty else {
            return FTSScanResult(store: store, scannedCount: 0, permissionDeniedCount: 0, elapsedMilliseconds: 0)
        }

        let cStrings = validRoots.compactMap { strdup($0) }
        defer { cStrings.forEach { free($0) } }
        var argv: [UnsafeMutablePointer<CChar>?] = cStrings.map { Optional($0) } + [nil]

        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR, nil) else {
            return FTSScanResult(store: store, scannedCount: 0, permissionDeniedCount: 0, elapsedMilliseconds: 0)
        }
        defer { fts_close(fts) }

        while let ent = fts_read(fts) {
            if Task.isCancelled { break }
            let info = Int32(ent.pointee.fts_info)

            if info == FTS_DNR {
                let err = ent.pointee.fts_errno
                if err == EACCES || err == EPERM {
                    permissionDeniedCount += 1
                }
                continue
            }

            guard info == FTS_F || info == FTS_D || info == FTS_SL else {
                continue
            }

            let rawPath = String(cString: ent.pointee.fts_path)
            let normalized = PathNormalizer.normalize(rawPath)
            let (parentPath, name, ext) = PathNormalizer.splitParentAndName(normalized)

            if info == FTS_D {
                if excludedDirectoryNames.contains(name) || normalized.hasPrefix("/System/Volumes") || normalized.hasPrefix("/private/var/vm") {
                    fts_set(fts, ent, FTS_SKIP)
                    continue
                }
            }

            let isDirectory = (info == FTS_D)
            let isPackage = isDirectory && packageExtensions.contains(ext)
            if isPackage {
                fts_set(fts, ent, FTS_SKIP)
            }

            var size: Int64 = 0
            var modifiedAt: Int64 = 0
            var dev: Int32 = 0
            var ino: UInt64 = 0

            if let statp = ent.pointee.fts_statp {
                size = isDirectory ? 0 : Int64(statp.pointee.st_size)
                modifiedAt = Int64(statp.pointee.st_mtimespec.tv_sec)
                dev = statp.pointee.st_dev
                ino = UInt64(statp.pointee.st_ino)
            }

            let appAlias: AppAliasInfo? = (isPackage && ext == "app")
                ? AppAliasExtractor.extract(forAppPath: normalized)
                : nil

            store.upsert(
                normalizedPath: normalized,
                name: name,
                parentPath: parentPath,
                fileExtension: ext,
                size: size,
                modifiedAt: modifiedAt,
                dev: dev,
                ino: ino,
                isDirectory: isDirectory,
                isHidden: name.hasPrefix("."),
                isPackage: isPackage,
                localizedDisplayName: appAlias?.localizedDisplayName,
                searchAliases: appAlias?.searchAliases ?? []
            )

            scannedCount += 1
            if scannedCount % 2500 == 0 {
                onProgress?(scannedCount)
            }
        }

        let end = DispatchTime.now().uptimeNanoseconds
        let elapsedMs = Double(end - start) / 1_000_000.0
        onProgress?(scannedCount)

        return FTSScanResult(
            store: store,
            scannedCount: scannedCount,
            permissionDeniedCount: permissionDeniedCount,
            elapsedMilliseconds: elapsedMs
        )
    }
}
