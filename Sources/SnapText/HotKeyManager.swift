import Carbon
import Combine
import Foundation
import SnapTextCore

@MainActor
final class HotKeyManager: ObservableObject {
    @Published private(set) var registrationError: String?

    var onTrigger: (() -> Void)?

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRef: EventHotKeyRef?
    private var currentShortcut: HotKeyShortcut?
    private var isSuspended = false

    private static let hotKeySignature: OSType = 0x534E5054 // 'SNPT'
    private static let hotKeyIDValue: UInt32 = 1

    init() {
        installEventHandler()
    }

    @discardableResult
    func register(_ shortcut: HotKeyShortcut) -> Bool {
        currentShortcut = shortcut
        registrationError = nil

        guard shortcut.isValid else {
            unregisterCurrentHotKey()
            registrationError = "Shortcut must include Command, Option, or Control."
            return false
        }

        if isSuspended {
            return true
        }

        return registerCarbonHotKey(shortcut)
    }

    func suspend() {
        guard !isSuspended else { return }
        isSuspended = true
        unregisterCurrentHotKey()
    }

    func resume() {
        guard isSuspended else { return }
        isSuspended = false
        if let shortcut = currentShortcut, shortcut.isValid {
            _ = registerCarbonHotKey(shortcut)
        }
    }

    func tearDown() {
        unregisterCurrentHotKey()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    private func installEventHandler() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let userData = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            Self.carbonEventCallback,
            1,
            &eventSpec,
            userData,
            &eventHandlerRef
        )

        if status != noErr {
            registrationError = "Could not install hotkey event handler (error \(status))."
        }
    }

    private func registerCarbonHotKey(_ shortcut: HotKeyShortcut) -> Bool {
        unregisterCurrentHotKey()

        let hotKeyID = EventHotKeyID(
            signature: Self.hotKeySignature,
            id: Self.hotKeyIDValue
        )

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
            registrationError = nil
            return true
        } else {
            hotKeyRef = nil
            registrationError = "Could not register \(shortcut.displayString) (error \(status)). It may conflict with a system shortcut."
            return false
        }
    }

    private func unregisterCurrentHotKey() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
    }

    private func handleHotKeyTriggered() {
        guard !isSuspended else { return }
        onTrigger?()
    }

    private static let carbonEventCallback: EventHandlerUPP = { _, eventRef, userData in
        guard let eventRef, let userData else {
            return OSStatus(eventNotHandledErr)
        }

        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(
            eventRef,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )

        guard status == noErr,
              hotKeyID.signature == HotKeyManager.hotKeySignature,
              hotKeyID.id == HotKeyManager.hotKeyIDValue else {
            return OSStatus(eventNotHandledErr)
        }

        let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
        Task { @MainActor in
            manager.handleHotKeyTriggered()
        }
        return noErr
    }
}
