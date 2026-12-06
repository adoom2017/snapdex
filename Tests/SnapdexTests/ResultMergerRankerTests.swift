import Foundation
import Testing
@testable import SnapdexCore

@Suite("ResultMergerRanker Deduplication and Intersection Tests")
struct ResultMergerRankerTests {
    @Test("Deduplicates /System/Volumes/Data and (dev, ino) without shifting existing fast rows")
    func testDualKeyDeduplicationPreservesOrder() {
        let fastItem1 = SearchResultItem(
            fileID: FileIdentifier(dev: 16777220, ino: 9001),
            normalizedPath: "/Users/alice/report.pdf",
            name: "report.pdf",
            parentPath: "/Users/alice",
            fileExtension: "pdf",
            size: 1200,
            modifiedAt: Date(),
            isDirectory: false,
            source: .fast,
            score: 900
        )
        let fastItem2 = SearchResultItem(
            fileID: FileIdentifier(dev: 16777220, ino: 9002),
            normalizedPath: "/Users/alice/notes.md",
            name: "notes.md",
            parentPath: "/Users/alice",
            fileExtension: "md",
            size: 500,
            modifiedAt: Date(),
            isDirectory: false,
            source: .fast,
            score: 800
        )

        // Spotlight returns the same file 1 via /System/Volumes/Data prefix and a new content-matched file 3
        let slowDup = SearchResultItem(
            fileID: FileIdentifier(dev: 16777220, ino: 9001),
            normalizedPath: "/System/Volumes/Data/Users/alice/report.pdf",
            name: "report.pdf",
            parentPath: "/Users/alice",
            fileExtension: "pdf",
            size: 1200,
            modifiedAt: Date(),
            isDirectory: false,
            source: .spotlight,
            score: 260,
            matchedSnippet: "...annual report summary..."
        )
        let slowNew = SearchResultItem(
            fileID: FileIdentifier(dev: 16777220, ino: 9003),
            normalizedPath: "/Users/alice/budget.xlsx",
            name: "budget.xlsx",
            parentPath: "/Users/alice",
            fileExtension: "xlsx",
            size: 4000,
            modifiedAt: Date(),
            isDirectory: false,
            source: .spotlight,
            score: 260
        )

        let merged = ResultMergerRanker.mergeStreaming(
            existing: [fastItem1, fastItem2],
            incomingSlowBatch: [slowDup, slowNew]
        )

        #expect(merged.count == 3)
        #expect(merged[0].normalizedPath == "/Users/alice/report.pdf")
        #expect(merged[0].source == .merged)
        #expect(merged[0].matchedSnippet == "...annual report summary...")
        #expect(merged[1].normalizedPath == "/Users/alice/notes.md")
        #expect(merged[2].normalizedPath == "/Users/alice/budget.xlsx")
        #expect(merged[2].source == .spotlight)
    }

    @Test("Dual-engine intersection keeps only overlapping files")
    func testDualIntersection() {
        let fastA = SearchResultItem(
            fileID: FileIdentifier(dev: 1, ino: 10),
            normalizedPath: "/Users/alice/report_a.pdf",
            name: "report_a.pdf",
            parentPath: "/Users/alice",
            fileExtension: "pdf",
            size: 100,
            modifiedAt: Date(),
            isDirectory: false,
            source: .fast,
            score: 750
        )
        let fastB = SearchResultItem(
            fileID: FileIdentifier(dev: 1, ino: 20),
            normalizedPath: "/Users/alice/report_b.pdf",
            name: "report_b.pdf",
            parentPath: "/Users/alice",
            fileExtension: "pdf",
            size: 100,
            modifiedAt: Date(),
            isDirectory: false,
            source: .fast,
            score: 740
        )

        let slowB = SearchResultItem(
            fileID: FileIdentifier(dev: 1, ino: 20),
            normalizedPath: "/Users/alice/report_b.pdf",
            name: "report_b.pdf",
            parentPath: "/Users/alice",
            fileExtension: "pdf",
            size: 100,
            modifiedAt: Date(),
            isDirectory: false,
            source: .spotlight,
            score: 260
        )
        let slowC = SearchResultItem(
            fileID: FileIdentifier(dev: 1, ino: 30),
            normalizedPath: "/Users/alice/unrelated.pdf",
            name: "unrelated.pdf",
            parentPath: "/Users/alice",
            fileExtension: "pdf",
            size: 100,
            modifiedAt: Date(),
            isDirectory: false,
            source: .spotlight,
            score: 260
        )

        let intersection = ResultMergerRanker.intersect(
            fastCandidates: [fastA, fastB],
            slowResults: [slowB, slowC]
        )

        #expect(intersection.count == 1)
        #expect(intersection[0].normalizedPath == "/Users/alice/report_b.pdf")
        #expect(intersection[0].source == .merged)
    }
}
