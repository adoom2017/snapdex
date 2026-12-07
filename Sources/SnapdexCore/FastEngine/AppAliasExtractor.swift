import CoreServices
import Foundation

public struct AppAliasInfo: Equatable, Sendable {
    public let localizedDisplayName: String?
    public let searchAliases: [String]

    public init(localizedDisplayName: String?, searchAliases: [String]) {
        self.localizedDisplayName = localizedDisplayName
        self.searchAliases = searchAliases
    }
}

/// Extracts bilingual (Chinese / English) display names, Spotlight alternate names,
/// and generated Pinyin full/initial aliases for `.app` bundles.
public enum AppAliasExtractor {
    private static let loctableLanguages = [
        "zh_CN", "zh-Hans", "zh_HK", "zh_TW", "zh-Hant", "en", "en_US", "Base"
    ]
    private static let lprojDirectories = [
        "zh-Hans.lproj", "zh_CN.lproj", "zh.lproj", "zh-Hant.lproj", "zh_TW.lproj", "en.lproj", "English.lproj", "Base.lproj"
    ]
    private static let nameKeys = ["CFBundleDisplayName", "CFBundleName"]

    public static func extract(forAppPath path: String) -> AppAliasInfo {
        let normalized = PathNormalizer.normalize(path)
        let url = URL(fileURLWithPath: normalized)
        let fileName = url.lastPathComponent
        let stem = fileName.hasSuffix(".app") ? String(fileName.dropLast(4)) : fileName
        let stemLower = stem.lowercased()

        var rawNames: [String] = []
        var preferredChineseName: String?
        var seenRaw = Set<String>()

        func addRaw(_ candidate: String?, isChinesePreferred: Bool = false) {
            guard let raw = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty else { return }
            let cleaned = raw.hasSuffix(".app") ? String(raw.dropLast(4)) : raw
            guard !cleaned.isEmpty else { return }
            if seenRaw.insert(cleaned).inserted {
                rawNames.append(cleaned)
            }
            if isChinesePreferred && preferredChineseName == nil && containsCJK(cleaned) {
                preferredChineseName = cleaned
            }
        }

        // 1. System-localized display name from FileManager
        let fmDisplay = FileManager.default.displayName(atPath: normalized)
        addRaw(fmDisplay, isChinesePreferred: true)

        // 2. InfoPlist.loctable (macOS 13+ system apps like Calculator, Notes, System Settings, Terminal)
        let loctablePath = normalized + "/Contents/Resources/InfoPlist.loctable"
        if let loctable = NSDictionary(contentsOfFile: loctablePath) as? [String: Any] {
            for lang in loctableLanguages {
                if let langDict = loctable[lang] as? [String: Any] {
                    let isZh = lang.hasPrefix("zh")
                    for key in nameKeys {
                        addRaw(langDict[key] as? String, isChinesePreferred: isZh)
                    }
                }
            }
        }

        // 3. Legacy/third-party .lproj/InfoPlist.strings (e.g. WeChat, DingTalk, Numbers)
        for lproj in lprojDirectories {
            let stringsPath = normalized + "/Contents/Resources/" + lproj + "/InfoPlist.strings"
            if let dict = NSDictionary(contentsOfFile: stringsPath) as? [String: Any] {
                let isZh = lproj.hasPrefix("zh")
                for key in nameKeys {
                    addRaw(dict[key] as? String, isChinesePreferred: isZh)
                }
            }
        }

        // 4. Contents/Info.plist (e.g. Visual Studio Code -> Code)
        let infoPlistPath = normalized + "/Contents/Info.plist"
        if let infoDict = NSDictionary(contentsOfFile: infoPlistPath) as? [String: Any] {
            for key in nameKeys {
                addRaw(infoDict[key] as? String, isChinesePreferred: false)
            }
        }

        // 5. Spotlight MDItem display & alternate names (fast cached lookup)
        if let mdItem = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) {
            let keys = [kMDItemDisplayName, "kMDItemAlternateNames" as CFString] as CFArray
            if let attrs = MDItemCopyAttributes(mdItem, keys) as? [String: Any] {
                addRaw(attrs[kMDItemDisplayName as String] as? String, isChinesePreferred: true)
                if let alts = attrs["kMDItemAlternateNames"] as? [String] {
                    for alt in alts {
                        addRaw(alt, isChinesePreferred: true)
                    }
                }
            }
        }

        // 6. Build lowercase search aliases + Pinyin full/initial aliases for CJK names
        var aliases: [String] = []
        var seenLower = Set<String>()
        seenLower.insert(fileName.lowercased())

        func addAlias(_ value: String) {
            let lower = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !lower.isEmpty, seenLower.insert(lower).inserted else { return }
            aliases.append(lower)
        }

        addAlias(stemLower)
        for name in rawNames {
            addAlias(name)
            if containsCJK(name) {
                let (fullPinyin, initials) = generatePinyin(for: name)
                if !fullPinyin.isEmpty {
                    addAlias(fullPinyin)
                }
                if initials.count >= 2 {
                    addAlias(initials)
                }
            }
        }

        let chosenDisplay: String?
        if let zh = preferredChineseName, zh.lowercased() != stemLower {
            chosenDisplay = zh
        } else if fmDisplay.lowercased() != fileName.lowercased() && fmDisplay.lowercased() != stemLower {
            chosenDisplay = fmDisplay
        } else {
            chosenDisplay = nil
        }

        return AppAliasInfo(localizedDisplayName: chosenDisplay, searchAliases: aliases)
    }

    public static func containsCJK(_ string: String) -> Bool {
        for scalar in string.unicodeScalars {
            let v = scalar.value
            if (v >= 0x4E00 && v <= 0x9FFF) || (v >= 0x3400 && v <= 0x4DBF) {
                return true
            }
        }
        return false
    }

    public static func generatePinyin(for text: String) -> (full: String, initials: String) {
        let mutable = NSMutableString(string: text) as CFMutableString
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
        let latin = (mutable as String).lowercased()

        let tokens = latin
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
        guard !tokens.isEmpty else { return ("", "") }

        let full = tokens.joined()
        var initials = ""
        initials.reserveCapacity(tokens.count)
        for token in tokens {
            if let first = token.first {
                initials.append(first)
            }
        }
        return (full, initials)
    }
}
