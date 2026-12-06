import Foundation
import Testing
@testable import SnapdexCore

@Suite("FastIndexEngine Scanner, Snapshot, and 50k Benchmark Tests")
struct FastIndexEngineTests {
    @Test("Scans real directory tree, skips excluded & package internals, and persists snapshot")
    func testFTSScanSnapshotAndIncrementalUpdate() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("snapdex-fts-\(UUID().uuidString)", isDirectory: true)
        let snapshotURL = tempRoot.appendingPathComponent("snapshot.snap")
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let docsDir = tempRoot.appendingPathComponent("Docs", isDirectory: true)
        let gitDir = tempRoot.appendingPathComponent(".git", isDirectory: true)
        let appPkg = tempRoot.appendingPathComponent("Demo.app/Contents/MacOS", isDirectory: true)
        try fm.createDirectory(at: docsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: gitDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: appPkg, withIntermediateDirectories: true)

        let chineseFile = docsDir.appendingPathComponent("季度报告.pdf")
        let hiddenGitFile = gitDir.appendingPathComponent("config")
        let insidePkgFile = appPkg.appendingPathComponent("DemoBinary")

        try Data(repeating: 0x41, count: 2048).write(to: chineseFile)
        try Data("git".utf8).write(to: hiddenGitFile)
        try Data("bin".utf8).write(to: insidePkgFile)

        let engine = FastIndexEngine(snapshotURL: snapshotURL)
        let scan = engine.rebuildIndex(roots: [tempRoot.path])
        #expect(scan.scannedCount >= 3)

        // Should find Chinese filename
        let chineseHits = engine.search(ast: QueryParser.parse("季度"))
        #expect(chineseHits.items.contains { $0.name == "季度报告.pdf" })

        // Should skip .git internals and .app internals while indexing Demo.app itself
        let gitHits = engine.search(ast: QueryParser.parse("config"))
        #expect(!gitHits.items.contains { $0.normalizedPath.contains("/.git/") })

        let pkgInternalHits = engine.search(ast: QueryParser.parse("DemoBinary"))
        #expect(pkgInternalHits.items.isEmpty)

        let pkgHits = engine.search(ast: QueryParser.parse("Demo.app"))
        #expect(pkgHits.items.contains { $0.name == "Demo.app" })

        // Snapshot reload in a fresh engine
        let reloadedEngine = FastIndexEngine(snapshotURL: snapshotURL)
        #expect(reloadedEngine.loadSnapshotIfAvailable())
        let reloadedHits = reloadedEngine.search(ast: QueryParser.parse("季度"))
        #expect(reloadedHits.items.contains { $0.name == "季度报告.pdf" })

        // Incremental removal
        try fm.removeItem(at: chineseFile)
        reloadedEngine.applyIncrementalPaths([chineseFile.path])
        let afterDeleteHits = reloadedEngine.search(ast: QueryParser.parse("季度"))
        #expect(!afterDeleteHits.items.contains { $0.name == "季度报告.pdf" })
    }

    @Test("50,000 synthetic records search completes in milliseconds (1~10ms target)")
    func testFiftyThousandRecordsSearchLatency() {
        let store = CompactIndexStore()
        store.reserveCapacity(50_000)

        let extensions = ["pdf", "swift", "md", "png", "docx", "zip", "txt", "json"]
        let baseTime: Int64 = 1_760_000_000

        for i in 0..<50_000 {
            let ext = extensions[i % extensions.count]
            let folder = "/Users/alice/Workspace/Project\(i % 100)/Sub\(i % 10)"
            let name: String
            if i == 12_345 {
                name = "Q4_Annual_Report_Final.pdf"
            } else if i == 23_456 {
                name = "季度财务总结报告.pdf"
            } else {
                name = "document_item_\(i)_alpha.\(ext)"
            }
            let size: Int64 = (i % 50 == 0) ? Int64(15 * 1024 * 1024 + i) : Int64(4096 + (i % 1024))
            store.upsert(
                normalizedPath: "\(folder)/\(name)",
                name: name,
                parentPath: folder,
                fileExtension: ext,
                size: size,
                modifiedAt: baseTime - Int64(i * 10),
                dev: 16777220,
                ino: UInt64(100_000 + i),
                isDirectory: false,
                isHidden: false,
                isPackage: false
            )
        }

        let engine = FastIndexEngine()
        engine.replaceStore(store)

        let keywordRes = engine.search(ast: QueryParser.parse("report"))
        #expect(keywordRes.items.contains { $0.name == "Q4_Annual_Report_Final.pdf" })
        #expect(keywordRes.elapsedMilliseconds < 25.0)

        let chineseRes = engine.search(ast: QueryParser.parse("季度"))
        #expect(chineseRes.items.contains { $0.name == "季度财务总结报告.pdf" })
        #expect(chineseRes.elapsedMilliseconds < 25.0)

        let filterRes = engine.search(ast: QueryParser.parse("ext:pdf size:greater than 10mb"))
        #expect(!filterRes.items.isEmpty)
        #expect(filterRes.items.allSatisfy { $0.fileExtension == "pdf" && $0.size > 10 * 1024 * 1024 })
        #expect(filterRes.elapsedMilliseconds < 25.0)

        print(String(
            format: "[Benchmark 50k] keyword=%.2f ms, chinese=%.2f ms, ext+size=%.2f ms",
            keywordRes.elapsedMilliseconds,
            chineseRes.elapsedMilliseconds,
            filterRes.elapsedMilliseconds
        ))
    }

    @Test("1-char, 2-char, 3-char, and non-matching English queries stay fast on 50,000 records")
    func testShortAndFuzzyEnglishSearchLatency() {
        let store = CompactIndexStore()
        store.reserveCapacity(50_000)

        let prefixes = ["alpha", "report", "config", "project", "document", "readme", "snap", "beta"]
        let baseTime: Int64 = 1_760_000_000

        for i in 0..<50_000 {
            let p = prefixes[i % prefixes.count]
            let name = i == 42_000 ? "a_special_note.txt" : "\(p)_file_\(i).swift"
            let folder = "/Users/alice/Dev/Mod\(i % 50)"
            store.upsert(
                normalizedPath: "\(folder)/\(name)",
                name: name,
                parentPath: folder,
                fileExtension: i == 42_000 ? "txt" : "swift",
                size: 2048,
                modifiedAt: baseTime - Int64(i),
                dev: 1,
                ino: UInt64(i + 1),
                isDirectory: false,
                isHidden: false,
                isPackage: false
            )
        }

        let engine = FastIndexEngine()
        engine.replaceStore(store)

        let oneChar = engine.search(ast: QueryParser.parse("a"))
        #expect(!oneChar.items.isEmpty)
        #expect(oneChar.elapsedMilliseconds < 15.0)

        let twoChar = engine.search(ast: QueryParser.parse("re"))
        #expect(twoChar.items.contains { $0.name.lowercased().hasPrefix("re") })
        #expect(twoChar.elapsedMilliseconds < 15.0)

        let threeChar = engine.search(ast: QueryParser.parse("con"))
        #expect(threeChar.items.contains { $0.name.lowercased().hasPrefix("con") })
        #expect(threeChar.elapsedMilliseconds < 15.0)

        let noMatch = engine.search(ast: QueryParser.parse("zxqv"))
        #expect(noMatch.items.isEmpty)
        #expect(noMatch.elapsedMilliseconds < 15.0)

        print(String(
            format: "[Benchmark 50k English] 1-char=%.2f ms, 2-char=%.2f ms, 3-char=%.2f ms, no-match=%.2f ms",
            oneChar.elapsedMilliseconds,
            twoChar.elapsedMilliseconds,
            threeChar.elapsedMilliseconds,
            noMatch.elapsedMilliseconds
        ))
    }
}
