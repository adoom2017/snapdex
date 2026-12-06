import AppKit
import SwiftUI

/// AppKit-backed search field that preserves focus while intercepting Up/Down arrows,
/// Return/Cmd+Return, and Escape for seamless keyboard-driven file navigation.
struct SearchInputField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var fontSize: CGFloat = 17
    var focusTrigger: Int
    var onMoveUp: () -> Void
    var onMoveDown: () -> Void
    var onSubmit: (_ revealInFinder: Bool) -> Void
    var onEscape: () -> Void

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: fontSize, weight: .regular)
        field.placeholderString = placeholder
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingHead
        if let cell = field.cell as? NSTextFieldCell {
            cell.isScrollable = true
            cell.wraps = false
        }
        field.delegate = context.coordinator

        DispatchQueue.main.async {
            field.window?.makeFirstResponder(field)
        }
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self

        // Never overwrite while IME composition is active or when the text change originated from this field
        if let editor = nsView.currentEditor() as? NSTextView, editor.hasMarkedText() {
            return
        }
        if text != context.coordinator.lastSyncedText && nsView.stringValue != text {
            context.coordinator.lastSyncedText = text
            nsView.stringValue = text
            if let editor = nsView.currentEditor() as? NSTextView {
                let end = (text as NSString).length
                editor.selectedRange = NSRange(location: end, length: 0)
            }
        }

        if context.coordinator.lastFocusTrigger != focusTrigger {
            context.coordinator.lastFocusTrigger = focusTrigger
            DispatchQueue.main.async {
                nsView.window?.makeFirstResponder(nsView)
                nsView.currentEditor()?.selectAll(nil)
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SearchInputField
        var lastFocusTrigger: Int = 0
        var lastSyncedText: String = ""

        init(parent: SearchInputField) {
            self.parent = parent
            self.lastSyncedText = parent.text
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() {
                return
            }
            let current = field.stringValue
            lastSyncedText = current
            if parent.text != current {
                parent.text = current
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            switch commandSelector {
            case #selector(NSResponder.moveUp(_:)):
                parent.onMoveUp()
                return true
            case #selector(NSResponder.moveDown(_:)):
                parent.onMoveDown()
                return true
            case #selector(NSResponder.insertNewline(_:)):
                let reveal = NSEvent.modifierFlags.contains(.command)
                parent.onSubmit(reveal)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onEscape()
                return true
            default:
                return false
            }
        }
    }
}
