import AppKit
import Carbon.HIToolbox
import Foundation

/// Represents a global hotkey combination (virtual keyCode + Carbon modifier mask).
public struct HotKeyShortcut: Equatable, Hashable, Codable, Sendable {
    public let keyCode: UInt32
    public let carbonModifiers: UInt32

    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers & Self.supportedCarbonModifiersMask
    }

    /// Default summon hotkey: `⌥ Space` (Option + Space).
    public static let defaultSummon = HotKeyShortcut(
        keyCode: UInt32(kVK_Space),
        carbonModifiers: UInt32(optionKey)
    )

    public static let presets: [(title: String, shortcut: HotKeyShortcut)] = [
        ("⌥ Space (默认)", defaultSummon),
        ("⌃ Space", HotKeyShortcut(keyCode: UInt32(kVK_Space), carbonModifiers: UInt32(controlKey))),
        ("⌥ ⌘ Space", HotKeyShortcut(keyCode: UInt32(kVK_Space), carbonModifiers: UInt32(optionKey | cmdKey))),
        ("⌘ Space", HotKeyShortcut(keyCode: UInt32(kVK_Space), carbonModifiers: UInt32(cmdKey)))
    ]

    private static let supportedCarbonModifiersMask: UInt32 = UInt32(cmdKey | optionKey | controlKey | shiftKey)

    public var cocoaModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if (carbonModifiers & UInt32(controlKey)) != 0 { flags.insert(.control) }
        if (carbonModifiers & UInt32(optionKey)) != 0 { flags.insert(.option) }
        if (carbonModifiers & UInt32(shiftKey)) != 0 { flags.insert(.shift) }
        if (carbonModifiers & UInt32(cmdKey)) != 0 { flags.insert(.command) }
        return flags
    }

    public static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var mask: UInt32 = 0
        if flags.contains(.control) { mask |= UInt32(controlKey) }
        if flags.contains(.option) { mask |= UInt32(optionKey) }
        if flags.contains(.shift) { mask |= UInt32(shiftKey) }
        if flags.contains(.command) { mask |= UInt32(cmdKey) }
        return mask
    }

    /// Requires at least one primary modifier (`⌘`, `⌥`, or `⌃`), unless the key is a function key (`F1`–`F19`).
    public var isValid: Bool {
        let primaryMask = UInt32(cmdKey | optionKey | controlKey)
        if (carbonModifiers & primaryMask) != 0 {
            return true
        }
        return Self.functionKeyCodes.contains(keyCode)
    }

    /// Apple HIG modifier order: `⌃` `⌥` `⇧` `⌘` + KeyName.
    public var displayString: String {
        var parts = Self.modifierSymbols(from: carbonModifiers)
        parts.append(Self.keyName(for: keyCode))
        return parts.joined(separator: " ")
    }

    public static func modifierSymbols(from carbonModifiers: UInt32) -> [String] {
        var symbols: [String] = []
        if (carbonModifiers & UInt32(controlKey)) != 0 { symbols.append("⌃") }
        if (carbonModifiers & UInt32(optionKey)) != 0 { symbols.append("⌥") }
        if (carbonModifiers & UInt32(shiftKey)) != 0 { symbols.append("⇧") }
        if (carbonModifiers & UInt32(cmdKey)) != 0 { symbols.append("⌘") }
        return symbols
    }

    // MARK: - UserDefaults Persistence

    public static let shortcutDefaultsKey = "com.snapdex.summonHotKey"
    public static let enabledDefaultsKey = "com.snapdex.summonHotKeyEnabled"

    public static func load(from defaults: UserDefaults = .standard) -> HotKeyShortcut {
        guard let data = defaults.data(forKey: shortcutDefaultsKey),
              let decoded = try? JSONDecoder().decode(HotKeyShortcut.self, from: data),
              decoded.isValid else {
            return .defaultSummon
        }
        return decoded
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.shortcutDefaultsKey)
        }
    }

    public static func loadEnabled(from defaults: UserDefaults = .standard) -> Bool {
        if defaults.object(forKey: enabledDefaultsKey) == nil {
            return true
        }
        return defaults.bool(forKey: enabledDefaultsKey)
    }

    public static func saveEnabled(_ enabled: Bool, to defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: enabledDefaultsKey)
    }

    // MARK: - Key Code Mapping

    private static let functionKeyCodes: Set<UInt32> = [
        UInt32(kVK_F1), UInt32(kVK_F2), UInt32(kVK_F3), UInt32(kVK_F4),
        UInt32(kVK_F5), UInt32(kVK_F6), UInt32(kVK_F7), UInt32(kVK_F8),
        UInt32(kVK_F9), UInt32(kVK_F10), UInt32(kVK_F11), UInt32(kVK_F12),
        UInt32(kVK_F13), UInt32(kVK_F14), UInt32(kVK_F15), UInt32(kVK_F16),
        UInt32(kVK_F17), UInt32(kVK_F18), UInt32(kVK_F19)
    ]

    public static func keyName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "Return"
        case kVK_Tab: return "Tab"
        case kVK_Escape: return "Esc"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Grave: return "`"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        case kVK_F13: return "F13"
        case kVK_F14: return "F14"
        case kVK_F15: return "F15"
        case kVK_F16: return "F16"
        case kVK_F17: return "F17"
        case kVK_F18: return "F18"
        case kVK_F19: return "F19"
        default: return "Key(\(keyCode))"
        }
    }
}
