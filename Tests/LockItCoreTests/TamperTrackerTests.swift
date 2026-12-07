import XCTest
@testable import LockItCore

final class TamperTrackerTests: XCTestCase {
    func testPhysicalInputBurstDebouncing() {
        let tracker = TamperTracker(fileURL: nil, maxEntries: 50, burstDebounceSeconds: 5.0)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        XCTAssertTrue(tracker.recordPhysicalInput(now: t0))
        XCTAssertFalse(tracker.recordPhysicalInput(now: t0.addingTimeInterval(1.0)))
        XCTAssertFalse(tracker.recordPhysicalInput(now: t0.addingTimeInterval(3.0)))
        XCTAssertEqual(tracker.blockedInputCount, 3)
        XCTAssertEqual(tracker.events.count, 1)
        XCTAssertTrue(tracker.hasPendingBurst)

        // After 5-second debounce window, emits a second burst entry summarizing buffered events.
        XCTAssertTrue(tracker.recordPhysicalInput(now: t0.addingTimeInterval(6.0)))
        XCTAssertEqual(tracker.blockedInputCount, 4)
        XCTAssertEqual(tracker.events.count, 2)
        XCTAssertFalse(tracker.hasPendingBurst)
    }

    func testFlushPendingBurstPreventsCategoryMisattribution() {
        let tracker = TamperTracker(fileURL: nil, maxEntries: 50, burstDebounceSeconds: 5.0)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        XCTAssertTrue(tracker.recordPhysicalInput(detail: "Physical click blocked", now: t0))
        XCTAssertFalse(tracker.recordPhysicalInput(detail: "Physical click blocked", now: t0.addingTimeInterval(1.0)))
        XCTAssertFalse(tracker.recordPhysicalInput(detail: "Physical click blocked", now: t0.addingTimeInterval(2.0)))

        XCTAssertTrue(tracker.flushPendingBurst(now: t0.addingTimeInterval(5.5)))
        XCTAssertEqual(tracker.events.count, 2)
        XCTAssertEqual(tracker.events.last?.detail, "Physical click blocked (2 events)")
        XCTAssertFalse(tracker.flushPendingBurst(now: t0.addingTimeInterval(6.0)))

        // Different category later without prior flush also preserves original category
        XCTAssertTrue(tracker.recordPhysicalInput(detail: "Physical click blocked", now: t0.addingTimeInterval(20.0)))
        XCTAssertFalse(tracker.recordPhysicalInput(detail: "Physical click blocked", now: t0.addingTimeInterval(21.0)))
        XCTAssertTrue(tracker.recordPhysicalInput(detail: "Physical keyboard input blocked", now: t0.addingTimeInterval(40.0)))
        XCTAssertEqual(tracker.events.count, 5)
        XCTAssertEqual(tracker.events[3].detail, "Physical click blocked")
        XCTAssertEqual(tracker.events[4].detail, "Physical keyboard input blocked")
    }

    func testAddBlockedInputCountAndIntruderSnapshotAttachment() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("lockit-snap-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let fileURL = tmpDir.appendingPathComponent("tamper-log.json")

        let tracker = TamperTracker(fileURL: fileURL, maxEntries: 20, burstDebounceSeconds: 5.0)
        tracker.addBlockedInputCount(12)
        XCTAssertEqual(tracker.blockedInputCount, 12)

        let ev = tracker.recordEvent(.authFailed, detail: "Wrong password")
        XCTAssertTrue(tracker.attachIntruderSnapshot(path: "/tmp/capture-1.jpg", toEventID: ev.id))
        tracker.flushDiskWrites()

        let reloaded = TamperTracker(fileURL: fileURL, maxEntries: 20)
        XCTAssertEqual(reloaded.events.first?.intruderSnapshotPath, "/tmp/capture-1.jpg")
    }

    func testRollingWindowEscalationPolicy() {
        let tracker = TamperTracker(fileURL: nil, maxEntries: 50, burstDebounceSeconds: 0.0)
        let base = Date(timeIntervalSince1970: 1_700_000_000)

        // Old event outside 60s window
        tracker.recordSpaceSwitch(now: base.addingTimeInterval(-120))
        // Cancelled auth does not count toward escalation
        tracker.recordEvent(.authCancelled, detail: "cancelled", now: base.addingTimeInterval(-5))
        // Two significant events inside 60s window
        tracker.recordSpaceSwitch(now: base.addingTimeInterval(-20))
        tracker.recordEvent(.authFailed, detail: "bad password", now: base.addingTimeInterval(-10))

        XCTAssertFalse(tracker.shouldEscalate(threshold: 3, windowSeconds: 60, now: base))

        // Third significant event crosses threshold
        tracker.recordPhysicalInput(now: base)
        XCTAssertTrue(tracker.shouldEscalate(threshold: 3, windowSeconds: 60, now: base))
    }

    func testRingBufferCapAndAsyncDiskPersistenceAndLegacyDecode() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("lockit-tamper-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let fileURL = tmpDir.appendingPathComponent("tamper-log.json")

        let tracker = TamperTracker(fileURL: fileURL, maxEntries: 12, burstDebounceSeconds: 0.0)
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        for i in 0..<20 {
            tracker.recordEvent(.spaceSwitch, detail: "Switch #\(i)", now: base.addingTimeInterval(TimeInterval(i)))
        }
        tracker.flushDiskWrites()

        XCTAssertEqual(tracker.events.count, 12)
        XCTAssertEqual(tracker.events.first?.detail, "Switch #8")
        XCTAssertEqual(tracker.events.last?.detail, "Switch #19")

        // Reload from disk and confirm persistence
        let reloaded = TamperTracker(fileURL: fileURL, maxEntries: 12)
        XCTAssertEqual(reloaded.events.count, 12)
        XCTAssertEqual(reloaded.recentEvents(limit: 1).first?.detail, "Switch #19")

        // Legacy v1.0 TamperEvent JSON (missing intruderSnapshotPath) decodes cleanly
        let legacyJSON = """
        [{"id":"00000000-0000-0000-0000-000000000001","timestamp":"2026-01-01T00:00:00Z","kind":"spaceSwitch","detail":"Legacy"}]
        """
        try Data(legacyJSON.utf8).write(to: fileURL)
        let legacyReloaded = TamperTracker(fileURL: fileURL, maxEntries: 12)
        XCTAssertEqual(legacyReloaded.events.count, 1)
        XCTAssertEqual(legacyReloaded.events.first?.detail, "Legacy")
        XCTAssertNil(legacyReloaded.events.first?.intruderSnapshotPath)
    }
}
