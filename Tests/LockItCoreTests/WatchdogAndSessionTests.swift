import XCTest
@testable import LockItCore

final class WatchdogAndSessionTests: XCTestCase {
    func testWatchdogDetectsRunawayCPUAndRespectsCooldown() {
        let engine = WatchdogEngine()
        let config = WatchdogConfig(
            enabled: true,
            cpuPercentThreshold: 90,
            runawayDurationSeconds: 120,
            stuckDurationSeconds: 600,
            alertCooldownSeconds: 300
        )
        let t0 = Date(timeIntervalSince1970: 1_000)
        let hotAgent = AgentActivitySnapshot(id: "a1", name: "Claude Code", source: .passive, state: .running, cpuPercent: 98)

        XCTAssertTrue(engine.evaluate(agents: [hotAgent], vitals: nil, now: t0, config: config).isEmpty)
        XCTAssertTrue(engine.evaluate(agents: [hotAgent], vitals: nil, now: t0.addingTimeInterval(60), config: config).isEmpty)

        let fired = engine.evaluate(agents: [hotAgent], vitals: nil, now: t0.addingTimeInterval(125), config: config)
        XCTAssertEqual(fired.count, 1)
        XCTAssertEqual(fired.first?.kind, .runawayCPU)

        // Cooldown prevents spamming immediately on next tick
        XCTAssertTrue(engine.evaluate(agents: [hotAgent], vitals: nil, now: t0.addingTimeInterval(180), config: config).isEmpty)
        // After cooldown elapses, fires again if still runaway
        let firedAgain = engine.evaluate(agents: [hotAgent], vitals: nil, now: t0.addingTimeInterval(430), config: config)
        XCTAssertEqual(firedAgain.count, 1)
    }

    func testWatchdogDetectsStuckPushedAgentAndResetsOnNewLogLine() {
        let engine = WatchdogEngine()
        let config = WatchdogConfig(
            enabled: true,
            cpuPercentThreshold: 95,
            runawayDurationSeconds: 600,
            stuckDurationSeconds: 180
        )
        let t0 = Date(timeIntervalSince1970: 5_000)
        let agentV1 = AgentActivitySnapshot(
            id: "codex-1",
            name: "Codex",
            source: .pushed,
            state: .running,
            statusText: "Running build",
            recentLogLines: ["step 1"]
        )
        XCTAssertTrue(engine.evaluate(agents: [agentV1], vitals: nil, now: t0, config: config).isEmpty)

        // New log line resets stuck timer at t0 + 150s
        let agentV2 = AgentActivitySnapshot(
            id: "codex-1",
            name: "Codex",
            source: .pushed,
            state: .running,
            statusText: "Running build",
            recentLogLines: ["step 1", "step 2"]
        )
        XCTAssertTrue(engine.evaluate(agents: [agentV2], vitals: nil, now: t0.addingTimeInterval(150), config: config).isEmpty)
        XCTAssertTrue(engine.evaluate(agents: [agentV2], vitals: nil, now: t0.addingTimeInterval(300), config: config).isEmpty)

        // Now silent for 185s since t0 + 150s -> fires stuckAgent
        let stuck = engine.evaluate(agents: [agentV2], vitals: nil, now: t0.addingTimeInterval(335), config: config)
        XCTAssertEqual(stuck.count, 1)
        XCTAssertEqual(stuck.first?.kind, .stuckAgent)
    }

    func testWatchdogDetectsThermalCriticalSustained() {
        let engine = WatchdogEngine()
        let config = WatchdogConfig(enabled: true, thermalCriticalSeconds: 45)
        let t0 = Date(timeIntervalSince1970: 10_000)
        let critVitals = SystemVitalsSnapshot(thermalLevel: .critical)

        XCTAssertTrue(engine.evaluate(agents: [], vitals: critVitals, now: t0, config: config).isEmpty)
        let triggers = engine.evaluate(agents: [], vitals: critVitals, now: t0.addingTimeInterval(50), config: config)
        XCTAssertEqual(triggers.count, 1)
        XCTAssertEqual(triggers.first?.kind, .thermalCritical)
    }

    func testSessionHistoryStorePersistenceAndCap() {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("lockit-hist-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let fileURL = tmpDir.appendingPathComponent("session-history.json")

        let store = SessionHistoryStore(fileURL: fileURL)
        for i in 0..<25 {
            store.record(LockSessionSummary(
                startedAt: Date(timeIntervalSince1970: TimeInterval(i * 1000)),
                endedAt: Date(timeIntervalSince1970: TimeInterval(i * 1000 + 300)),
                visualMode: .blur,
                startBatteryPercent: 90,
                endBatteryPercent: 85,
                blockedInputCount: i
            ))
        }

        let reloaded = SessionHistoryStore(fileURL: fileURL)
        XCTAssertEqual(reloaded.sessions.count, SessionHistoryStore.maxStoredSessions)
        XCTAssertEqual(reloaded.sessions.first?.blockedInputCount, 24)
        XCTAssertEqual(reloaded.sessions.first?.batteryDeltaText, "90% → 85% (-5%)")
    }
}
