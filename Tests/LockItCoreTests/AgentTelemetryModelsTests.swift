import XCTest
@testable import LockItCore

final class AgentTelemetryModelsTests: XCTestCase {
    func testLockProfileLookupBySlugNameAndKeyword() {
        let profiles = LockProfile.builtInDefaults
        XCTAssertEqual(LockProfile.find(matching: "public-cafe", in: profiles)?.id, "public-cafe")
        XCTAssertEqual(LockProfile.find(matching: "CAFE", in: profiles)?.id, "public-cafe")
        XCTAssertEqual(LockProfile.find(matching: "Overnight Agent", in: profiles)?.id, "overnight-agent")
        XCTAssertEqual(LockProfile.find(matching: "strict", in: profiles)?.id, "strict-cli")
        XCTAssertEqual(LockProfile.find(matching: "coffee", in: profiles)?.id, "coffee-break")
        XCTAssertNil(LockProfile.find(matching: "nonexistent", in: profiles))
    }

    func testAgentPushPayloadSanitization() {
        let longStatus = String(repeating: "a", count: 200)
        let raw = AgentPushPayload(
            id: "  agent-1  ",
            name: "  Antigravity  ",
            statusText: "Line1\n\(longStatus)",
            state: .running,
            progress: 1.5,
            tokensIn: -10,
            tokensOut: 2500,
            costUSD: -2.0,
            pid: -5,
            ttlSeconds: 3
        )
        let clean = raw.sanitized()
        XCTAssertEqual(clean.id, "agent-1")
        XCTAssertEqual(clean.name, "Antigravity")
        XCTAssertEqual(clean.statusText?.count, AgentPushPayload.maxStatusLength)
        XCTAssertFalse(clean.statusText?.contains("\n") ?? true)
        XCTAssertEqual(clean.progress, 1.0)
        XCTAssertEqual(clean.tokensIn, 0)
        XCTAssertEqual(clean.tokensOut, 2500)
        XCTAssertEqual(clean.costUSD, 0.0)
        XCTAssertNil(clean.pid)
        XCTAssertEqual(clean.ttlSeconds, 10)
    }

    func testSystemVitalsAndAgentFormatting() {
        let vitals = SystemVitalsSnapshot(
            hostCpuPercent: 64.2,
            memoryUsedBytes: 18 * 1_073_741_824,
            memoryTotalBytes: 36 * 1_073_741_824,
            networkRxBytesPerSec: 1_500_000,
            networkTxBytesPerSec: 500_000,
            batteryPercent: 78,
            isOnACPower: false,
            batteryWatts: -18.4,
            batteryTimeRemainingMinutes: 102,
            thermalLevel: .fair
        )
        XCTAssertEqual(vitals.formattedWatts, "-18.4W")
        XCTAssertEqual(vitals.formattedBatteryETA, "1h42m")
        XCTAssertEqual(vitals.formattedMemory, "18.0/36 GB")
        XCTAssertTrue(vitals.formattedNetworkRate.hasSuffix("MB/s"))

        let agent = AgentActivitySnapshot(
            id: "a1",
            name: "Claude Code",
            source: .merged,
            state: .thinking,
            tokensIn: 1_200_000,
            tokensOut: 300_000,
            costUSD: 4.5
        )
        XCTAssertEqual(agent.formattedTokens, "1.5M")
        XCTAssertEqual(agent.formattedCost, "$4.50")
        XCTAssertEqual(agent.displayName(redacted: false, index: 0), "Claude Code")
        XCTAssertEqual(agent.displayName(redacted: true, index: 0), "Agent #1")
        XCTAssertTrue(agent.state.isActive)
    }
}
