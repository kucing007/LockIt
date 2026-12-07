import Foundation

public final class TamperTracker {
    public private(set) var events: [TamperEvent]
    public private(set) var blockedInputCount: Int = 0
    public private(set) var spaceSwitchCount: Int = 0
    public var hasPendingBurst: Bool { burstPendingInputs > 0 }

    private let maxEntries: Int
    private let burstDebounceSeconds: TimeInterval
    private let fileURL: URL?
    private var lastPhysicalBurstLogDate: Date?
    private var burstPendingInputs: Int = 0
    private var burstPendingDetail: String?
    private var burstPendingTimestamp: Date?

    private let ioQueue = DispatchQueue(label: "com.fahri.LockIt.tamper.io", qos: .utility)

    private let decoder: JSONDecoder = {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }()

    public init(
        fileURL: URL? = nil,
        maxEntries: Int = 200,
        burstDebounceSeconds: TimeInterval = 5.0
    ) {
        self.fileURL = fileURL
        self.maxEntries = max(10, maxEntries)
        self.burstDebounceSeconds = burstDebounceSeconds
        self.events = []
        loadFromDisk()
    }

    public func resetSessionCounters() {
        blockedInputCount = 0
        spaceSwitchCount = 0
        lastPhysicalBurstLogDate = nil
        burstPendingInputs = 0
        burstPendingDetail = nil
        burstPendingTimestamp = nil
    }

    /// Adds exact blocked-event counts accumulated atomically inside InputLockEngine
    /// without emitting duplicate tamper log rows.
    public func addBlockedInputCount(_ delta: Int) {
        guard delta > 0 else { return }
        blockedInputCount += delta
    }

    /// Records a blocked physical input event. Returns true if a new burst log entry was emitted.
    @discardableResult
    public func recordPhysicalInput(
        detail: String = "Physical input blocked while locked",
        count: Int = 1,
        now: Date = Date()
    ) -> Bool {
        let delta = max(1, count)
        blockedInputCount += delta

        if let last = lastPhysicalBurstLogDate, now.timeIntervalSince(last) < burstDebounceSeconds {
            burstPendingInputs += delta
            if burstPendingDetail == nil {
                burstPendingDetail = detail
                burstPendingTimestamp = now
            }
            return false
        }

        // If pending inputs belong to a different input category, flush them under their own category
        // first so old events are never misattributed to a later category.
        if burstPendingInputs > 0,
           let pendingDetail = burstPendingDetail,
           pendingDetail != detail {
            let pendingCount = burstPendingInputs
            let pendingTime = burstPendingTimestamp ?? now
            burstPendingInputs = 0
            burstPendingDetail = nil
            burstPendingTimestamp = nil
            let pendingMsg = pendingCount > 1 ? "\(pendingDetail) (\(pendingCount) events)" : pendingDetail
            recordEvent(.physicalInputBurst, detail: pendingMsg, now: pendingTime)
        }

        lastPhysicalBurstLogDate = now
        let total = burstPendingInputs + delta
        burstPendingInputs = 0
        burstPendingDetail = nil
        burstPendingTimestamp = nil
        let message = total > 1 ? "\(detail) (\(total) events)" : detail
        recordEvent(.physicalInputBurst, detail: message, now: now)
        return true
    }

    /// Flushes any trailing buffered physical input burst (typically driven by a 5s trailing timer
    /// or session end) so pending counts are logged promptly under their original category.
    @discardableResult
    public func flushPendingBurst(now: Date = Date()) -> Bool {
        guard burstPendingInputs > 0 else { return false }
        let count = burstPendingInputs
        let detail = burstPendingDetail ?? "Physical input blocked while locked"
        burstPendingInputs = 0
        burstPendingDetail = nil
        burstPendingTimestamp = nil
        lastPhysicalBurstLogDate = now
        let message = count > 1 ? "\(detail) (\(count) events)" : detail
        recordEvent(.physicalInputBurst, detail: message, now: now)
        return true
    }

    public func recordSpaceSwitch(detail: String = "Space changed while locked", now: Date = Date()) {
        spaceSwitchCount += 1
        recordEvent(.spaceSwitch, detail: detail, now: now)
    }

    @discardableResult
    public func recordEvent(
        _ kind: TamperKind,
        detail: String,
        intruderSnapshotPath: String? = nil,
        now: Date = Date()
    ) -> TamperEvent {
        let event = TamperEvent(
            timestamp: now,
            kind: kind,
            detail: detail,
            intruderSnapshotPath: intruderSnapshotPath
        )
        events.append(event)
        if events.count > maxEntries {
            events.removeFirst(events.count - maxEntries)
        }
        saveToDiskAsync()
        return event
    }

    /// Attaches an asynchronously captured intruder snapshot path to an existing recorded TamperEvent.
    @discardableResult
    public func attachIntruderSnapshot(path: String, toEventID id: UUID) -> Bool {
        guard let idx = events.firstIndex(where: { $0.id == id }) else { return false }
        let existing = events[idx]
        events[idx] = TamperEvent(
            id: existing.id,
            timestamp: existing.timestamp,
            kind: existing.kind,
            detail: existing.detail,
            intruderSnapshotPath: path
        )
        saveToDiskAsync()
        return true
    }

    public func recentEvents(limit: Int = 50) -> [TamperEvent] {
        guard limit > 0 else { return [] }
        return Array(events.suffix(limit).reversed())
    }

    public func clearLog() {
        events.removeAll()
        lastPhysicalBurstLogDate = nil
        burstPendingInputs = 0
        burstPendingDetail = nil
        burstPendingTimestamp = nil
        saveToDiskAsync()
    }

    public func shouldEscalate(
        threshold: Int,
        windowSeconds: TimeInterval = 60,
        now: Date = Date()
    ) -> Bool {
        guard threshold > 0 else { return false }
        let cutoff = now.addingTimeInterval(-windowSeconds)
        let recentSignificant = events.reduce(0) { count, event in
            if event.timestamp >= cutoff && event.kind.countsTowardEscalation {
                return count + 1
            }
            return count
        }
        return recentSignificant >= threshold
    }

    /// Waits for all queued background disk writes to complete (useful on shutdown and in tests).
    public func flushDiskWrites() {
        ioQueue.sync {}
    }

    private func loadFromDisk() {
        guard let fileURL, FileManager.default.fileExists(atPath: fileURL.path) else {
            return
        }
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? decoder.decode([TamperEvent].self, from: data) else {
            events = []
            return
        }
        events = Array(decoded.suffix(maxEntries))
    }

    private func saveToDiskAsync() {
        guard let fileURL else { return }
        let snapshot = events
        ioQueue.async {
            do {
                let fm = FileManager.default
                let dir = fileURL.deletingLastPathComponent()
                if !fm.fileExists(atPath: dir.path) {
                    try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                } else {
                    try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
                }
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.dateEncodingStrategy = .iso8601
                let data = try encoder.encode(snapshot)
                try data.write(to: fileURL, options: .atomic)
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            } catch {
                // Non-fatal: tamper log persistence failure must never disrupt locking.
            }
        }
    }
}
