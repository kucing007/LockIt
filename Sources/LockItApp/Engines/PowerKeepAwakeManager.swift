import Foundation
import IOKit.pwr_mgt
import os

final class PowerKeepAwakeManager: @unchecked Sendable {
    private struct AssertionState: Sendable {
        var displayAssertionID: IOPMAssertionID = 0
        var systemAssertionID: IOPMAssertionID = 0
        var isActive: Bool = false
    }

    private let lock = OSAllocatedUnfairLock(initialState: AssertionState())

    var isActive: Bool {
        lock.withLock { $0.isActive }
    }

    deinit {
        deactivate()
    }

    @discardableResult
    func activate() -> Bool {
        lock.withLock { state in
            if state.isActive { return true }

            let reason = "LockIt active session keeping Mac awake for running agents" as CFString
            var displayID: IOPMAssertionID = 0
            var systemID: IOPMAssertionID = 0

            let displayRC = IOPMAssertionCreateWithName(
                "PreventUserIdleDisplaySleep" as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason,
                &displayID
            )
            let systemRC = IOPMAssertionCreateWithName(
                "PreventUserIdleSystemSleep" as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason,
                &systemID
            )

            if displayRC == kIOReturnSuccess {
                state.displayAssertionID = displayID
            }
            if systemRC == kIOReturnSuccess {
                state.systemAssertionID = systemID
            }

            state.isActive = (displayRC == kIOReturnSuccess || systemRC == kIOReturnSuccess)
            return state.isActive
        }
    }

    func deactivate() {
        lock.withLock { state in
            if state.displayAssertionID != 0 {
                IOPMAssertionRelease(state.displayAssertionID)
                state.displayAssertionID = 0
            }
            if state.systemAssertionID != 0 {
                IOPMAssertionRelease(state.systemAssertionID)
                state.systemAssertionID = 0
            }
            state.isActive = false
        }
    }
}
