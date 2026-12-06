import Foundation

/// Represents a macOS Finder tag with an optional system color index (0...7).
public struct FinderTag: Hashable, Sendable, Codable {
    public let name: String
    public let colorIndex: Int?

    public init(name: String, colorIndex: Int? = nil) {
        self.name = name
        self.colorIndex = colorIndex
    }

    /// Parses raw Spotlight `kMDItemUserTags` values such as `"重要\n6"` or `"Work"`.
    public static func parse(rawTag: String) -> FinderTag? {
        let trimmed = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let parts = trimmed.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let tagName = String(parts[0]).trimmingCharacters(in: .whitespaces)
        guard !tagName.isEmpty else { return nil }

        var colorIdx: Int?
        if parts.count > 1, let parsed = Int(parts[1].trimmingCharacters(in: .whitespaces)) {
            colorIdx = parsed
        }
        return FinderTag(name: tagName, colorIndex: colorIdx)
    }
}

/// Lazily hydrated Spotlight metadata for visible rows and the selected preview item.
/// Never stored inside the fast in-memory index.
public struct RichFileMetadata: Equatable, Sendable, Codable {
    public var tags: [FinderTag]
    public var pixelWidth: Int?
    public var pixelHeight: Int?
    public var durationSeconds: Double?
    public var pageCount: Int?
    public var kindDescription: String?
    public var contentType: String?
    public var contentSnippet: String?

    public init(
        tags: [FinderTag] = [],
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil,
        durationSeconds: Double? = nil,
        pageCount: Int? = nil,
        kindDescription: String? = nil,
        contentType: String? = nil,
        contentSnippet: String? = nil
    ) {
        self.tags = tags
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.durationSeconds = durationSeconds
        self.pageCount = pageCount
        self.kindDescription = kindDescription
        self.contentType = contentType
        self.contentSnippet = contentSnippet
    }

    public static let empty = RichFileMetadata()

    public var dimensionsText: String? {
        guard let w = pixelWidth, let h = pixelHeight, w > 0, h > 0 else { return nil }
        return "\(w) × \(h)"
    }

    public var durationText: String? {
        guard let durationSeconds, durationSeconds > 0 else { return nil }
        let total = Int(durationSeconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    public var pagesText: String? {
        guard let pageCount, pageCount > 0 else { return nil }
        return "\(pageCount) 页"
    }
}
