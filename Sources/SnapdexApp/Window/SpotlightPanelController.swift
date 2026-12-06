import AppKit
import Observation
import SnapdexCore
import SwiftUI

/// Controls the Spotlight/Raycast-style floating search panel:
/// anchors top edge on the active screen, expands/collapses downward, and auto-hides on resign key.
@Observable
@MainActor
final class SpotlightPanelController: NSObject, NSWindowDelegate {
    let panelWidth: CGFloat = 700
    let collapsedHeight: CGFloat = 62

    var focusTrigger: Int = 0
    var showQuickLook: Bool = false
    private(set) var isVisible: Bool = false

    @ObservationIgnored
    var onOpenSettings: (@MainActor () -> Void)?

    @ObservationIgnored
    private var panel: FloatingLauncherPanel?

    @ObservationIgnored
    private var currentHeight: CGFloat = 62

    @ObservationIgnored
    private var lastResignHideNanos: UInt64 = 0

    func attach(
        coordinator: SearchCoordinator,
        hotKeyManager: GlobalHotKeyManager
    ) {
        guard panel == nil else { return }

        let initialRect = NSRect(x: 0, y: 0, width: panelWidth, height: collapsedHeight)
        let newPanel = FloatingLauncherPanel(contentRect: initialRect)
        newPanel.delegate = self

        newPanel.onOpenSettings = { [weak self] in
            self?.hide()
            self?.onOpenSettings?()
        }
        newPanel.onToggleQuickLook = { [weak self] in
            self?.showQuickLook.toggle()
        }
        newPanel.onToggleContentSearch = { [weak coordinator] in
            coordinator?.includeContentSearch.toggle()
        }
        newPanel.onRebuildIndex = { [weak coordinator] in
            coordinator?.rebuildIndex()
        }
        newPanel.onFocusInput = { [weak self] in
            self?.focusTrigger += 1
        }

        let rootView = FloatingLauncherView(
            coordinator: coordinator,
            hotKeyManager: hotKeyManager,
            panelController: self
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        newPanel.contentView = hostingView

        self.panel = newPanel
    }

    func toggle() {
        if let panel, panel.isVisible, panel.isKeyWindow {
            hide()
        } else {
            show()
        }
    }

    /// Toggles from status bar left-click with 220ms resign-key debounce
    /// so clicking the tray icon while the panel is open cleanly closes it instead of re-opening.
    func toggleFromStatusBar() {
        if !isVisible {
            let elapsedNanos = DispatchTime.now().uptimeNanoseconds &- lastResignHideNanos
            if lastResignHideNanos > 0 && elapsedNanos < 220_000_000 {
                return
            }
        }
        toggle()
    }

    func show() {
        guard let panel else { return }

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
        if let visible = screen?.visibleFrame {
            let x = round(visible.midX - panelWidth / 2)
            let topY = round(visible.maxY - visible.height * 0.20)
            let clampedHeight = min(currentHeight, max(collapsedHeight, visible.height - 80))
            let frame = NSRect(x: x, y: topY - clampedHeight, width: panelWidth, height: clampedHeight)
            panel.setFrame(frame, display: true)
        }

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        isVisible = true
        focusTrigger += 1
    }

    func hide() {
        panel?.orderOut(nil)
        isVisible = false
    }

    func updatePanelHeight(_ targetHeight: CGFloat) {
        let clampedTarget = max(collapsedHeight, round(targetHeight))
        currentHeight = clampedTarget
        guard let panel else { return }

        let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        let minBottomY = (screen?.visibleFrame.minY ?? 0) + 24
        let currentFrame = panel.frame
        let topY = currentFrame.maxY
        let maxAllowedHeight = max(collapsedHeight, topY - minBottomY)
        let finalHeight = min(clampedTarget, maxAllowedHeight)

        if abs(currentFrame.height - finalHeight) < 0.5 { return }

        let newFrame = NSRect(
            x: currentFrame.origin.x,
            y: topY - finalHeight,
            width: panelWidth,
            height: finalHeight
        )
        panel.setFrame(newFrame, display: true)
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        lastResignHideNanos = DispatchTime.now().uptimeNanoseconds
        hide()
    }
}
