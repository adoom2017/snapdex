import AppKit
import SnapdexCore

/// Manages the persistent macOS menu bar (system tray) icon:
/// - Left-click: toggles the floating search bar immediately
/// - Right-click (or Ctrl+click): presents native NSMenu with status, settings, index rebuild, and quit
@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private weak var coordinator: SearchCoordinator?
    private weak var hotKeyManager: GlobalHotKeyManager?
    private var onLeftClick: (@MainActor () -> Void)?
    private var onOpenSettings: (@MainActor () -> Void)?

    func start(
        coordinator: SearchCoordinator,
        hotKeyManager: GlobalHotKeyManager,
        onLeftClick: @escaping @MainActor () -> Void,
        onOpenSettings: @escaping @MainActor () -> Void
    ) {
        self.coordinator = coordinator
        self.hotKeyManager = hotKeyManager
        self.onLeftClick = onLeftClick
        self.onOpenSettings = onOpenSettings

        guard statusItem == nil else { return }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = Self.makeTemplateIcon()
            button.imagePosition = .imageOnly
            button.toolTip = "瞬索 Snapdex（左键搜索 / 右键菜单）"
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        self.statusItem = item
    }

    @objc
    private func handleStatusItemClick(_ sender: Any?) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp
            || (event?.modifierFlags.contains(.control) == true)

        if isRightClick {
            presentContextMenu()
        } else {
            onLeftClick?()
        }
    }

    private func presentContextMenu() {
        guard let statusItem, let button = statusItem.button else { return }
        let menu = buildMenu()
        menu.delegate = self
        statusItem.menu = menu
        button.performClick(nil)
    }

    func menuDidClose(_ menu: NSMenu) {
        statusItem?.menu = nil
    }

    // MARK: - NSMenu Construction

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let hotKeyHint = (hotKeyManager?.isEnabled == true)
            ? " (\(hotKeyManager?.shortcut.displayString ?? ""))"
            : ""
        let summonItem = NSMenuItem(
            title: "唤起瞬索搜索\(hotKeyHint)",
            action: #selector(actionSummonSearch),
            keyEquivalent: ""
        )
        summonItem.target = self
        menu.addItem(summonItem)

        menu.addItem(.separator())

        // Live index status (disabled informational row)
        let statusTitle: String
        if let coordinator {
            if coordinator.isSnapshotLoading {
                statusTitle = "状态: 正在后台加载内存索引…"
            } else if coordinator.isIndexing {
                statusTitle = "状态: 正在建库 (\(coordinator.indexedFileCount.formatted()) 条)…"
            } else if coordinator.isFastIndexAvailable {
                statusTitle = "内存索引已就绪: \(coordinator.indexedFileCount.formatted()) 条"
            } else {
                statusTitle = "状态: Spotlight 兜底模式"
            }
        } else {
            statusTitle = "瞬索 Snapdex"
        }
        let statusRow = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        statusRow.isEnabled = false
        menu.addItem(statusRow)

        let contentToggle = NSMenuItem(
            title: "同时搜内容",
            action: #selector(actionToggleContentSearch),
            keyEquivalent: ""
        )
        contentToggle.target = self
        contentToggle.state = (coordinator?.includeContentSearch == true) ? .on : .off
        menu.addItem(contentToggle)

        let rebuildItem = NSMenuItem(
            title: "重建内存索引",
            action: #selector(actionRebuildIndex),
            keyEquivalent: ""
        )
        rebuildItem.target = self
        rebuildItem.isEnabled = !(coordinator?.isIndexing ?? false)
        menu.addItem(rebuildItem)

        if coordinator?.effectiveHasFullDiskAccess == false {
            let fdaItem = NSMenuItem(
                title: "授予完全磁盘访问权限…",
                action: #selector(actionOpenFDASettings),
                keyEquivalent: ""
            )
            fdaItem.target = self
            menu.addItem(fdaItem)
        }

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: "设置与快捷键…",
            action: #selector(actionOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.keyEquivalentModifierMask = .command
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(
            title: "退出瞬索 Snapdex",
            action: #selector(actionQuit),
            keyEquivalent: "q"
        )
        quitItem.keyEquivalentModifierMask = .command
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    // MARK: - Menu Actions

    @objc private func actionSummonSearch() {
        onLeftClick?()
    }

    @objc private func actionToggleContentSearch() {
        coordinator?.includeContentSearch.toggle()
    }

    @objc private func actionRebuildIndex() {
        coordinator?.rebuildIndex()
    }

    @objc private func actionOpenFDASettings() {
        coordinator?.openFullDiskAccessSettings()
    }

    @objc private func actionOpenSettings() {
        onOpenSettings?()
    }

    @objc private func actionQuit() {
        NSApp.terminate(nil)
    }

    // MARK: - Template Vector Icon (18x18pt)

    private static func makeTemplateIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState()
            ctx.translateBy(x: rect.midX - 0.5, y: rect.midY - 0.5)
            ctx.rotate(by: -15.0 * .pi / 180.0)

            let lensR: CGFloat = 5.4
            let lensRect = CGRect(x: -lensR, y: -lensR, width: lensR * 2, height: lensR * 2)

            // Magnifying glass rim
            ctx.setStrokeColor(NSColor.labelColor.cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: lensRect)

            // Handle
            ctx.setLineCap(.round)
            ctx.setLineWidth(1.8)
            ctx.move(to: CGPoint(x: lensR * 0.72, y: lensR * 0.72))
            ctx.addLine(to: CGPoint(x: lensR * 1.46, y: lensR * 1.46))
            ctx.strokePath()

            // Sharp lightning bolt inside the lens
            let bolt = CGMutablePath()
            bolt.move(to: CGPoint(x: 0.9, y: -3.4))
            bolt.addLine(to: CGPoint(x: -1.7, y: 0.3))
            bolt.addLine(to: CGPoint(x: 0.25, y: 0.3))
            bolt.addLine(to: CGPoint(x: -0.9, y: 3.5))
            bolt.addLine(to: CGPoint(x: 1.75, y: -0.3))
            bolt.addLine(to: CGPoint(x: -0.2, y: -0.3))
            bolt.closeSubpath()

            ctx.setFillColor(NSColor.labelColor.cgColor)
            ctx.addPath(bolt)
            ctx.fillPath()

            ctx.restoreGState()
            return true
        }
        image.isTemplate = true
        return image
    }
}
