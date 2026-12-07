import Foundation
import Testing
@testable import SnapdexCore

@Suite("Bilingual App Search Tests")
struct BilingualAppSearchTests {
    @Test("Scans .lproj and InfoPlist.loctable app bundles and supports English, Chinese, and Pinyin queries")
    func testBilingualAndPinyinAppSearch() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("snapdex-bilingual-\(UUID().uuidString)", isDirectory: true)
        let snapshotURL = tempRoot.appendingPathComponent("index.snap")
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // 1. Mock WeChat.app using zh-Hans.lproj / en.lproj InfoPlist.strings
        let wechatRes = tempRoot.appendingPathComponent("WeChat.app/Contents/Resources", isDirectory: true)
        let wechatZh = wechatRes.appendingPathComponent("zh-Hans.lproj", isDirectory: true)
        let wechatEn = wechatRes.appendingPathComponent("en.lproj", isDirectory: true)
        try fm.createDirectory(at: wechatZh, withIntermediateDirectories: true)
        try fm.createDirectory(at: wechatEn, withIntermediateDirectories: true)

        let zhStrings: NSDictionary = ["CFBundleDisplayName": "微信", "CFBundleName": "微信"]
        let enStrings: NSDictionary = ["CFBundleDisplayName": "WeChat", "CFBundleName": "WeChat"]
        zhStrings.write(to: wechatZh.appendingPathComponent("InfoPlist.strings"), atomically: true)
        enStrings.write(to: wechatEn.appendingPathComponent("InfoPlist.strings"), atomically: true)

        // 2. Mock Calculator.app using InfoPlist.loctable
        let calcRes = tempRoot.appendingPathComponent("Calculator.app/Contents/Resources", isDirectory: true)
        try fm.createDirectory(at: calcRes, withIntermediateDirectories: true)
        let loctable: NSDictionary = [
            "zh_CN": ["CFBundleDisplayName": "计算器", "CFBundleName": "计算器"],
            "en": ["CFBundleDisplayName": "Calculator", "CFBundleName": "Calculator"]
        ]
        loctable.write(to: calcRes.appendingPathComponent("InfoPlist.loctable"), atomically: true)

        let engine = FastIndexEngine(snapshotURL: snapshotURL)
        let scan = engine.rebuildIndex(roots: [tempRoot.path])
        #expect(scan.scannedCount >= 2)

        // Verify English, Chinese, Full Pinyin, and Pinyin Initials all hit WeChat.app
        for query in ["wechat", "we", "微信", "weixin", "wx"] {
            let res = engine.search(ast: QueryParser.parse(query))
            #expect(res.items.contains { $0.name == "WeChat.app" && $0.localizedDisplayName == "微信" }, "Query '\(query)' should match WeChat.app")
        }

        // Verify English, Chinese, and Pinyin Initials hit Calculator.app
        for query in ["calculator", "计算器", "jisuanqi", "jsq"] {
            let res = engine.search(ast: QueryParser.parse(query))
            #expect(res.items.contains { $0.name == "Calculator.app" && $0.localizedDisplayName == "计算器" }, "Query '\(query)' should match Calculator.app")
        }

        // Verify v2 snapshot reload preserves bilingual & Pinyin aliases
        let reloaded = FastIndexEngine(snapshotURL: snapshotURL)
        #expect(reloaded.loadSnapshotIfAvailable())
        let reloadedZh = reloaded.search(ast: QueryParser.parse("微信"))
        #expect(reloadedZh.items.contains { $0.name == "WeChat.app" && $0.localizedDisplayName == "微信" })
        let reloadedEn = reloaded.search(ast: QueryParser.parse("wechat"))
        #expect(reloadedEn.items.contains { $0.name == "WeChat.app" && $0.localizedDisplayName == "微信" })
    }

    @Test("Extracts bilingual aliases from real system Calculator.app if present")
    func testRealSystemCalculatorExtraction() {
        let calcPath = "/System/Applications/Calculator.app"
        guard FileManager.default.fileExists(atPath: calcPath) else { return }
        let info = AppAliasExtractor.extract(forAppPath: calcPath)
        #expect(info.searchAliases.contains("calculator"))
        #expect(info.searchAliases.contains("计算器"))
        #expect(info.searchAliases.contains("jisuanqi"))
    }
}
