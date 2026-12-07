import XCTest
@testable import LockItCore

final class SettingsStoreTests: XCTestCase {
    func testSaveAndReloadRoundtripIncludingV2Fields() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("lockit-settings-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let fileURL = tmpDir.appendingPathComponent("settings.json")

        let store = SettingsStore(fileURL: fileURL)
        XCTAssertEqual(store.settings.defaultMode, .watch)
        XCTAssertEqual(store.settings.profiles.count, 4)
        XCTAssertFalse(store.settings.hasCompletedOnboarding)
        XCTAssertTrue(store.settings.showWelcomeOnLaunch)

        store.update { settings in
            settings.defaultMode = .blur
            settings.strictInputLock = true
            settings.autoEscalateOnHeavyTamper = true
            settings.tamperEscalationThreshold = 7
            settings.defaultDurationSeconds = 1800
            settings.lockHotkey = HotkeySpec(keyCode: 40, modifiers: [.command, .shift], keyLabel: "K")
            settings.activeProfileId = LockProfile.publicCafe.id
            settings.privacyRedactMode = true
            settings.autoEscalateWhenAgentsIdle = true
            settings.agentIdleMinutesThreshold = 12
            settings.webhookEnabled = true
            settings.focusGuardEnabled = true
            settings.spotlightCutoutEnabled = true
            settings.strictKioskMode = true
            settings.dndShortcutName = "LockIt Focus"
            settings.intruderSnapshotEnabled = true
            settings.bluetoothAutoLockDeviceAddress = "AA-BB-CC-DD-EE-FF"
            settings.bluetoothAutoLockDeviceName = "AirPods Pro"
            settings.hideWatchOverlayFromScreenCapture = true
            settings.hasCompletedOnboarding = true
            settings.showWelcomeOnLaunch = false
            settings.remoteWebEnabled = true
            settings.remoteWebPort = 48123
            settings.remoteWebBindAllInterfaces = true
            settings.telegramBotEnabled = true
            settings.watchdogCPUPercentThreshold = 90
            settings.watchdogRunawayMinutes = 8
            settings.watchdogStuckMinutes = 20
            settings.powerUnplugGuardEnabled = false
            settings.usbAttachGuardEnabled = true
            settings.displayAttachGuardEnabled = true
            settings.hardwareTamperImmediateOSLock = true
        }

        let reloaded = SettingsStore(fileURL: fileURL)
        XCTAssertEqual(reloaded.settings.defaultMode, .blur)
        XCTAssertTrue(reloaded.settings.strictInputLock)
        XCTAssertTrue(reloaded.settings.autoEscalateOnHeavyTamper)
        XCTAssertEqual(reloaded.settings.tamperEscalationThreshold, 7)
        XCTAssertEqual(reloaded.settings.defaultDurationSeconds, 1800)
        XCTAssertEqual(reloaded.settings.lockHotkey.displayLabel, "⇧⌘K")
        XCTAssertEqual(reloaded.settings.activeProfileId, "public-cafe")
        XCTAssertTrue(reloaded.settings.privacyRedactMode)
        XCTAssertTrue(reloaded.settings.autoEscalateWhenAgentsIdle)
        XCTAssertEqual(reloaded.settings.agentIdleMinutesThreshold, 12)
        XCTAssertTrue(reloaded.settings.webhookEnabled)
        XCTAssertTrue(reloaded.settings.focusGuardEnabled)
        XCTAssertTrue(reloaded.settings.spotlightCutoutEnabled)
        XCTAssertTrue(reloaded.settings.strictKioskMode)
        XCTAssertEqual(reloaded.settings.dndShortcutName, "LockIt Focus")
        XCTAssertTrue(reloaded.settings.intruderSnapshotEnabled)
        XCTAssertEqual(reloaded.settings.bluetoothAutoLockDeviceAddress, "AA-BB-CC-DD-EE-FF")
        XCTAssertEqual(reloaded.settings.bluetoothAutoLockDeviceName, "AirPods Pro")
        XCTAssertTrue(reloaded.settings.hideWatchOverlayFromScreenCapture)
        XCTAssertTrue(reloaded.settings.hasCompletedOnboarding)
        XCTAssertFalse(reloaded.settings.showWelcomeOnLaunch)
        XCTAssertTrue(reloaded.settings.remoteWebEnabled)
        XCTAssertEqual(reloaded.settings.remoteWebPort, 48123)
        XCTAssertTrue(reloaded.settings.remoteWebBindAllInterfaces)
        XCTAssertTrue(reloaded.settings.telegramBotEnabled)
        XCTAssertEqual(reloaded.settings.watchdogCPUPercentThreshold, 90)
        XCTAssertEqual(reloaded.settings.watchdogRunawayMinutes, 8)
        XCTAssertEqual(reloaded.settings.watchdogStuckMinutes, 20)
        XCTAssertFalse(reloaded.settings.powerUnplugGuardEnabled)
        XCTAssertTrue(reloaded.settings.usbAttachGuardEnabled)
        XCTAssertTrue(reloaded.settings.displayAttachGuardEnabled)
        XCTAssertTrue(reloaded.settings.hardwareTamperImmediateOSLock)
    }

    func testBackwardsCompatibleV1SettingsJSONDecodesWithoutDataLoss() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("lockit-legacy-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let fileURL = tmpDir.appendingPathComponent("settings.json")

        let legacyV1JSON = """
        {
          "autoEscalateOnHeavyTamper": true,
          "blurLockHotkey": { "keyCode": 11, "keyLabel": "B", "modifiers": 7 },
          "defaultDurationSeconds": 900,
          "defaultMode": "blur",
          "dimBrightnessLevel": 0.15,
          "dimDisplayInBlur": false,
          "launchAtLogin": true,
          "lockHotkey": { "keyCode": 37, "keyLabel": "L", "modifiers": 7 },
          "lowBatteryGuardEnabled": true,
          "lowBatteryThresholdPercent": 15,
          "strictInputLock": true,
          "tamperEscalationThreshold": 9
        }
        """
        try Data(legacyV1JSON.utf8).write(to: fileURL)

        let store = SettingsStore(fileURL: fileURL)
        XCTAssertEqual(store.settings.defaultMode, .blur)
        XCTAssertTrue(store.settings.strictInputLock)
        XCTAssertFalse(store.settings.dimDisplayInBlur)
        XCTAssertEqual(store.settings.dimBrightnessLevel, 0.15, accuracy: 0.001)
        XCTAssertEqual(store.settings.tamperEscalationThreshold, 9)
        XCTAssertEqual(store.settings.lowBatteryThresholdPercent, 15)
        XCTAssertEqual(store.settings.defaultDurationSeconds, 900)
        // New v1.1-v2.0 fields gracefully populated with defaults
        XCTAssertEqual(store.settings.profiles, LockProfile.builtInDefaults)
        XCTAssertTrue(store.settings.pinSpaceAutoBlur)
        XCTAssertTrue(store.settings.playCompletionSound)
        XCTAssertEqual(store.settings.agentIdleMinutesThreshold, 5)
        XCTAssertFalse(store.settings.intruderSnapshotEnabled)
        XCTAssertFalse(store.settings.hasCompletedOnboarding)
        XCTAssertTrue(store.settings.showWelcomeOnLaunch)
        XCTAssertTrue(store.settings.watchdogEnabled)
        XCTAssertTrue(store.settings.powerUnplugGuardEnabled)
        XCTAssertTrue(store.settings.usbAttachGuardEnabled)
        XCTAssertTrue(store.settings.showPostUnlockSummary)
        XCTAssertFalse(store.settings.remoteWebEnabled)
        XCTAssertFalse(store.settings.telegramBotEnabled)
    }

    func testCorruptJSONFallsBackToDefaults() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("lockit-corrupt-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let fileURL = tmpDir.appendingPathComponent("settings.json")
        try Data("{ invalid json !!!".utf8).write(to: fileURL)

        let store = SettingsStore(fileURL: fileURL)
        XCTAssertEqual(store.settings, LockSettings())
    }
}
