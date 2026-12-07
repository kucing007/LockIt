import Foundation
import CoreGraphics

public enum VisualMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case watch
    case blur

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .watch: return "Transparent Watch"
        case .blur: return "Privacy Blur"
        }
    }

    public var shortName: String {
        switch self {
        case .watch: return "Watch"
        case .blur: return "Blur"
        }
    }
}

public enum LockState: String, Codable, Sendable, Equatable {
    case unlocked
    case locked
    case authenticating
}

public enum TamperKind: String, Codable, Sendable, CaseIterable {
    case physicalInputBurst
    case spaceSwitch
    case authCancelled
    case authFailed
    case lowBatteryEscalation
    case tamperEscalation
    case timerEscalation
    case agentIdleEscalation
    case focusStealBlocked
    case bluetoothAutoLock
    case powerUnplugged
    case usbDeviceAttached
    case displayAttached
    case watchdogAlert
    case thermalEscalation

    public var displayName: String {
        switch self {
        case .physicalInputBurst: return "Input Blocked"
        case .spaceSwitch: return "Space Switch"
        case .authCancelled: return "Unlock Cancelled"
        case .authFailed: return "Unlock Failed"
        case .lowBatteryEscalation: return "Low Battery Lock"
        case .tamperEscalation: return "Tamper Escalation"
        case .timerEscalation: return "Timer Lock"
        case .agentIdleEscalation: return "Agents Idle Lock"
        case .focusStealBlocked: return "Focus Guard"
        case .bluetoothAutoLock: return "Bluetooth Walk-Away"
        case .powerUnplugged: return "Charger Unplugged"
        case .usbDeviceAttached: return "USB Device Attached"
        case .displayAttached: return "Display Attached"
        case .watchdogAlert: return "Watchdog Alert"
        case .thermalEscalation: return "Thermal Escalation"
        }
    }

    public var countsTowardEscalation: Bool {
        switch self {
        case .physicalInputBurst, .spaceSwitch, .authFailed,
             .powerUnplugged, .usbDeviceAttached, .displayAttached:
            return true
        case .authCancelled, .lowBatteryEscalation, .tamperEscalation, .timerEscalation,
             .agentIdleEscalation, .focusStealBlocked, .bluetoothAutoLock,
             .watchdogAlert, .thermalEscalation:
            return false
        }
    }
}

public struct TamperEvent: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public let timestamp: Date
    public let kind: TamperKind
    public let detail: String
    public let intruderSnapshotPath: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        kind: TamperKind,
        detail: String,
        intruderSnapshotPath: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.detail = detail
        self.intruderSnapshotPath = intruderSnapshotPath
    }

    private enum CodingKeys: String, CodingKey {
        case id, timestamp, kind, detail, intruderSnapshotPath
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.timestamp = try c.decodeIfPresent(Date.self, forKey: .timestamp) ?? Date()
        self.kind = try c.decodeIfPresent(TamperKind.self, forKey: .kind) ?? .physicalInputBurst
        self.detail = try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
        self.intruderSnapshotPath = try c.decodeIfPresent(String.self, forKey: .intruderSnapshotPath)
    }
}

public struct HotkeyModifiers: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let command = HotkeyModifiers(rawValue: 1 << 0)
    public static let option = HotkeyModifiers(rawValue: 1 << 1)
    public static let control = HotkeyModifiers(rawValue: 1 << 2)
    public static let shift = HotkeyModifiers(rawValue: 1 << 3)

    public init(cgFlags: CGEventFlags) {
        var mods: HotkeyModifiers = []
        if cgFlags.contains(.maskCommand) { mods.insert(.command) }
        if cgFlags.contains(.maskAlternate) { mods.insert(.option) }
        if cgFlags.contains(.maskControl) { mods.insert(.control) }
        if cgFlags.contains(.maskShift) { mods.insert(.shift) }
        self = mods
    }

    /// Carbon HIToolbox modifier bitmask (cmdKey=0x0100, shiftKey=0x0200, optionKey=0x0800, controlKey=0x1000).
    public var carbonModifierMask: UInt32 {
        var mask: UInt32 = 0
        if contains(.command) { mask |= 0x0100 }
        if contains(.shift) { mask |= 0x0200 }
        if contains(.option) { mask |= 0x0800 }
        if contains(.control) { mask |= 0x1000 }
        return mask
    }

    public var glyphString: String {
        var result = ""
        if contains(.control) { result += "⌃" }
        if contains(.option) { result += "⌥" }
        if contains(.shift) { result += "⇧" }
        if contains(.command) { result += "⌘" }
        return result
    }
}

public struct HotkeySpec: Codable, Sendable, Equatable, Hashable {
    public let keyCode: UInt16
    public let modifiers: HotkeyModifiers
    public let keyLabel: String

    public init(keyCode: UInt16, modifiers: HotkeyModifiers, keyLabel: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyLabel = keyLabel.uppercased()
    }

    public var displayLabel: String {
        "\(modifiers.glyphString)\(keyLabel)"
    }

    public func matches(keyCode candidateKeyCode: UInt16?, modifiers candidateModifiers: HotkeyModifiers) -> Bool {
        guard let candidateKeyCode else { return false }
        return candidateKeyCode == keyCode && candidateModifiers == modifiers
    }

    public static let defaultLock = HotkeySpec(
        keyCode: 37, // kVK_ANSI_L
        modifiers: [.control, .option, .command],
        keyLabel: "L"
    )

    public static let defaultBlurLock = HotkeySpec(
        keyCode: 11, // kVK_ANSI_B
        modifiers: [.control, .option, .command],
        keyLabel: "B"
    )

    public static let presetKeyChoices: [(keyCode: UInt16, label: String)] = [
        (37, "L"),
        (11, "B"),
        (40, "K"),
        (32, "U"),
        (1, "S"),
        (35, "P"),
        (14, "E"),
        (17, "T"),
        (34, "I"),
        (45, "N"),
        (46, "M"),
        (0, "A"),
        (2, "D"),
        (3, "F"),
        (5, "G"),
        (4, "H"),
        (38, "J"),
        (31, "O"),
        (15, "R"),
        (9, "V"),
        (13, "W"),
        (7, "X"),
        (16, "Y"),
        (6, "Z")
    ]
}

public struct LockSettings: Codable, Sendable, Equatable {
    public static let defaultMonitoredAgentKeywords: [String] = [
        "antigravity",
        "orca",
        "claude",
        "codex",
        "opencode",
        "cursor",
        "aider",
        "goose",
        "playwright",
        "chromium",
        "chrome",
        "windsurf",
        "copilot"
    ]

    // Core lock & power settings (v1.0)
    public var defaultMode: VisualMode
    public var strictInputLock: Bool
    public var dimDisplayInBlur: Bool
    public var dimBrightnessLevel: Float
    public var autoEscalateOnHeavyTamper: Bool
    public var tamperEscalationThreshold: Int
    public var lowBatteryGuardEnabled: Bool
    public var lowBatteryThresholdPercent: Int
    public var defaultDurationSeconds: Int?
    public var lockHotkey: HotkeySpec
    public var blurLockHotkey: HotkeySpec
    public var launchAtLogin: Bool

    // v1.1 + v1.2 + v2.0 settings (backwards-compatible defaults)
    public var profiles: [LockProfile]
    public var activeProfileId: String?
    public var privacyRedactMode: Bool
    public var autoEscalateWhenAgentsIdle: Bool
    public var agentIdleMinutesThreshold: Int
    public var playCompletionSound: Bool
    public var sendLocalNotifications: Bool
    public var webhookEnabled: Bool
    public var pinSpaceAutoBlur: Bool
    public var focusGuardEnabled: Bool
    public var spotlightCutoutEnabled: Bool
    public var strictKioskMode: Bool
    public var dndShortcutName: String?
    public var intruderSnapshotEnabled: Bool
    public var bluetoothAutoLockDeviceAddress: String?
    public var bluetoothAutoLockDeviceName: String?
    public var hideWatchOverlayFromScreenCapture: Bool
    public var monitoredAgentKeywords: [String]
    public var hasCompletedOnboarding: Bool
    public var showWelcomeOnLaunch: Bool

    // v2.1 Features 1-5 (PiP/Log Tail, Remote Web/Telegram, Watchdog, Session Summary, Hardware Tamper)
    public var showBlurLiveLogTail: Bool
    public var showBlurPinnedPiP: Bool
    public var remoteWebEnabled: Bool
    public var remoteWebPort: Int
    public var remoteWebBindAllInterfaces: Bool
    public var telegramBotEnabled: Bool
    public var watchdogEnabled: Bool
    public var watchdogCPUPercentThreshold: Int
    public var watchdogRunawayMinutes: Int
    public var watchdogStuckMinutes: Int
    public var thermalCriticalAutoEscalate: Bool
    public var showPostUnlockSummary: Bool
    public var powerUnplugGuardEnabled: Bool
    public var usbAttachGuardEnabled: Bool
    public var displayAttachGuardEnabled: Bool
    public var hardwareTamperImmediateOSLock: Bool

    public init(
        defaultMode: VisualMode = .watch,
        strictInputLock: Bool = false,
        dimDisplayInBlur: Bool = true,
        dimBrightnessLevel: Float = 0.08,
        autoEscalateOnHeavyTamper: Bool = false,
        tamperEscalationThreshold: Int = 5,
        lowBatteryGuardEnabled: Bool = true,
        lowBatteryThresholdPercent: Int = 10,
        defaultDurationSeconds: Int? = nil,
        lockHotkey: HotkeySpec = .defaultLock,
        blurLockHotkey: HotkeySpec = .defaultBlurLock,
        launchAtLogin: Bool = false,
        profiles: [LockProfile] = LockProfile.builtInDefaults,
        activeProfileId: String? = nil,
        privacyRedactMode: Bool = false,
        autoEscalateWhenAgentsIdle: Bool = false,
        agentIdleMinutesThreshold: Int = 5,
        playCompletionSound: Bool = true,
        sendLocalNotifications: Bool = true,
        webhookEnabled: Bool = false,
        pinSpaceAutoBlur: Bool = true,
        focusGuardEnabled: Bool = false,
        spotlightCutoutEnabled: Bool = false,
        strictKioskMode: Bool = false,
        dndShortcutName: String? = nil,
        intruderSnapshotEnabled: Bool = false,
        bluetoothAutoLockDeviceAddress: String? = nil,
        bluetoothAutoLockDeviceName: String? = nil,
        hideWatchOverlayFromScreenCapture: Bool = false,
        monitoredAgentKeywords: [String] = LockSettings.defaultMonitoredAgentKeywords,
        hasCompletedOnboarding: Bool = false,
        showWelcomeOnLaunch: Bool = true,
        showBlurLiveLogTail: Bool = true,
        showBlurPinnedPiP: Bool = true,
        remoteWebEnabled: Bool = false,
        remoteWebPort: Int = 47832,
        remoteWebBindAllInterfaces: Bool = false,
        telegramBotEnabled: Bool = false,
        watchdogEnabled: Bool = true,
        watchdogCPUPercentThreshold: Int = 95,
        watchdogRunawayMinutes: Int = 10,
        watchdogStuckMinutes: Int = 15,
        thermalCriticalAutoEscalate: Bool = true,
        showPostUnlockSummary: Bool = true,
        powerUnplugGuardEnabled: Bool = true,
        usbAttachGuardEnabled: Bool = true,
        displayAttachGuardEnabled: Bool = false,
        hardwareTamperImmediateOSLock: Bool = false
    ) {
        self.defaultMode = defaultMode
        self.strictInputLock = strictInputLock
        self.dimDisplayInBlur = dimDisplayInBlur
        self.dimBrightnessLevel = max(0.02, min(0.5, dimBrightnessLevel))
        self.autoEscalateOnHeavyTamper = autoEscalateOnHeavyTamper
        self.tamperEscalationThreshold = max(2, min(50, tamperEscalationThreshold))
        self.lowBatteryGuardEnabled = lowBatteryGuardEnabled
        self.lowBatteryThresholdPercent = max(5, min(50, lowBatteryThresholdPercent))
        self.defaultDurationSeconds = defaultDurationSeconds
        self.lockHotkey = lockHotkey
        self.blurLockHotkey = blurLockHotkey
        self.launchAtLogin = launchAtLogin
        self.profiles = profiles.isEmpty ? LockProfile.builtInDefaults : profiles
        self.activeProfileId = activeProfileId
        self.privacyRedactMode = privacyRedactMode
        self.autoEscalateWhenAgentsIdle = autoEscalateWhenAgentsIdle
        self.agentIdleMinutesThreshold = max(1, min(120, agentIdleMinutesThreshold))
        self.playCompletionSound = playCompletionSound
        self.sendLocalNotifications = sendLocalNotifications
        self.webhookEnabled = webhookEnabled
        self.pinSpaceAutoBlur = pinSpaceAutoBlur
        self.focusGuardEnabled = focusGuardEnabled
        self.spotlightCutoutEnabled = spotlightCutoutEnabled
        self.strictKioskMode = strictKioskMode
        self.dndShortcutName = dndShortcutName
        self.intruderSnapshotEnabled = intruderSnapshotEnabled
        self.bluetoothAutoLockDeviceAddress = bluetoothAutoLockDeviceAddress
        self.bluetoothAutoLockDeviceName = bluetoothAutoLockDeviceName
        self.hideWatchOverlayFromScreenCapture = hideWatchOverlayFromScreenCapture
        self.monitoredAgentKeywords = monitoredAgentKeywords
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.showWelcomeOnLaunch = showWelcomeOnLaunch
        self.showBlurLiveLogTail = showBlurLiveLogTail
        self.showBlurPinnedPiP = showBlurPinnedPiP
        self.remoteWebEnabled = remoteWebEnabled
        self.remoteWebPort = max(1024, min(65535, remoteWebPort))
        self.remoteWebBindAllInterfaces = remoteWebBindAllInterfaces
        self.telegramBotEnabled = telegramBotEnabled
        self.watchdogEnabled = watchdogEnabled
        self.watchdogCPUPercentThreshold = max(50, min(100, watchdogCPUPercentThreshold))
        self.watchdogRunawayMinutes = max(2, min(120, watchdogRunawayMinutes))
        self.watchdogStuckMinutes = max(3, min(180, watchdogStuckMinutes))
        self.thermalCriticalAutoEscalate = thermalCriticalAutoEscalate
        self.showPostUnlockSummary = showPostUnlockSummary
        self.powerUnplugGuardEnabled = powerUnplugGuardEnabled
        self.usbAttachGuardEnabled = usbAttachGuardEnabled
        self.displayAttachGuardEnabled = displayAttachGuardEnabled
        self.hardwareTamperImmediateOSLock = hardwareTamperImmediateOSLock
    }

    private enum CodingKeys: String, CodingKey {
        case defaultMode, strictInputLock, dimDisplayInBlur, dimBrightnessLevel
        case autoEscalateOnHeavyTamper, tamperEscalationThreshold
        case lowBatteryGuardEnabled, lowBatteryThresholdPercent
        case defaultDurationSeconds, lockHotkey, blurLockHotkey, launchAtLogin
        case profiles, activeProfileId, privacyRedactMode
        case autoEscalateWhenAgentsIdle, agentIdleMinutesThreshold
        case playCompletionSound, sendLocalNotifications, webhookEnabled
        case pinSpaceAutoBlur, focusGuardEnabled, spotlightCutoutEnabled, strictKioskMode
        case dndShortcutName, intruderSnapshotEnabled
        case bluetoothAutoLockDeviceAddress, bluetoothAutoLockDeviceName
        case hideWatchOverlayFromScreenCapture, monitoredAgentKeywords
        case hasCompletedOnboarding, showWelcomeOnLaunch
        case showBlurLiveLogTail, showBlurPinnedPiP
        case remoteWebEnabled, remoteWebPort, remoteWebBindAllInterfaces, telegramBotEnabled
        case watchdogEnabled, watchdogCPUPercentThreshold, watchdogRunawayMinutes, watchdogStuckMinutes, thermalCriticalAutoEscalate
        case showPostUnlockSummary
        case powerUnplugGuardEnabled, usbAttachGuardEnabled, displayAttachGuardEnabled, hardwareTamperImmediateOSLock
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = LockSettings()
        self.init(
            defaultMode: try c.decodeIfPresent(VisualMode.self, forKey: .defaultMode) ?? defaults.defaultMode,
            strictInputLock: try c.decodeIfPresent(Bool.self, forKey: .strictInputLock) ?? defaults.strictInputLock,
            dimDisplayInBlur: try c.decodeIfPresent(Bool.self, forKey: .dimDisplayInBlur) ?? defaults.dimDisplayInBlur,
            dimBrightnessLevel: try c.decodeIfPresent(Float.self, forKey: .dimBrightnessLevel) ?? defaults.dimBrightnessLevel,
            autoEscalateOnHeavyTamper: try c.decodeIfPresent(Bool.self, forKey: .autoEscalateOnHeavyTamper) ?? defaults.autoEscalateOnHeavyTamper,
            tamperEscalationThreshold: try c.decodeIfPresent(Int.self, forKey: .tamperEscalationThreshold) ?? defaults.tamperEscalationThreshold,
            lowBatteryGuardEnabled: try c.decodeIfPresent(Bool.self, forKey: .lowBatteryGuardEnabled) ?? defaults.lowBatteryGuardEnabled,
            lowBatteryThresholdPercent: try c.decodeIfPresent(Int.self, forKey: .lowBatteryThresholdPercent) ?? defaults.lowBatteryThresholdPercent,
            defaultDurationSeconds: try c.decodeIfPresent(Int.self, forKey: .defaultDurationSeconds) ?? defaults.defaultDurationSeconds,
            lockHotkey: try c.decodeIfPresent(HotkeySpec.self, forKey: .lockHotkey) ?? defaults.lockHotkey,
            blurLockHotkey: try c.decodeIfPresent(HotkeySpec.self, forKey: .blurLockHotkey) ?? defaults.blurLockHotkey,
            launchAtLogin: try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? defaults.launchAtLogin,
            profiles: try c.decodeIfPresent([LockProfile].self, forKey: .profiles) ?? defaults.profiles,
            activeProfileId: try c.decodeIfPresent(String.self, forKey: .activeProfileId) ?? defaults.activeProfileId,
            privacyRedactMode: try c.decodeIfPresent(Bool.self, forKey: .privacyRedactMode) ?? defaults.privacyRedactMode,
            autoEscalateWhenAgentsIdle: try c.decodeIfPresent(Bool.self, forKey: .autoEscalateWhenAgentsIdle) ?? defaults.autoEscalateWhenAgentsIdle,
            agentIdleMinutesThreshold: try c.decodeIfPresent(Int.self, forKey: .agentIdleMinutesThreshold) ?? defaults.agentIdleMinutesThreshold,
            playCompletionSound: try c.decodeIfPresent(Bool.self, forKey: .playCompletionSound) ?? defaults.playCompletionSound,
            sendLocalNotifications: try c.decodeIfPresent(Bool.self, forKey: .sendLocalNotifications) ?? defaults.sendLocalNotifications,
            webhookEnabled: try c.decodeIfPresent(Bool.self, forKey: .webhookEnabled) ?? defaults.webhookEnabled,
            pinSpaceAutoBlur: try c.decodeIfPresent(Bool.self, forKey: .pinSpaceAutoBlur) ?? defaults.pinSpaceAutoBlur,
            focusGuardEnabled: try c.decodeIfPresent(Bool.self, forKey: .focusGuardEnabled) ?? defaults.focusGuardEnabled,
            spotlightCutoutEnabled: try c.decodeIfPresent(Bool.self, forKey: .spotlightCutoutEnabled) ?? defaults.spotlightCutoutEnabled,
            strictKioskMode: try c.decodeIfPresent(Bool.self, forKey: .strictKioskMode) ?? defaults.strictKioskMode,
            dndShortcutName: try c.decodeIfPresent(String.self, forKey: .dndShortcutName) ?? defaults.dndShortcutName,
            intruderSnapshotEnabled: try c.decodeIfPresent(Bool.self, forKey: .intruderSnapshotEnabled) ?? defaults.intruderSnapshotEnabled,
            bluetoothAutoLockDeviceAddress: try c.decodeIfPresent(String.self, forKey: .bluetoothAutoLockDeviceAddress) ?? defaults.bluetoothAutoLockDeviceAddress,
            bluetoothAutoLockDeviceName: try c.decodeIfPresent(String.self, forKey: .bluetoothAutoLockDeviceName) ?? defaults.bluetoothAutoLockDeviceName,
            hideWatchOverlayFromScreenCapture: try c.decodeIfPresent(Bool.self, forKey: .hideWatchOverlayFromScreenCapture) ?? defaults.hideWatchOverlayFromScreenCapture,
            monitoredAgentKeywords: try c.decodeIfPresent([String].self, forKey: .monitoredAgentKeywords) ?? defaults.monitoredAgentKeywords,
            hasCompletedOnboarding: try c.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? defaults.hasCompletedOnboarding,
            showWelcomeOnLaunch: try c.decodeIfPresent(Bool.self, forKey: .showWelcomeOnLaunch) ?? defaults.showWelcomeOnLaunch,
            showBlurLiveLogTail: try c.decodeIfPresent(Bool.self, forKey: .showBlurLiveLogTail) ?? defaults.showBlurLiveLogTail,
            showBlurPinnedPiP: try c.decodeIfPresent(Bool.self, forKey: .showBlurPinnedPiP) ?? defaults.showBlurPinnedPiP,
            remoteWebEnabled: try c.decodeIfPresent(Bool.self, forKey: .remoteWebEnabled) ?? defaults.remoteWebEnabled,
            remoteWebPort: try c.decodeIfPresent(Int.self, forKey: .remoteWebPort) ?? defaults.remoteWebPort,
            remoteWebBindAllInterfaces: try c.decodeIfPresent(Bool.self, forKey: .remoteWebBindAllInterfaces) ?? defaults.remoteWebBindAllInterfaces,
            telegramBotEnabled: try c.decodeIfPresent(Bool.self, forKey: .telegramBotEnabled) ?? defaults.telegramBotEnabled,
            watchdogEnabled: try c.decodeIfPresent(Bool.self, forKey: .watchdogEnabled) ?? defaults.watchdogEnabled,
            watchdogCPUPercentThreshold: try c.decodeIfPresent(Int.self, forKey: .watchdogCPUPercentThreshold) ?? defaults.watchdogCPUPercentThreshold,
            watchdogRunawayMinutes: try c.decodeIfPresent(Int.self, forKey: .watchdogRunawayMinutes) ?? defaults.watchdogRunawayMinutes,
            watchdogStuckMinutes: try c.decodeIfPresent(Int.self, forKey: .watchdogStuckMinutes) ?? defaults.watchdogStuckMinutes,
            thermalCriticalAutoEscalate: try c.decodeIfPresent(Bool.self, forKey: .thermalCriticalAutoEscalate) ?? defaults.thermalCriticalAutoEscalate,
            showPostUnlockSummary: try c.decodeIfPresent(Bool.self, forKey: .showPostUnlockSummary) ?? defaults.showPostUnlockSummary,
            powerUnplugGuardEnabled: try c.decodeIfPresent(Bool.self, forKey: .powerUnplugGuardEnabled) ?? defaults.powerUnplugGuardEnabled,
            usbAttachGuardEnabled: try c.decodeIfPresent(Bool.self, forKey: .usbAttachGuardEnabled) ?? defaults.usbAttachGuardEnabled,
            displayAttachGuardEnabled: try c.decodeIfPresent(Bool.self, forKey: .displayAttachGuardEnabled) ?? defaults.displayAttachGuardEnabled,
            hardwareTamperImmediateOSLock: try c.decodeIfPresent(Bool.self, forKey: .hardwareTamperImmediateOSLock) ?? defaults.hardwareTamperImmediateOSLock
        )
    }
}

public struct LockStatusSnapshot: Codable, Sendable, Equatable {
    public let state: LockState
    public let visualMode: VisualMode
    public let strictInputLock: Bool
    public let lockedSince: Date?
    public let escalateAt: Date?
    public let blockedInputCount: Int
    public let spaceSwitchCount: Int
    public let tamperLogCount: Int
    public let accessibilityGranted: Bool
    public let keepAwakeActive: Bool
    public let batteryPercent: Int?
    public let isOnACPower: Bool?
    public let appPID: Int32
    public let activeProfileId: String?
    public let activeProfileName: String?
    public let pinnedAppName: String?
    public let pinnedSpaceActive: Bool
    public let spotlightCutoutActive: Bool
    public let activeAgentCount: Int
    public let vitals: SystemVitalsSnapshot?

    public init(
        state: LockState,
        visualMode: VisualMode,
        strictInputLock: Bool,
        lockedSince: Date?,
        escalateAt: Date?,
        blockedInputCount: Int,
        spaceSwitchCount: Int,
        tamperLogCount: Int,
        accessibilityGranted: Bool,
        keepAwakeActive: Bool,
        batteryPercent: Int?,
        isOnACPower: Bool?,
        appPID: Int32,
        activeProfileId: String? = nil,
        activeProfileName: String? = nil,
        pinnedAppName: String? = nil,
        pinnedSpaceActive: Bool = true,
        spotlightCutoutActive: Bool = false,
        activeAgentCount: Int = 0,
        vitals: SystemVitalsSnapshot? = nil
    ) {
        self.state = state
        self.visualMode = visualMode
        self.strictInputLock = strictInputLock
        self.lockedSince = lockedSince
        self.escalateAt = escalateAt
        self.blockedInputCount = blockedInputCount
        self.spaceSwitchCount = spaceSwitchCount
        self.tamperLogCount = tamperLogCount
        self.accessibilityGranted = accessibilityGranted
        self.keepAwakeActive = keepAwakeActive
        self.batteryPercent = batteryPercent
        self.isOnACPower = isOnACPower
        self.appPID = appPID
        self.activeProfileId = activeProfileId
        self.activeProfileName = activeProfileName
        self.pinnedAppName = pinnedAppName
        self.pinnedSpaceActive = pinnedSpaceActive
        self.spotlightCutoutActive = spotlightCutoutActive
        self.activeAgentCount = activeAgentCount
        self.vitals = vitals
    }

    private enum CodingKeys: String, CodingKey {
        case state, visualMode, strictInputLock, lockedSince, escalateAt
        case blockedInputCount, spaceSwitchCount, tamperLogCount
        case accessibilityGranted, keepAwakeActive, batteryPercent, isOnACPower, appPID
        case activeProfileId, activeProfileName, pinnedAppName, pinnedSpaceActive
        case spotlightCutoutActive, activeAgentCount, vitals
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.state = try c.decode(LockState.self, forKey: .state)
        self.visualMode = try c.decode(VisualMode.self, forKey: .visualMode)
        self.strictInputLock = try c.decode(Bool.self, forKey: .strictInputLock)
        self.lockedSince = try c.decodeIfPresent(Date.self, forKey: .lockedSince)
        self.escalateAt = try c.decodeIfPresent(Date.self, forKey: .escalateAt)
        self.blockedInputCount = try c.decodeIfPresent(Int.self, forKey: .blockedInputCount) ?? 0
        self.spaceSwitchCount = try c.decodeIfPresent(Int.self, forKey: .spaceSwitchCount) ?? 0
        self.tamperLogCount = try c.decodeIfPresent(Int.self, forKey: .tamperLogCount) ?? 0
        self.accessibilityGranted = try c.decodeIfPresent(Bool.self, forKey: .accessibilityGranted) ?? false
        self.keepAwakeActive = try c.decodeIfPresent(Bool.self, forKey: .keepAwakeActive) ?? false
        self.batteryPercent = try c.decodeIfPresent(Int.self, forKey: .batteryPercent)
        self.isOnACPower = try c.decodeIfPresent(Bool.self, forKey: .isOnACPower)
        self.appPID = try c.decodeIfPresent(Int32.self, forKey: .appPID) ?? 0
        self.activeProfileId = try c.decodeIfPresent(String.self, forKey: .activeProfileId)
        self.activeProfileName = try c.decodeIfPresent(String.self, forKey: .activeProfileName)
        self.pinnedAppName = try c.decodeIfPresent(String.self, forKey: .pinnedAppName)
        self.pinnedSpaceActive = try c.decodeIfPresent(Bool.self, forKey: .pinnedSpaceActive) ?? true
        self.spotlightCutoutActive = try c.decodeIfPresent(Bool.self, forKey: .spotlightCutoutActive) ?? false
        self.activeAgentCount = try c.decodeIfPresent(Int.self, forKey: .activeAgentCount) ?? 0
        self.vitals = try c.decodeIfPresent(SystemVitalsSnapshot.self, forKey: .vitals)
    }
}

public enum AppPaths {
    public static var supportDirectoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("LockIt", isDirectory: true)
    }

    public static var socketPath: String {
        supportDirectoryURL.appendingPathComponent("lockit.sock").path
    }

    public static var lockFilePath: String {
        supportDirectoryURL.appendingPathComponent("lockit.lock").path
    }

    public static var settingsURL: URL {
        supportDirectoryURL.appendingPathComponent("settings.json")
    }

    public static var tamperLogURL: URL {
        supportDirectoryURL.appendingPathComponent("tamper-log.json")
    }

    public static var sessionHistoryURL: URL {
        supportDirectoryURL.appendingPathComponent("session-history.json")
    }

    public static var brightnessRecoveryURL: URL {
        supportDirectoryURL.appendingPathComponent("brightness-recovery.json")
    }

    public static var capturesDirectoryURL: URL {
        supportDirectoryURL.appendingPathComponent("captures", isDirectory: true)
    }

    @discardableResult
    public static func ensureSupportDirectory() throws -> URL {
        let dir = supportDirectoryURL
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } else {
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        }
        return dir
    }

    @discardableResult
    public static func ensureCapturesDirectory() throws -> URL {
        _ = try ensureSupportDirectory()
        let dir = capturesDirectoryURL
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } else {
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        }
        return dir
    }
}

public enum LockItVersion {
    public static let current = "2.1.0"
}
