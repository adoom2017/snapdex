import AppKit
import SnapdexCore
import SwiftUI

/// Manages a single reusable NSWindow hosting `SettingsView` so Settings can be reliably
/// opened from the status bar context menu, floating panel gear icon, `⌘,`, or App menu.
@MainActor
final class SettingsWindowController {
    private var window: NSWindow?

    func show(coordinator: SearchCoordinator, hotKeyManager: GlobalHotKeyManager) {
        if let existing = window {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let hosting = NSHostingController(
            rootView: SettingsView(coordinator: coordinator, hotKeyManager: hotKeyManager)
        )
        let newWindow = NSWindow(contentViewController: hosting)
        newWindow.title = "瞬索 Snapdex 设置"
        newWindow.styleMask = [.titled, .closable, .miniaturizable]
        newWindow.isReleasedWhenClosed = false
        newWindow.setContentSize(NSSize(width: 560, height: 470))
        newWindow.center()

        self.window = newWindow
        NSApp.activate(ignoringOtherApps: true)
        newWindow.makeKeyAndOrderFront(nil)
    }
}
