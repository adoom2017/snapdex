import Foundation

public enum SizeFilter: Equatable, Sendable {
    case greaterThan(Int64)
    case greaterThanOrEqual(Int64)
    case lessThan(Int64)
    case lessThanOrEqual(Int64)
    case equal(Int64)
    case range(ClosedRange<Int64>)

    public func matches(_ bytes: Int64) -> Bool {
        switch self {
        case .greaterThan(let threshold):
            return bytes > threshold
        case .greaterThanOrEqual(let threshold):
            return bytes >= threshold
        case .lessThan(let threshold):
            return bytes < threshold
        case .lessThanOrEqual(let threshold):
            return bytes <= threshold
        case .equal(let target):
            return bytes == target
        case .range(let bounds):
            return bounds.contains(bytes)
        }
    }

    public var displayText: String {
        switch self {
        case .greaterThan(let b): return "> \(Self.formatBytes(b))"
        case .greaterThanOrEqual(let b): return ">= \(Self.formatBytes(b))"
        case .lessThan(let b): return "< \(Self.formatBytes(b))"
        case .lessThanOrEqual(let b): return "<= \(Self.formatBytes(b))"
        case .equal(let b): return "= \(Self.formatBytes(b))"
        case .range(let r): return "\(Self.formatBytes(r.lowerBound))..\(Self.formatBytes(r.upperBound))"
        }
    }

    private static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .binary)
    }
}

public enum DateFilter: Equatable, Sendable {
    case after(Date)
    case before(Date)
    case withinDays(Int)

    public func matches(_ timestamp: Int64, now: Date = Date()) -> Bool {
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        switch self {
        case .after(let minDate):
            return date >= minDate
        case .before(let maxDate):
            return date <= maxDate
        case .withinDays(let days):
            let cutoff = now.addingTimeInterval(-TimeInterval(days) * 86_400)
            return date >= cutoff
        }
    }

    public var displayText: String {
        switch self {
        case .withinDays(0):
            return "今天"
        case .withinDays(let d):
            return "近 \(d) 天"
        case .after(let d):
            return "晚于 \(Self.shortDateFormatter.string(from: d))"
        case .before(let d):
            return "早于 \(Self.shortDateFormatter.string(from: d))"
        }
    }

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

public enum BuiltinFileKind: String, CaseIterable, Equatable, Sendable {
    case folder
    case app
    case pdf
    case image
    case audio
    case video
    case code
    case document
    case archive
    case markdown

    public var displayName: String {
        switch self {
        case .folder: return "文件夹"
        case .app: return "应用"
        case .pdf: return "PDF"
        case .image: return "图片"
        case .audio: return "音频"
        case .video: return "视频"
        case .code: return "代码"
        case .document: return "文档"
        case .archive: return "压缩包"
        case .markdown: return "Markdown"
        }
    }

    public var extensions: Set<String> {
        switch self {
        case .folder: return []
        case .app: return ["app"]
        case .pdf: return ["pdf"]
        case .image: return ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tiff", "bmp", "svg", "raw", "icns"]
        case .audio: return ["mp3", "wav", "aac", "flac", "m4a", "ogg", "aiff", "opus"]
        case .video: return ["mp4", "mov", "mkv", "avi", "webm", "m4v", "flv"]
        case .code: return ["swift", "py", "js", "ts", "tsx", "jsx", "rs", "go", "c", "cpp", "h", "hpp", "java", "kt", "rb", "sh", "zsh", "json", "yaml", "yml", "toml", "sql", "html", "css"]
        case .document: return ["doc", "docx", "pages", "rtf", "txt", "xls", "xlsx", "numbers", "ppt", "pptx", "key", "csv", "pdf", "md"]
        case .archive: return ["zip", "tar", "gz", "bz2", "xz", "7z", "rar", "dmg", "pkg"]
        case .markdown: return ["md", "markdown", "mdx"]
        }
    }

    public static func fromAlias(_ raw: String) -> BuiltinFileKind? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch key {
        case "folder", "dir", "directory", "文件夹", "目录":
            return .folder
        case "app", "application", "应用", "程序":
            return .app
        case "pdf":
            return .pdf
        case "image", "img", "photo", "picture", "图片", "图像", "照片":
            return .image
        case "audio", "music", "sound", "音频", "音乐":
            return .audio
        case "video", "movie", "视频", "影片":
            return .video
        case "code", "source", "代码", "源码":
            return .code
        case "doc", "document", "文档":
            return .document
        case "archive", "zip", "压缩包":
            return .archive
        case "md", "markdown":
            return .markdown
        default:
            return nil
        }
    }
}

public enum QueryFilter: Equatable, Sendable {
    case extensions([String])
    case size(SizeFilter)
    case modified(DateFilter)
    case pathPrefix(String)
    case builtinKind(BuiltinFileKind)
    case customKind(String)
    case content(String)
    case tag(String)

    /// Indicates whether the in-memory fast index can evaluate this filter directly.
    public var isFastCapable: Bool {
        switch self {
        case .extensions, .size, .modified, .pathPrefix, .builtinKind:
            return true
        case .customKind, .content, .tag:
            return false
        }
    }

    public var badgeLabel: String {
        switch self {
        case .extensions(let exts):
            return "EXT: \(exts.joined(separator: ","))"
        case .size(let filter):
            return "SIZE: \(filter.displayText)"
        case .modified(let filter):
            return "DATE: \(filter.displayText)"
        case .pathPrefix(let path):
            return "PATH: \(path)"
        case .builtinKind(let kind):
            return "KIND: \(kind.displayName)"
        case .customKind(let kind):
            return "KIND: \(kind)"
        case .content(let text):
            return "CONTENT: \(text)"
        case .tag(let tag):
            return "TAG: \(tag)"
        }
    }
}

public struct QueryAST: Equatable, Sendable {
    public let rawQuery: String
    public let keywords: [String]
    public let filters: [QueryFilter]

    public init(rawQuery: String, keywords: [String], filters: [QueryFilter]) {
        self.rawQuery = rawQuery
        self.keywords = keywords
        self.filters = filters
    }

    public static let empty = QueryAST(rawQuery: "", keywords: [], filters: [])

    public var isEmpty: Bool {
        keywords.isEmpty && filters.isEmpty
    }

    public var fastFilters: [QueryFilter] {
        filters.filter { $0.isFastCapable }
    }

    public var slowFilters: [QueryFilter] {
        filters.filter { !$0.isFastCapable }
    }

    public var hasFastCriteria: Bool {
        !keywords.isEmpty || !fastFilters.isEmpty
    }

    public var hasSlowCriteria: Bool {
        !slowFilters.isEmpty
    }
}
