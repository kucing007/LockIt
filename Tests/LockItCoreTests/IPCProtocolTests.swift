import XCTest
import Darwin
import os
@testable import LockItCore

final class IPCProtocolTests: XCTestCase {
    func testUnixSocketRoundTripForAllCommandsIncludingTelemetryAndProfiles() throws {
        let shortID = String(UUID().uuidString.prefix(8))
        let socketPath = "/tmp/lockit-test-\(shortID).sock"
        defer { unlink(socketPath) }

        final class MockState: @unchecked Sendable {
            struct DataState: Sendable {
                var state: LockState = .unlocked
                var mode: VisualMode = .watch
                var strict: Bool = false
                var profile: String? = nil
                var pinnedApp: String? = nil
                var spotlight: Bool = false
                var agents: [String: AgentActivitySnapshot] = [:]
                var lastAlert: AlertNotificationPayload? = nil
            }
            let lock = OSAllocatedUnfairLock(initialState: DataState())
        }
        let mock = MockState()

        let server = IPCServer(socketPath: socketPath) { request in
            switch request {
            case .status:
                let s = mock.lock.withLock { $0 }
                let vitals = SystemVitalsSnapshot(
                    hostCpuPercent: 42.5,
                    memoryUsedBytes: 12 * 1_073_741_824,
                    memoryTotalBytes: 32 * 1_073_741_824,
                    batteryPercent: 85,
                    isOnACPower: true,
                    batteryWatts: -14.2,
                    batteryTimeRemainingMinutes: 210,
                    thermalLevel: .fair
                )
                let snap = LockStatusSnapshot(
                    state: s.state,
                    visualMode: s.mode,
                    strictInputLock: s.strict,
                    lockedSince: s.state == .unlocked ? nil : Date(),
                    escalateAt: nil,
                    blockedInputCount: 2,
                    spaceSwitchCount: 0,
                    tamperLogCount: 1,
                    accessibilityGranted: true,
                    keepAwakeActive: s.state != .unlocked,
                    batteryPercent: 85,
                    isOnACPower: true,
                    appPID: 1234,
                    activeProfileId: s.profile,
                    pinnedAppName: s.pinnedApp,
                    spotlightCutoutActive: s.spotlight,
                    activeAgentCount: s.agents.count,
                    vitals: vitals
                )
                return IPCResponse(ok: true, message: "OK", status: snap, vitals: vitals)

            case .lock(let mode, let strict, _, let profile, _, let pinAppName, let spotlightCutout):
                mock.lock.withLock { state in
                    state.state = .locked
                    if let mode { state.mode = mode }
                    if let strict { state.strict = strict }
                    state.profile = profile
                    state.pinnedApp = pinAppName
                    state.spotlight = spotlightCutout ?? false
                }
                return IPCResponse(ok: true, message: "Locked")

            case .setMode(let mode):
                mock.lock.withLock { $0.mode = mode }
                return IPCResponse(ok: true, message: "Mode switched to \(mode.rawValue)")

            case .triggerUnlock:
                mock.lock.withLock { $0.state = .authenticating }
                return IPCResponse(ok: true, message: "Authentication prompt triggered")

            case .getLog:
                let sample = [TamperEvent(kind: .spaceSwitch, detail: "Test space switch")]
                return IPCResponse(ok: true, message: "OK", events: sample)

            case .clearLog:
                return IPCResponse(ok: true, message: "Cleared", events: [])

            case .agentUpsert(let payload):
                let clean = payload.sanitized()
                let snap = AgentActivitySnapshot(
                    id: clean.id,
                    name: clean.name,
                    source: .pushed,
                    state: clean.state,
                    pid: clean.pid,
                    statusText: clean.statusText,
                    progress: clean.progress,
                    tokensIn: clean.tokensIn,
                    tokensOut: clean.tokensOut,
                    costUSD: clean.costUSD,
                    recentLogLines: clean.logLines ?? []
                )
                mock.lock.withLock { $0.agents[clean.id] = snap }
                return IPCResponse(ok: true, message: "Updated", agents: [snap])

            case .agentAppendLog(let id, let name, let lines):
                let clean = AgentPushPayload.sanitizeLogLines(lines)
                let snap = AgentActivitySnapshot(id: id, name: name, source: .pushed, recentLogLines: clean)
                mock.lock.withLock { $0.agents[id] = snap }
                return IPCResponse(ok: true, message: "Logged \(clean.count)", agents: [snap])

            case .agentRemove(let id):
                mock.lock.withLock { _ = $0.agents.removeValue(forKey: id) }
                return IPCResponse(ok: true, message: "Removed")

            case .listAgents:
                let list = mock.lock.withLock { Array($0.agents.values) }
                return IPCResponse(ok: true, message: "OK", agents: list)

            case .notify(let alert):
                mock.lock.withLock { $0.lastAlert = alert }
                return IPCResponse(ok: true, message: "Notified")

            case .listProfiles:
                return IPCResponse(ok: true, message: "OK", profiles: LockProfile.builtInDefaults)

            case .presentApp(let showOnboarding):
                return IPCResponse(ok: true, message: showOnboarding ? "Opened tutorial" : "Presented app")

            case .getSessionHistory:
                let sample = LockSessionSummary(
                    startedAt: Date().addingTimeInterval(-600),
                    endedAt: Date(),
                    visualMode: .blur,
                    profileName: "Public Cafe",
                    startBatteryPercent: 80,
                    endBatteryPercent: 75,
                    blockedInputCount: 2
                )
                return IPCResponse(ok: true, message: "OK", sessions: [sample])
            }
        }

        try server.start()
        defer { server.stop() }

        let client = IPCClient(socketPath: socketPath)

        // 1. status + vitals
        let statusResp = try client.send(.status)
        XCTAssertTrue(statusResp.ok)
        XCTAssertEqual(statusResp.status?.state, .unlocked)
        XCTAssertEqual(statusResp.vitals?.thermalLevel, .fair)

        // 2. lock with profile + pin + spotlight
        let lockResp = try client.send(.lock(
            mode: .blur,
            strict: true,
            durationSeconds: 1800,
            profile: "public-cafe",
            pinFrontmost: false,
            pinAppName: "Cursor",
            spotlightCutout: true
        ))
        XCTAssertTrue(lockResp.ok)
        let afterLock = try client.send(.status)
        XCTAssertEqual(afterLock.status?.state, .locked)
        XCTAssertEqual(afterLock.status?.activeProfileId, "public-cafe")
        XCTAssertEqual(afterLock.status?.pinnedAppName, "Cursor")
        XCTAssertEqual(afterLock.status?.spotlightCutoutActive, true)

        // 3. agentUpsert / listAgents / agentRemove
        let upsertResp = try client.send(.agentUpsert(AgentPushPayload(
            id: "claude-1",
            name: "Claude Code",
            statusText: "Running unit tests",
            state: .running,
            progress: 0.65,
            tokensIn: 30_000,
            tokensOut: 12_000,
            costUSD: 0.38,
            pid: 4242
        )))
        XCTAssertTrue(upsertResp.ok)
        let listResp = try client.send(.listAgents)
        XCTAssertEqual(listResp.agents?.count, 1)
        XCTAssertEqual(listResp.agents?.first?.formattedTokens, "42.0k")
        XCTAssertEqual(listResp.agents?.first?.formattedCost, "$0.38")

        _ = try client.send(.agentRemove(id: "claude-1"))
        let listAfterRemove = try client.send(.listAgents)
        XCTAssertEqual(listAfterRemove.agents?.count, 0)

        // 4. notify & listProfiles
        let notifyResp = try client.send(.notify(AlertNotificationPayload(
            agentName: "Codex",
            kind: .done,
            message: "Build green"
        )))
        XCTAssertTrue(notifyResp.ok)

        let profilesResp = try client.send(.listProfiles)
        XCTAssertEqual(profilesResp.profiles?.count, 4)

        let presentResp = try client.send(.presentApp(showOnboarding: false))
        XCTAssertTrue(presentResp.ok)
        XCTAssertEqual(presentResp.message, "Presented app")

        let tutorialResp = try client.send(.presentApp(showOnboarding: true))
        XCTAssertTrue(tutorialResp.ok)
        XCTAssertEqual(tutorialResp.message, "Opened tutorial")

        let logAppendResp = try client.send(.agentAppendLog(id: "cli-1", name: "Runner", lines: ["\u{001B}[32mTests passed\u{001B}[0m"]))
        XCTAssertTrue(logAppendResp.ok)
        XCTAssertEqual(logAppendResp.agents?.first?.recentLogLines, ["Tests passed"])

        let historyResp = try client.send(.getSessionHistory(limit: 5))
        XCTAssertTrue(historyResp.ok)
        XCTAssertEqual(historyResp.sessions?.count, 1)
        XCTAssertEqual(historyResp.sessions?.first?.batteryDeltaText, "80% → 75% (-5%)")

        // 5. triggerUnlock (must transition to authenticating, not unlocked)
        let unlockResp = try client.send(.triggerUnlock)
        XCTAssertTrue(unlockResp.ok)
        let afterUnlockTrigger = try client.send(.status)
        XCTAssertEqual(afterUnlockTrigger.status?.state, .authenticating)
    }

    func testSingleInstanceLockMutualExclusion() {
        let shortID = String(UUID().uuidString.prefix(8))
        let lockPath = "/tmp/lockit-lock-\(shortID).lock"
        defer { unlink(lockPath) }

        let first = SingleInstanceLock(lockPath: lockPath)
        let second = SingleInstanceLock(lockPath: lockPath)

        XCTAssertTrue(first.tryAcquire())
        XCTAssertTrue(first.isHeld)
        XCTAssertFalse(second.tryAcquire())
        XCTAssertFalse(second.isHeld)

        first.release()
        XCTAssertFalse(first.isHeld)
        XCTAssertTrue(second.tryAcquire())
        second.release()
    }

    func testIPCServerStopDoesNotUnlinkReplacedSocketInode() throws {
        let shortID = String(UUID().uuidString.prefix(8))
        let socketPath = "/tmp/lockit-inode-\(shortID).sock"
        defer { unlink(socketPath) }

        let server1 = IPCServer(socketPath: socketPath) { _ in IPCResponse(ok: true, message: "s1") }
        let server2 = IPCServer(socketPath: socketPath) { _ in IPCResponse(ok: true, message: "s2") }

        try server1.start()
        try server2.start()
        defer { server2.stop() }

        // Stopping server1 must NOT delete server2's live socket inode!
        server1.stop()

        let client = IPCClient(socketPath: socketPath)
        let resp = try client.send(.status)
        XCTAssertEqual(resp.message, "s2")
    }

    func testMissingSocketReturnsNotRunningError() {
        let client = IPCClient(socketPath: "/tmp/lockit-nonexistent-\(UUID().uuidString.prefix(8)).sock")
        XCTAssertThrowsError(try client.send(.status)) { error in
            guard case IPCError.notRunning = error else {
                XCTFail("Expected IPCError.notRunning, got \(error)")
                return
            }
        }
    }
}
