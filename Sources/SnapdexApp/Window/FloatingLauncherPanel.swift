import AppKit

/// Borderless, floating, non-activating NSPanel modeled after Spotlight and Raycast.
/// Can become key/main so the search field accepts keyboard input immediately over any desktop or full-screen app.
@MainActor
final class FloatingLauncherPanel: NSPanel {
    var onOpenSettings: (@MainActor () -> Void)?
    var onToggleQuickLook: (@MainActor () -> Void)?
    var onToggleContentSearch: (@MainActor () -> Void)?
    var onRebuildIndex: (@MainActor () -> Void)?
    var onFocusInput: (@MainActor () -> Void)?

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if flags == .command {
            switch chars {
            case ",":
                onOpenSettings?()
                return true
            case "y":
                onToggleQuickLook?()
                return true
            case "r":
                onRebuildIndex?()
                return true
            case "f":
                onFocusInput?()
                return true
            default:
                break
            }
        } else if flags == [.command, .shift], chars == "c" {
            onToggleContentSearch?()
            return true
        }

        return super.performKeyEquivalent(with: event)
    }
}
