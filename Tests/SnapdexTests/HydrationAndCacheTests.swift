import Foundation
import Testing
@testable import SnapdexCore

@Suite("LRUCache and MetadataHydrator Tests")
struct HydrationAndCacheTests {
    @Test("LRUCache evicts least recently used entry")
    func testLRUCacheEvictionOrder() {
        let cache = LRUCache<String, Int>(capacity: 2)
        cache.insert(1, forKey: "a")
        cache.insert(2, forKey: "b")
        // Touch "a" so "b" becomes least recently used
        #expect(cache.value(forKey: "a") == 1)
        cache.insert(3, forKey: "c")

        #expect(cache.count == 2)
        #expect(cache.value(forKey: "a") == 1)
        #expect(cache.value(forKey: "b") == nil)
        #expect(cache.value(forKey: "c") == 3)
    }

    @Test("MetadataHydrator fetches and caches real local file metadata")
    func testMetadataHydratorCachesRealFile() async throws {
        let fm = FileManager.default
        let tempFile = fm.temporaryDirectory.appendingPathComponent("snapdex-hydrate-\(UUID().uuidString).md")
        try Data("# Snapdex Test\nThis document tests lazy hydration snippet extraction.".utf8).write(to: tempFile)
        defer { try? fm.removeItem(at: tempFile) }

        let hydrator = MetadataHydrator(capacity: 32)
        #expect(hydrator.cachedCount == 0)

        let meta = await hydrator.hydrateWithSnippet(for: tempFile.path, highlightTerms: ["hydration"])
        #expect(hydrator.cachedCount == 1)
        #expect(meta.contentSnippet?.contains("hydration") == true)
        #expect(hydrator.cachedMetadata(for: tempFile.path) != nil)
    }
}
