import Foundation
import CoreGraphics
import Carbon.HIToolbox
import Darwin
import LockItCore
import os

private func lockItEventTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else {
        return Unmanaged.passUnretained(event)
    }
    let engine = Unmanaged<InputLockEngine>.fromOpaque(userInfo).takeUnretainedValue()
    return engine.handleTapEvent(type: type, event: event)
}

final class InputLockEngine: @unchecked Sendable {
    struct Callbacks: Sendable {
        let onUnlockHotkey: @Sendable () -> Void
        /// (category, accumulatedBlockedDelta, shouldTriggerShake)
        let onBlockedTamperInput: @Sendable (EventCategory, Int, Bool) -> Void
        /// 1Hz throttled synthetic GUI-driving agent PID attribution (> 0)
        let onSyntheticAgentPID: @Sendable (pid_t) -> Void
        /// Fired if event tap becomes invalid and cannot be re-enabled
        let onTapHealthDegraded: @Sendable () -> Void

        init(
            onUnlockHotkey: @escaping @Sendable () -> Void,
            onBlockedTamperInput: @escaping @Sendable (EventCategory, Int, Bool) -> Void,
            onSyntheticAgentPID: @escaping @Sendable (pid_t) -> Void = { _ in },
            onTapHealthDegraded: @escaping @Sendable () -> Void = {}
        ) {
            self.onUnlockHotkey = onUnlockHotkey
            self.onBlockedTamperInput = onBlockedTamperInput
            self.onSyntheticAgentPID = onSyntheticAgentPID
            self.onTapHealthDegraded = onTapHealthDegraded
        }
    }

    private struct RemapperCacheEntry: Sendable {
        let isRemapper: Bool
        let cachedAt: CFAbsoluteTime
    }

    private struct TapState: @unchecked Sendable {
        var tap: CFMachPort?
        var runLoopSource: CFRunLoopSource?
        var tapRunLoop: CFRunLoop?
        var tapThread: Thread?
        var exitSemaphore: DispatchSemaphore?
        var policy: TapPolicySnapshot = TapPolicySnapshot(state: .unlocked, strictInputLock: false)
        var callbacks: Callbacks?

        // Lock-time release grace & stuck-modifier prevention
        var lockEngagedAt: CFAbsoluteTime = 0
        var heldKeysAtLockTime: Set<UInt16> = []
        var heldModifiersAtLockTime: HotkeyModifiers = []

        // Atomic exact blocked count & throttled UI callbacks
        var pendingBlockedCount: Int = 0
        var lastTamperDispatchTime: CFAbsoluteTime = 0
        var lastShakeDispatchTime: CFAbsoluteTime = 0

        // Throttled 1Hz synthetic agent GUI attribution
        var lastSyntheticEmitByPID: [Int64: CFAbsoluteTime] = [:]

        // Cached PID -> remapper verdict (30s TTL)
        var remapperCache: [Int64: RemapperCacheEntry] = [:]

        // Cached active auth window geometry + display bounds (pure CG, thread-safe)
        var authWindowRects: [CGRect] = []
        var authWindowLevel: Int32? = nil
        var lastAuthWindowScanTime: CFAbsoluteTime = 0
        var displayBoundsCache: [CGRect] = []
        var lastDisplayScanTime: CFAbsoluteTime = 0
    }

    private static let postLockGraceSeconds: CFAbsoluteTime = 0.40
    private static let heldReleaseExpirySeconds: CFAbsoluteTime = 1.50
    private static let tamperDispatchInterval: CFAbsoluteTime = 0.20
    private static let shakeThrottleInterval: CFAbsoluteTime = 0.45
    private static let syntheticPIDThrottleInterval: CFAbsoluteTime = 1.0

    private let lock = OSAllocatedUnfairLock(initialState: TapState())

    deinit {
        disengage()
    }

    var isEngaged: Bool {
        lock.withLock { $0.tap != nil }
    }

    func isHealthy() -> Bool {
        lock.withLockUnchecked { state in
            guard let tap = state.tap else { return false }
            return CFMachPortIsValid(tap) && CGEvent.tapIsEnabled(tap: tap)
        }
    }

    /// Returns the window level of the active macOS LocalAuthentication dialog (`coreautha`,
    /// `CoreServicesUIAgent`, `SecurityAgent`, `LocalAuthenticationUI`), refreshing immediately if stale.
    func currentAuthWindowLevel(forceRefresh: Bool = true) -> Int32? {
        if forceRefresh {
            let (rects, level) = Self.scanAuthWindows()
            let now = CFAbsoluteTimeGetCurrent()
            lock.withLock { state in
                state.authWindowRects = rects
                state.authWindowLevel = level
                state.lastAuthWindowScanTime = now
            }
            return level
        }
        return lock.withLock { $0.authWindowLevel }
    }

    func drainPendingBlockedCount() -> Int {
        lock.withLock { state in
            let pending = state.pendingBlockedCount
            state.pendingBlockedCount = 0
            return pending
        }
    }

    @discardableResult
    func engage(policy: TapPolicySnapshot, callbacks: Callbacks) -> Bool {
        disengage()

        // Snapshot physically held keys & modifiers right as lock engages so their matching
        // release events pass through once and never leave stuck ⌃⌥⌘ modifiers.
        let (initialHeldKeys, initialHeldMods) = Self.captureCurrentlyHeldHIDInput(policy: policy)
        let now = CFAbsoluteTimeGetCurrent()
        let initialDisplays = Self.scanActiveDisplayBounds()

        let startSemaphore = DispatchSemaphore(value: 0)
        let exitSemaphore = DispatchSemaphore(value: 0)
        let startSucceeded = OSAllocatedUnfairLock(initialState: false)

        let thread = Thread { [weak self] in
            // Elevate tap thread to interactive QoS so it is never stalled by main-thread UI/disk work.
            pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0)
            defer { exitSemaphore.signal() }

            guard let self else {
                startSemaphore.signal()
                return
            }

            let mask = Self.buildEventMask()
            let selfPtr = Unmanaged.passUnretained(self).toOpaque()

            guard let tap = CGEvent.tapCreate(
                tap: .cghidEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: lockItEventTapCallback,
                userInfo: selfPtr
            ) else {
                startSemaphore.signal()
                return
            }

            guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
                CFMachPortInvalidate(tap)
                startSemaphore.signal()
                return
            }

            let currentRL = CFRunLoopGetCurrent()
            let enrichedPolicy = TapPolicySnapshot(
                state: policy.state,
                strictInputLock: policy.strictInputLock,
                defaultMode: policy.defaultMode,
                lockHotkey: policy.lockHotkey,
                blurLockHotkey: policy.blurLockHotkey,
                isLockReleaseGraceActive: true,
                heldKeysAtLockTime: initialHeldKeys,
                heldModifiersAtLockTime: initialHeldMods
            )

            self.lock.withLockUnchecked { state in
                state.tap = tap
                state.runLoopSource = source
                state.tapRunLoop = currentRL
                state.exitSemaphore = exitSemaphore
                state.policy = enrichedPolicy
                state.callbacks = callbacks
                state.lockEngagedAt = now
                state.heldKeysAtLockTime = initialHeldKeys
                state.heldModifiersAtLockTime = initialHeldMods
                state.pendingBlockedCount = 0
                state.lastTamperDispatchTime = 0
                state.lastShakeDispatchTime = 0
                state.lastSyntheticEmitByPID.removeAll()
                state.authWindowRects = []
                state.authWindowLevel = nil
                state.lastAuthWindowScanTime = 0
                state.displayBoundsCache = initialDisplays
                state.lastDisplayScanTime = now
            }

            CFRunLoopAddSource(currentRL, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            startSucceeded.withLock { $0 = true }
            startSemaphore.signal()

            CFRunLoopRun()

            // Cleanup on the tap thread itself before exiting.
            CGEvent.tapEnable(tap: tap, enable: false)
            CFRunLoopRemoveSource(currentRL, source, .commonModes)
            CFMachPortInvalidate(tap)
        }

        thread.name = "com.fahri.LockIt.event-tap"
        lock.withLockUnchecked { state in
            state.tapThread = thread
        }
        thread.start()

        _ = startSemaphore.wait(timeout: .now() + 2.0)
        let ok = startSucceeded.withLock { $0 }
        if !ok {
            disengage()
        }
        return ok
    }

    func updatePolicy(_ policy: TapPolicySnapshot) {
        let now = CFAbsoluteTimeGetCurrent()
        let shouldPreScanAuth = (policy.state == .authenticating)
        let scannedAuth = shouldPreScanAuth ? Self.scanAuthWindows() : ([], nil)

        lock.withLock { state in
            let inGrace = (now - state.lockEngagedAt) < Self.postLockGraceSeconds
            let keepHeld = (now - state.lockEngagedAt) < Self.heldReleaseExpirySeconds
            state.policy = TapPolicySnapshot(
                state: policy.state,
                strictInputLock: policy.strictInputLock,
                defaultMode: policy.defaultMode,
                lockHotkey: policy.lockHotkey,
                blurLockHotkey: policy.blurLockHotkey,
                isLockReleaseGraceActive: policy.isLockReleaseGraceActive || inGrace,
                heldKeysAtLockTime: keepHeld ? state.heldKeysAtLockTime : [],
                heldModifiersAtLockTime: keepHeld ? state.heldModifiersAtLockTime : []
            )
            if shouldPreScanAuth {
                state.authWindowRects = scannedAuth.0
                state.authWindowLevel = scannedAuth.1
                state.lastAuthWindowScanTime = now
            } else {
                state.authWindowRects = []
                state.authWindowLevel = nil
                state.lastAuthWindowScanTime = 0
            }
        }
    }

    func disengage() {
        let teardown: (tap: CFMachPort?, source: CFRunLoopSource?, runLoop: CFRunLoop?, thread: Thread?, exitSem: DispatchSemaphore?) =
            lock.withLockUnchecked { state in
                let result = (state.tap, state.runLoopSource, state.tapRunLoop, state.tapThread, state.exitSemaphore)
                state.tap = nil
                state.runLoopSource = nil
                state.tapRunLoop = nil
                state.tapThread = nil
                state.exitSemaphore = nil
                state.policy = TapPolicySnapshot(state: .unlocked, strictInputLock: false)
                state.callbacks = nil
                state.heldKeysAtLockTime.removeAll()
                state.heldModifiersAtLockTime = []
                state.pendingBlockedCount = 0
                state.authWindowRects = []
                state.authWindowLevel = nil
                return result
            }

        if let tap = teardown.tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let rl = teardown.runLoop {
            if let source = teardown.source {
                CFRunLoopRemoveSource(rl, source, .commonModes)
            }
            CFRunLoopStop(rl)
            CFRunLoopWakeUp(rl)
        }
        if let sem = teardown.exitSem, teardown.thread !== Thread.current {
            _ = sem.wait(timeout: .now() + 1.5)
        }
    }

    fileprivate func handleTapEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            let (tap, degradedCB): (CFMachPort?, (@Sendable () -> Void)?) = lock.withLockUnchecked { state in
                (state.tap, state.callbacks?.onTapHealthDegraded)
            }
            if let tap {
                if CFMachPortIsValid(tap) {
                    CGEvent.tapEnable(tap: tap, enable: true)
                    if !CGEvent.tapIsEnabled(tap: tap), let degradedCB {
                        DispatchQueue.main.async { degradedCB() }
                    }
                } else if let degradedCB {
                    DispatchQueue.main.async { degradedCB() }
                }
            }
            return Unmanaged.passUnretained(event)
        }

        let now = CFAbsoluteTimeGetCurrent()
        let category = Self.classify(type: type)
        let sourcePID = event.getIntegerValueField(.eventSourceUnixProcessID)

        let keyCode: UInt16?
        if category == .keyDown || category == .keyUp || category == .flagsChanged {
            keyCode = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        } else {
            keyCode = nil
        }

        let isAutoRepeat = (category == .keyDown) && (event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
        let modifiers = HotkeyModifiers(cgFlags: event.flags)

        let isRemapper: Bool
        if sourcePID > 0 {
            isRemapper = isKnownRemapperPID(sourcePID, now: now)
        } else {
            isRemapper = false
        }

        // Check current lock state to decide if we need auth-mode window/secure-input checks.
        let currentState = lock.withLock { $0.policy.state }
        var isInsideAuthWindow: Bool? = nil
        var isInRestrictedZone = false
        var isSecureInput = false

        if currentState == .authenticating && (sourcePID == 0 || isRemapper) {
            if category == .keyDown || category == .keyUp {
                isSecureInput = IsSecureEventInputEnabled()
            }
            if category == .mouseClick || category == .mouseMove || category == .scroll {
                let loc = event.location
                let (rects, displays) = fetchAuthAndDisplayBounds(now: now)
                if !rects.isEmpty {
                    isInsideAuthWindow = rects.contains { $0.insetBy(dx: -8, dy: -8).contains(loc) }
                }
                if isInsideAuthWindow != true {
                    isInRestrictedZone = Self.isPointInRestrictedScreenZone(loc, displays: displays)
                }
            }
        }

        let inspection = EventInspection(
            category: category,
            sourceUnixPID: sourcePID,
            keyCode: keyCode,
            modifiers: modifiers,
            isAutoRepeat: isAutoRepeat,
            isKnownRemapper: isRemapper,
            isInsideAuthWindow: isInsideAuthWindow,
            isInRestrictedScreenZone: isInRestrictedZone,
            isSecureInputActive: isSecureInput
        )

        struct DecisionOutput: Sendable {
            let action: EventAction
            let callbacks: Callbacks?
            let tamperDeltaToDispatch: Int
            let shouldTriggerShake: Bool
            let syntheticPIDToEmit: pid_t?
        }

        let output: DecisionOutput = lock.withLock { state in
            // Refresh dynamic grace/held-key expiration inside the policy snapshot.
            let elapsedSinceLock = now - state.lockEngagedAt
            let graceActive = elapsedSinceLock < Self.postLockGraceSeconds
            if elapsedSinceLock >= Self.heldReleaseExpirySeconds {
                state.heldKeysAtLockTime.removeAll()
                state.heldModifiersAtLockTime = []
            }

            let effectivePolicy = TapPolicySnapshot(
                state: state.policy.state,
                strictInputLock: state.policy.strictInputLock,
                defaultMode: state.policy.defaultMode,
                lockHotkey: state.policy.lockHotkey,
                blurLockHotkey: state.policy.blurLockHotkey,
                isLockReleaseGraceActive: graceActive,
                heldKeysAtLockTime: state.heldKeysAtLockTime,
                heldModifiersAtLockTime: state.heldModifiersAtLockTime
            )

            let action = EventDecisionEngine.decide(event: inspection, policy: effectivePolicy)

            // Consume released held keys/modifiers once they pass through.
            if action == .passThrough && sourcePID == 0 && state.policy.state == .locked {
                if category == .keyUp, let kc = keyCode {
                    state.heldKeysAtLockTime.remove(kc)
                } else if category == .flagsChanged && modifiers.isEmpty {
                    state.heldModifiersAtLockTime = []
                }
            }

            var tamperDelta = 0
            var triggerShake = false
            var syntheticPID: pid_t? = nil

            switch action {
            case .block(let countAsTamper):
                if countAsTamper {
                    state.pendingBlockedCount += 1
                    if now - state.lastTamperDispatchTime >= Self.tamperDispatchInterval {
                        state.lastTamperDispatchTime = now
                        tamperDelta = state.pendingBlockedCount
                        state.pendingBlockedCount = 0
                        if now - state.lastShakeDispatchTime >= Self.shakeThrottleInterval {
                            state.lastShakeDispatchTime = now
                            triggerShake = true
                        }
                    }
                }

            case .passThrough:
                if sourcePID > 0 && !isRemapper && state.policy.state != .unlocked {
                    let lastEmit = state.lastSyntheticEmitByPID[sourcePID] ?? 0
                    if now - lastEmit >= Self.syntheticPIDThrottleInterval {
                        state.lastSyntheticEmitByPID[sourcePID] = now
                        if state.lastSyntheticEmitByPID.count > 128 {
                            state.lastSyntheticEmitByPID.removeAll(keepingCapacity: true)
                            state.lastSyntheticEmitByPID[sourcePID] = now
                        }
                        syntheticPID = pid_t(sourcePID)
                    }
                }

            case .triggerUnlockAuth, .triggerLock:
                break
            }

            return DecisionOutput(
                action: action,
                callbacks: state.callbacks,
                tamperDeltaToDispatch: tamperDelta,
                shouldTriggerShake: triggerShake,
                syntheticPIDToEmit: syntheticPID
            )
        }

        switch output.action {
        case .passThrough:
            if let pid = output.syntheticPIDToEmit, let cb = output.callbacks?.onSyntheticAgentPID {
                DispatchQueue.main.async {
                    cb(pid)
                }
            }
            return Unmanaged.passUnretained(event)

        case .triggerUnlockAuth:
            if let cb = output.callbacks?.onUnlockHotkey {
                DispatchQueue.main.async {
                    cb()
                }
            }
            return nil

        case .triggerLock:
            return nil

        case .block:
            if output.tamperDeltaToDispatch > 0, let cb = output.callbacks?.onBlockedTamperInput {
                let delta = output.tamperDeltaToDispatch
                let shake = output.shouldTriggerShake
                DispatchQueue.main.async {
                    cb(category, delta, shake)
                }
            }
            return nil
        }
    }

    // MARK: - Helpers (Thread-Safe Pure C / CoreGraphics)

    private func isKnownRemapperPID(_ pid: Int64, now: CFAbsoluteTime) -> Bool {
        if let cached = lock.withLock({ $0.remapperCache[pid] }), now - cached.cachedAt < 30.0 {
            return cached.isRemapper
        }

        var pathBuf = [CChar](repeating: 0, count: 4096)
        let len = proc_pidpath(pid_t(pid), &pathBuf, UInt32(pathBuf.count))
        let isRemapper: Bool
        if len > 0 {
            let path = pathBuf.withUnsafeBufferPointer { buf -> String in
                String(decoding: buf.prefix(Int(len)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            }
            isRemapper = EventDecisionEngine.isKnownRemapperProcess(nameOrPath: path)
        } else {
            isRemapper = false
        }

        lock.withLock { state in
            if state.remapperCache.count > 256 {
                state.remapperCache.removeAll(keepingCapacity: true)
            }
            state.remapperCache[pid] = RemapperCacheEntry(isRemapper: isRemapper, cachedAt: now)
        }
        return isRemapper
    }

    private func fetchAuthAndDisplayBounds(now: CFAbsoluteTime) -> ([CGRect], [CGRect]) {
        let needsAuthScan: Bool = lock.withLock { now - $0.lastAuthWindowScanTime >= 0.15 }
        let needsDisplayScan: Bool = lock.withLock { now - $0.lastDisplayScanTime >= 1.0 }

        let newAuth: ([CGRect], Int32?)? = needsAuthScan ? Self.scanAuthWindows() : nil
        let newDisplays: [CGRect]? = needsDisplayScan ? Self.scanActiveDisplayBounds() : nil

        return lock.withLock { state in
            if let (rects, level) = newAuth {
                state.authWindowRects = rects
                state.authWindowLevel = level
                state.lastAuthWindowScanTime = now
            }
            if let displays = newDisplays {
                state.displayBoundsCache = displays
                state.lastDisplayScanTime = now
            }
            return (state.authWindowRects, state.displayBoundsCache)
        }
    }

    private static func scanAuthWindows() -> ([CGRect], Int32?) {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return ([], nil)
        }
        var rects: [CGRect] = []
        var minLevel: Int32? = nil

        for info in list {
            guard let owner = info[kCGWindowOwnerName as String] as? String,
                  EventDecisionEngine.systemAuthWindowOwners.contains(owner) else {
                continue
            }
            let alpha = (info[kCGWindowAlpha as String] as? Double) ?? 1.0
            guard alpha > 0.01 else { continue }

            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict),
                  rect.width >= 80, rect.height >= 60 else {
                continue
            }
            rects.append(rect)

            if let layer = info[kCGWindowLayer as String] as? Int32 {
                if let existing = minLevel {
                    minLevel = min(existing, layer)
                } else {
                    minLevel = layer
                }
            }
        }
        return (rects, minLevel)
    }

    private static func scanActiveDisplayBounds() -> [CGRect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else {
            return [CGDisplayBounds(CGMainDisplayID())]
        }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else {
            return [CGDisplayBounds(CGMainDisplayID())]
        }
        return ids.prefix(Int(count)).map { CGDisplayBounds($0) }
    }

    private static func isPointInRestrictedScreenZone(_ point: CGPoint, displays: [CGRect]) -> Bool {
        guard let bounds = displays.first(where: { $0.contains(point) }) ?? displays.first else {
            return false
        }
        // Top Menu Bar strip (38pt covers notched & non-notched menu bar)
        if point.y < bounds.minY + 38.0 {
            return true
        }
        // 16pt Hot Corners on all 4 corners
        let nearLeft = point.x <= bounds.minX + 16.0
        let nearRight = point.x >= bounds.maxX - 16.0
        let nearTop = point.y <= bounds.minY + 16.0
        let nearBottom = point.y >= bounds.maxY - 16.0
        if (nearLeft || nearRight) && (nearTop || nearBottom) {
            return true
        }
        // Dock trigger edges (bottom, left, right)
        if point.y >= bounds.maxY - 6.0 || point.x <= bounds.minX + 4.0 || point.x >= bounds.maxX - 4.0 {
            return true
        }
        return false
    }

    private static func captureCurrentlyHeldHIDInput(policy: TapPolicySnapshot) -> (Set<UInt16>, HotkeyModifiers) {
        let flags = CGEventSource.flagsState(.hidSystemState)
        var heldMods = HotkeyModifiers(cgFlags: flags)
        var heldKeys: Set<UInt16> = []

        for kc: UInt16 in 0..<128 {
            if CGEventSource.keyState(.hidSystemState, key: CGKeyCode(kc)) {
                heldKeys.insert(kc)
            }
        }
        // Also ensure lock/blur keyCodes are included if currently pressed
        if CGEventSource.keyState(.hidSystemState, key: CGKeyCode(policy.lockHotkey.keyCode)) {
            heldKeys.insert(policy.lockHotkey.keyCode)
            heldMods.formUnion(policy.lockHotkey.modifiers)
        }
        if CGEventSource.keyState(.hidSystemState, key: CGKeyCode(policy.blurLockHotkey.keyCode)) {
            heldKeys.insert(policy.blurLockHotkey.keyCode)
            heldMods.formUnion(policy.blurLockHotkey.modifiers)
        }
        return (heldKeys, heldMods)
    }

    private static func buildEventMask() -> CGEventMask {
        var mask: CGEventMask = 0
        let standardTypes: [CGEventType] = [
            .keyDown,
            .keyUp,
            .flagsChanged,
            .leftMouseDown,
            .leftMouseUp,
            .rightMouseDown,
            .rightMouseUp,
            .mouseMoved,
            .leftMouseDragged,
            .rightMouseDragged,
            .scrollWheel,
            .otherMouseDown,
            .otherMouseUp,
            .otherMouseDragged
        ]
        for t in standardTypes {
            mask |= (CGEventMask(1) << t.rawValue)
        }
        for raw in EventDecisionEngine.extraBlockedRawEventTypes {
            mask |= (CGEventMask(1) << raw)
        }
        return mask
    }

    private static func classify(type: CGEventType) -> EventCategory {
        switch type {
        case .keyDown:
            return .keyDown
        case .keyUp:
            return .keyUp
        case .flagsChanged:
            return .flagsChanged
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .tabletPointer, .tabletProximity:
            return .mouseMove
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
            return .mouseClick
        case .scrollWheel:
            return .scroll
        default:
            switch type.rawValue {
            case 14:
                return .systemDefined
            case 18, 19, 20, 29, 30, 31, 32, 33, 34, 37, 38:
                return .gesture
            case 23, 24:
                return .mouseMove
            default:
                return .other
            }
        }
    }
}
