import Carbon.HIToolbox
import Foundation
import Observation

/// Registers and manages a system-wide Carbon global hotkey (default `⌥ Space`)
/// without requiring macOS Accessibility permissions.
@Observable
@MainActor
public final class GlobalHotKeyManager {
    private final class CallbackBox: @unchecked Sendable {
        var onTrigger: (@Sendable () -> Void)?
    }

    private static let signature: OSType = 0x53445848 // "SDXH"
    private static let hotKeyIDValue: UInt32 = 1

    public var shortcut: HotKeyShortcut {
        didSet {
            guard oldValue != shortcut else { return }
            shortcut.save(to: defaults)
            reregisterHotKeyIfNeeded()
        }
    }

    public var isEnabled: Bool {
        didSet {
            guard oldValue != isEnabled else { return }
            HotKeyShortcut.saveEnabled(isEnabled, to: defaults)
            reregisterHotKeyIfNeeded()
        }
    }

    public private(set) var isRegistered: Bool = false
    public private(set) var lastRegistrationError: String?

    @ObservationIgnored
    public var onTrigger: (@MainActor () -> Void)?

    @ObservationIgnored
    private let defaults: UserDefaults

    @ObservationIgnored
    private nonisolated(unsafe) var hotKeyRef: EventHotKeyRef?

    @ObservationIgnored
    private nonisolated(unsafe) var eventHandlerRef: EventHandlerRef?

    @ObservationIgnored
    private let callbackBox = CallbackBox()

    @ObservationIgnored
    private var isStarted: Bool = false

    @ObservationIgnored
    private var isSuspendedForRecording: Bool = false

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.shortcut = HotKeyShortcut.load(from: defaults)
        self.isEnabled = HotKeyShortcut.loadEnabled(from: defaults)
    }

    deinit {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }

    public func start() {
        guard !isStarted else {
            reregisterHotKeyIfNeeded()
            return
        }
        isStarted = true
        installEventHandlerIfNeeded()
        reregisterHotKeyIfNeeded()
    }

    public func stop() {
        unregisterHotKey()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
        isStarted = false
    }

    public func suspendForRecording() {
        isSuspendedForRecording = true
        unregisterHotKey()
    }

    public func resumeAfterRecording() {
        isSuspendedForRecording = false
        reregisterHotKeyIfNeeded()
    }

    public func resetToDefault() {
        shortcut = .defaultSummon
        isEnabled = true
        reregisterHotKeyIfNeeded()
    }

    // MARK: - Carbon Registration

    private func installEventHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }

        callbackBox.onTrigger = { [weak self] in
            Task { @MainActor [weak self] in
                self?.onTrigger?()
            }
        }

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, event, userData in
            guard let userData, let event else {
                return OSStatus(eventNotHandledErr)
            }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr,
                  hotKeyID.signature == GlobalHotKeyManager.signature,
                  hotKeyID.id == GlobalHotKeyManager.hotKeyIDValue else {
                return OSStatus(eventNotHandledErr)
            }

            let box = Unmanaged<CallbackBox>.fromOpaque(userData).takeUnretainedValue()
            box.onTrigger?()
            return noErr
        }

        var handler: EventHandlerRef?
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            Unmanaged.passUnretained(callbackBox).toOpaque(),
            &handler
        )
        if status == noErr {
            eventHandlerRef = handler
        } else {
            lastRegistrationError = "无法安装系统快捷键事件处理器 (错误码 \(status))"
        }
    }

    private func reregisterHotKeyIfNeeded() {
        unregisterHotKey()

        guard isStarted, isEnabled, !isSuspendedForRecording else {
            lastRegistrationError = nil
            return
        }

        guard shortcut.isValid else {
            lastRegistrationError = "快捷键无效，请至少配合 ⌘、⌥ 或 ⌃ 使用"
            return
        }

        installEventHandlerIfNeeded()

        let hotKeyID = EventHotKeyID(signature: Self.signature, id: Self.hotKeyIDValue)
        var newRef: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &newRef
        )

        if status == noErr, let newRef {
            hotKeyRef = newRef
            isRegistered = true
            lastRegistrationError = nil
        } else {
            isRegistered = false
            lastRegistrationError = "快捷键 \(shortcut.displayString) 可能已被系统（如聚焦搜索）或其他应用占用 (错误码 \(status))，请更换。"
        }
    }

    private func unregisterHotKey() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        isRegistered = false
    }
}
