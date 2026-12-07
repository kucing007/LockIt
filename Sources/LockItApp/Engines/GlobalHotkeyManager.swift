import Foundation
import Carbon.HIToolbox
import LockItCore

private let lockItHotKeySignature: OSType = 0x4C4B4954 // 'LKIT'

private func carbonHotKeyHandler(
    nextHandler: EventHandlerCallRef?,
    event: EventRef?,
    userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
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
    guard status == noErr, hotKeyID.signature == lockItHotKeySignature else {
        return OSStatus(eventNotHandledErr)
    }

    let id = hotKeyID.id
    let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
    MainActor.assumeIsolated {
        manager.handleHotKeyID(id)
    }
    return noErr
}

@MainActor
final class GlobalHotkeyManager {
    private var eventHandlerRef: EventHandlerRef?
    private var lockRef: EventHotKeyRef?
    private var blurLockRef: EventHotKeyRef?
    private var onLockTrigger: (@MainActor () -> Void)?
    private var onBlurLockTrigger: (@MainActor () -> Void)?

    /// Registers global unlocked hotkeys. Returns a human-readable warning message if registration
    /// failed or shortcuts collided, or `nil` when both hotkeys registered cleanly.
    @discardableResult
    func register(
        lockHotkey: HotkeySpec,
        blurLockHotkey: HotkeySpec,
        onLock: @escaping @MainActor () -> Void,
        onBlurLock: @escaping @MainActor () -> Void
    ) -> String? {
        unregisterHotKeysOnly()

        self.onLockTrigger = onLock
        self.onBlurLockTrigger = onBlurLock

        var warnings: [String] = []

        if eventHandlerRef == nil {
            var eventType = EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyPressed)
            )
            var handlerRef: EventHandlerRef?
            let selfPtr = Unmanaged.passUnretained(self).toOpaque()
            let installStatus = InstallEventHandler(
                GetApplicationEventTarget(),
                carbonHotKeyHandler,
                1,
                &eventType,
                selfPtr,
                &handlerRef
            )
            if installStatus == noErr {
                eventHandlerRef = handlerRef
            } else {
                warnings.append("Could not install Carbon hotkey handler (OSStatus \(installStatus)).")
            }
        }

        var newLockRef: EventHotKeyRef?
        let lockID = EventHotKeyID(signature: lockItHotKeySignature, id: 1)
        let lockStatus = RegisterEventHotKey(
            UInt32(lockHotkey.keyCode),
            lockHotkey.modifiers.carbonModifierMask,
            lockID,
            GetApplicationEventTarget(),
            0,
            &newLockRef
        )
        if lockStatus == noErr {
            lockRef = newLockRef
        } else {
            warnings.append("Failed to register Lock hotkey \(lockHotkey.displayLabel) (OSStatus \(lockStatus) — another app may claim it).")
        }

        if blurLockHotkey == lockHotkey {
            warnings.append("Lock and Privacy Blur hotkeys are identical (\(lockHotkey.displayLabel)); choose distinct shortcuts.")
        } else {
            var newBlurRef: EventHotKeyRef?
            let blurID = EventHotKeyID(signature: lockItHotKeySignature, id: 2)
            let blurStatus = RegisterEventHotKey(
                UInt32(blurLockHotkey.keyCode),
                blurLockHotkey.modifiers.carbonModifierMask,
                blurID,
                GetApplicationEventTarget(),
                0,
                &newBlurRef
            )
            if blurStatus == noErr {
                blurLockRef = newBlurRef
            } else {
                warnings.append("Failed to register Blur Lock hotkey \(blurLockHotkey.displayLabel) (OSStatus \(blurStatus)).")
            }
        }

        return warnings.isEmpty ? nil : warnings.joined(separator: " ")
    }

    func unregisterAll() {
        unregisterHotKeysOnly()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
        onLockTrigger = nil
        onBlurLockTrigger = nil
    }

    private func unregisterHotKeysOnly() {
        if let ref = lockRef {
            UnregisterEventHotKey(ref)
            lockRef = nil
        }
        if let ref = blurLockRef {
            UnregisterEventHotKey(ref)
            blurLockRef = nil
        }
    }

    fileprivate func handleHotKeyID(_ id: UInt32) {
        switch id {
        case 1:
            onLockTrigger?()
        case 2:
            onBlurLockTrigger?()
        default:
            break
        }
    }
}
