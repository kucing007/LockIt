import Foundation
import CoreGraphics
import Darwin
import LockItCore
import os

final class DisplayBrightnessManager: @unchecked Sendable {
    private typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private struct State: @unchecked Sendable {
        var handle: UnsafeMutableRawPointer?
        var getFn: GetBrightnessFn?
        var setFn: SetBrightnessFn?
        var savedBrightness: [CGDirectDisplayID: Float] = [:]
        var pendingOfflineRestore: [CGDirectDisplayID: Float] = [:]
        var isDimmed: Bool = false
        var isSuspendedForAuth: Bool = false
    }

    private let lock = OSAllocatedUnfairLock(initialState: State())
    private let recoveryURL: URL

    init(recoveryURL: URL = AppPaths.brightnessRecoveryURL) {
        self.recoveryURL = recoveryURL
        loadFramework()
    }

    deinit {
        restoreDisplays()
        lock.withLock { state in
            if let handle = state.handle {
                dlclose(handle)
                state.handle = nil
            }
            state.getFn = nil
            state.setFn = nil
        }
    }

    var isDimmed: Bool {
        lock.withLock { $0.isDimmed }
    }

    /// Restores display brightness persisted before an unexpected crash / SIGKILL.
    func recoverFromPreviousCrashIfNeeded() {
        guard FileManager.default.fileExists(atPath: recoveryURL.path),
              let data = try? Data(contentsOf: recoveryURL),
              let rawMap = try? JSONDecoder().decode([String: Float].self, from: data) else {
            return
        }

        let online = Set(activeDisplayIDs())
        lock.withLock { state in
            guard let setFn = state.setFn else { return }
            for (key, value) in rawMap {
                guard let displayID = UInt32(key) else { continue }
                let clamped = max(0.05, min(1.0, value))
                if online.contains(displayID) {
                    _ = setFn(displayID, clamped)
                } else {
                    state.pendingOfflineRestore[displayID] = clamped
                }
            }
        }
        try? FileManager.default.removeItem(at: recoveryURL)
    }

    /// Returns true if the given display does not support Apple DisplayServices hardware dimming
    /// (typical for third-party USB-C / HDMI / DisplayPort monitors).
    func isExternalDisplayWithoutHardwareDimming(_ displayID: CGDirectDisplayID) -> Bool {
        lock.withLock { state in
            guard let getFn = state.getFn else { return true }
            var current: Float = 0
            return getFn(displayID, &current) != 0
        }
    }

    func dimDisplays(to targetLevel: Float) {
        let clamped = max(0.02, min(0.5, targetLevel))
        let displays = activeDisplayIDs()

        let snapshotToPersist: [CGDirectDisplayID: Float]? = lock.withLock { state in
            guard let getFn = state.getFn, let setFn = state.setFn else { return nil }
            var changedAny = false
            for displayID in displays {
                var current: Float = 0
                if getFn(displayID, &current) == 0 {
                    if state.savedBrightness[displayID] == nil {
                        state.savedBrightness[displayID] = current
                    }
                    // Always compute target against the original saved baseline (not already-dimmed `current`)
                    // so dragging the brightness slider upward while dimmed brightens smoothly.
                    let baseline = state.savedBrightness[displayID] ?? current
                    let target = min(baseline, clamped)
                    if setFn(displayID, target) == 0 {
                        changedAny = true
                    }
                }
            }
            if changedAny || !state.savedBrightness.isEmpty {
                state.isDimmed = true
                state.isSuspendedForAuth = false
                return state.savedBrightness
            }
            return nil
        }

        if let snapshotToPersist {
            persistRecoveryMap(snapshotToPersist)
        }
    }

    /// Temporarily restores saved brightness during `.authenticating` so Touch ID / password sheet
    /// is readable, while keeping `savedBrightness` intact in case auth is cancelled or fails.
    func suspendDimForAuth() {
        lock.withLock { state in
            guard state.isDimmed, !state.isSuspendedForAuth, let setFn = state.setFn else { return }
            let online = Set(activeDisplayIDs())
            for (displayID, original) in state.savedBrightness where online.contains(displayID) {
                _ = setFn(displayID, max(0.25, min(1.0, original)))
            }
            state.isSuspendedForAuth = true
        }
    }

    func resumeDimAfterAuth(targetLevel: Float) {
        let shouldResume = lock.withLock { $0.isDimmed && $0.isSuspendedForAuth }
        guard shouldResume else { return }
        dimDisplays(to: targetLevel)
    }

    /// Re-applies dimming to newly attached displays after `didChangeScreenParametersNotification`
    /// and flushes any deferred offline restorations if displays reconnected.
    func redimAfterDisplayChange(targetLevel: Float) {
        restorePendingOfflineDisplays()
        let shouldRedim = lock.withLock { $0.isDimmed && !$0.isSuspendedForAuth }
        if shouldRedim {
            dimDisplays(to: targetLevel)
        }
    }

    func restorePendingOfflineDisplays() {
        let online = Set(activeDisplayIDs())
        lock.withLock { state in
            guard let setFn = state.setFn, !state.pendingOfflineRestore.isEmpty else { return }
            for (displayID, original) in state.pendingOfflineRestore where online.contains(displayID) {
                if setFn(displayID, max(0.0, min(1.0, original))) == 0 {
                    state.pendingOfflineRestore.removeValue(forKey: displayID)
                }
            }
        }
    }

    func restoreDisplays() {
        let online = Set(activeDisplayIDs())
        let remainingPending: [CGDirectDisplayID: Float] = lock.withLock { state in
            guard let setFn = state.setFn else {
                state.savedBrightness.removeAll()
                state.isDimmed = false
                state.isSuspendedForAuth = false
                return state.pendingOfflineRestore
            }
            for (displayID, original) in state.savedBrightness {
                let clamped = max(0.0, min(1.0, original))
                if online.contains(displayID) && setFn(displayID, clamped) == 0 {
                    state.pendingOfflineRestore.removeValue(forKey: displayID)
                } else {
                    // Display is offline (e.g., MacBook lid closed in clamshell mode); defer restore until reconnect.
                    state.pendingOfflineRestore[displayID] = clamped
                }
            }
            state.savedBrightness.removeAll()
            state.isDimmed = false
            state.isSuspendedForAuth = false
            return state.pendingOfflineRestore
        }

        if remainingPending.isEmpty {
            try? FileManager.default.removeItem(at: recoveryURL)
        } else {
            persistRecoveryMap(remainingPending)
        }
    }

    private func loadFramework() {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let handle = dlopen(path, RTLD_LAZY) else { return }

        let getSym = dlsym(handle, "DisplayServicesGetBrightness")
        let setSym = dlsym(handle, "DisplayServicesSetBrightness")

        lock.withLockUnchecked { state in
            state.handle = handle
            if let getSym {
                state.getFn = unsafeBitCast(getSym, to: GetBrightnessFn.self)
            }
            if let setSym {
                state.setFn = unsafeBitCast(setSym, to: SetBrightnessFn.self)
            }
        }
    }

    private func persistRecoveryMap(_ map: [CGDirectDisplayID: Float]) {
        let stringMap = Dictionary(uniqueKeysWithValues: map.map { (String($0.key), $0.value) })
        do {
            _ = try? AppPaths.ensureSupportDirectory()
            let data = try JSONEncoder().encode(stringMap)
            try data.write(to: recoveryURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: recoveryURL.path)
        } catch {
            // Non-fatal
        }
    }

    private func activeDisplayIDs() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else {
            return [CGMainDisplayID()]
        }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else {
            return [CGMainDisplayID()]
        }
        return Array(ids.prefix(Int(count)))
    }
}
