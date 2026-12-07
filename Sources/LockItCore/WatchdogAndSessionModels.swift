import Foundation

// MARK: - Feature 3: Agent Stuck / Runaway & Thermal Watchdog Engine

public struct WatchdogConfig: Sendable, Equatable {
    public var enabled: Bool
    public var cpuPercentThreshold: Double
    public var runawayDurationSeconds: TimeInterval
    public var stuckDurationSeconds: TimeInterval
    public var thermalCriticalSeconds: TimeInterval
    public var thermalSeriousSeconds: TimeInterval
    public var alertCooldownSeconds: TimeInterval

    public init(
        enabled: Bool = true,
        cpuPercentThreshold: Double = 95.0,
        runawayDurationSeconds: TimeInterval = 600,
        stuckDurationSeconds: TimeInterval = 900,
        thermalCriticalSeconds: TimeInterval = 45,
        thermalSeriousSeconds: TimeInterval = 180,
        alertCooldownSeconds: TimeInterval = 900
    ) {
        self.enabled = enabled
        self.cpuPercentThreshold = max(50, min(100, cpuPercentThreshold))
        self.runawayDurationSeconds = max(30, runawayDurationSeconds)
        self.stuckDurationSeconds = max(30, stuckDurationSeconds)
        self.thermalCriticalSeconds = max(15, thermalCriticalSeconds)
        self.thermalSeriousSeconds = max(30, thermalSeriousSeconds)
        self.alertCooldownSeconds = max(60, alertCooldownSeconds)
    }

    public static func from(settings: LockSettings) -> WatchdogConfig {
        WatchdogConfig(
            enabled: settings.watchdogEnabled,
            cpuPercentThreshold: Double(settings.watchdogCPUPercentThreshold),
            runawayDurationSeconds: TimeInterval(settings.watchdogRunawayMinutes * 60),
            stuckDurationSeconds: TimeInterval(settings.watchdogStuckMinutes * 60)
        )
    }
}

public enum WatchdogTriggerKind: String, Codable, Sendable, Equatable {
    case runawayCPU
    case stuckAgent
    case thermalSerious
    case thermalCritical
}

public struct WatchdogTrigger: Sendable, Equatable {
    public let kind: WatchdogTriggerKind
    public let agentID: String?
    public let agentName: String?
    public let title: String
    public let message: String

    public init(
        kind: WatchdogTriggerKind,
        agentID: String? = nil,
        agentName: String? = nil,
        title: String,
        message: String
    ) {
        self.kind = kind
        self.agentID = agentID
        self.agentName = agentName
        self.title = title
        self.message = message
    }
}

/// Pure, deterministic watchdog evaluating runaway CPU, stuck agent progress, and sustained thermal spikes.
public final class WatchdogEngine {
    private struct AgentObservation {
        var highCPUSince: Date?
        var lastSignature: String
        var unchangedSince: Date
        var lastRunawayAlertAt: Date?
        var lastStuckAlertAt: Date?
    }

    private var agentState: [String: AgentObservation] = [:]
    private var thermalCriticalSince: Date?
    private var thermalSeriousSince: Date?
    private var lastThermalCriticalAlertAt: Date?
    private var lastThermalSeriousAlertAt: Date?

    public init() {}

    public func reset() {
        agentState.removeAll()
        thermalCriticalSince = nil
        thermalSeriousSince = nil
        lastThermalCriticalAlertAt = nil
        lastThermalSeriousAlertAt = nil
    }

    public func evaluate(
        agents: [AgentActivitySnapshot],
        vitals: SystemVitalsSnapshot?,
        now: Date = Date(),
        config: WatchdogConfig
    ) -> [WatchdogTrigger] {
        guard config.enabled else { return [] }
        var triggers: [WatchdogTrigger] = []
        let activeIDs = Set(agents.map(\.id))
        agentState = agentState.filter { activeIDs.contains($0.key) }

        for agent in agents {
            let signature = [
                agent.state.rawValue,
                agent.statusText ?? "",
                agent.progress.map { String(format: "%.3f", $0) } ?? "",
                agent.recentLogLines.last ?? "",
                agent.totalTokens.map(String.init) ?? ""
            ].joined(separator: "|")

            var obs = agentState[agent.id] ?? AgentObservation(
                highCPUSince: nil,
                lastSignature: signature,
                unchangedSince: now,
                lastRunawayAlertAt: nil,
                lastStuckAlertAt: nil
            )

            // 1. Runaway CPU tracking
            if agent.cpuPercent >= config.cpuPercentThreshold {
                if obs.highCPUSince == nil {
                    obs.highCPUSince = now
                }
                if let since = obs.highCPUSince,
                   now.timeIntervalSince(since) >= config.runawayDurationSeconds {
                    let cooledDown = obs.lastRunawayAlertAt.map { now.timeIntervalSince($0) >= config.alertCooldownSeconds } ?? true
                    if cooledDown {
                        obs.lastRunawayAlertAt = now
                        let mins = max(1, Int(now.timeIntervalSince(since) / 60))
                        triggers.append(WatchdogTrigger(
                            kind: .runawayCPU,
                            agentID: agent.id,
                            agentName: agent.name,
                            title: "Runaway CPU Detected",
                            message: "\(agent.name) held \(Int(agent.cpuPercent))% CPU continuously for \(mins)m."
                        ))
                    }
                }
            } else {
                obs.highCPUSince = nil
            }

            // 2. Stuck / No-Progress tracking (pushed/merged active agents with frozen state/log/progress)
            if agent.source != .passive && (agent.state == .running || agent.state == .thinking) {
                if obs.lastSignature != signature {
                    obs.lastSignature = signature
                    obs.unchangedSince = now
                } else if now.timeIntervalSince(obs.unchangedSince) >= config.stuckDurationSeconds {
                    let cooledDown = obs.lastStuckAlertAt.map { now.timeIntervalSince($0) >= config.alertCooldownSeconds } ?? true
                    if cooledDown {
                        obs.lastStuckAlertAt = now
                        let mins = max(1, Int(now.timeIntervalSince(obs.unchangedSince) / 60))
                        triggers.append(WatchdogTrigger(
                            kind: .stuckAgent,
                            agentID: agent.id,
                            agentName: agent.name,
                            title: "Agent Appears Stuck",
                            message: "\(agent.name) showed no status, token, or log change for \(mins)m."
                        ))
                    }
                }
            } else {
                obs.lastSignature = signature
                obs.unchangedSince = now
            }

            agentState[agent.id] = obs
        }

        // 3. Host Thermal Guard
        if let thermal = vitals?.thermalLevel {
            switch thermal {
            case .critical:
                if thermalCriticalSince == nil { thermalCriticalSince = now }
                if thermalSeriousSince == nil { thermalSeriousSince = now }
                if let since = thermalCriticalSince,
                   now.timeIntervalSince(since) >= config.thermalCriticalSeconds {
                    let cooledDown = lastThermalCriticalAlertAt.map { now.timeIntervalSince($0) >= config.alertCooldownSeconds } ?? true
                    if cooledDown {
                        lastThermalCriticalAlertAt = now
                        triggers.append(WatchdogTrigger(
                            kind: .thermalCritical,
                            title: "Critical Thermal Pressure",
                            message: "Mac thermal state remained Critical for \(Int(now.timeIntervalSince(since)))s while locked."
                        ))
                    }
                }
            case .serious:
                thermalCriticalSince = nil
                if thermalSeriousSince == nil { thermalSeriousSince = now }
                if let since = thermalSeriousSince,
                   now.timeIntervalSince(since) >= config.thermalSeriousSeconds {
                    let cooledDown = lastThermalSeriousAlertAt.map { now.timeIntervalSince($0) >= config.alertCooldownSeconds } ?? true
                    if cooledDown {
                        lastThermalSeriousAlertAt = now
                        triggers.append(WatchdogTrigger(
                            kind: .thermalSerious,
                            title: "High Thermal Pressure",
                            message: "Mac thermal state remained Serious for \(max(1, Int(now.timeIntervalSince(since) / 60)))m while locked."
                        ))
                    }
                }
            case .nominal, .fair:
                thermalCriticalSince = nil
                thermalSeriousSince = nil
            }
        }

        return triggers
    }
}

// MARK: - Feature 4: Post-Unlock Session Summary & Audit History

public enum SessionEndReason: String, Codable, Sendable, Equatable {
    case unlockedByUser
    case escalatedToOSLock
    case appShutdown

    public var displayLabel: String {
        switch self {
        case .unlockedByUser: return "Unlocked"
        case .escalatedToOSLock: return "Escalated to OS Lock"
        case .appShutdown: return "App Closed"
        }
    }
}

public struct LockSessionSummary: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public let startedAt: Date
    public let endedAt: Date
    public let durationSeconds: Int
    public let visualMode: VisualMode
    public let profileName: String?
    public let startBatteryPercent: Int?
    public let endBatteryPercent: Int?
    public let blockedInputCount: Int
    public let spaceSwitchCount: Int
    public let hardwareTamperCount: Int
    public let watchdogAlertCount: Int
    public let intruderSnapshotCount: Int
    public let completedAgentNames: [String]
    public let activeAgentNames: [String]
    public let endedReason: SessionEndReason

    public init(
        id: UUID = UUID(),
        startedAt: Date,
        endedAt: Date = Date(),
        visualMode: VisualMode,
        profileName: String? = nil,
        startBatteryPercent: Int? = nil,
        endBatteryPercent: Int? = nil,
        blockedInputCount: Int = 0,
        spaceSwitchCount: Int = 0,
        hardwareTamperCount: Int = 0,
        watchdogAlertCount: Int = 0,
        intruderSnapshotCount: Int = 0,
        completedAgentNames: [String] = [],
        activeAgentNames: [String] = [],
        endedReason: SessionEndReason = .unlockedByUser
    ) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.durationSeconds = max(0, Int(endedAt.timeIntervalSince(startedAt)))
        self.visualMode = visualMode
        self.profileName = profileName
        self.startBatteryPercent = startBatteryPercent
        self.endBatteryPercent = endBatteryPercent
        self.blockedInputCount = max(0, blockedInputCount)
        self.spaceSwitchCount = max(0, spaceSwitchCount)
        self.hardwareTamperCount = max(0, hardwareTamperCount)
        self.watchdogAlertCount = max(0, watchdogAlertCount)
        self.intruderSnapshotCount = max(0, intruderSnapshotCount)
        self.completedAgentNames = completedAgentNames
        self.activeAgentNames = activeAgentNames
        self.endedReason = endedReason
    }

    public var formattedDuration: String {
        DurationParser.formatShort(max(1, durationSeconds))
    }

    public var batteryDeltaText: String? {
        guard let start = startBatteryPercent, let end = endBatteryPercent else {
            return endBatteryPercent.map { "\($0)%" }
        }
        let delta = end - start
        if delta == 0 { return "\(end)% (0%)" }
        let sign = delta > 0 ? "+" : ""
        return "\(start)% → \(end)% (\(sign)\(delta)%)"
    }

    public var totalSecurityEvents: Int {
        blockedInputCount + spaceSwitchCount + hardwareTamperCount
    }

    public var hasSecurityAlert: Bool {
        totalSecurityEvents > 0 || watchdogAlertCount > 0 || intruderSnapshotCount > 0
    }
}

public final class SessionHistoryStore {
    public static let maxStoredSessions = 20

    private let fileURL: URL
    public private(set) var sessions: [LockSessionSummary] = []

    public init(fileURL: URL = AppPaths.sessionHistoryURL) {
        self.fileURL = fileURL
        self.sessions = Self.load(from: fileURL)
    }

    public func record(_ summary: LockSessionSummary) {
        sessions.insert(summary, at: 0)
        if sessions.count > Self.maxStoredSessions {
            sessions = Array(sessions.prefix(Self.maxStoredSessions))
        }
        save()
    }

    public func recent(limit: Int = 20) -> [LockSessionSummary] {
        Array(sessions.prefix(max(1, limit)))
    }

    private func save() {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(sessions) else { return }
        try? data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    private static func load(from url: URL) -> [LockSessionSummary] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([LockSessionSummary].self, from: data)) ?? []
    }
}
