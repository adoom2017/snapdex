import Foundation
import Testing
@testable import SnapdexCore

@Suite("FileIdentity and PathNormalizer Tests")
struct FileIdentityTests {
    @Test("Strips /System/Volumes/Data prefix consistently")
    func testPathNormalization() {
        #expect(PathNormalizer.normalize("/System/Volumes/Data/Users/alice/report.pdf") == "/Users/alice/report.pdf")
        #expect(PathNormalizer.normalize("/Users/alice/report.pdf/") == "/Users/alice/report.pdf")
        #expect(PathNormalizer.normalize("/System/Volumes/Data") == "/")
        #expect(PathNormalizer.normalize("/") == "/")
    }

    @Test("Splits parent, name, and lowercase extension")
    func testSplitParentAndName() {
        let parts = PathNormalizer.splitParentAndName("/System/Volumes/Data/Users/alice/Report.PDF")
        #expect(parts.parent == "/Users/alice")
        #expect(parts.name == "Report.PDF")
        #expect(parts.ext == "pdf")
    }

    @Test("FinderTag parses color suffix properly")
    func testFinderTagParsing() {
        let colored = FinderTag.parse(rawTag: "重要\n6")
        #expect(colored?.name == "重要")
        #expect(colored?.colorIndex == 6)

        let plain = FinderTag.parse(rawTag: "Work")
        #expect(plain?.name == "Work")
        #expect(plain?.colorIndex == nil)
    }
}
