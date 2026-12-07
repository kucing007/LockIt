import Foundation

public enum EventCategory: Sendable, Equatable {
    case keyDown
    case keyUp
    case flagsChanged
    case mouseMove
    case mouseClick
    case scroll
    case gesture
    case systemDefined
    case other

    public var isSignificantTamperInput: Bool {
        switch self {
        case .keyDown, .mouseClick, .gesture, .systemDefined:
            return true
        case .keyUp, .flagsChanged, .mouseMove, .scroll, .other:
            return false
        }
    }
}

public struct EventInspection: Sendable, Equatable {
    public let category: EventCategory
    public let sourceUnixPID: Int64
    public let keyCode: UInt16?
    public let modifiers: HotkeyModifiers
    public let isAutoRepeat: Bool
    public let isKnownRemapper: Bool
    /// During `.authenticating`, indicates whether pointer coordinates lie inside the active
    /// system authentication dialog (`coreautha` / `CoreServicesUIAgent` / `SecurityAgent`).
    /// `nil` means bounds were unavailable/untested.
    public let isInsideAuthWindow: Bool?
    /// During `.authenticating`, indicates pointer entered a forbidden edge zone (Menu Bar, Dock, Hot Corner).
    public let isInRestrictedScreenZone: Bool
    /// During `.authenticating`, reflects `IsSecureEventInputEnabled()` so printable typing
    /// only passes when the OS password field actually holds secure input focus.
    public let isSecureInputActive: Bool

    public init(
        category: EventCategory,
        sourceUnixPID: Int64,
        keyCode: UInt16? = nil,
        modifiers: HotkeyModifiers = [],
        isAutoRepeat: Bool = false,
        isKnownRemapper: Bool = false,
        isInsideAuthWindow: Bool? = nil,
        isInRestrictedScreenZone: Bool = false,
        isSecureInputActive: Bool = false
    ) {
        self.category = category
        self.sourceUnixPID = sourceUnixPID
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.isAutoRepeat = isAutoRepeat
        self.isKnownRemapper = isKnownRemapper
        self.isInsideAuthWindow = isInsideAuthWindow
        self.isInRestrictedScreenZone = isInRestrictedScreenZone
        self.isSecureInputActive = isSecureInputActive
    }
}

public struct TapPolicySnapshot: Sendable, Equatable {
    public let state: LockState
    public let strictInputLock: Bool
    public let defaultMode: VisualMode
    public let lockHotkey: HotkeySpec
    public let blurLockHotkey: HotkeySpec
    /// True briefly right after engaging lock (~400ms) so held/bounced lock-chord keys cannot immediately self-unlock.
    public let isLockReleaseGraceActive: Bool
    /// Physical keyCodes that were down at lock-engage time; their release (`keyUp`) passes once to avoid stuck keys.
    public let heldKeysAtLockTime: Set<UInt16>
    /// Physical modifiers that were down at lock-engage time; modifier-clearing `flagsChanged` passes to avoid stuck `⌃⌥⌘`.
    public let heldModifiersAtLockTime: HotkeyModifiers

    public init(
        state: LockState,
        strictInputLock: Bool,
        defaultMode: VisualMode = .watch,
        lockHotkey: HotkeySpec = .defaultLock,
        blurLockHotkey: HotkeySpec = .defaultBlurLock,
        isLockReleaseGraceActive: Bool = false,
        heldKeysAtLockTime: Set<UInt16> = [],
        heldModifiersAtLockTime: HotkeyModifiers = []
    ) {
        self.state = state
        self.strictInputLock = strictInputLock
        self.defaultMode = defaultMode
        self.lockHotkey = lockHotkey
        self.blurLockHotkey = blurLockHotkey
        self.isLockReleaseGraceActive = isLockReleaseGraceActive
        self.heldKeysAtLockTime = heldKeysAtLockTime
        self.heldModifiersAtLockTime = heldModifiersAtLockTime
    }
}

public enum EventAction: Equatable, Sendable {
    case passThrough
    case block(countAsTamper: Bool)
    case triggerUnlockAuth
    case triggerLock(mode: VisualMode)
}

public enum EventDecisionEngine {
    /// Additional raw CGEventType / NSEventType values to include in the HID event tap mask:
    /// 14 (SystemDefined), 18 (Rotate), 19 (BeginGesture), 20 (EndGesture),
    /// 23 (TabletPoint), 24 (TabletProximity), 29 (Gesture), 30 (Magnify), 31 (Swipe),
    /// 32 (SmartMagnify), 33 (QuickLook / 3-finger tap), 34 (Pressure), 37 (DirectTouch), 38 (ChangeMode).
    /// Intentionally excludes 40 (MouseCancelled) so cancelled drags never stick.
    public static let extraBlockedRawEventTypes: [UInt32] = [
        14, 18, 19, 20, 23, 24, 29, 30, 31, 32, 33, 34, 37, 38
    ]

    /// Known human-input remappers and remote-control daemons that re-post physical human input with PID > 0.
    public static let knownRemapperIdentifiers: [String] = [
        "logimgrdaemon",
        "logioptionsplus",
        "bettertouchtool",
        "linearmouse",
        "mos",
        "mac mouse fix",
        "hammerspoon",
        "steermouse",
        "sensiblesidebuttons",
        "karabiner",
        "universalcontrol",
        "screensharingd",
        "applevncserver",
        "alttab",
        "skhd"
    ]

    /// Process owner names that legitimately render the macOS LocalAuthentication Touch ID / password sheet.
    public static let systemAuthWindowOwners: Set<String> = [
        "coreautha",
        "CoreServicesUIAgent",
        "SecurityAgent",
        "LocalAuthenticationUI"
    ]

    /// System/function/special keyCodes blocked during `.authenticating` (F1-F20, Fn/Globe, Mission Control, Launchpad, Dictation, Spotlight, DND).
    public static let blockedAuthKeyCodes: Set<UInt16> = [
        63,  // kVK_Function (Fn / Globe)
        64,  // F17
        79,  // F18
        80,  // F19
        90,  // F20
        96,  // F5
        97,  // F6
        98,  // F7
        99,  // F3
        100, // F8
        101, // F9
        103, // F11 (Show Desktop)
        105, // F13
        106, // F16
        107, // F14
        109, // F10
        111, // F12
        113, // F15
        118, // F4
        120, // F2
        122, // F1
        131, // Launchpad
        160, // Mission Control
        176, // Dictation
        177, // Spotlight
        178  // Do Not Disturb / Focus
    ]

    /// Dialog-control keys permitted during `.authenticating` even before Secure Event Input engages (e.g. Esc to cancel Touch ID or Tab/Space/Return to activate "Use Password...").
    public static let authDialogControlKeyCodes: Set<UInt16> = [
        36,  // Return
        48,  // Tab
        49,  // Space
        51,  // Delete (Backspace)
        53,  // Escape
        76,  // Keypad Enter
        117, // Forward Delete
        123, // Left Arrow
        124, // Right Arrow
        125, // Down Arrow
        126  // Up Arrow
    ]

    public static func isKnownRemapperProcess(nameOrPath: String) -> Bool {
        let lower = nameOrPath.lowercased()
        return knownRemapperIdentifiers.contains { lower.contains($0) }
    }

    public static func decide(event: EventInspection, policy: TapPolicySnapshot) -> EventAction {
        let isPhysical = event.sourceUnixPID == 0
        let isHumanInput = isPhysical || event.isKnownRemapper

        switch policy.state {
        case .unlocked:
            if isPhysical && event.category == .keyDown && !event.isAutoRepeat {
                if policy.lockHotkey.matches(keyCode: event.keyCode, modifiers: event.modifiers) {
                    return .triggerLock(mode: policy.defaultMode)
                }
                if policy.blurLockHotkey.matches(keyCode: event.keyCode, modifiers: event.modifiers) {
                    return .triggerLock(mode: .blur)
                }
            }
            return .passThrough

        case .locked:
            // Allow matching release of keys/modifiers that were physically held when lock engaged
            // so frontmost apps and GUI agents never observe stuck ⌃⌥⌘ modifiers.
            if isPhysical {
                if event.category == .keyUp,
                   let kc = event.keyCode,
                   policy.heldKeysAtLockTime.contains(kc) {
                    return .passThrough
                }
                if event.category == .flagsChanged,
                   !policy.heldModifiersAtLockTime.isEmpty,
                   event.modifiers.isSubset(of: policy.heldModifiersAtLockTime) {
                    return .passThrough
                }
            }

            if isPhysical && event.category == .keyDown {
                if policy.lockHotkey.matches(keyCode: event.keyCode, modifiers: event.modifiers) {
                    if event.isAutoRepeat || policy.isLockReleaseGraceActive {
                        return .block(countAsTamper: false)
                    }
                    return .triggerUnlockAuth
                }
            }

            if !isHumanInput {
                return policy.strictInputLock ? .block(countAsTamper: false) : .passThrough
            }

            return .block(countAsTamper: event.category.isSignificantTamperInput)

        case .authenticating:
            if !isHumanInput {
                return policy.strictInputLock ? .block(countAsTamper: false) : .passThrough
            }

            switch event.category {
            case .gesture, .systemDefined:
                return .block(countAsTamper: false)

            case .mouseClick:
                if event.isInsideAuthWindow == false || event.isInRestrictedScreenZone {
                    return .block(countAsTamper: false)
                }
                return .passThrough

            case .scroll:
                if event.isInsideAuthWindow == false || event.isInRestrictedScreenZone {
                    return .block(countAsTamper: false)
                }
                return .passThrough

            case .mouseMove:
                if event.isInRestrictedScreenZone {
                    return .block(countAsTamper: false)
                }
                return .passThrough

            case .flagsChanged:
                // Block Fn/Globe key (keyCode 63) so it cannot open Emoji Picker or Dictation during auth.
                if event.keyCode == 63 {
                    return .block(countAsTamper: false)
                }
                return .passThrough

            case .keyDown, .keyUp:
                // Block Command/Control shortcuts (Cmd+Tab, Cmd+Q, Cmd+Opt+Esc, Ctrl+Arrows, etc.).
                if event.modifiers.contains(.command) || event.modifiers.contains(.control) {
                    return .block(countAsTamper: false)
                }
                if let kc = event.keyCode {
                    // Block function/system shortcut keys (F1-F20, Mission Control, Launchpad, Spotlight, Fn).
                    if Self.blockedAuthKeyCodes.contains(kc) {
                        return .block(countAsTamper: false)
                    }
                    // Block Option+Tab (AltTab) and Option+Space (Raycast/Alfred/Spotlight), while preserving
                    // Option+printable characters needed for non-US keyboard passwords.
                    if event.modifiers.contains(.option) && (kc == 48 || kc == 49) {
                        return .block(countAsTamper: false)
                    }
                    // Always permit dialog control keys (Escape, Return, Tab, Space, Delete, Arrows).
                    if Self.authDialogControlKeyCodes.contains(kc) {
                        return .passThrough
                    }
                }
                // Gate printable keyDown on Secure Event Input so passwords never leak into
                // background apps if focus shifts; let keyUp release cleanly.
                if event.category == .keyDown && !event.isSecureInputActive {
                    return .block(countAsTamper: false)
                }
                return .passThrough

            case .other:
                return .passThrough
            }
        }
    }
}
