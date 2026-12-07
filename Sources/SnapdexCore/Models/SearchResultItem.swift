import Foundation

/// Indicates which engine(s) produced or enriched a search result.
public enum MatchSource: String, Sendable, Codable, Hashable {
    case fast
    case spotlight
    case merged
}

/// UTF-16 character range in `name` for highlight rendering.
public struct UTF16HighlightRange: Equatable, Sendable, Hashable {
    public let lowerBound: Int
    public let upperBound: Int

    public init(lowerBound: Int, upperBound: Int) {
        self.lowerBound = lowerBound
        self.upperBound = upperBound
    }
}

/// Unified search result item emitted by either engine and reconciled by `ResultMergerRanker`.
public struct SearchResultItem: Identifiable, Equatable, Sendable {
    /// Uses canonical normalized path as stable SwiftUI row identity to prevent flicker during streaming merges.
    public let id: String
    public let fileID: FileIdentifier?
    public let normalizedPath: String
    public let name: String
    public let localizedDisplayName: String?
    public let parentPath: String
    public let fileExtension: String
    public let size: Int64
    public let modifiedAt: Date
    public let isDirectory: Bool
    public var source: MatchSource
    public var score: Double
    public var nameHighlights: [UTF16HighlightRange]
    public var matchedSnippet: String?

    public init(
        fileID: FileIdentifier?,
        normalizedPath: String,
        name: String,
        localizedDisplayName: String? = nil,
        parentPath: String,
        fileExtension: String,
        size: Int64,
        modifiedAt: Date,
        isDirectory: Bool,
        source: MatchSource,
        score: Double,
        nameHighlights: [UTF16HighlightRange] = [],
        matchedSnippet: String? = nil
    ) {
        let canonical = PathNormalizer.normalize(normalizedPath)
        self.id = canonical
        self.fileID = fileID
        self.normalizedPath = canonical
        self.name = name
        self.localizedDisplayName = localizedDisplayName
        self.parentPath = parentPath
        self.fileExtension = fileExtension.lowercased()
        self.size = size
        self.modifiedAt = modifiedAt
        self.isDirectory = isDirectory
        self.source = source
        self.score = score
        self.nameHighlights = nameHighlights
        self.matchedSnippet = matchedSnippet
    }

    public var url: URL {
        URL(fileURLWithPath: normalizedPath)
    }
}
