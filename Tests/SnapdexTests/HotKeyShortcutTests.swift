import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import SnapdexCore

@Suite("HotKeyShortcut and GlobalHotKeyManager Tests")
struct HotKeyShortcutTests {
    @Test("Default summon shortcut is Option + Space")
    func testDefaultShortcut() {
        let def = HotKeyShortcut.defaultSummon
        #expect(def.keyCode == UInt32(kVK_Space))
        #expect(def.carbonModifiers == UInt32(optionKey))
        #expect(def.displayString == "⌥ Space")
        #expect(def.isValid)
    }

    @Test("Modifier conversion, HIG display string, and validity rules")
    func testModifiersAndValidity() {
        let cmdSpace = HotKeyShortcut(
            keyCode: UInt32(kVK_Space),
            carbonModifiers: HotKeyShortcut.carbonModifiers(from: [.command])
        )
        #expect(cmdSpace.displayString == "⌘ Space")
        #expect(cmdSpace.cocoaModifiers.contains(.command))
        #expect(cmdSpace.isValid)

        let ctrlShiftK = HotKeyShortcut(
            keyCode: UInt32(kVK_ANSI_K),
            carbonModifiers: HotKeyShortcut.carbonModifiers(from: [.control, .shift])
        )
        #expect(ctrlShiftK.displayString == "⌃ ⇧ K")
        #expect(ctrlShiftK.isValid)

        let plainA = HotKeyShortcut(keyCode: UInt32(kVK_ANSI_A), carbonModifiers: 0)
        #expect(!plainA.isValid)

        let shiftA = HotKeyShortcut(keyCode: UInt32(kVK_ANSI_A), carbonModifiers: UInt32(shiftKey))
        #expect(!shiftA.isValid)

        let f5 = HotKeyShortcut(keyCode: UInt32(kVK_F5), carbonModifiers: 0)
        #expect(f5.isValid)
        #expect(f5.displayString == "F5")
    }

    @Test("Persists and reloads custom shortcut in UserDefaults")
    func testUserDefaultsPersistence() {
        let suiteName = "com.snapdex.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(HotKeyShortcut.load(from: defaults) == .defaultSummon)
        #expect(HotKeyShortcut.loadEnabled(from: defaults) == true)

        let custom = HotKeyShortcut(keyCode: UInt32(kVK_ANSI_S), carbonModifiers: UInt32(optionKey | cmdKey))
        custom.save(to: defaults)
        HotKeyShortcut.saveEnabled(false, to: defaults)

        #expect(HotKeyShortcut.load(from: defaults) == custom)
        #expect(HotKeyShortcut.loadEnabled(from: defaults) == false)
    }

    @MainActor
    @Test("GlobalHotKeyManager lifecycle: start, suspend, resume, disable, reset")
    func testGlobalHotKeyManagerLifecycle() {
        let suiteName = "com.snapdex.mgr.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let manager = GlobalHotKeyManager(defaults: defaults)
        #expect(manager.shortcut == .defaultSummon)
        #expect(manager.isEnabled)

        manager.start()
        manager.suspendForRecording()
        #expect(!manager.isRegistered)

        manager.resumeAfterRecording()
        manager.isEnabled = false
        #expect(!manager.isRegistered)

        let custom = HotKeyShortcut(keyCode: UInt32(kVK_ANSI_J), carbonModifiers: UInt32(controlKey | optionKey))
        manager.shortcut = custom
        manager.isEnabled = true

        manager.resetToDefault()
        #expect(manager.shortcut == .defaultSummon)
        #expect(manager.isEnabled)

        manager.stop()
        #expect(!manager.isRegistered)
    }
}
