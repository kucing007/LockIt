import Foundation
import Darwin
import os
import LockItCore

@MainActor
final class AgentMonitorEngine {
    // Public callbacks wired by LockCoordinator
    var onAgentsUpdated: (([AgentActivitySnapshot]) -> Void)?
    var onIdleCompletionTriggered: (() -> Void)?

    private struct Config: Sendable {
        var keywords: [String]
        var idleMinutesThreshold: Int
        var autoEscalateWhenAgentsIdle: Bool
    }

    private struct PIDResourceSample: Sendable {
        var timestamp: TimeInterval
        var cpuTicks: UInt64
        var diskBytes: UInt64
    }

    private struct PushedAgentRecord: Sendable {
        var payload: AgentPushPayload
        var logLines: [String]
        var createdAt: Date
        var updatedAt: Date
        var expiresAt: Date
    }

    private struct IdleTrackingState: Sendable {
        var hasObservedActiveAgent: Bool = false
        var allIdleSince: Date? = nil
        var didFireIdleTrigger: Bool = false
    }

    private struct PassiveAgentEntry: Sendable {
        var snapshot: AgentActivitySnapshot
        var subtreePIDs: Set<pid_t>
    }

    private struct SharedState: Sendable {
        var config: Config
        var previousSamples: [pid_t: PIDResourceSample] = [:]
        var guiEventTimestamps: [pid_t: Date] = [:]
        var pushedRecords: [String: PushedAgentRecord] = [:]
        var latestPassiveEntries: [PassiveAgentEntry] = []
        var latestMergedSnapshots: [AgentActivitySnapshot] = []
        var idleTracking = IdleTrackingState()
    }

    private struct TimerBox: @unchecked Sendable {
        var timer: DispatchSourceTimer?
    }

    private let shared: OSAllocatedUnfairLock<SharedState>
    private let timerLock = OSAllocatedUnfairLock(initialState: TimerBox())
    private let scanQueue = DispatchQueue(label: "com.fahri.LockIt.agent.monitor", qos: .utility)
    private let timebase: mach_timebase_info_data_t
    private let selfPID: pid_t
    private let currentUID: uid_t

    private nonisolated static let activeCPUThreshold: Double = 3.0
    private nonisolated static let thinkingCPUThreshold: Double = 0.8
    private nonisolated static let activeDiskBytesPerSecThreshold: Double = 65_536.0 // 64 KB/s
    private nonisolated static let recentGUISecondsWindow: TimeInterval = 15.0

    init(
        keywords: [String] = LockSettings.defaultMonitoredAgentKeywords,
        idleMinutesThreshold: Int = 5,
        autoEscalateWhenAgentsIdle: Bool = false
    ) {
        var tb = mach_timebase_info_data_t(numer: 1, denom: 1)
        mach_timebase_info(&tb)
        self.timebase = tb
        self.selfPID = ProcessInfo.processInfo.processIdentifier
        self.currentUID = getuid()
        self.shared = OSAllocatedUnfairLock(
            initialState: SharedState(
                config: Config(
                    keywords: Self.normalizeKeywords(keywords),
                    idleMinutesThreshold: max(1, min(120, idleMinutesThreshold)),
                    autoEscalateWhenAgentsIdle: autoEscalateWhenAgentsIdle
                )
            )
        )
    }

    nonisolated deinit {
        cancelScanTimer()
    }

    // MARK: - Configuration & Lifecycle

    func updateConfiguration(
        keywords: [String],
        idleMinutesThreshold: Int,
        autoEscalateWhenAgentsIdle: Bool
    ) {
        let normalized = Self.normalizeKeywords(keywords)
        let clampedMinutes = max(1, min(120, idleMinutesThreshold))
        shared.withLock { state in
            state.config.keywords = normalized
            state.config.idleMinutesThreshold = clampedMinutes
            state.config.autoEscalateWhenAgentsIdle = autoEscalateWhenAgentsIdle
            if !autoEscalateWhenAgentsIdle {
                state.idleTracking.allIdleSince = nil
                state.idleTracking.didFireIdleTrigger = false
            }
        }
    }

    func startMonitoring(interval: TimeInterval = 2.5) {
        installScanTimer(interval: interval)
    }

    func stopMonitoring() {
        cancelScanTimer()
    }

    func refreshNow() {
        enqueueBackgroundSweep()
    }

    private nonisolated func installScanTimer(interval: TimeInterval) {
        cancelScanTimer()
        let clampedInterval = max(1.0, interval)

        let timer = DispatchSource.makeTimerSource(queue: scanQueue)
        timer.schedule(
            deadline: .now() + 0.15,
            repeating: clampedInterval,
            leeway: .milliseconds(250)
        )
        let handler: @Sendable () -> Void = { [weak self] in
            self?.performBackgroundSweep()
        }
        timer.setEventHandler(handler: handler)
        timerLock.withLock { $0.timer = timer }
        timer.resume()
    }

    private nonisolated func cancelScanTimer() {
        let existing: DispatchSourceTimer? = timerLock.withLock { box in
            let old = box.timer
            box.timer = nil
            return old
        }
        existing?.cancel()
    }

    private nonisolated func enqueueBackgroundSweep() {
        let work: @Sendable () -> Void = { [weak self] in
            self?.performBackgroundSweep()
        }
        scanQueue.async(execute: work)
    }

    func currentAgents() -> [AgentActivitySnapshot] {
        shared.withLock { $0.latestMergedSnapshots }
    }

    func resetIdleTracking() {
        shared.withLock { state in
            state.idleTracking = IdleTrackingState()
        }
    }

    func clearPushedAgents() {
        let merged = shared.withLock { state -> [AgentActivitySnapshot] in
            state.pushedRecords.removeAll()
            let result = Self.merge(
                passive: state.latestPassiveEntries,
                pushed: [],
                now: Date()
            )
            state.latestMergedSnapshots = result
            return result
        }
        onAgentsUpdated?(merged)
    }

    // MARK: - Synthetic GUI Attribution (Thread-Safe)

    nonisolated func recordSyntheticGUIEvent(pid: pid_t) {
        guard pid > 1, pid != selfPID else { return }
        let now = Date()
        shared.withLock { state in
            state.guiEventTimestamps[pid] = now
            // Keep map bounded if many short-lived PIDs send events.
            if state.guiEventTimestamps.count > 128 {
                let cutoff = now.addingTimeInterval(-60.0)
                state.guiEventTimestamps = state.guiEventTimestamps.filter { $0.value >= cutoff }
            }
        }
    }

    // MARK: - Explicit Push Registry

    func upsertPushedAgent(_ payload: AgentPushPayload) {
        let clean = payload.sanitized()
        let now = Date()
        let ttl = TimeInterval(clean.ttlSeconds ?? AgentPushPayload.defaultTTLSeconds)

        let (merged, shouldTriggerIdle): ([AgentActivitySnapshot], Bool) = shared.withLock { state in
            let existing = state.pushedRecords[clean.id]
            let existingCreated = existing?.createdAt ?? now
            var mergedLogs = existing?.logLines ?? []
            if let incomingLogs = clean.logLines, !incomingLogs.isEmpty {
                mergedLogs.append(contentsOf: incomingLogs)
                mergedLogs = Array(mergedLogs.suffix(6))
            }
            state.pushedRecords[clean.id] = PushedAgentRecord(
                payload: clean,
                logLines: mergedLogs,
                createdAt: existingCreated,
                updatedAt: now,
                expiresAt: now.addingTimeInterval(ttl)
            )

            Self.prunePushedRecords(&state.pushedRecords, now: now)
            Self.enforcePushLimit(&state.pushedRecords)

            let mergedList = Self.merge(
                passive: state.latestPassiveEntries,
                pushed: Array(state.pushedRecords.values),
                now: now
            )
            state.latestMergedSnapshots = mergedList

            let triggered = Self.evaluateIdleCompletion(
                merged: mergedList,
                pushedRecords: Array(state.pushedRecords.values),
                config: state.config,
                tracking: &state.idleTracking,
                now: now
            )
            return (mergedList, triggered)
        }

        onAgentsUpdated?(merged)
        if shouldTriggerIdle {
            onIdleCompletionTriggered?()
        }
    }

    func appendLogLines(id: String, name: String, lines: [String]) {
        let cleanID = String(id.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
        let cleanName = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(AgentPushPayload.maxNameLength))
        let cleanLines = AgentPushPayload.sanitizeLogLines(lines)
        guard !cleanID.isEmpty, !cleanLines.isEmpty else { return }
        let now = Date()

        let merged = shared.withLock { state -> [AgentActivitySnapshot] in
            if var existing = state.pushedRecords[cleanID] {
                existing.logLines.append(contentsOf: cleanLines)
                existing.logLines = Array(existing.logLines.suffix(6))
                existing.updatedAt = now
                let ttl = TimeInterval(existing.payload.ttlSeconds ?? AgentPushPayload.defaultTTLSeconds)
                existing.expiresAt = now.addingTimeInterval(ttl)
                state.pushedRecords[cleanID] = existing
            } else {
                let payload = AgentPushPayload(
                    id: cleanID,
                    name: cleanName.isEmpty ? cleanID : cleanName,
                    statusText: cleanLines.last,
                    state: .running,
                    logLines: cleanLines
                ).sanitized()
                state.pushedRecords[cleanID] = PushedAgentRecord(
                    payload: payload,
                    logLines: cleanLines,
                    createdAt: now,
                    updatedAt: now,
                    expiresAt: now.addingTimeInterval(TimeInterval(AgentPushPayload.defaultTTLSeconds))
                )
                Self.enforcePushLimit(&state.pushedRecords)
            }
            let result = Self.merge(
                passive: state.latestPassiveEntries,
                pushed: Array(state.pushedRecords.values),
                now: now
            )
            state.latestMergedSnapshots = result
            return result
        }
        onAgentsUpdated?(merged)
    }

    func removePushedAgent(id: String) {
        let cleanID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty else { return }
        let now = Date()

        let merged = shared.withLock { state -> [AgentActivitySnapshot] in
            state.pushedRecords.removeValue(forKey: cleanID)
            let result = Self.merge(
                passive: state.latestPassiveEntries,
                pushed: Array(state.pushedRecords.values),
                now: now
            )
            state.latestMergedSnapshots = result
            return result
        }
        onAgentsUpdated?(merged)
    }

    // MARK: - Background Process Sweep

    private nonisolated func performBackgroundSweep() {
        let now = Date()
        let nowMono = CFAbsoluteTimeGetCurrent()

        let (keywords, prevSamples, guiTimestamps, pushedPIDs) = shared.withLock { state -> ([String], [pid_t: PIDResourceSample], [pid_t: Date], Set<pid_t>) in
            Self.prunePushedRecords(&state.pushedRecords, now: now)
            let cutoff = now.addingTimeInterval(-60.0)
            state.guiEventTimestamps = state.guiEventTimestamps.filter { $0.value >= cutoff }
            let pids = Set(state.pushedRecords.values.compactMap { $0.payload.pid })
            return (state.config.keywords, state.previousSamples, state.guiEventTimestamps, pids)
        }

        let scanResult = Self.scanSameUIDProcesses(
            currentUID: currentUID,
            selfPID: selfPID,
            keywords: keywords,
            previousSamples: prevSamples,
            guiEventTimestamps: guiTimestamps,
            pushedPIDs: pushedPIDs,
            timebase: timebase,
            now: now,
            nowMono: nowMono
        )

        let (merged, shouldTriggerIdle): ([AgentActivitySnapshot], Bool) = shared.withLock { state in
            state.previousSamples = scanResult.nextSamples
            state.latestPassiveEntries = scanResult.entries
            Self.prunePushedRecords(&state.pushedRecords, now: now)

            let mergedList = Self.merge(
                passive: scanResult.entries,
                pushed: Array(state.pushedRecords.values),
                now: now
            )
            state.latestMergedSnapshots = mergedList

            let triggered = Self.evaluateIdleCompletion(
                merged: mergedList,
                pushedRecords: Array(state.pushedRecords.values),
                config: state.config,
                tracking: &state.idleTracking,
                now: now
            )
            return (mergedList, triggered)
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            self.onAgentsUpdated?(merged)
            if shouldTriggerIdle {
                self.onIdleCompletionTriggered?()
            }
        }
    }

    // MARK: - libproc + KERN_PROCARGS2 Passive Scanner

    private enum DetectionCategory: Sendable, Equatable {
        case knownAgent(familyKey: String, displayName: String, isStandaloneCLI: Bool)
        case activeBrowser(familyKey: String, displayName: String)
        case activeDevWorkload(displayName: String)
        case guiDriver
        case pushed
    }

    private struct RawProcessInfo {
        let pid: pid_t
        let ppid: pid_t
        let comm: String
        let path: String
        let argvHead: [String]
        let startTime: Date
        let cpuPercent: Double
        let memoryBytes: UInt64
        let diskBytesPerSec: Double
        let detection: DetectionCategory?
        let bundleDisplayName: String?
    }

    private struct ScanOutput {
        let entries: [PassiveAgentEntry]
        let nextSamples: [pid_t: PIDResourceSample]
    }

    private nonisolated static func scanSameUIDProcesses(
        currentUID: uid_t,
        selfPID: pid_t,
        keywords: [String],
        previousSamples: [pid_t: PIDResourceSample],
        guiEventTimestamps: [pid_t: Date],
        pushedPIDs: Set<pid_t>,
        timebase: mach_timebase_info_data_t,
        now: Date,
        nowMono: TimeInterval
    ) -> ScanOutput {
        // Note: proc_listallpids() returns the NUMBER OF PIDs (not bytes), while its 2nd arg is buffer size in bytes!
        let estimatedCount = Int(proc_listallpids(nil, 0))
        guard estimatedCount > 0 else {
            return ScanOutput(entries: [], nextSamples: [:])
        }

        var pids = [pid_t](repeating: 0, count: estimatedCount + 128)
        let filledCount = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride)))
        guard filledCount > 0 else {
            return ScanOutput(entries: [], nextSamples: [:])
        }
        let pidCount = min(pids.count, filledCount)

        var procTable: [pid_t: RawProcessInfo] = [:]
        procTable.reserveCapacity(min(pidCount, 256))
        var childrenMap: [pid_t: [pid_t]] = [:]
        var nextSamples: [pid_t: PIDResourceSample] = [:]

        let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        let recentGUICutoff = now.addingTimeInterval(-recentGUISecondsWindow)

        for i in 0..<pidCount {
            let pid = pids[i]
            if pid <= 1 || pid == selfPID { continue }

            var bsdInfo = proc_bsdinfo()
            let gotBSD = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, bsdSize)
            guard gotBSD == bsdSize else { continue }
            guard bsdInfo.pbi_uid == currentUID else { continue }

            let comm = withUnsafePointer(to: &bsdInfo.pbi_comm) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN)) { cPtr in
                    String(cString: cPtr)
                }
            }

            // Skip LockIt binaries themselves
            let lowerComm = comm.lowercased()
            if lowerComm == "lockitapp" || lowerComm == "lockit" {
                continue
            }

            let path = readProcessPath(pid: pid)
            let lowerPath = path.lowercased()
            if lowerPath.contains("/lockit.app/") || lowerPath.hasSuffix("/lockitapp") || lowerPath.hasSuffix("/lockit") {
                continue
            }

            // Only invoke KERN_PROCARGS2 when needed (e.g. interpreters/wrappers or non-trivial procs) or always for same-UID (fast, <20us)
            let argvHead = readProcessArgvHead(pid: pid, maxArgs: 3)

            // Resource metrics via proc_pid_rusage (RUSAGE_INFO_V4)
            var cpuPercent = 0.0
            var memoryBytes: UInt64 = 0
            var diskBytesPerSec = 0.0

            if let rusage = readProcessRusage(pid: pid) {
                memoryBytes = rusage.ri_phys_footprint
                let totalCPUTicks = rusage.ri_user_time &+ rusage.ri_system_time
                let totalDisk = rusage.ri_diskio_bytesread &+ rusage.ri_diskio_byteswritten
                nextSamples[pid] = PIDResourceSample(
                    timestamp: nowMono,
                    cpuTicks: totalCPUTicks,
                    diskBytes: totalDisk
                )

                if let prev = previousSamples[pid] {
                    let elapsed = nowMono - prev.timestamp
                    if elapsed >= 0.1 {
                        if totalCPUTicks >= prev.cpuTicks {
                            let deltaTicks = totalCPUTicks - prev.cpuTicks
                            // Convert Mach absolute time ticks to nanoseconds using mach_timebase_info (critical on Apple Silicon!)
                            let deltaNs = (Double(deltaTicks) * Double(timebase.numer)) / Double(timebase.denom)
                            cpuPercent = (deltaNs / (elapsed * 1_000_000_000.0)) * 100.0
                        }
                        if totalDisk >= prev.diskBytes {
                            diskBytesPerSec = Double(totalDisk - prev.diskBytes) / elapsed
                        }
                    }
                }
            }

            let bundleName = extractAppBundleName(from: path)
            let isRecentGUIDriver = guiEventTimestamps[pid].map { $0 >= recentGUICutoff } ?? false
            let isPushedPID = pushedPIDs.contains(pid)

            let detection = classifyProcess(
                comm: lowerComm,
                rawComm: comm,
                path: path,
                lowerPath: lowerPath,
                argvHead: argvHead,
                bundleName: bundleName,
                cpuPercent: cpuPercent,
                diskBytesPerSec: diskBytesPerSec,
                isRecentGUIDriver: isRecentGUIDriver,
                isPushedPID: isPushedPID,
                extraKeywords: keywords
            )

            let startSec = Double(bsdInfo.pbi_start_tvsec)
            let startDate = startSec > 0 ? Date(timeIntervalSince1970: startSec) : now
            let ppid = pid_t(bsdInfo.pbi_ppid)

            let info = RawProcessInfo(
                pid: pid,
                ppid: ppid,
                comm: comm,
                path: path,
                argvHead: argvHead,
                startTime: startDate,
                cpuPercent: cpuPercent,
                memoryBytes: memoryBytes,
                diskBytesPerSec: diskBytesPerSec,
                detection: detection,
                bundleDisplayName: bundleName
            )
            procTable[pid] = info
            childrenMap[ppid, default: []].append(pid)
        }

        // Identify candidate agent/workload PIDs automatically (zero keywords required)
        var matchedPIDs = Set<pid_t>()
        for (pid, info) in procTable {
            if info.detection != nil {
                matchedPIDs.insert(pid)
            }
        }

        // Find root PIDs while preserving distinct standalone CLI agents (e.g. ~/.local/bin/claude under Chrome/Orca)
        var rootPIDs: [pid_t] = []
        for pid in matchedPIDs {
            guard let info = procTable[pid] else { continue }
            let isStandaloneCLI: Bool
            if case .knownAgent(_, _, let standalone) = info.detection {
                isStandaloneCLI = standalone
            } else {
                isStandaloneCLI = false
            }

            let ownFamily = groupingKey(for: info)
            var hasSameFamilyAncestor = false
            var cursor = info.ppid
            var hops = 0
            while cursor > 1 && hops < 32 {
                if matchedPIDs.contains(cursor), let ancestor = procTable[cursor] {
                    let ancestorFamily = groupingKey(for: ancestor)
                    // Only collapse into ancestor if same family/bundle, OR if this child is NOT a distinct CLI AI agent
                    if ancestorFamily == ownFamily || !isStandaloneCLI {
                        hasSameFamilyAncestor = true
                        break
                    }
                }
                guard let parent = procTable[cursor] else { break }
                cursor = parent.ppid
                hops += 1
            }
            if !hasSameFamilyAncestor {
                rootPIDs.append(pid)
            }
        }

        // Group multi-process app/agent families cleanly (e.g. Orca + Orca Agents + Helpers -> 1 row)
        // while keeping distinct standalone CLI sessions separate.
        struct GroupBucket {
            var id: String
            var displayName: String
            var primaryPID: pid_t
            var rootPIDs: [pid_t]
            var startedAt: Date
        }

        var familyBuckets: [String: GroupBucket] = [:]
        var cliBuckets: [GroupBucket] = []

        for rootPID in rootPIDs.sorted() {
            guard let root = procTable[rootPID] else { continue }
            let friendly = friendlyDisplayName(for: root)
            if let familyKey = familyBucketKey(for: root) {
                if var existing = familyBuckets[familyKey] {
                    existing.rootPIDs.append(rootPID)
                    if root.startTime < existing.startedAt {
                        existing.startedAt = root.startTime
                        existing.primaryPID = rootPID
                    }
                    familyBuckets[familyKey] = existing
                } else {
                    familyBuckets[familyKey] = GroupBucket(
                        id: familyKey,
                        displayName: friendly,
                        primaryPID: rootPID,
                        rootPIDs: [rootPID],
                        startedAt: root.startTime
                    )
                }
            } else {
                cliBuckets.append(
                    GroupBucket(
                        id: "pid-\(rootPID)",
                        displayName: friendly,
                        primaryPID: rootPID,
                        rootPIDs: [rootPID],
                        startedAt: root.startTime
                    )
                )
            }
        }

        let allBuckets = Array(familyBuckets.values) + cliBuckets
        let distinctRootSet = Set(rootPIDs)
        var passiveEntries: [PassiveAgentEntry] = []
        passiveEntries.reserveCapacity(allBuckets.count)

        for bucket in allBuckets {
            let ownRoots = Set(bucket.rootPIDs)
            // BFS over every root's descendant subtree, stopping at distinct child roots (e.g. Claude under Chrome)
            var visited = Set<pid_t>()
            var queue = bucket.rootPIDs
            while let pid = queue.popLast() {
                if !visited.insert(pid).inserted { continue }
                if let children = childrenMap[pid] {
                    for child in children {
                        if distinctRootSet.contains(child) && !ownRoots.contains(child) {
                            continue
                        }
                        queue.append(child)
                    }
                }
            }

            var totalCPU = 0.0
            var totalMem: UInt64 = 0
            var totalDisk = 0.0
            var latestGUIAt: Date? = nil

            for pid in visited {
                if let info = procTable[pid] {
                    totalCPU += info.cpuPercent
                    totalMem &+= info.memoryBytes
                    totalDisk += info.diskBytesPerSec
                }
                if let guiAt = guiEventTimestamps[pid] {
                    if latestGUIAt == nil || guiAt > latestGUIAt! {
                        latestGUIAt = guiAt
                    }
                }
            }

            let isDrivingGUI = latestGUIAt.map { $0 >= recentGUICutoff } ?? false
            let derivedState: AgentRunState
            if isDrivingGUI || totalCPU >= activeCPUThreshold || totalDisk >= activeDiskBytesPerSecThreshold {
                derivedState = .running
            } else if totalCPU >= thinkingCPUThreshold {
                derivedState = .thinking
            } else {
                derivedState = .idle
            }

            let childCount = max(0, visited.count - 1)
            let statusHint: String? = isDrivingGUI ? "Driving GUI input" : nil

            let snapshot = AgentActivitySnapshot(
                id: bucket.id,
                name: bucket.displayName,
                source: .passive,
                state: derivedState,
                pid: bucket.primaryPID,
                childProcessCount: childCount,
                cpuPercent: totalCPU,
                memoryBytes: totalMem,
                diskBytesPerSec: totalDisk,
                isDrivingGUI: isDrivingGUI,
                lastGUIEventAt: latestGUIAt,
                statusText: statusHint,
                progress: nil,
                tokensIn: nil,
                tokensOut: nil,
                costUSD: nil,
                startedAt: bucket.startedAt,
                updatedAt: now
            )
            passiveEntries.append(PassiveAgentEntry(snapshot: snapshot, subtreePIDs: visited))
        }

        return ScanOutput(entries: passiveEntries, nextSamples: nextSamples)
    }

    private nonisolated static func readProcessPath(pid: pid_t) -> String {
        var buf = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let len = buf.withUnsafeMutableBufferPointer { ptr -> Int32 in
            guard let base = ptr.baseAddress else { return 0 }
            return proc_pidpath(pid, base, UInt32(ptr.count))
        }
        guard len > 0 else { return "" }
        let count = min(Int(len), buf.count)
        return String(decoding: buf.prefix(count), as: UTF8.self)
    }

    private nonisolated static func readProcessRusage(pid: pid_t) -> rusage_info_v4? {
        var rusage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &rusage) { ptr -> Int32 in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rusagePtr in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, rusagePtr)
            }
        }
        return result == 0 ? rusage : nil
    }

    /// Reads ONLY argv[0 ..< maxArgs] via sysctl(KERN_PROCARGS2). Never reads envp (zero secret exposure).
    private nonisolated static func readProcessArgvHead(pid: pid_t, maxArgs: Int = 3) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size: size_t = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
            return []
        }

        // Cap buffer read to 8 KB — more than enough for exec_path + argv[0..2], never loads giant env blocks.
        let cappedSize = min(size, 8192)
        var buffer = [UInt8](repeating: 0, count: cappedSize)
        var actualSize = cappedSize
        guard sysctl(&mib, 3, &buffer, &actualSize, nil, 0) == 0,
              actualSize > MemoryLayout<Int32>.size else {
            return []
        }

        let argc: Int32 = buffer.withUnsafeBytes { raw in
            raw.load(as: Int32.self)
        }
        guard argc > 0 else { return [] }

        var idx = MemoryLayout<Int32>.size
        // 1. Skip exec_path C-string
        while idx < actualSize && buffer[idx] != 0 {
            idx += 1
        }
        // 2. Skip NUL padding bytes between exec_path and argv[0]
        while idx < actualSize && buffer[idx] == 0 {
            idx += 1
        }

        // 3. Read up to min(argc, maxArgs) argv entries
        let targetCount = min(Int(argc), maxArgs)
        var args: [String] = []
        args.reserveCapacity(targetCount)

        for _ in 0..<targetCount {
            guard idx < actualSize else { break }
            let start = idx
            while idx < actualSize && buffer[idx] != 0 {
                idx += 1
            }
            if idx > start {
                let slice = buffer[start..<idx]
                if let str = String(bytes: slice, encoding: .utf8), !str.isEmpty {
                    args.append(str)
                }
            }
            idx += 1 // advance past NUL terminator
        }

        return args
    }

    private nonisolated static func extractAppBundleName(from path: String) -> String? {
        guard !path.isEmpty else { return nil }
        let parts = path.split(separator: "/")
        for part in parts {
            if part.hasSuffix(".app") {
                let name = String(part.dropLast(4))
                if !name.isEmpty {
                    return name
                }
            }
        }
        return nil
    }

    // MARK: - Automatic Zero-Keyword Process Classification

    private struct BuiltInAgentRule: Sendable {
        let token: String
        let familyKey: String
        let displayName: String
        let isStandaloneCLI: Bool
    }

    private nonisolated static let builtInAgentRules: [BuiltInAgentRule] = [
        // AI Coding Agents & Agentic IDEs
        BuiltInAgentRule(token: "antigravity-tools", familyKey: "app-antigravity-tools", displayName: "Antigravity Tools", isStandaloneCLI: false),
        BuiltInAgentRule(token: "antigravity", familyKey: "app-antigravity", displayName: "Antigravity", isStandaloneCLI: false),
        BuiltInAgentRule(token: "agy.", familyKey: "app-antigravity", displayName: "Antigravity", isStandaloneCLI: false),
        BuiltInAgentRule(token: "orca", familyKey: "app-orca", displayName: "Orca", isStandaloneCLI: false),
        BuiltInAgentRule(token: "omp.", familyKey: "agent-omp", displayName: "OMP Agent", isStandaloneCLI: true),
        BuiltInAgentRule(token: "hermes", familyKey: "agent-hermes", displayName: "Hermes", isStandaloneCLI: true),
        BuiltInAgentRule(token: "claude", familyKey: "agent-claude", displayName: "Claude Code", isStandaloneCLI: true),
        BuiltInAgentRule(token: "codex", familyKey: "agent-codex", displayName: "Codex", isStandaloneCLI: true),
        BuiltInAgentRule(token: "opencode", familyKey: "agent-opencode", displayName: "OpenCode", isStandaloneCLI: true),
        BuiltInAgentRule(token: "cursor", familyKey: "app-cursor", displayName: "Cursor", isStandaloneCLI: false),
        BuiltInAgentRule(token: "windsurf", familyKey: "app-windsurf", displayName: "Windsurf", isStandaloneCLI: false),
        BuiltInAgentRule(token: "aider", familyKey: "agent-aider", displayName: "Aider", isStandaloneCLI: true),
        BuiltInAgentRule(token: "goose", familyKey: "agent-goose", displayName: "Goose", isStandaloneCLI: true),
        BuiltInAgentRule(token: "cline", familyKey: "agent-cline", displayName: "Cline", isStandaloneCLI: true),
        BuiltInAgentRule(token: "roo-code", familyKey: "agent-roo", displayName: "Roo Code", isStandaloneCLI: true),
        BuiltInAgentRule(token: "openhands", familyKey: "agent-openhands", displayName: "OpenHands", isStandaloneCLI: true),
        BuiltInAgentRule(token: "gemini-cli", familyKey: "agent-gemini", displayName: "Gemini CLI", isStandaloneCLI: true),
        BuiltInAgentRule(token: "copilot", familyKey: "agent-copilot", displayName: "GitHub Copilot", isStandaloneCLI: true),
        BuiltInAgentRule(token: "trae", familyKey: "app-trae", displayName: "Trae", isStandaloneCLI: false),
        BuiltInAgentRule(token: "kiro", familyKey: "app-kiro", displayName: "Kiro", isStandaloneCLI: false),
        BuiltInAgentRule(token: "zed", familyKey: "app-zed", displayName: "Zed", isStandaloneCLI: false),
        BuiltInAgentRule(token: "visual studio code", familyKey: "app-vscode", displayName: "VS Code", isStandaloneCLI: false),
        BuiltInAgentRule(token: "warp", familyKey: "app-warp", displayName: "Warp", isStandaloneCLI: false),
        // Local LLM / Inference Engines
        BuiltInAgentRule(token: "ollama", familyKey: "agent-ollama", displayName: "Ollama", isStandaloneCLI: true),
        BuiltInAgentRule(token: "lm studio", familyKey: "app-lmstudio", displayName: "LM Studio", isStandaloneCLI: false),
        BuiltInAgentRule(token: "lmstudio", familyKey: "app-lmstudio", displayName: "LM Studio", isStandaloneCLI: false),
        BuiltInAgentRule(token: "llama-server", familyKey: "agent-llama", displayName: "llama-server", isStandaloneCLI: true),
        BuiltInAgentRule(token: "mlx_lm", familyKey: "agent-mlx", displayName: "MLX LM", isStandaloneCLI: true),
        BuiltInAgentRule(token: "vllm", familyKey: "agent-vllm", displayName: "vLLM", isStandaloneCLI: true),
        // Browser & GUI Automation Frameworks
        BuiltInAgentRule(token: "playwright", familyKey: "agent-playwright", displayName: "Playwright", isStandaloneCLI: true),
        BuiltInAgentRule(token: "puppeteer", familyKey: "agent-puppeteer", displayName: "Puppeteer", isStandaloneCLI: true),
        BuiltInAgentRule(token: "selenium", familyKey: "agent-selenium", displayName: "Selenium", isStandaloneCLI: true),
        BuiltInAgentRule(token: "chromedriver", familyKey: "agent-chromedriver", displayName: "ChromeDriver", isStandaloneCLI: true),
        BuiltInAgentRule(token: "geckodriver", familyKey: "agent-geckodriver", displayName: "GeckoDriver", isStandaloneCLI: true)
    ]

    private nonisolated static let browserAppNames: [(token: String, key: String, display: String)] = [
        ("google chrome", "browser-chrome", "Google Chrome"),
        ("chromium", "browser-chromium", "Chromium"),
        ("brave browser", "browser-brave", "Brave"),
        ("arc", "browser-arc", "Arc"),
        ("firefox", "browser-firefox", "Firefox"),
        ("microsoft edge", "browser-edge", "Edge")
    ]

    private nonisolated static let devRuntimeBinaries: Set<String> = [
        "node", "bun", "deno", "python", "python3", "uv", "go", "cargo", "rustc",
        "swift", "swiftc", "xcodebuild", "npm", "pnpm", "yarn", "npx", "tsx",
        "docker", "colima", "orbstack", "podman", "make", "cmake", "gradle",
        "mvn", "java", "ruby", "php", "ffmpeg"
    ]

    private nonisolated static let excludedTrayApps: Set<String> = [
        "rectangle", "mos", "cloudflare warp", "tailscale", "forticlient",
        "whatsapp", "microsoft teams", "slack", "finder", "dock", "windowmanager",
        "controlcenter", "notificationcenter", "menubaragent", "wallpaperagent",
        "spotlight", "loginwindow", "lockit", "1password", "raycast", "alfred",
        "karabiner", "bettertouchtool", "linearmouse", "mac mouse fix"
    ]

    private nonisolated static func isExcludedNoise(
        lowerComm: String,
        lowerPath: String,
        lowerBundle: String
    ) -> Bool {
        if lowerPath.hasPrefix("/system/")
            || lowerPath.hasPrefix("/usr/sbin/")
            || lowerPath.hasPrefix("/usr/libexec/")
            || lowerPath.hasPrefix("/library/apple/")
            || lowerPath.contains(".appex/")
            || lowerPath.contains("/launchagents/")
            || lowerPath.contains("crashpad")
            || lowerPath.contains("/fortinet/") {
            return true
        }
        if lowerComm == "ssh-agent" || lowerComm == "caffeinate" || lowerComm == "log"
            || lowerComm == "sh" || lowerComm == "zsh" || lowerComm == "bash"
            || lowerComm == "login" || lowerComm == "postgres" || lowerComm == "credentialstore" {
            return true
        }
        if !lowerBundle.isEmpty {
            for excluded in excludedTrayApps {
                if lowerBundle == excluded || lowerBundle.contains(excluded) {
                    return true
                }
            }
        }
        return false
    }

    private nonisolated static func classifyProcess(
        comm: String,
        rawComm: String,
        path: String,
        lowerPath: String,
        argvHead: [String],
        bundleName: String?,
        cpuPercent: Double,
        diskBytesPerSec: Double,
        isRecentGUIDriver: Bool,
        isPushedPID: Bool,
        extraKeywords: [String]
    ) -> DetectionCategory? {
        if isPushedPID {
            return .pushed
        }
        if isRecentGUIDriver {
            return .guiDriver
        }

        let lowerBundle = bundleName?.lowercased() ?? ""
        if isExcludedNoise(lowerComm: comm, lowerPath: lowerPath, lowerBundle: lowerBundle) {
            return nil
        }

        let pathBasename = URL(fileURLWithPath: lowerPath).lastPathComponent
        let argTokens: [String] = argvHead.map { arg in
            let lower = arg.lowercased()
            if lower.contains("/") {
                return URL(fileURLWithPath: lower).lastPathComponent
            }
            return lower
        }

        // Tier 1: Built-in comprehensive AI agent, IDE, local LLM & automation catalog (always detected even when idle)
        for rule in builtInAgentRules {
            let token = rule.token
            // Special care: "warp" should match Warp.app, NOT "Cloudflare WARP" (already excluded above)
            if token == "warp" && lowerBundle != "warp" {
                continue
            }
            if comm == token || pathBasename == token || lowerBundle == token
                || (!lowerBundle.isEmpty && lowerBundle.contains(token))
                || comm.contains(token) || pathBasename.contains(token) {
                let isAppBundle = !lowerBundle.isEmpty
                return .knownAgent(
                    familyKey: rule.familyKey,
                    displayName: rule.displayName,
                    isStandaloneCLI: rule.isStandaloneCLI && !isAppBundle
                )
            }
            for arg in argTokens {
                if arg == token || arg.hasPrefix("\(token)-") || arg.hasSuffix("-\(token)") || arg.contains(token) {
                    return .knownAgent(
                        familyKey: rule.familyKey,
                        displayName: rule.displayName,
                        isStandaloneCLI: rule.isStandaloneCLI
                    )
                }
            }
        }

        // Tier 2A: Active Browsers (only surfaced when genuinely busy so idle browser tabs don't clutter)
        let isBusy = cpuPercent >= 1.5 || diskBytesPerSec >= 32_768.0
        for browser in browserAppNames {
            if lowerBundle == browser.token || lowerBundle.contains(browser.token) {
                return isBusy ? .activeBrowser(familyKey: browser.key, displayName: browser.display) : nil
            }
        }

        // Tier 2B: Behavioral Auto-Detection of ANY dev runtime, script, build, or custom user-space agent
        let isDevRuntime = devRuntimeBinaries.contains(pathBasename) || devRuntimeBinaries.contains(comm)
        if isDevRuntime {
            let looksLikeAgentScript = argTokens.dropFirst().contains { tok in
                tok.contains("agent") || tok.contains("mcp") || tok.contains("bot") || tok.contains("worker")
            }
            if isBusy || looksLikeAgentScript {
                let label = formatDevWorkloadName(runtime: pathBasename.isEmpty ? rawComm : pathBasename, argvHead: argvHead)
                return .activeDevWorkload(displayName: label)
            }
        }

        // Any active user-space binary under /Users/, /opt/homebrew/, /usr/local/ doing real work
        let isUserSpaceBinary = lowerPath.hasPrefix("/users/")
            || lowerPath.hasPrefix("/opt/homebrew/")
            || lowerPath.hasPrefix("/usr/local/")
        if isUserSpaceBinary && (cpuPercent >= 2.0 || diskBytesPerSec >= 65_536.0) {
            let label = bundleName ?? (pathBasename.isEmpty ? rawComm : URL(fileURLWithPath: path).lastPathComponent)
            return .activeDevWorkload(displayName: label)
        }

        // Optional backwards-compatible extra keywords from legacy settings.json
        for kw in extraKeywords where !kw.isEmpty {
            if kw == "chrome" || kw == "chromium" { continue } // Handled cleanly by Tier 2A above
            if comm == kw || pathBasename == kw || argTokens.contains(kw) {
                return .knownAgent(
                    familyKey: "custom-\(kw)",
                    displayName: kw.prefix(1).uppercased() + kw.dropFirst(),
                    isStandaloneCLI: lowerBundle.isEmpty
                )
            }
        }

        return nil
    }

    private nonisolated static func formatDevWorkloadName(runtime: String, argvHead: [String]) -> String {
        for arg in argvHead.dropFirst() {
            if arg.hasPrefix("-") { continue }
            let clean = URL(fileURLWithPath: arg).lastPathComponent
            if !clean.isEmpty && clean != runtime {
                return "\(runtime) · \(clean)"
            }
        }
        return runtime
    }

    private nonisolated static func groupingKey(for info: RawProcessInfo) -> String {
        switch info.detection {
        case .knownAgent(let familyKey, _, _):
            return familyKey
        case .activeBrowser(let familyKey, _):
            return familyKey
        default:
            if let bundle = info.bundleDisplayName {
                return "app-\(bundle.lowercased())"
            }
            return "pid-\(info.pid)"
        }
    }

    private nonisolated static func familyBucketKey(for info: RawProcessInfo) -> String? {
        switch info.detection {
        case .knownAgent(let familyKey, _, _):
            return familyKey
        case .activeBrowser(let familyKey, _):
            return familyKey
        default:
            if let bundle = info.bundleDisplayName {
                return "app-\(bundle.lowercased())"
            }
            return nil
        }
    }

    private nonisolated static func friendlyDisplayName(for info: RawProcessInfo) -> String {
        switch info.detection {
        case .knownAgent(_, let displayName, _):
            return displayName
        case .activeBrowser(_, let displayName):
            return displayName
        case .activeDevWorkload(let displayName):
            return displayName
        case .guiDriver, .pushed, .none:
            if let bundle = info.bundleDisplayName {
                return bundle
            }
            if !info.comm.isEmpty {
                return info.comm
            }
            return "PID \(info.pid)"
        }
    }

    // MARK: - Merging, Pruning & Idle Detection

    private nonisolated static func normalizeKeywords(_ keywords: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in keywords {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !clean.isEmpty && seen.insert(clean).inserted {
                result.append(clean)
            }
        }
        return result
    }

    private nonisolated static func prunePushedRecords(_ records: inout [String: PushedAgentRecord], now: Date) {
        records = records.filter { _, record in
            if now > record.expiresAt {
                return false
            }
            // If a pushed agent is still marked active and bound to a PID that has exited, prune it cleanly.
            // Keep terminal (.done / .error) records until TTL so the user sees completion state!
            if record.payload.state.isActive, let pid = record.payload.pid {
                if Darwin.kill(pid, 0) == -1 && errno == ESRCH {
                    return false
                }
            }
            return true
        }
    }

    private nonisolated static func enforcePushLimit(_ records: inout [String: PushedAgentRecord]) {
        guard records.count > AgentPushPayload.maxTrackedPushedAgents else { return }
        let sortedKeys = records.sorted { lhs, rhs in
            if lhs.value.payload.state.isActive != rhs.value.payload.state.isActive {
                return !lhs.value.payload.state.isActive && rhs.value.payload.state.isActive
            }
            return lhs.value.updatedAt < rhs.value.updatedAt
        }.map(\.key)

        let overflow = records.count - AgentPushPayload.maxTrackedPushedAgents
        for key in sortedKeys.prefix(overflow) {
            records.removeValue(forKey: key)
        }
    }

    private nonisolated static func merge(
        passive: [PassiveAgentEntry],
        pushed: [PushedAgentRecord],
        now: Date
    ) -> [AgentActivitySnapshot] {
        var remainingPassive = passive
        var result: [AgentActivitySnapshot] = []
        result.reserveCapacity(passive.count + pushed.count)

        for record in pushed {
            let p = record.payload
            var matchedIndex: Int? = nil

            if let pushedPID = p.pid {
                matchedIndex = remainingPassive.firstIndex(where: {
                    $0.snapshot.pid == pushedPID || $0.subtreePIDs.contains(pushedPID)
                })
            }
            if matchedIndex == nil {
                let needle = p.name.lowercased()
                matchedIndex = remainingPassive.firstIndex(where: {
                    let passiveName = $0.snapshot.name.lowercased()
                    return passiveName == needle || passiveName.contains(needle) || needle.contains(passiveName)
                })
            }

            if let idx = matchedIndex {
                let passiveItem = remainingPassive.remove(at: idx).snapshot
                result.append(
                    AgentActivitySnapshot(
                        id: p.id,
                        name: p.name,
                        source: .merged,
                        state: p.state,
                        pid: p.pid ?? passiveItem.pid,
                        childProcessCount: passiveItem.childProcessCount,
                        cpuPercent: passiveItem.cpuPercent,
                        memoryBytes: passiveItem.memoryBytes,
                        diskBytesPerSec: passiveItem.diskBytesPerSec,
                        isDrivingGUI: passiveItem.isDrivingGUI,
                        lastGUIEventAt: passiveItem.lastGUIEventAt,
                        statusText: p.statusText ?? passiveItem.statusText,
                        progress: p.progress,
                        tokensIn: p.tokensIn,
                        tokensOut: p.tokensOut,
                        costUSD: p.costUSD,
                        startedAt: passiveItem.startedAt ?? record.createdAt,
                        updatedAt: max(record.updatedAt, passiveItem.updatedAt),
                        recentLogLines: record.logLines
                    )
                )
            } else {
                result.append(
                    AgentActivitySnapshot(
                        id: p.id,
                        name: p.name,
                        source: .pushed,
                        state: p.state,
                        pid: p.pid,
                        childProcessCount: 0,
                        cpuPercent: 0,
                        memoryBytes: 0,
                        diskBytesPerSec: 0,
                        isDrivingGUI: false,
                        lastGUIEventAt: nil,
                        statusText: p.statusText,
                        progress: p.progress,
                        tokensIn: p.tokensIn,
                        tokensOut: p.tokensOut,
                        costUSD: p.costUSD,
                        startedAt: record.createdAt,
                        updatedAt: record.updatedAt,
                        recentLogLines: record.logLines
                    )
                )
            }
        }

        result.append(contentsOf: remainingPassive.map(\.snapshot))

        // Sort: active-first, then CPU descending, then updatedAt descending, then name ascending.
        result.sort { lhs, rhs in
            if lhs.state.isActive != rhs.state.isActive {
                return lhs.state.isActive && !rhs.state.isActive
            }
            if abs(lhs.cpuPercent - rhs.cpuPercent) > 0.05 {
                return lhs.cpuPercent > rhs.cpuPercent
            }
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        return result
    }

    private nonisolated static func evaluateIdleCompletion(
        merged: [AgentActivitySnapshot],
        pushedRecords: [PushedAgentRecord],
        config: Config,
        tracking: inout IdleTrackingState,
        now: Date
    ) -> Bool {
        let anyBusy = merged.contains { agent in
            agent.state.isActive
                || agent.isDrivingGUI
                || agent.cpuPercent >= activeCPUThreshold
                || agent.diskBytesPerSec >= activeDiskBytesPerSecThreshold
        }

        if anyBusy {
            tracking.hasObservedActiveAgent = true
            tracking.allIdleSince = nil
            tracking.didFireIdleTrigger = false
            return false
        }

        guard config.autoEscalateWhenAgentsIdle,
              tracking.hasObservedActiveAgent,
              !tracking.didFireIdleTrigger else {
            return false
        }

        // Fast-path: if explicit pushed agents were tracked and ALL reached .done (with zero busy passive agents)
        if !pushedRecords.isEmpty && pushedRecords.allSatisfy({ $0.payload.state == .done }) {
            tracking.didFireIdleTrigger = true
            return true
        }

        // Passive hysteresis: all agents stayed below CPU/Disk/GUI thresholds for >= idleMinutesThreshold
        if tracking.allIdleSince == nil {
            tracking.allIdleSince = now
            return false
        }

        let idleSeconds = now.timeIntervalSince(tracking.allIdleSince!)
        if idleSeconds >= TimeInterval(config.idleMinutesThreshold * 60) {
            tracking.didFireIdleTrigger = true
            return true
        }

        return false
    }
}
