import Cocoa
import ServiceManagement
import LockItCore

@MainActor
@Observable
final class LockCoordinator {
    // Publicly observed UI state (v1.0)
    private(set) var state: LockState = .unlocked
    private(set) var visualMode: VisualMode = .watch
    private(set) var activeStrictLock: Bool = false
    private(set) var lockedSince: Date? = nil
    private(set) var escalateAt: Date? = nil
    private(set) var settings: LockSettings
    private(set) var accessibilityGranted: Bool = false
    private(set) var batteryStatus: BatteryStatus = BatteryStatus(percent: nil, isOnACPower: nil)
    private(set) var recentTamperEvents: [TamperEvent] = []
    private(set) var unreadTamperCount: Int = 0
    private(set) var blockedInputCount: Int = 0
    private(set) var spaceSwitchCount: Int = 0
    private(set) var lastErrorMessage: String? = nil

    // Publicly observed UI state (v1.1 + v1.2 + v2.0)
    private(set) var latestVitals: SystemVitalsSnapshot? = nil
    private(set) var activeAgents: [AgentActivitySnapshot] = []
    private(set) var activeProfileId: String? = nil
    private(set) var activeProfileName: String? = nil
    private(set) var pinnedAppName: String? = nil
    private(set) var signingStatusSummary: String = ""
    private(set) var signingIsPersistent: Bool = false
    private(set) var pairedBluetoothDevices: [(address: String, name: String)] = []
    private(set) var webhookURLDisplay: String = ""
    private(set) var hotkeyWarningMessage: String? = nil
    private(set) var idleEscalationCountdownSeconds: Int? = nil

    // Publicly observed UI state (v2.1 Features 1-5)
    private(set) var recentSessionSummaries: [LockSessionSummary] = []
    private(set) var lastSessionSummary: LockSessionSummary? = nil
    private(set) var recentLogLines: [String] = []
    private(set) var remoteWebRunning: Bool = false
    private(set) var remoteWebError: String? = nil
    private(set) var remoteWebTokenDisplay: String = ""
    private(set) var telegramConfigured: Bool = false
    private(set) var telegramRunning: Bool = false

    // Callback hooks wired by AppDelegate
    var onOpenOnboarding: (() -> Void)?
    var onOpenPreferences: ((PreferencesTab) -> Void)?
    var onPresentApp: ((Bool) -> Void)?
    var onShowSessionSummary: ((LockSessionSummary) -> Void)?
    var onStatusIconNeedsRefresh: (() -> Void)?
    var onCloseMenuBarPopover: (() -> Void)?

    // Active per-session policy flags
    private var activeDimInBlur: Bool = true
    private var activePrivacyRedactMode: Bool = false
    private var activeAutoEscalateTamper: Bool = false
    private var activeAutoEscalateIdle: Bool = false
    private var activePinSpaceAutoBlur: Bool = true
    private var activeFocusGuard: Bool = false
    private var activeSpotlightCutout: Bool = false
    private var activeStrictKiosk: Bool = false
    private var activeDNDShortcutUsed: Bool = false
    private var isEscalatingToNativeLock: Bool = false
    private var previousFrontmostAppBeforeAuth: NSRunningApplication? = nil
    private var isRefreshingBluetoothDevices: Bool = false
    private var sessionStartBatteryPercent: Int? = nil
    private var sessionHardwareTamperCount: Int = 0
    private var sessionWatchdogAlertCount: Int = 0
    private var sessionIntruderSnapshotCount: Int = 0
    private var sessionCompletedAgentNames: Set<String> = []

    // Owned subsystems
    private let settingsStore: SettingsStore
    private let tamperTracker: TamperTracker
    private let powerManager = PowerKeepAwakeManager()
    private let brightnessManager = DisplayBrightnessManager()
    private let batteryMonitor = BatteryMonitor()
    private let authManager = AuthenticationManager()
    private let hotkeyManager = GlobalHotkeyManager()
    private let inputLockEngine = InputLockEngine()
    private let overlayController = ShieldOverlayController()
    private let spaceAndFocusGuard = SpaceAndFocusGuard()
    private let focusDNDManager = FocusDNDManager()
    private let intruderCamera = IntruderCameraCapture()
    private let bluetoothMonitor = BluetoothProximityMonitor()
    private let hardwareTamperMonitor = HardwareTamperMonitor()
    private let pipCaptureEngine = WindowPiPCaptureEngine()
    private let watchdogEngine = WatchdogEngine()
    private let sessionHistoryStore = SessionHistoryStore()
    private let remoteServer = RemoteControlServer()
    private let telegramBot = TelegramBotController()
    private let vitalsCollector = SystemVitalsCollector()
    private let agentMonitor: AgentMonitorEngine
    private let alertDispatcher = AlertDispatcher()
    private var ipcServer: IPCServer?

    // Timers & notification observers
    private var uiTickTimer: Timer?
    private var tapWatchdogTimer: Timer?
    private var burstFlushTimer: Timer?
    private var spotlightTimer: Timer?
    private var accessibilityPollTimer: Timer?
    private var bannerClearWorkItem: DispatchWorkItem?
    private var alertClearWorkItem: DispatchWorkItem?
    private var escalationFallbackWorkItem: DispatchWorkItem?

    private var workspaceObservers: [NSObjectProtocol] = []
    private var screenLockedObserver: NSObjectProtocol?
    private var screenParamsObserver: NSObjectProtocol?
    private var isShutDown = false

    init(previewMode: Bool = false) {
        _ = try? AppPaths.ensureSupportDirectory()
        self.settingsStore = SettingsStore(fileURL: AppPaths.settingsURL)
        self.settings = settingsStore.settings
        self.visualMode = settingsStore.settings.defaultMode
        self.activeStrictLock = settingsStore.settings.strictInputLock
        self.tamperTracker = TamperTracker(fileURL: AppPaths.tamperLogURL)
        self.recentTamperEvents = tamperTracker.recentEvents(limit: 100)
        self.accessibilityGranted = AccessibilityChecker.isTrusted(prompt: false)
        self.batteryStatus = batteryMonitor.currentStatus()

        let signing = CodeSigningInspector.inspectSelf()
        self.signingIsPersistent = signing.isPersistent
        self.signingStatusSummary = signing.summary
        self.webhookURLDisplay = KeychainHelper.maskedWebhookDisplay()
        let loadedHistory = sessionHistoryStore.recent(limit: 20)
        self.recentSessionSummaries = loadedHistory
        self.lastSessionSummary = loadedHistory.first
        self.remoteWebTokenDisplay = KeychainHelper.maskedToken(KeychainHelper.loadSecret(
            service: KeychainHelper.remoteTokenService,
            account: KeychainHelper.remoteTokenAccount
        ))
        self.telegramConfigured = (KeychainHelper.loadTelegramBotToken() != nil && KeychainHelper.loadTelegramChatID() != nil)

        self.agentMonitor = AgentMonitorEngine(
            keywords: settingsStore.settings.monitoredAgentKeywords,
            idleMinutesThreshold: settingsStore.settings.agentIdleMinutesThreshold,
            autoEscalateWhenAgentsIdle: false
        )

        if !previewMode {
            brightnessManager.recoverFromPreviousCrashIfNeeded()
            syncLaunchAtLoginStateFromSystem()
            registerUnlockedHotkeys()
            startObservers()
            startIPCServer()
            startAccessibilityPollingIfNeeded()
            startTelemetryMonitoring()
            configureHardwareTamperCallbacks()
            configurePiPCallbacks()
            alertDispatcher.onSendTelegramAlert = { [weak self] alert in
                self?.telegramBot.sendAlert(alert)
            }
            if let savedAddr = settings.bluetoothAutoLockDeviceAddress?.trimmingCharacters(in: .whitespacesAndNewlines),
               !savedAddr.isEmpty {
                pairedBluetoothDevices = [(address: savedAddr, name: settings.bluetoothAutoLockDeviceName ?? savedAddr)]
            }
            configureBluetoothProximityIfNeeded()

            let isHeadlessSmoke = ProcessInfo.processInfo.environment["LOCKIT_HEADLESS_SMOKE"] == "1"
            if !isHeadlessSmoke {
                configureRemoteServerIfNeeded()
                configureTelegramBotIfNeeded()
                if settings.sendLocalNotifications {
                    alertDispatcher.requestNotificationPermissionIfNeeded()
                }
            }
        }
    }

    func setPreviewAccessibility(_ granted: Bool) {
        accessibilityGranted = granted
    }

    func setPreviewData(
        vitals: SystemVitalsSnapshot?,
        agents: [AgentActivitySnapshot],
        profileName: String? = nil
    ) {
        latestVitals = vitals
        activeAgents = agents
        activeProfileName = profileName
        overlayController.displayState.vitals = vitals
        overlayController.displayState.agents = agents
        overlayController.displayState.activeProfileName = profileName
    }

    var biometrySummary: String {
        authManager.biometrySummary()
    }

    var keepAwakeActive: Bool {
        powerManager.isActive
    }

    func statusSnapshot() -> LockStatusSnapshot {
        accessibilityGranted = AccessibilityChecker.isTrusted(prompt: false)
        batteryStatus = batteryMonitor.currentStatus()
        refreshVitalsSample()
        let activeCount = activeAgents.filter { $0.state.isActive }.count
        return LockStatusSnapshot(
            state: state,
            visualMode: visualMode,
            strictInputLock: state == .unlocked ? settings.strictInputLock : activeStrictLock,
            lockedSince: lockedSince,
            escalateAt: escalateAt,
            blockedInputCount: blockedInputCount,
            spaceSwitchCount: spaceSwitchCount,
            tamperLogCount: tamperTracker.events.count,
            accessibilityGranted: accessibilityGranted,
            keepAwakeActive: powerManager.isActive,
            batteryPercent: batteryStatus.percent,
            isOnACPower: batteryStatus.isOnACPower,
            appPID: ProcessInfo.processInfo.processIdentifier,
            activeProfileId: activeProfileId,
            activeProfileName: activeProfileName,
            pinnedAppName: pinnedAppName,
            pinnedSpaceActive: spaceAndFocusGuard.isPinnedSpaceActive(),
            spotlightCutoutActive: activeSpotlightCutout && state != .unlocked,
            activeAgentCount: activeCount,
            vitals: latestVitals
        )
    }

    // MARK: - Lock / Unlock Lifecycle

    func lockWithProfile(_ profile: LockProfile) {
        updateSettings { $0.activeProfileId = profile.id }
        _ = lock(profileId: profile.id)
    }

    @discardableResult
    func lock(
        mode: VisualMode? = nil,
        strictOverride: Bool? = nil,
        durationSeconds: Int? = nil,
        profileId: String? = nil,
        pinFrontmost: Bool = false,
        pinAppName: String? = nil,
        spotlightCutout: Bool? = nil
    ) -> (ok: Bool, message: String) {
        if state != .unlocked {
            return (false, "LockIt is already \(state.rawValue).")
        }

        accessibilityGranted = AccessibilityChecker.isTrusted(prompt: false)
        guard accessibilityGranted else {
            startAccessibilityPollingIfNeeded()
            lastErrorMessage = "Accessibility permission is required to lock physical input."
            onOpenOnboarding?()
            return (false, "Accessibility permission is required. Please enable LockIt in System Settings > Privacy & Security > Accessibility.")
        }

        // Pre-check critical battery BEFORE engaging keep-awake or event tap (#9 #12).
        let currentBattery = batteryMonitor.currentStatus()
        batteryStatus = currentBattery
        if settings.lowBatteryGuardEnabled,
           let pct = currentBattery.percent,
           currentBattery.isOnACPower == false,
           pct <= settings.lowBatteryThresholdPercent {
            let msg = "Battery is critical (\(pct)% unplugged, guard ≤ \(settings.lowBatteryThresholdPercent)%). Connect power before engaging Keep-Awake Lock."
            lastErrorMessage = msg
            return (false, msg)
        }

        let resolvedProfile: LockProfile? = profileId.flatMap {
            LockProfile.find(matching: $0, in: settings.profiles)
        }
        if let profileId, resolvedProfile == nil {
            let msg = "Unknown lock profile '\(profileId)'."
            lastErrorMessage = msg
            return (false, msg)
        }

        let chosenMode = mode ?? resolvedProfile?.visualMode ?? settings.defaultMode
        let chosenStrict = strictOverride ?? resolvedProfile?.strictInputLock ?? settings.strictInputLock
        let chosenDuration = durationSeconds ?? resolvedProfile?.durationSeconds ?? settings.defaultDurationSeconds
        let chosenDim = resolvedProfile?.dimDisplayInBlur ?? settings.dimDisplayInBlur
        let chosenRedact = resolvedProfile?.privacyRedactMode ?? settings.privacyRedactMode
        let chosenTamperEscalate = resolvedProfile?.autoEscalateOnHeavyTamper ?? settings.autoEscalateOnHeavyTamper
        let chosenIdleEscalate = resolvedProfile?.autoEscalateWhenAgentsIdle ?? settings.autoEscalateWhenAgentsIdle
        let chosenPinSpaceAutoBlur = resolvedProfile?.pinSpaceAutoBlur ?? settings.pinSpaceAutoBlur
        let chosenFocusGuard = (pinFrontmost || pinAppName != nil)
            ? true
            : (resolvedProfile?.focusGuardEnabled ?? settings.focusGuardEnabled)
        let chosenSpotlight = spotlightCutout ?? resolvedProfile?.spotlightCutoutEnabled ?? settings.spotlightCutoutEnabled
        let chosenStrictKiosk = (resolvedProfile?.strictKioskMode ?? settings.strictKioskMode)
            && chosenStrict
            && chosenMode == .blur
        let chosenDNDEnabled = resolvedProfile?.enableDNDShortcut
            ?? !(settings.dndShortcutName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)

        onCloseMenuBarPopover?()

        visualMode = chosenMode
        activeStrictLock = chosenStrict
        activeProfileId = resolvedProfile?.id
        activeProfileName = resolvedProfile?.name
        activeDimInBlur = chosenDim
        activePrivacyRedactMode = chosenRedact
        activeAutoEscalateTamper = chosenTamperEscalate
        activeAutoEscalateIdle = chosenIdleEscalate
        activePinSpaceAutoBlur = chosenPinSpaceAutoBlur
        activeFocusGuard = chosenFocusGuard
        activeSpotlightCutout = chosenSpotlight
        activeStrictKiosk = chosenStrictKiosk
        activeDNDShortcutUsed = false
        isEscalatingToNativeLock = false
        idleEscalationCountdownSeconds = nil
        lastErrorMessage = nil

        powerManager.activate()

        let policy = TapPolicySnapshot(
            state: .locked,
            strictInputLock: chosenStrict,
            defaultMode: settings.defaultMode,
            lockHotkey: settings.lockHotkey,
            blurLockHotkey: settings.blurLockHotkey
        )

        guard engageInputTap(policy: policy) else {
            powerManager.deactivate()
            accessibilityGranted = AccessibilityChecker.isTrusted(prompt: false)
            startAccessibilityPollingIfNeeded()
            lastErrorMessage = "Could not create HID event tap. Verify Accessibility permission."
            onOpenOnboarding?()
            return (false, "Failed to engage CGEventTap. Verify Accessibility permission for LockIt.")
        }

        let now = Date()
        state = .locked
        lockedSince = now
        escalateAt = chosenDuration.map { now.addingTimeInterval(TimeInterval($0)) }
        tamperTracker.resetSessionCounters()
        blockedInputCount = 0
        spaceSwitchCount = 0
        sessionStartBatteryPercent = batteryStatus.percent
        sessionHardwareTamperCount = 0
        sessionWatchdogAlertCount = 0
        sessionIntruderSnapshotCount = 0
        sessionCompletedAgentNames.removeAll()
        watchdogEngine.reset()

        hardwareTamperMonitor.arm(
            initialOnACPower: batteryStatus.isOnACPower,
            watchPowerUnplug: settings.powerUnplugGuardEnabled,
            watchUSBAttach: settings.usbAttachGuardEnabled,
            watchDisplayAttach: settings.displayAttachGuardEnabled
        )

        // Configure agent idle escalation for this session
        agentMonitor.resetIdleTracking()
        agentMonitor.updateConfiguration(
            keywords: settings.monitoredAgentKeywords,
            idleMinutesThreshold: settings.agentIdleMinutesThreshold,
            autoEscalateWhenAgentsIdle: activeAutoEscalateIdle
        )
        agentMonitor.refreshNow()

        // v2.0 Space & Window Safeguards
        spaceAndFocusGuard.resetAll()
        if activePinSpaceAutoBlur || activeFocusGuard || activeSpotlightCutout {
            spaceAndFocusGuard.pinCurrentSpace()
        }
        if let requestedApp = pinAppName, !requestedApp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pinnedAppName = spaceAndFocusGuard.pinApp(named: requestedApp) ?? spaceAndFocusGuard.pinFrontmostApp()
        } else if pinFrontmost || activeFocusGuard || activeSpotlightCutout {
            pinnedAppName = spaceAndFocusGuard.pinFrontmostApp()
        } else {
            pinnedAppName = nil
        }

        if activeFocusGuard && pinnedAppName != nil {
            spaceAndFocusGuard.startFocusGuard { [weak self] stealerName in
                self?.handleFocusStealBlocked(stealerName: stealerName)
            }
        }

        if activeStrictKiosk {
            spaceAndFocusGuard.engageStrictKiosk()
        }

        if chosenDNDEnabled, let shortcut = settings.dndShortcutName,
           !shortcut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            activeDNDShortcutUsed = true
            let dndManager = focusDNDManager
            Task {
                _ = await dndManager.setFocusEnabled(true, shortcutName: shortcut)
            }
        }

        updateOverlayDisplayState()
        updateSpotlightCutoutGeometry()
        refreshBlurPiPCaptureIfNeeded()
        overlayController.show()

        if chosenMode == .blur && activeDimInBlur {
            brightnessManager.dimDisplays(to: settings.dimBrightnessLevel)
        }

        startSessionTimers()
        onStatusIconNeedsRefresh?()

        let profileTag = resolvedProfile.map { " [\($0.name)]" } ?? ""
        let durationLabel = chosenDuration.map { " for \(DurationParser.formatShort($0))" } ?? ""
        return (true, "Locked in \(chosenMode.displayName)\(profileTag)\(chosenStrict ? " (Strict)" : "")\(durationLabel).")
    }

    func beginUnlockAuthentication() async {
        guard transitionToAuthenticatingState() else { return }
        await completeAuthenticationPrompt()
    }

    /// Synchronously transitions `.locked -> .authenticating` so both hotkey and IPC `.triggerUnlock`
    /// observe `.authenticating` immediately without race windows.
    @discardableResult
    private func transitionToAuthenticatingState() -> Bool {
        guard state == .locked else { return false }

        idleEscalationCountdownSeconds = nil
        overlayController.displayState.idleCountdownSeconds = nil
        previousFrontmostAppBeforeAuth = NSWorkspace.shared.frontmostApplication

        state = .authenticating
        spaceAndFocusGuard.setSuspendedForAuth(true)
        if activeStrictKiosk {
            spaceAndFocusGuard.disengageStrictKiosk()
        }
        brightnessManager.suspendDimForAuth()

        inputLockEngine.updatePolicy(currentTapPolicy())
        updateOverlayDisplayState()

        let initialAuthLevel = inputLockEngine.currentAuthWindowLevel(forceRefresh: true)
        overlayController.applyWindowBehaviorForCurrentState(authWindowLevel: initialAuthLevel)
        onStatusIconNeedsRefresh?()
        scheduleAuthWindowLevelProbes()
        return true
    }

    private func scheduleAuthWindowLevelProbes() {
        for delay in [0.12, 0.30, 0.65] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.state == .authenticating else { return }
                let level = self.inputLockEngine.currentAuthWindowLevel(forceRefresh: true)
                self.overlayController.applyWindowBehaviorForCurrentState(authWindowLevel: level)
            }
        }
    }

    private func completeAuthenticationPrompt() async {
        let result = await authManager.authenticate(reason: "Unlock LockIt and restore keyboard/mouse input")

        // State may have already changed (e.g., OS native Lock Screen engaged mid-auth).
        guard state == .authenticating else { return }

        switch result {
        case .success:
            unlock(animatedOverlay: true)

        case .cancelled:
            restoreLockedStateAfterAuthDismissal()
            tamperTracker.recordEvent(.authCancelled, detail: "Unlock prompt dismissed")
            refreshTamperState(markUnread: true)
            flashTamperBanner("Unlock cancelled • Still locked")
            onStatusIconNeedsRefresh?()

        case .failed(let message):
            restoreLockedStateAfterAuthDismissal()
            let recorded = tamperTracker.recordEvent(.authFailed, detail: "Authentication failed: \(message)")
            if settings.intruderSnapshotEnabled {
                captureIntruderSnapshotAsync(for: recorded.id)
            }
            refreshTamperState(markUnread: true)
            flashTamperBanner("Authentication failed • Still locked")
            onStatusIconNeedsRefresh?()
            evaluateTamperEscalationIfNeeded()
        }
    }

    private func restoreLockedStateAfterAuthDismissal() {
        state = .locked
        spaceAndFocusGuard.setSuspendedForAuth(false)
        inputLockEngine.updatePolicy(currentTapPolicy())

        if visualMode == .blur && activeDimInBlur {
            brightnessManager.resumeDimAfterAuth(targetLevel: settings.dimBrightnessLevel)
        }
        if activeStrictKiosk {
            spaceAndFocusGuard.engageStrictKiosk()
        } else if visualMode == .watch,
                  let prev = previousFrontmostAppBeforeAuth,
                  prev.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  !prev.isTerminated {
            prev.activate()
        }
        previousFrontmostAppBeforeAuth = nil

        updateOverlayDisplayState()
        overlayController.applyWindowBehaviorForCurrentState(authWindowLevel: nil)
    }

    func unlock(animatedOverlay: Bool = true, endReason: SessionEndReason = .unlockedByUser) {
        let sessionStartedAt = lockedSince
        let sessionMode = visualMode
        let sessionProfile = activeProfileName
        let sessionBlocked = blockedInputCount
        let sessionSpaceSwitches = spaceSwitchCount
        let sessionHwTamper = sessionHardwareTamperCount
        let sessionWatchdog = sessionWatchdogAlertCount
        let sessionCaptures = sessionIntruderSnapshotCount
        let sessionStartBat = sessionStartBatteryPercent
        let completedNames = Array(sessionCompletedAgentNames).sorted()
        let stillActiveNames = activeAgents.filter { $0.state.isActive }.map(\.name)

        escalationFallbackWorkItem?.cancel()
        escalationFallbackWorkItem = nil
        isEscalatingToNativeLock = false

        // Flush any buffered physical input counts/bursts before resetting session state.
        let trailingBlocked = inputLockEngine.drainPendingBlockedCount()
        if trailingBlocked > 0 {
            tamperTracker.addBlockedInputCount(trailingBlocked)
        }
        if tamperTracker.flushPendingBurst() {
            refreshTamperState(markUnread: false)
        }
        let finalBlocked = max(sessionBlocked, tamperTracker.blockedInputCount)

        hardwareTamperMonitor.disarm()
        pipCaptureEngine.stop()
        watchdogEngine.reset()
        authManager.cancelActive()
        inputLockEngine.disengage()
        overlayController.hide(animated: animatedOverlay)
        brightnessManager.restoreDisplays()
        powerManager.deactivate()
        spaceAndFocusGuard.resetAll()
        stopSessionTimers()

        if activeDNDShortcutUsed, let shortcut = settings.dndShortcutName,
           !shortcut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let dndManager = focusDNDManager
            Task {
                _ = await dndManager.setFocusEnabled(false, shortcutName: shortcut)
            }
        }
        activeDNDShortcutUsed = false

        agentMonitor.updateConfiguration(
            keywords: settings.monitoredAgentKeywords,
            idleMinutesThreshold: settings.agentIdleMinutesThreshold,
            autoEscalateWhenAgentsIdle: false
        )
        agentMonitor.resetIdleTracking()

        state = .unlocked
        lockedSince = nil
        escalateAt = nil
        activeProfileId = nil
        activeProfileName = nil
        pinnedAppName = nil
        idleEscalationCountdownSeconds = nil
        previousFrontmostAppBeforeAuth = nil
        sessionStartBatteryPercent = nil
        sessionHardwareTamperCount = 0
        sessionWatchdogAlertCount = 0
        sessionIntruderSnapshotCount = 0
        sessionCompletedAgentNames.removeAll()

        let display = overlayController.displayState
        display.lockState = .unlocked
        display.tamperBanner = nil
        display.alertBanner = nil
        display.idleCountdownSeconds = nil
        display.forceBlurForNonPinnedSpace = false
        display.spotlightCutoutRect = nil
        display.spotlightCutoutDisplayID = nil
        display.activeProfileName = nil
        display.pinnedAppName = nil
        display.pinnedPiPImage = nil
        onStatusIconNeedsRefresh?()

        // Record & present Post-Unlock Session Summary (Feature 4)
        if let startedAt = sessionStartedAt {
            let endBattery = batteryMonitor.currentStatus().percent
            let summary = LockSessionSummary(
                startedAt: startedAt,
                endedAt: Date(),
                visualMode: sessionMode,
                profileName: sessionProfile,
                startBatteryPercent: sessionStartBat,
                endBatteryPercent: endBattery,
                blockedInputCount: finalBlocked,
                spaceSwitchCount: sessionSpaceSwitches,
                hardwareTamperCount: sessionHwTamper,
                watchdogAlertCount: sessionWatchdog,
                intruderSnapshotCount: sessionCaptures,
                completedAgentNames: completedNames,
                activeAgentNames: stillActiveNames,
                endedReason: endReason
            )
            if summary.durationSeconds >= 3 || summary.hasSecurityAlert {
                sessionHistoryStore.record(summary)
                recentSessionSummaries = sessionHistoryStore.recent(limit: 20)
                lastSessionSummary = summary
                let isHeadlessSmoke = ProcessInfo.processInfo.environment["LOCKIT_HEADLESS_SMOKE"] == "1"
                if !isHeadlessSmoke && endReason == .unlockedByUser && settings.showPostUnlockSummary {
                    onShowSessionSummary?(summary)
                }
            }
        }
    }

    @discardableResult
    func setVisualMode(_ newMode: VisualMode, allowBlurDowngradeWhileLocked: Bool = false) -> (ok: Bool, message: String) {
        if state == .unlocked {
            visualMode = newMode
            updateSettings { $0.defaultMode = newMode }
            return (true, "Default visual mode set to \(newMode.displayName).")
        }

        // Security invariant (#9 #1 / #2 / #21): never silently drop Privacy Blur to Transparent Watch while locked.
        if visualMode == .blur && newMode == .watch && !allowBlurDowngradeWhileLocked {
            return (false, "Cannot downgrade Privacy Blur to Transparent Watch while locked; unlock with Touch ID first.")
        }

        visualMode = newMode

        if newMode == .blur && activeDimInBlur {
            brightnessManager.dimDisplays(to: settings.dimBrightnessLevel)
        } else {
            brightnessManager.restoreDisplays()
        }

        if newMode == .blur && activeStrictLock && settings.strictKioskMode && state == .locked {
            activeStrictKiosk = true
            spaceAndFocusGuard.engageStrictKiosk()
        } else if activeStrictKiosk && newMode != .blur {
            activeStrictKiosk = false
            spaceAndFocusGuard.disengageStrictKiosk()
        }

        updateOverlayDisplayState()
        refreshBlurPiPCaptureIfNeeded()
        overlayController.applyWindowBehaviorForCurrentState(authWindowLevel: nil)
        onStatusIconNeedsRefresh?()
        return (true, "Switched active lock shield to \(newMode.displayName).")
    }

    func cancelIdleEscalationCountdown() {
        guard idleEscalationCountdownSeconds != nil else { return }
        idleEscalationCountdownSeconds = nil
        overlayController.displayState.idleCountdownSeconds = nil
        agentMonitor.resetIdleTracking()
    }

    /// Escalates to macOS native Lock Screen WITHOUT dropping `CGEventTap` or shield first (#9 #11).
    func escalateToNativeLockScreen(kind: TamperKind, detail: String) {
        guard !isEscalatingToNativeLock else { return }

        let recorded = tamperTracker.recordEvent(kind, detail: detail)
        if kind == .tamperEscalation && settings.intruderSnapshotEnabled {
            captureIntruderSnapshotAsync(for: recorded.id)
        }
        refreshTamperState(markUnread: true)

        if kind == .agentIdleEscalation || kind == .tamperEscalation || kind == .lowBatteryEscalation {
            let alertKind: AlertKind = (kind == .agentIdleEscalation) ? .done : .blocked
            let payload = AlertNotificationPayload(
                agentName: "LockIt",
                kind: alertKind,
                title: kind.displayName,
                message: detail
            )
            alertDispatcher.dispatch(payload, settings: settings)
        }

        // Engage macOS Lock Screen FIRST while LockIt's shield & event tap stay active.
        let outcome = NativeLockScreenEscalator.lockScreenWithOutcome()
        switch outcome {
        case .failed:
            lastErrorMessage = "Failed to invoke macOS Lock Screen; staying locked in LockIt."
            flashTamperBanner("OS Lock escalation failed • Staying locked")
            return

        case .triggeredNativeLockScreen, .triggeredDisplaySleepFallback:
            isEscalatingToNativeLock = true
            // Release keep-awake assertion so macOS can safely sleep on low battery / timer expiry.
            powerManager.deactivate()

            // `com.apple.screenIsLocked` normally tears down LockIt immediately with zero bright flash.
            // Only if native LoginWindow was invoked and notification is missed after 3s do we clean up.
            escalationFallbackWorkItem?.cancel()
            if outcome == .triggeredNativeLockScreen {
                let fallback = DispatchWorkItem { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self, self.isEscalatingToNativeLock, self.state != .unlocked else { return }
                        self.unlock(animatedOverlay: false, endReason: .escalatedToOSLock)
                    }
                }
                escalationFallbackWorkItem = fallback
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: fallback)
            }
        }
    }

    // MARK: - Settings, Webhook, Bluetooth & Tamper Management

    func updateSettings(_ transform: (inout LockSettings) -> Void) {
        let oldLockHotkey = settings.lockHotkey
        let oldBlurHotkey = settings.blurLockHotkey
        let oldLaunchAtLogin = settings.launchAtLogin
        let oldStrict = settings.strictInputLock
        let oldKeywords = settings.monitoredAgentKeywords
        let oldIdleMinutes = settings.agentIdleMinutesThreshold
        let oldAutoIdle = settings.autoEscalateWhenAgentsIdle
        let oldBTAddress = settings.bluetoothAutoLockDeviceAddress
        let oldHideCapture = settings.hideWatchOverlayFromScreenCapture
        let oldRemoteEnabled = settings.remoteWebEnabled
        let oldRemotePort = settings.remoteWebPort
        let oldRemoteBind = settings.remoteWebBindAllInterfaces
        let oldTelegramEnabled = settings.telegramBotEnabled

        settingsStore.update(transform)
        settings = settingsStore.settings

        if settings.lockHotkey != oldLockHotkey || settings.blurLockHotkey != oldBlurHotkey {
            registerUnlockedHotkeys()
            if state != .unlocked {
                inputLockEngine.updatePolicy(currentTapPolicy())
            }
        }

        if settings.launchAtLogin != oldLaunchAtLogin {
            applyLaunchAtLogin(settings.launchAtLogin)
        }

        if settings.monitoredAgentKeywords != oldKeywords
            || settings.agentIdleMinutesThreshold != oldIdleMinutes
            || settings.autoEscalateWhenAgentsIdle != oldAutoIdle {
            if state != .unlocked && settings.autoEscalateWhenAgentsIdle != oldAutoIdle {
                activeAutoEscalateIdle = settings.autoEscalateWhenAgentsIdle
            }
            agentMonitor.updateConfiguration(
                keywords: settings.monitoredAgentKeywords,
                idleMinutesThreshold: settings.agentIdleMinutesThreshold,
                autoEscalateWhenAgentsIdle: state != .unlocked ? activeAutoEscalateIdle : false
            )
        }

        if settings.bluetoothAutoLockDeviceAddress != oldBTAddress {
            configureBluetoothProximityIfNeeded()
        }

        if settings.sendLocalNotifications {
            alertDispatcher.requestNotificationPermissionIfNeeded()
        }

        if settings.remoteWebEnabled != oldRemoteEnabled
            || settings.remoteWebPort != oldRemotePort
            || settings.remoteWebBindAllInterfaces != oldRemoteBind {
            configureRemoteServerIfNeeded()
        }

        if settings.telegramBotEnabled != oldTelegramEnabled {
            configureTelegramBotIfNeeded()
        }

        if state != .unlocked {
            // Preserve per-session CLI `--strict` override unless user explicitly toggled strictInputLock (#9 #21).
            if settings.strictInputLock != oldStrict {
                activeStrictLock = settings.strictInputLock
                inputLockEngine.updatePolicy(currentTapPolicy())
            }
            activeDimInBlur = settings.dimDisplayInBlur
            activePrivacyRedactMode = settings.privacyRedactMode
            activeAutoEscalateTamper = settings.autoEscalateOnHeavyTamper
            activePinSpaceAutoBlur = settings.pinSpaceAutoBlur

            if visualMode == .blur && state == .locked {
                if activeDimInBlur {
                    brightnessManager.dimDisplays(to: settings.dimBrightnessLevel)
                } else {
                    brightnessManager.restoreDisplays()
                }
            }
            if settings.hideWatchOverlayFromScreenCapture != oldHideCapture {
                overlayController.displayState.hideWatchFromCapture = settings.hideWatchOverlayFromScreenCapture
                overlayController.applyWindowBehaviorForCurrentState(authWindowLevel: nil)
            }
            updateOverlayDisplayState()
        }
    }

    func refreshPairedBluetoothDevices() {
        guard !isRefreshingBluetoothDevices else { return }
        isRefreshingBluetoothDevices = true
        Task { @MainActor [weak self] in
            let devices = await BluetoothProximityMonitor.fetchPairedDevicesAsync()
            guard let self else { return }
            self.pairedBluetoothDevices = devices
            self.isRefreshingBluetoothDevices = false
        }
    }

    func saveWebhookURL(_ urlString: String) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            _ = KeychainHelper.deleteWebhookURL()
        } else {
            _ = KeychainHelper.saveWebhookURL(trimmed)
        }
        webhookURLDisplay = KeychainHelper.maskedWebhookDisplay()
    }

    func testWebhook() async -> String {
        await alertDispatcher.testWebhook()
    }

    // MARK: - Remote Web & Telegram Management (Feature 2)

    func remoteWebAccessURLs() -> [(label: String, url: String)] {
        let token = KeychainHelper.loadOrCreateRemoteWebToken()
        remoteWebTokenDisplay = KeychainHelper.maskedToken(token)
        return RemoteControlServer.suggestedURLs(
            port: settings.remoteWebPort,
            bindAllInterfaces: settings.remoteWebBindAllInterfaces,
            token: token
        )
    }

    func rotateRemoteWebToken() {
        let fresh = KeychainHelper.regenerateRemoteWebToken()
        remoteWebTokenDisplay = KeychainHelper.maskedToken(fresh)
        remoteServer.updateToken(fresh)
    }

    func saveTelegramCredentials(token: String, chatID: String) {
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedChat = chatID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedToken.isEmpty {
            _ = KeychainHelper.saveTelegramBotToken(trimmedToken)
        }
        if !trimmedChat.isEmpty {
            _ = KeychainHelper.saveTelegramChatID(trimmedChat)
        }
        telegramConfigured = (KeychainHelper.loadTelegramBotToken() != nil && KeychainHelper.loadTelegramChatID() != nil)
        configureTelegramBotIfNeeded()
    }

    func clearTelegramCredentials() {
        _ = KeychainHelper.clearTelegramCredentials()
        telegramConfigured = false
        telegramBot.stop()
        telegramRunning = false
    }

    func testTelegramBot() async -> String {
        await telegramBot.testConnection()
    }

    func clearTamperLog() {
        guard state == .unlocked else { return }
        tamperTracker.clearLog()
        recentTamperEvents = []
        unreadTamperCount = 0
        onStatusIconNeedsRefresh?()
    }

    func markTamperLogRead() {
        unreadTamperCount = 0
        onStatusIconNeedsRefresh?()
    }

    func refreshAgentsNow() {
        agentMonitor.refreshNow()
    }

    func refreshPermissions() {
        let trusted = AccessibilityChecker.isTrusted(prompt: false)
        accessibilityGranted = trusted
        if trusted {
            stopAccessibilityPolling()
        } else {
            startAccessibilityPollingIfNeeded()
        }
        let signing = CodeSigningInspector.inspectSelf()
        signingIsPersistent = signing.isPersistent
        signingStatusSummary = signing.summary
    }

    func requestAccessibilityPrompt() {
        accessibilityGranted = AccessibilityChecker.isTrusted(prompt: true)
        if !accessibilityGranted {
            startAccessibilityPollingIfNeeded()
        }
    }

    func handleURL(_ url: URL) {
        guard url.scheme?.lowercased() == "lockit" else { return }
        let host = url.host?.lowercased() ?? ""
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        // Safe uniquing prevents fatalError crash-to-unlock DoS on duplicate query keys (#9 #2).
        let query = Dictionary(
            items.compactMap { item in
                item.value.map { (item.name.lowercased(), $0) }
            },
            uniquingKeysWith: { _, latest in latest }
        )

        switch host {
        case "lock":
            let mode = query["mode"].flatMap { VisualMode(rawValue: $0.lowercased()) }
            let strict = query["strict"].map { $0 == "1" || $0.lowercased() == "true" }
            let duration = query["duration"].flatMap { try? DurationParser.parseSeconds($0) }
            let profile = query["profile"]
            let pinFrontmost = query["pin_frontmost"].map { $0 == "1" || $0.lowercased() == "true" } ?? false
            let pinApp = query["pin_app"]
            let spotlight = query["spotlight"].map { $0 == "1" || $0.lowercased() == "true" }
            _ = lock(
                mode: mode,
                strictOverride: strict,
                durationSeconds: duration,
                profileId: profile,
                pinFrontmost: pinFrontmost,
                pinAppName: pinApp,
                spotlightCutout: spotlight
            )
        case "mode":
            if let mode = query["value"].flatMap({ VisualMode(rawValue: $0.lowercased()) }) {
                _ = setVisualMode(mode, allowBlurDowngradeWhileLocked: false)
            }
        case "unlock":
            Task { @MainActor in
                await beginUnlockAuthentication()
            }
        case "guide", "onboarding":
            if state == .unlocked {
                onPresentApp?(true)
            }
        default:
            break
        }
    }

    func shutdown() {
        guard !isShutDown else { return }
        isShutDown = true

        stopAccessibilityPolling()
        stopSessionTimers()
        escalationFallbackWorkItem?.cancel()
        escalationFallbackWorkItem = nil
        alertClearWorkItem?.cancel()
        alertClearWorkItem = nil

        agentMonitor.stopMonitoring()
        bluetoothMonitor.stopMonitoring()
        hardwareTamperMonitor.disarm()
        pipCaptureEngine.stop()
        remoteServer.stop()
        telegramBot.stop()
        authManager.cancelActive()
        inputLockEngine.disengage()
        overlayController.hide(animated: false)
        brightnessManager.restoreDisplays()
        powerManager.deactivate()
        spaceAndFocusGuard.resetAll()
        hotkeyManager.unregisterAll()
        ipcServer?.stop()
        ipcServer = nil

        for obs in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        workspaceObservers.removeAll()

        if let screenLockedObserver {
            DistributedNotificationCenter.default().removeObserver(screenLockedObserver)
            self.screenLockedObserver = nil
        }
        if let screenParamsObserver {
            NotificationCenter.default.removeObserver(screenParamsObserver)
            self.screenParamsObserver = nil
        }

        _ = tamperTracker.flushPendingBurst()
        tamperTracker.flushDiskWrites()
    }

    // MARK: - Internal Helpers

    private func currentTapPolicy() -> TapPolicySnapshot {
        TapPolicySnapshot(
            state: state,
            strictInputLock: activeStrictLock,
            defaultMode: settings.defaultMode,
            lockHotkey: settings.lockHotkey,
            blurLockHotkey: settings.blurLockHotkey
        )
    }

    private func engageInputTap(policy: TapPolicySnapshot) -> Bool {
        let monitor = agentMonitor
        let callbacks = InputLockEngine.Callbacks(
            onUnlockHotkey: { [weak self] in
                Task { @MainActor [weak self] in
                    await self?.beginUnlockAuthentication()
                }
            },
            onBlockedTamperInput: { [weak self] category, delta, shouldShake in
                Task { @MainActor [weak self] in
                    self?.handleBlockedPhysicalInput(category: category, delta: delta, shouldShake: shouldShake)
                }
            },
            onSyntheticAgentPID: { pid in
                monitor.recordSyntheticGUIEvent(pid: pid)
            },
            onTapHealthDegraded: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.ensureTapHealthyIfLocked()
                }
            }
        )
        return inputLockEngine.engage(policy: policy, callbacks: callbacks)
    }

    private func registerUnlockedHotkeys() {
        hotkeyWarningMessage = hotkeyManager.register(
            lockHotkey: settings.lockHotkey,
            blurLockHotkey: settings.blurLockHotkey,
            onLock: { [weak self] in
                guard let self, self.state == .unlocked else { return }
                _ = self.lock(mode: self.settings.defaultMode)
            },
            onBlurLock: { [weak self] in
                guard let self, self.state == .unlocked else { return }
                _ = self.lock(mode: .blur)
            }
        )
    }

    private func startObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter

        workspaceObservers.append(
            wsCenter.addObserver(
                forName: NSWorkspace.activeSpaceDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleSpaceChanged()
                }
            }
        )

        workspaceObservers.append(
            wsCenter.addObserver(
                forName: NSWorkspace.willSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleSystemWillSleep()
                }
            }
        )

        workspaceObservers.append(
            wsCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleSystemDidWake()
                }
            }
        )

        workspaceObservers.append(
            wsCenter.addObserver(
                forName: NSWorkspace.screensDidWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleSystemDidWake()
                }
            }
        )

        screenLockedObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.state != .unlocked else { return }
                // macOS LoginWindow now secures the machine; cleanly tear down LockIt with no fade flash.
                self.unlock(animatedOverlay: false, endReason: .escalatedToOSLock)
            }
        }

        screenParamsObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleScreenParametersChanged()
            }
        }
    }

    private func startAccessibilityPollingIfNeeded() {
        guard !accessibilityGranted, accessibilityPollTimer == nil else { return }
        accessibilityPollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let trusted = AccessibilityChecker.isTrusted(prompt: false)
                if trusted != self.accessibilityGranted {
                    self.accessibilityGranted = trusted
                    self.onStatusIconNeedsRefresh?()
                }
                if trusted {
                    self.stopAccessibilityPolling()
                }
            }
        }
    }

    private func stopAccessibilityPolling() {
        accessibilityPollTimer?.invalidate()
        accessibilityPollTimer = nil
    }

    private func startTelemetryMonitoring() {
        agentMonitor.onAgentsUpdated = { [weak self] snapshots in
            guard let self else { return }
            self.activeAgents = snapshots
            self.refreshAggregatedLogs()
            for agent in snapshots where agent.state == .done {
                self.sessionCompletedAgentNames.insert(agent.name)
            }
            self.refreshVitalsSample()
            if self.state != .unlocked {
                self.syncTelemetryToOverlay()
                self.evaluateWatchdogIfLocked()
            }
        }
        agentMonitor.onIdleCompletionTriggered = { [weak self] in
            self?.handleAgentsIdleCompletionTriggered()
        }
        agentMonitor.startMonitoring(interval: 2.5)
        refreshVitalsSample()
    }

    private func refreshVitalsSample() {
        let bat = batteryMonitor.currentStatus()
        batteryStatus = bat
        let snap = vitalsCollector.collect(
            batteryPercent: bat.percent,
            isOnACPower: bat.isOnACPower,
            batteryWatts: bat.batteryWatts,
            batteryTimeRemainingMinutes: bat.timeRemainingMinutes
        )
        latestVitals = snap
        hardwareTamperMonitor.handleBatteryUpdate(isOnACPower: bat.isOnACPower)
        if state != .unlocked {
            overlayController.displayState.vitals = snap
        }
    }

    private func syncTelemetryToOverlay() {
        let display = overlayController.displayState
        display.vitals = latestVitals
        display.agents = activeAgents
        display.recentLogLines = settings.showBlurLiveLogTail ? recentLogLines : []
        display.privacyRedactMode = activePrivacyRedactMode
        display.pushedProgress = activeAgents.first(where: { $0.state.isActive && $0.progress != nil })?.progress
    }

    private func refreshAggregatedLogs() {
        var collected: [String] = []
        for agent in activeAgents where !agent.recentLogLines.isEmpty {
            let tag = String(agent.name.prefix(14))
            for line in agent.recentLogLines {
                collected.append("[\(tag)] \(line)")
            }
        }
        recentLogLines = Array(collected.suffix(6))
    }

    // MARK: - Feature 1 (PiP), Feature 2 (Remote/Telegram), Feature 3 (Watchdog), Feature 5 (Hardware Tamper)

    private func configurePiPCallbacks() {
        pipCaptureEngine.onThumbnailUpdated = { [weak self] image in
            guard let self else { return }
            self.overlayController.displayState.pinnedPiPImage = (self.activePrivacyRedactMode || !self.settings.showBlurPinnedPiP) ? nil : image
        }
    }

    private func refreshBlurPiPCaptureIfNeeded() {
        guard state != .unlocked,
              visualMode == .blur,
              settings.showBlurPinnedPiP,
              !activePrivacyRedactMode,
              let pid = spaceAndFocusGuard.pinnedAppPID else {
            pipCaptureEngine.stop()
            overlayController.displayState.pinnedPiPImage = nil
            return
        }
        pipCaptureEngine.start(targetPID: pid, interval: 2.0)
    }

    private func configureHardwareTamperCallbacks() {
        hardwareTamperMonitor.onPowerUnplugged = { [weak self] in
            self?.handleHardwareTamper(
                kind: .powerUnplugged,
                detail: "Power charger was unplugged while Mac was locked!"
            )
        }
        hardwareTamperMonitor.onUSBDeviceAttached = { [weak self] deviceName in
            self?.handleHardwareTamper(
                kind: .usbDeviceAttached,
                detail: "New USB device attached while locked: \(deviceName)"
            )
        }
        hardwareTamperMonitor.onDisplayAttached = { [weak self] count in
            self?.handleHardwareTamper(
                kind: .displayAttached,
                detail: "External display attached while locked (+\(count) screen)."
            )
        }
    }

    private func handleHardwareTamper(kind: TamperKind, detail: String) {
        guard state == .locked else { return }
        sessionHardwareTamperCount += 1

        let recorded = tamperTracker.recordEvent(kind, detail: detail)
        if settings.intruderSnapshotEnabled {
            sessionIntruderSnapshotCount += 1
            captureIntruderSnapshotAsync(for: recorded.id)
        }
        refreshTamperState(markUnread: true)

        let alert = AlertNotificationPayload(
            agentName: "LockIt Guard",
            kind: .error,
            title: kind.displayName,
            message: detail
        )
        presentTransientAlertBanner(alert)
        alertDispatcher.dispatch(alert, settings: settings)

        if settings.hardwareTamperImmediateOSLock {
            escalateToNativeLockScreen(kind: kind, detail: detail)
            return
        }

        if visualMode != .blur {
            _ = setVisualMode(.blur)
        }
        overlayController.displayState.tamperShakeToken &+= 1
        flashTamperBanner("\(kind.displayName) — Privacy Blur engaged")
        evaluateTamperEscalationIfNeeded()
    }

    private func evaluateWatchdogIfLocked() {
        guard state == .locked else { return }
        let triggers = watchdogEngine.evaluate(
            agents: activeAgents,
            vitals: latestVitals,
            now: Date(),
            config: WatchdogConfig.from(settings: settings)
        )
        for trigger in triggers {
            sessionWatchdogAlertCount += 1
            let isCriticalThermal = (trigger.kind == .thermalCritical)
            tamperTracker.recordEvent(
                isCriticalThermal ? .thermalEscalation : .watchdogAlert,
                detail: trigger.message
            )
            refreshTamperState(markUnread: true)

            let alert = AlertNotificationPayload(
                agentName: trigger.agentName ?? "Watchdog",
                kind: isCriticalThermal ? .error : .blocked,
                title: trigger.title,
                message: trigger.message
            )
            presentTransientAlertBanner(alert)
            alertDispatcher.dispatch(alert, settings: settings)

            if isCriticalThermal && settings.thermalCriticalAutoEscalate {
                escalateToNativeLockScreen(kind: .thermalEscalation, detail: trigger.message)
                return
            }
        }
    }

    private func configureRemoteServerIfNeeded() {
        remoteServer.stop()
        remoteWebRunning = false
        remoteWebError = nil
        guard settings.remoteWebEnabled else { return }

        let token = KeychainHelper.loadOrCreateRemoteWebToken()
        remoteWebTokenDisplay = KeychainHelper.maskedToken(token)

        remoteServer.onFetchSnapshot = { [weak self] in
            guard let self else {
                return RemoteControlServer.SnapshotProviderPayload(
                    status: LockStatusSnapshot(
                        state: .unlocked, visualMode: .watch, strictInputLock: false,
                        lockedSince: nil, escalateAt: nil, blockedInputCount: 0,
                        spaceSwitchCount: 0, tamperLogCount: 0, accessibilityGranted: false,
                        keepAwakeActive: false, batteryPercent: nil, isOnACPower: nil, appPID: 0
                    ),
                    vitals: nil, agents: [], recentLogs: [], tamperEvents: []
                )
            }
            let snap = self.statusSnapshot()
            return RemoteControlServer.SnapshotProviderPayload(
                status: snap,
                vitals: self.latestVitals,
                agents: self.activeAgents,
                recentLogs: self.activePrivacyRedactMode ? [] : self.recentLogLines,
                tamperEvents: Array(self.recentTamperEvents.prefix(10))
            )
        }

        remoteServer.onPerformAction = { [weak self] action in
            guard let self else { return (false, "Coordinator unavailable.") }
            return self.executeSafeRemoteAction(action)
        }

        remoteServer.start(
            port: settings.remoteWebPort,
            bindAllInterfaces: settings.remoteWebBindAllInterfaces,
            token: token
        )
        remoteWebRunning = remoteServer.isRunning
        remoteWebError = remoteServer.lastError
    }

    private func configureTelegramBotIfNeeded() {
        telegramBot.stop()
        telegramRunning = false
        telegramConfigured = (KeychainHelper.loadTelegramBotToken() != nil && KeychainHelper.loadTelegramChatID() != nil)
        guard settings.telegramBotEnabled && telegramConfigured else { return }

        telegramBot.onHandleCommand = { [weak self] rawCmd in
            guard let self else { return "LockIt unavailable." }
            return self.handleTelegramCommand(rawCmd)
        }
        telegramBot.startIfConfigured()
        telegramRunning = telegramBot.isRunning
    }

    private func executeSafeRemoteAction(_ action: RemoteControlServer.RemoteAction) -> (ok: Bool, message: String) {
        switch action {
        case .lockWatch:
            if state != .unlocked {
                return (false, "Already locked in \(visualMode.displayName). Downgrading Blur → Watch remotely is blocked.")
            }
            return lock(mode: .watch)

        case .lockBlur, .switchBlur:
            if state == .unlocked {
                return lock(mode: .blur)
            }
            return setVisualMode(.blur, allowBlurDowngradeWhileLocked: false)

        case .escalateOSLock:
            if state == .unlocked {
                let outcome = NativeLockScreenEscalator.lockScreenWithOutcome()
                return (outcome != .failed, outcome == .failed ? "Failed to invoke macOS Lock Screen." : "Triggered macOS Lock Screen.")
            }
            escalateToNativeLockScreen(kind: .timerEscalation, detail: "Remote escalation to macOS Lock Screen requested from phone.")
            return (true, "Escalating to macOS Lock Screen.")
        }
    }

    private func handleTelegramCommand(_ raw: String) -> String {
        let base = raw.split(separator: " ").first.map { String($0).lowercased() } ?? ""
        let cmd = base.split(separator: "@").first.map(String.init) ?? base

        switch cmd {
        case "/status":
            let snap = statusSnapshot()
            let bat = snap.batteryPercent.map { "\($0)%\(snap.isOnACPower == true ? " ⚡" : "")" } ?? "N/A"
            let vitalsLine = latestVitals.map {
                String(format: "CPU %.0f%% · RAM %@ · Thermal %@", $0.hostCpuPercent, $0.formattedMemory, $0.thermalLevel.displayName)
            } ?? "N/A"
            return """
            🔒 LockIt Status
            State: \(snap.state.rawValue.uppercased()) (\(snap.visualMode.displayName))
            Battery: \(bat)
            Vitals: \(vitalsLine)
            Agents: \(snap.activeAgentCount) active / \(activeAgents.count) detected
            Blocked Inputs: \(snap.blockedInputCount)
            """

        case "/agents":
            agentMonitor.refreshNow()
            if activeAgents.isEmpty {
                return "No active agents detected right now."
            }
            let lines = activeAgents.prefix(8).map { agent -> String in
                var s = "• \(agent.name) [\(agent.state.displayName)] \(Int(agent.cpuPercent))% CPU"
                if let status = agent.statusText, !status.isEmpty {
                    s += " — \(status)"
                }
                return s
            }
            return "🤖 Detected Agents (\(activeAgents.count)):\n" + lines.joined(separator: "\n")

        case "/watch", "/lock":
            let res = executeSafeRemoteAction(.lockWatch)
            return (res.ok ? "✅ " : "⚠️ ") + res.message

        case "/blur":
            let res = executeSafeRemoteAction(.lockBlur)
            return (res.ok ? "✅ " : "⚠️ ") + res.message

        case "/escalate":
            let res = executeSafeRemoteAction(.escalateOSLock)
            return (res.ok ? "🛡️ " : "⚠️ ") + res.message

        default:
            return """
            🔒 LockIt Telegram Commands:
            /status — Live lock state, CPU, RAM, battery
            /agents — Detected & running AI agents
            /watch — Lock in Transparent Watch mode
            /blur — Lock or upgrade to Privacy Blur
            /escalate — Escalate to macOS Lock Screen

            (Unlock always requires physical Touch ID / Mac password.)
            """
        }
    }

    private func configureBluetoothProximityIfNeeded() {
        bluetoothMonitor.stopMonitoring()
        guard let addr = settings.bluetoothAutoLockDeviceAddress?.trimmingCharacters(in: .whitespacesAndNewlines),
              !addr.isEmpty else {
            return
        }
        bluetoothMonitor.startMonitoring(deviceAddress: addr, graceSeconds: 15.0) { [weak self] in
            guard let self, self.state == .unlocked else { return }
            let devName = self.settings.bluetoothAutoLockDeviceName ?? addr
            let res = self.lock(mode: .blur)
            if res.ok {
                self.tamperTracker.recordEvent(
                    .bluetoothAutoLock,
                    detail: "Auto-locked in Privacy Blur after '\(devName)' disconnected for 15s."
                )
                self.refreshTamperState(markUnread: true)
            }
        }
    }

    private func startSessionTimers() {
        stopSessionTimers()

        uiTickTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickSessionClock()
            }
        }

        // 2s CGEventTap health watchdog (#9 #5)
        tapWatchdogTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.ensureTapHealthyIfLocked()
            }
        }

        // Trailing 5s burst flush timer so trailing tamper counts never linger or misattribute (#9 #14)
        burstFlushTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.flushTrailingTamperBurst()
            }
        }

        if activeSpotlightCutout && pinnedAppName != nil {
            spotlightTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.updateSpotlightCutoutGeometry()
                }
            }
        }

        batteryMonitor.startMonitoring(interval: 30.0) { [weak self] status in
            guard let self else { return }
            self.batteryStatus = status
            self.hardwareTamperMonitor.handleBatteryUpdate(isOnACPower: status.isOnACPower)
            self.evaluateBatteryGuard(status)
        }
    }

    private func stopSessionTimers() {
        uiTickTimer?.invalidate()
        uiTickTimer = nil
        tapWatchdogTimer?.invalidate()
        tapWatchdogTimer = nil
        burstFlushTimer?.invalidate()
        burstFlushTimer = nil
        spotlightTimer?.invalidate()
        spotlightTimer = nil
        batteryMonitor.stopMonitoring()
        bannerClearWorkItem?.cancel()
        bannerClearWorkItem = nil
    }

    private func tickSessionClock() {
        guard state != .unlocked else { return }
        let now = Date()
        if let lockedSince {
            overlayController.displayState.elapsedText = DurationParser.formatClock(now.timeIntervalSince(lockedSince))
        }
        if let escalateAt {
            let remaining = escalateAt.timeIntervalSince(now)
            if remaining <= 0 {
                escalateToNativeLockScreen(
                    kind: .timerEscalation,
                    detail: "Auto OS Lock timer expired; escalated to macOS Lock Screen."
                )
                return
            }
            overlayController.displayState.remainingText = DurationParser.formatClock(remaining)
        } else {
            overlayController.displayState.remainingText = nil
        }

        // Smart Idle / Completion 60s countdown
        if let countdown = idleEscalationCountdownSeconds {
            if state == .authenticating {
                return
            }
            let next = countdown - 1
            if next <= 0 {
                idleEscalationCountdownSeconds = nil
                overlayController.displayState.idleCountdownSeconds = nil
                escalateToNativeLockScreen(
                    kind: .agentIdleEscalation,
                    detail: "All monitored agents finished/idled; escalated to macOS Lock Screen."
                )
                return
            }
            idleEscalationCountdownSeconds = next
            overlayController.displayState.idleCountdownSeconds = next
        }
    }

    private func ensureTapHealthyIfLocked() {
        guard state != .unlocked, !isEscalatingToNativeLock else { return }
        if !inputLockEngine.isHealthy() {
            let reengaged = engageInputTap(policy: currentTapPolicy())
            if !reengaged {
                escalateToNativeLockScreen(
                    kind: .tamperEscalation,
                    detail: "HID event tap became invalid and could not re-engage; escalated to macOS Lock Screen."
                )
            }
        }
    }

    private func flushTrailingTamperBurst() {
        guard state != .unlocked else { return }
        let pending = inputLockEngine.drainPendingBlockedCount()
        if pending > 0 {
            tamperTracker.addBlockedInputCount(pending)
            blockedInputCount = tamperTracker.blockedInputCount
            overlayController.displayState.blockedInputCount = blockedInputCount
        }
        if tamperTracker.flushPendingBurst() {
            refreshTamperState(markUnread: true)
            evaluateTamperEscalationIfNeeded()
        }
    }

    private func handleSystemWillSleep() {
        guard state != .unlocked, !isEscalatingToNativeLock else { return }
        escalateToNativeLockScreen(
            kind: .timerEscalation,
            detail: "System sleep or lid-close detected while locked; escalated to macOS Lock Screen."
        )
    }

    private func handleSystemDidWake() {
        refreshPermissions()
        if state == .unlocked {
            brightnessManager.restorePendingOfflineDisplays()
            return
        }
        ensureTapHealthyIfLocked()
        if visualMode == .blur && activeDimInBlur && state == .locked {
            brightnessManager.redimAfterDisplayChange(targetLevel: settings.dimBrightnessLevel)
        }
        overlayController.refreshMetricsForActiveSpace()
    }

    private func handleScreenParametersChanged() {
        if state != .unlocked && visualMode == .blur && activeDimInBlur && state == .locked {
            brightnessManager.redimAfterDisplayChange(targetLevel: settings.dimBrightnessLevel)
        } else {
            brightnessManager.restorePendingOfflineDisplays()
        }
        if state != .unlocked {
            hardwareTamperMonitor.handleScreenParametersChanged()
            updateSpotlightCutoutGeometry()
        }
    }

    private func handleBlockedPhysicalInput(category: EventCategory, delta: Int, shouldShake: Bool) {
        guard state == .locked else { return }
        let detail: String
        switch category {
        case .keyDown: detail = "Physical keyboard input blocked"
        case .mouseClick: detail = "Physical click blocked"
        case .gesture: detail = "Trackpad gesture blocked"
        case .systemDefined: detail = "System/media key blocked"
        default: detail = "Physical input blocked"
        }

        let loggedBurst = tamperTracker.recordPhysicalInput(detail: detail, count: max(1, delta))
        blockedInputCount = tamperTracker.blockedInputCount
        overlayController.displayState.blockedInputCount = blockedInputCount
        if shouldShake {
            overlayController.displayState.tamperShakeToken &+= 1
        }

        if loggedBurst {
            refreshTamperState(markUnread: true)
            evaluateTamperEscalationIfNeeded()
        }

        flashTamperBanner("Input Locked — Press \(settings.lockHotkey.displayLabel) to Unlock")
    }

    private func handleSpaceChanged() {
        guard state != .unlocked else { return }
        overlayController.refreshMetricsForActiveSpace()

        let onPinnedSpace = spaceAndFocusGuard.isPinnedSpaceActive()
        if activePinSpaceAutoBlur {
            overlayController.displayState.forceBlurForNonPinnedSpace = !onPinnedSpace
        }
        if !onPinnedSpace && activeFocusGuard {
            _ = spaceAndFocusGuard.snapBackToPinnedApp(respectDebounce: true)
        }

        tamperTracker.recordSpaceSwitch(
            detail: onPinnedSpace
                ? "Returned to pinned Space while locked"
                : "Active Space changed while locked (auto-blur curtain engaged)"
        )
        spaceSwitchCount = tamperTracker.spaceSwitchCount
        overlayController.displayState.spaceSwitchCount = spaceSwitchCount
        overlayController.displayState.tamperShakeToken &+= 1

        let authLevel = (state == .authenticating) ? inputLockEngine.currentAuthWindowLevel(forceRefresh: true) : nil
        overlayController.applyWindowBehaviorForCurrentState(authWindowLevel: authLevel)
        refreshTamperState(markUnread: true)
        flashTamperBanner(
            (!onPinnedSpace && activePinSpaceAutoBlur)
                ? "Left pinned Space • Privacy Blur active"
                : "Space switch detected • Input remains locked"
        )
        evaluateTamperEscalationIfNeeded()
    }

    private func handleFocusStealBlocked(stealerName: String) {
        guard state == .locked else { return }
        tamperTracker.recordEvent(
            .focusStealBlocked,
            detail: "Restored focus to '\(pinnedAppName ?? "pinned app")' after '\(stealerName)' activated."
        )
        refreshTamperState(markUnread: true)
        flashTamperBanner("Focus Guard restored \(pinnedAppName ?? "pinned app")")
    }

    private func handleAgentsIdleCompletionTriggered() {
        guard state == .locked, activeAutoEscalateIdle, idleEscalationCountdownSeconds == nil else { return }
        idleEscalationCountdownSeconds = 60
        overlayController.displayState.idleCountdownSeconds = 60

        let alert = AlertNotificationPayload(
            agentName: "LockIt",
            kind: .done,
            title: "Agents Finished / Idle",
            message: "All monitored agents settled idle. Escalating to macOS Lock Screen in 60s."
        )
        presentTransientAlertBanner(alert)
        alertDispatcher.dispatch(alert, settings: settings)
    }

    private func updateSpotlightCutoutGeometry() {
        guard state != .unlocked, activeSpotlightCutout, pinnedAppName != nil else {
            overlayController.displayState.spotlightCutoutRect = nil
            overlayController.displayState.spotlightCutoutDisplayID = nil
            return
        }

        for screen in NSScreen.screens {
            if let rect = spaceAndFocusGuard.currentPinnedWindowCutoutRect(on: screen) {
                let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
                overlayController.displayState.spotlightCutoutRect = rect
                overlayController.displayState.spotlightCutoutDisplayID = displayID
                return
            }
        }
        overlayController.displayState.spotlightCutoutRect = nil
        overlayController.displayState.spotlightCutoutDisplayID = nil
    }

    private func captureIntruderSnapshotAsync(for eventID: UUID) {
        let camera = intruderCamera
        Task { @MainActor [weak self] in
            guard let path = await camera.captureSnapshot() else { return }
            guard let self else { return }
            if self.tamperTracker.attachIntruderSnapshot(path: path, toEventID: eventID) {
                self.recentTamperEvents = self.tamperTracker.recentEvents(limit: 100)
            }
        }
    }

    private func evaluateTamperEscalationIfNeeded() {
        guard state != .unlocked, activeAutoEscalateTamper else { return }
        if tamperTracker.shouldEscalate(threshold: settings.tamperEscalationThreshold, windowSeconds: 60) {
            escalateToNativeLockScreen(
                kind: .tamperEscalation,
                detail: "Heavy tamper threshold (\(settings.tamperEscalationThreshold) events / 60s) reached; escalated to macOS Lock Screen."
            )
        }
    }

    private func evaluateBatteryGuard(_ status: BatteryStatus) {
        guard state != .unlocked, settings.lowBatteryGuardEnabled else { return }
        guard let percent = status.percent, let isOnAC = status.isOnACPower else { return }
        if !isOnAC && percent <= settings.lowBatteryThresholdPercent {
            escalateToNativeLockScreen(
                kind: .lowBatteryEscalation,
                detail: "Battery dropped to \(percent)% on battery power; escalated to macOS Lock Screen."
            )
        }
    }

    private func flashTamperBanner(_ message: String) {
        overlayController.displayState.tamperBanner = message
        bannerClearWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.overlayController.displayState.tamperBanner = nil
            }
        }
        bannerClearWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: item)
    }

    private func presentTransientAlertBanner(_ alert: AlertNotificationPayload) {
        overlayController.displayState.alertBanner = alert
        alertClearWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.overlayController.displayState.alertBanner = nil
            }
        }
        alertClearWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 6.0, execute: item)
    }

    private func refreshTamperState(markUnread: Bool) {
        recentTamperEvents = tamperTracker.recentEvents(limit: 100)
        if markUnread {
            unreadTamperCount += 1
            onStatusIconNeedsRefresh?()
        }
    }

    private func updateOverlayDisplayState() {
        let display = overlayController.displayState
        display.mode = visualMode
        display.lockState = state
        display.strictInputLock = activeStrictLock
        display.dimInBlur = activeDimInBlur
        display.unlockHotkeyLabel = settings.lockHotkey.displayLabel
        display.blockedInputCount = blockedInputCount
        display.spaceSwitchCount = spaceSwitchCount
        display.activeProfileName = activeProfileName
        display.pinnedAppName = pinnedAppName
        display.privacyRedactMode = activePrivacyRedactMode
        display.hideWatchFromCapture = settings.hideWatchOverlayFromScreenCapture
        display.idleCountdownSeconds = idleEscalationCountdownSeconds
        display.vitals = latestVitals
        display.agents = activeAgents
        display.recentLogLines = settings.showBlurLiveLogTail ? recentLogLines : []
        display.pushedProgress = activeAgents.first(where: { $0.state.isActive && $0.progress != nil })?.progress
        tickSessionClock()
    }

    private func startIPCServer() {
        let server = IPCServer(socketPath: AppPaths.socketPath) { [weak self] request in
            guard let self else {
                return IPCResponse(ok: false, message: "LockIt coordinator unavailable.")
            }
            return await self.handleIPCRequest(request)
        }
        do {
            try server.start()
            self.ipcServer = server
        } catch {
            self.lastErrorMessage = "IPC server failed to start: \(error.localizedDescription)"
        }
    }

    private func handleIPCRequest(_ request: IPCRequest) -> IPCResponse {
        switch request {
        case .status:
            let snap = statusSnapshot()
            return IPCResponse(ok: true, message: "OK", status: snap, vitals: snap.vitals)

        case .lock(let mode, let strict, let durationSeconds, let profile, let pinFrontmost, let pinAppName, let spotlightCutout):
            let res = lock(
                mode: mode,
                strictOverride: strict,
                durationSeconds: durationSeconds,
                profileId: profile,
                pinFrontmost: pinFrontmost ?? false,
                pinAppName: pinAppName,
                spotlightCutout: spotlightCutout
            )
            let snap = statusSnapshot()
            return IPCResponse(ok: res.ok, message: res.message, status: snap, vitals: snap.vitals)

        case .setMode(let mode):
            let res = setVisualMode(mode, allowBlurDowngradeWhileLocked: false)
            return IPCResponse(ok: res.ok, message: res.message, status: statusSnapshot())

        case .triggerUnlock:
            if state == .unlocked {
                return IPCResponse(ok: true, message: "LockIt is already unlocked.", status: statusSnapshot())
            }
            if state == .authenticating {
                return IPCResponse(ok: true, message: "Authentication prompt is already active (Touch ID / Mac password required).", status: statusSnapshot())
            }
            // Transition state synchronously before returning statusSnapshot() so callers see `.authenticating`.
            if transitionToAuthenticatingState() {
                Task { @MainActor [weak self] in
                    await self?.completeAuthenticationPrompt()
                }
            }
            return IPCResponse(
                ok: true,
                message: "Authentication prompt triggered on Mac (Touch ID / Mac password required to unlock).",
                status: statusSnapshot()
            )

        case .getLog(let limit):
            let events = tamperTracker.recentEvents(limit: max(1, min(200, limit)))
            return IPCResponse(ok: true, message: "OK", status: statusSnapshot(), events: events)

        case .clearLog:
            guard state == .unlocked else {
                return IPCResponse(
                    ok: false,
                    message: "Cannot clear tamper log while locked; unlock with Touch ID first.",
                    status: statusSnapshot()
                )
            }
            clearTamperLog()
            return IPCResponse(ok: true, message: "Tamper log cleared.", status: statusSnapshot(), events: [])

        case .agentUpsert(let payload):
            agentMonitor.upsertPushedAgent(payload)
            activeAgents = agentMonitor.currentAgents()
            refreshAggregatedLogs()
            if state != .unlocked {
                syncTelemetryToOverlay()
            }
            return IPCResponse(
                ok: true,
                message: "Agent '\(payload.sanitized().name)' updated.",
                agents: activeAgents
            )

        case .agentAppendLog(let id, let name, let lines):
            agentMonitor.appendLogLines(id: id, name: name, lines: lines)
            activeAgents = agentMonitor.currentAgents()
            refreshAggregatedLogs()
            if state != .unlocked {
                syncTelemetryToOverlay()
            }
            return IPCResponse(
                ok: true,
                message: "Appended \(lines.count) log line(s) for '\(name)'.",
                agents: activeAgents
            )

        case .agentRemove(let id):
            agentMonitor.removePushedAgent(id: id)
            activeAgents = agentMonitor.currentAgents()
            if state != .unlocked {
                syncTelemetryToOverlay()
            }
            return IPCResponse(ok: true, message: "Agent '\(id)' removed.", agents: activeAgents)

        case .listAgents:
            agentMonitor.refreshNow()
            activeAgents = agentMonitor.currentAgents()
            refreshVitalsSample()
            return IPCResponse(
                ok: true,
                message: "OK",
                status: statusSnapshot(),
                vitals: latestVitals,
                agents: activeAgents
            )

        case .notify(let payload):
            if state != .unlocked {
                presentTransientAlertBanner(payload)
            }
            alertDispatcher.dispatch(payload, settings: settings)
            return IPCResponse(ok: true, message: "Alert dispatched.")

        case .listProfiles:
            return IPCResponse(ok: true, message: "OK", profiles: settings.profiles)

        case .presentApp(let showOnboarding):
            if state == .authenticating {
                return IPCResponse(ok: true, message: "Authentication prompt is active.", status: statusSnapshot())
            }
            if state == .locked {
                return IPCResponse(ok: true, message: "LockIt is currently locked.", status: statusSnapshot())
            }
            let isHeadlessSmoke = ProcessInfo.processInfo.environment["LOCKIT_HEADLESS_SMOKE"] == "1"
            if !isHeadlessSmoke {
                onPresentApp?(showOnboarding)
            }
            return IPCResponse(
                ok: true,
                message: showOnboarding ? "Opened LockIt tutorial." : "Presented LockIt.",
                status: statusSnapshot()
            )

        case .getSessionHistory(let limit):
            let history = sessionHistoryStore.recent(limit: max(1, min(50, limit)))
            return IPCResponse(ok: true, message: "OK", sessions: history)
        }
    }

    private func syncLaunchAtLoginStateFromSystem() {
        let registered = (SMAppService.mainApp.status == .enabled)
        if settings.launchAtLogin != registered {
            settingsStore.update { $0.launchAtLogin = registered }
            settings = settingsStore.settings
        }
    }

    private func applyLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            lastErrorMessage = "Launch at Login update failed: \(error.localizedDescription)"
        }
    }
}
