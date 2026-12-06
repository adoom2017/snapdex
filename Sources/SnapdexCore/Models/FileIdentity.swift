import Foundation
import Darwin

/// Uniquely identifies a filesystem object by device ID and inode number.
/// Used together with normalized paths to deduplicate results across fast and Spotlight engines.
public struct FileIdentifier: Hashable, Sendable, Codable {
    public let dev: Int32
    public let ino: UInt64

    public init(dev: Int32, ino: UInt64) {
        self.dev = dev
        self.ino = ino
    }

    public init?(stat st: stat) {
        let dev = st.st_dev
        let ino = UInt64(st.st_ino)
        guard dev != 0, ino != 0 else { return nil }
        self.dev = dev
        self.ino = ino
    }

    public var isValid: Bool {
        dev != 0 && ino != 0
    }

    /// Queries `lstat` for a normalized path without following symlinks.
    public static func fromPath(_ path: String) -> FileIdentifier? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        return FileIdentifier(stat: st)
    }
}

/// Normalizes macOS APFS volume paths so `/System/Volumes/Data/Users/...`
/// and `/Users/...` collapse to identical canonical paths.
public enum PathNormalizer {
    private static let dataVolumePrefix = "/System/Volumes/Data"
    private static let dataVolumeSlashPrefix = "/System/Volumes/Data/"

    public static func normalize(_ rawPath: String) -> String {
        guard !rawPath.isEmpty else { return "/" }

        var path = rawPath
        if path == dataVolumePrefix {
            path = "/"
        } else if path.hasPrefix(dataVolumeSlashPrefix) {
            path = String(path.dropFirst(dataVolumePrefix.count))
        }

        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }

    public static func splitParentAndName(_ normalizedPath: String) -> (parent: String, name: String, ext: String) {
        let path = normalize(normalizedPath)
        if path == "/" {
            return ("/", "/", "")
        }
        let nsPath = path as NSString
        let parent = nsPath.deletingLastPathComponent
        let name = nsPath.lastPathComponent
        let ext = (name as NSString).pathExtension.lowercased()
        return (parent.isEmpty ? "/" : parent, name, ext)
    }
}
