import AppKit
import SnapdexCore
import SwiftUI

@MainActor
final class SnapdexAppRuntime {
    static let shared = SnapdexAppRuntime()

    let coordinator = SearchCoordinator()
    let hotKeyManager = GlobalHotKeyManager()
    let panelController = SpotlightPanelController()
    let statusBarController = StatusBarController()
    let settingsWindowController = SettingsWindowController()

    private var didConfigure = false

    private init() {}

    func start() {
        guard !didConfigure else { return }
        didConfigure = true

        panelController.onOpenSettings = { [weak self] in
            self?.showSettings()
        }
        panelController.attach(coordinator: coordinator, hotKeyManager: hotKeyManager)

        statusBarController.start(
            coordinator: coordinator,
            hotKeyManager: hotKeyManager,
            onLeftClick: { [weak self] in
                self?.panelController.toggleFromStatusBar()
            },
            onOpenSettings: { [weak self] in
                self?.showSettings()
            }
        )

        coordinator.bootstrap()

        hotKeyManager.onTrigger = { [weak self] in
            self?.panelController.toggle()
        }
        hotKeyManager.start()
        panelController.show()
    }

    func showSettings() {
        panelController.hide()
        settingsWindowController.show(coordinator: coordinator, hotKeyManager: hotKeyManager)
    }
}

@MainActor
final class SnapdexAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        SnapdexAppRuntime.shared.start()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SnapdexAppRuntime.shared.panelController.show()
        return false
    }
}

@main
struct SnapdexApp: App {
    @NSApplicationDelegateAdaptor(SnapdexAppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("设置与快捷键…") {
                    SnapdexAppRuntime.shared.showSettings()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}
