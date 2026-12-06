import CoreServices
import Foundation
import os

/// Lazily hydrates heavy Spotlight metadata (`kMDItemUserTags`, dimensions, duration,
/// page count, kind, and optional content snippet) on demand for visible rows and selected items.
public final class MetadataHydrator: @unchecked Sendable {
    private let cache: LRUCache<String, RichFileMetadata>
    private let inFlightLock = OSAllocatedUnfairLock(initialState: [String: Task<RichFileMetadata, Never>]())
    private let workerQueue = DispatchQueue(label: "com.snapdex.hydration", qos: .utility, attributes: .concurrent)

    public init(capacity: Int = 512) {
        self.cache = LRUCache<String, RichFileMetadata>(capacity: capacity)
    }

    public var cachedCount: Int {
        cache.count
    }

    public func cachedMetadata(for normalizedPath: String) -> RichFileMetadata? {
        cache.value(forKey: PathNormalizer.normalize(normalizedPath))
    }

    public func clearCache() {
        cache.removeAll()
    }

    /// Returns cached metadata immediately or asynchronously queries `MDItemCreateWithURL`.
    public func hydrate(for normalizedPath: String) async -> RichFileMetadata {
        let canonical = PathNormalizer.normalize(normalizedPath)
        if let cached = cache.value(forKey: canonical) {
            return cached
        }

        let existingTask = inFlightLock.withLock { $0[canonical] }
        if let existingTask {
            return await existingTask.value
        }

        let task = Task<RichFileMetadata, Never> {
            let metadata = await withCheckedContinuation { continuation in
                workerQueue.async {
                    let fetched = Self.fetchMetadataSync(for: canonical)
                    continuation.resume(returning: fetched)
                }
            }
            self.cache.insert(metadata, forKey: canonical)
            self.inFlightLock.withLock { _ = $0.removeValue(forKey: canonical) }
            return metadata
        }

        inFlightLock.withLock { $0[canonical] = task }
        return await task.value
    }

    /// Fetches rich metadata plus a contextual text snippet around matching terms for the preview pane.
    public func hydrateWithSnippet(for normalizedPath: String, highlightTerms: [String]) async -> RichFileMetadata {
        let canonical = PathNormalizer.normalize(normalizedPath)
        var base = await hydrate(for: canonical)
        guard !highlightTerms.isEmpty else { return base }

        if base.contentSnippet == nil {
            let snippet = await withCheckedContinuation { continuation in
                workerQueue.async {
                    let extracted = Self.extractSnippetSync(for: canonical, terms: highlightTerms)
                    continuation.resume(returning: extracted)
                }
            }
            if let snippet {
                base.contentSnippet = snippet
                cache.insert(base, forKey: canonical)
            }
        }
        return base
    }

    // MARK: - CoreServices MDItem Extraction

    private static func fetchMetadataSync(for path: String) -> RichFileMetadata {
        let url = URL(fileURLWithPath: path)
        var tags: [FinderTag] = []
        var pixelWidth: Int?
        var pixelHeight: Int?
        var durationSeconds: Double?
        var pageCount: Int?
        var kindDescription: String?
        var contentType: String?

        if let mdItem = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) {
            let keys: [CFString] = [
                "kMDItemUserTags" as CFString,
                kMDItemPixelWidth,
                kMDItemPixelHeight,
                kMDItemDurationSeconds,
                kMDItemNumberOfPages,
                kMDItemKind,
                kMDItemContentType
            ]

            if let dict = MDItemCopyAttributes(mdItem, keys as CFArray) as? [String: Any] {
                if let rawTags = dict["kMDItemUserTags"] as? [String] {
                    tags = rawTags.compactMap { FinderTag.parse(rawTag: $0) }
                }
                pixelWidth = (dict[kMDItemPixelWidth as String] as? NSNumber)?.intValue
                pixelHeight = (dict[kMDItemPixelHeight as String] as? NSNumber)?.intValue
                durationSeconds = (dict[kMDItemDurationSeconds as String] as? NSNumber)?.doubleValue
                pageCount = (dict[kMDItemNumberOfPages as String] as? NSNumber)?.intValue
                kindDescription = dict[kMDItemKind as String] as? String
                contentType = dict[kMDItemContentType as String] as? String
            }
        }

        // Fallback to URL resource values for Finder tags if Spotlight didn't return them
        if tags.isEmpty,
           let resourceValues = try? url.resourceValues(forKeys: [.tagNamesKey]),
           let tagNames = resourceValues.tagNames {
            tags = tagNames.compactMap { FinderTag.parse(rawTag: $0) }
        }

        return RichFileMetadata(
            tags: tags,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            durationSeconds: durationSeconds,
            pageCount: pageCount,
            kindDescription: kindDescription,
            contentType: contentType,
            contentSnippet: nil
        )
    }

    private static func extractSnippetSync(for path: String, terms: [String]) -> String? {
        let cleanedTerms = terms.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !cleanedTerms.isEmpty else { return nil }

        let url = URL(fileURLWithPath: path)
        var textContent: String?

        if let mdItem = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL),
           let mdText = MDItemCopyAttribute(mdItem, kMDItemTextContent) as? String,
           !mdText.isEmpty {
            textContent = mdText
        } else if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
                  let size = (attrs[.size] as? NSNumber)?.int64Value,
                  size > 0 && size <= 512 * 1024 {
            let ext = url.pathExtension.lowercased()
            let textExts: Set<String> = ["txt", "md", "markdown", "swift", "py", "js", "ts", "json", "yaml", "yml", "toml", "csv", "log", "html", "css", "xml"]
            if textExts.contains(ext), let data = try? Data(contentsOf: url), let utf8 = String(data: data, encoding: .utf8) {
                textContent = utf8
            }
        }

        guard let fullText = textContent, !fullText.isEmpty else { return nil }

        for term in cleanedTerms {
            if let range = fullText.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) {
                let start = fullText.index(range.lowerBound, offsetBy: -55, limitedBy: fullText.startIndex) ?? fullText.startIndex
                let end = fullText.index(range.upperBound, offsetBy: 85, limitedBy: fullText.endIndex) ?? fullText.endIndex
                let slice = fullText[start..<end]
                    .replacingOccurrences(of: "\n", with: " ")
                    .replacingOccurrences(of: "\r", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let prefix = start > fullText.startIndex ? "…" : ""
                let suffix = end < fullText.endIndex ? "…" : ""
                return prefix + slice + suffix
            }
        }
        return nil
    }
}
