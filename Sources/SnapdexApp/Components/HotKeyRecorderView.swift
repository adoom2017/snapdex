import AppKit
import Carbon.HIToolbox
import SnapdexCore
import SwiftUI

struct HotKeyRecorderView: View {
    @Bindable var hotKeyManager: GlobalHotKeyManager
    @State private var isRecording = false
    @State private var liveModifiersDisplay: String = ""
    @State private var validationHint: String?
    @State private var eventMonitor: Any?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    if isRecording {
                        stopRecording(restoreHotKey: true)
                    } else {
                        startRecording()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: isRecording ? "record.circle" : "keyboard")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(isRecording ? SnapdexTheme.amberOrange : SnapdexTheme.electricCyan)

                        Text(buttonTitle)
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(minWidth: 168)
                    .background(isRecording ? SnapdexTheme.amberOrange.opacity(0.14) : Color.primary.opacity(0.07))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(isRecording ? SnapdexTheme.amberOrange : Color.primary.opacity(0.14), lineWidth: 1)
                    )
                    .clipShape(.rect(cornerRadius: 8))
                }
                .buttonStyle(.plain)

                if isRecording {
                    Button("取消") {
                        stopRecording(restoreHotKey: true)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    Button("恢复默认 (⌥ Space)") {
                        validationHint = nil
                        hotKeyManager.resetToDefault()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(hotKeyManager.shortcut == .defaultSummon && hotKeyManager.isEnabled)
                }
            }

            if let validationHint {
                Text(validationHint)
                    .font(.caption2)
                    .foregroundStyle(SnapdexTheme.amberOrange)
            }
        }
        .onDisappear {
            stopRecording(restoreHotKey: true)
        }
    }

    private var buttonTitle: String {
        if isRecording {
            return liveModifiersDisplay.isEmpty ? "请按下快捷键组合…" : "\(liveModifiersDisplay) …"
        }
        return hotKeyManager.shortcut.displayString
    }

    private func startRecording() {
        validationHint = nil
        liveModifiersDisplay = ""
        isRecording = true
        hotKeyManager.suspendForRecording()

        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            let eventType = event.type
            let modifierFlags = event.modifierFlags
            let keyCode = UInt32(event.keyCode)
            let shouldConsume = MainActor.assumeIsolated {
                handleRecordedKey(type: eventType, modifierFlags: modifierFlags, keyCode: keyCode)
            }
            return shouldConsume ? nil : event
        }
    }

    private func handleRecordedKey(
        type: NSEvent.EventType,
        modifierFlags: NSEvent.ModifierFlags,
        keyCode: UInt32
    ) -> Bool {
        if type == .flagsChanged {
            let carbonMods = HotKeyShortcut.carbonModifiers(from: modifierFlags)
            liveModifiersDisplay = HotKeyShortcut.modifierSymbols(from: carbonMods).joined(separator: " ")
            return true
        }

        let carbonMods = HotKeyShortcut.carbonModifiers(from: modifierFlags)

        // Plain Escape cancels recording
        if keyCode == UInt32(kVK_Escape) && carbonMods == 0 {
            stopRecording(restoreHotKey: true)
            return true
        }

        let candidate = HotKeyShortcut(keyCode: keyCode, carbonModifiers: carbonMods)
        guard candidate.isValid else {
            validationHint = "请至少配合 ⌘、⌥ 或 ⌃ 使用（或使用 F1–F19 功能键）"
            return true
        }

        validationHint = nil
        hotKeyManager.shortcut = candidate
        hotKeyManager.isEnabled = true
        stopRecording(restoreHotKey: true)
        return true
    }

    private func stopRecording(restoreHotKey: Bool) {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        isRecording = false
        liveModifiersDisplay = ""
        if restoreHotKey {
            hotKeyManager.resumeAfterRecording()
        }
    }
}
