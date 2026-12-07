import Foundation

public struct LockProfile: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public var name: String
    public var iconName: String
    public var visualMode: VisualMode
    public var strictInputLock: Bool
    public var dimDisplayInBlur: Bool
    public var durationSeconds: Int?
    public var autoEscalateOnHeavyTamper: Bool
    public var autoEscalateWhenAgentsIdle: Bool
    public var privacyRedactMode: Bool
    public var pinSpaceAutoBlur: Bool
    public var focusGuardEnabled: Bool
    public var spotlightCutoutEnabled: Bool
    public var strictKioskMode: Bool
    public var enableDNDShortcut: Bool

    public init(
        id: String,
        name: String,
        iconName: String = "lock.shield.fill",
        visualMode: VisualMode = .watch,
        strictInputLock: Bool = false,
        dimDisplayInBlur: Bool = true,
        durationSeconds: Int? = nil,
        autoEscalateOnHeavyTamper: Bool = false,
        autoEscalateWhenAgentsIdle: Bool = false,
        privacyRedactMode: Bool = false,
        pinSpaceAutoBlur: Bool = true,
        focusGuardEnabled: Bool = false,
        spotlightCutoutEnabled: Bool = false,
        strictKioskMode: Bool = false,
        enableDNDShortcut: Bool = false
    ) {
        self.id = id
        self.name = name
        self.iconName = iconName
        self.visualMode = visualMode
        self.strictInputLock = strictInputLock
        self.dimDisplayInBlur = dimDisplayInBlur
        self.durationSeconds = durationSeconds
        self.autoEscalateOnHeavyTamper = autoEscalateOnHeavyTamper
        self.autoEscalateWhenAgentsIdle = autoEscalateWhenAgentsIdle
        self.privacyRedactMode = privacyRedactMode
        self.pinSpaceAutoBlur = pinSpaceAutoBlur
        self.focusGuardEnabled = focusGuardEnabled
        self.spotlightCutoutEnabled = spotlightCutoutEnabled
        self.strictKioskMode = strictKioskMode
        self.enableDNDShortcut = enableDNDShortcut
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, iconName, visualMode, strictInputLock, dimDisplayInBlur, durationSeconds
        case autoEscalateOnHeavyTamper, autoEscalateWhenAgentsIdle, privacyRedactMode
        case pinSpaceAutoBlur, focusGuardEnabled, spotlightCutoutEnabled, strictKioskMode, enableDNDShortcut
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.iconName = try c.decodeIfPresent(String.self, forKey: .iconName) ?? "lock.shield.fill"
        self.visualMode = try c.decodeIfPresent(VisualMode.self, forKey: .visualMode) ?? .watch
        self.strictInputLock = try c.decodeIfPresent(Bool.self, forKey: .strictInputLock) ?? false
        self.dimDisplayInBlur = try c.decodeIfPresent(Bool.self, forKey: .dimDisplayInBlur) ?? true
        self.durationSeconds = try c.decodeIfPresent(Int.self, forKey: .durationSeconds)
        self.autoEscalateOnHeavyTamper = try c.decodeIfPresent(Bool.self, forKey: .autoEscalateOnHeavyTamper) ?? false
        self.autoEscalateWhenAgentsIdle = try c.decodeIfPresent(Bool.self, forKey: .autoEscalateWhenAgentsIdle) ?? false
        self.privacyRedactMode = try c.decodeIfPresent(Bool.self, forKey: .privacyRedactMode) ?? false
        self.pinSpaceAutoBlur = try c.decodeIfPresent(Bool.self, forKey: .pinSpaceAutoBlur) ?? true
        self.focusGuardEnabled = try c.decodeIfPresent(Bool.self, forKey: .focusGuardEnabled) ?? false
        self.spotlightCutoutEnabled = try c.decodeIfPresent(Bool.self, forKey: .spotlightCutoutEnabled) ?? false
        self.strictKioskMode = try c.decodeIfPresent(Bool.self, forKey: .strictKioskMode) ?? false
        self.enableDNDShortcut = try c.decodeIfPresent(Bool.self, forKey: .enableDNDShortcut) ?? false
    }

    public static let coffeeBreak = LockProfile(
        id: "coffee-break",
        name: "Coffee Break",
        iconName: "cup.and.saucer.fill",
        visualMode: .watch,
        strictInputLock: false,
        dimDisplayInBlur: false,
        durationSeconds: 30 * 60,
        autoEscalateOnHeavyTamper: true,
        autoEscalateWhenAgentsIdle: false,
        privacyRedactMode: false,
        pinSpaceAutoBlur: true,
        focusGuardEnabled: false,
        spotlightCutoutEnabled: false,
        strictKioskMode: false,
        enableDNDShortcut: false
    )

    public static let overnightAgent = LockProfile(
        id: "overnight-agent",
        name: "Overnight Agent",
        iconName: "moon.stars.fill",
        visualMode: .blur,
        strictInputLock: false,
        dimDisplayInBlur: true,
        durationSeconds: nil,
        autoEscalateOnHeavyTamper: true,
        autoEscalateWhenAgentsIdle: true,
        privacyRedactMode: false,
        pinSpaceAutoBlur: true,
        focusGuardEnabled: false,
        spotlightCutoutEnabled: false,
        strictKioskMode: false,
        enableDNDShortcut: true
    )

    public static let publicCafe = LockProfile(
        id: "public-cafe",
        name: "Public Cafe",
        iconName: "eye.slash.fill",
        visualMode: .blur,
        strictInputLock: false,
        dimDisplayInBlur: true,
        durationSeconds: 60 * 60,
        autoEscalateOnHeavyTamper: true,
        autoEscalateWhenAgentsIdle: true,
        privacyRedactMode: true,
        pinSpaceAutoBlur: true,
        focusGuardEnabled: false,
        spotlightCutoutEnabled: false,
        strictKioskMode: false,
        enableDNDShortcut: true
    )

    public static let strictCLI = LockProfile(
        id: "strict-cli",
        name: "Strict CLI",
        iconName: "terminal.fill",
        visualMode: .blur,
        strictInputLock: true,
        dimDisplayInBlur: true,
        durationSeconds: nil,
        autoEscalateOnHeavyTamper: true,
        autoEscalateWhenAgentsIdle: true,
        privacyRedactMode: true,
        pinSpaceAutoBlur: true,
        focusGuardEnabled: false,
        spotlightCutoutEnabled: false,
        strictKioskMode: true,
        enableDNDShortcut: true
    )

    public static let builtInDefaults: [LockProfile] = [
        .coffeeBreak,
        .overnightAgent,
        .publicCafe,
        .strictCLI
    ]

    /// Matches a profile by exact ID, case-insensitive name, or unique keyword/slug fragment (e.g. "cafe", "overnight").
    public static func find(matching query: String, in profiles: [LockProfile]) -> LockProfile? {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return nil }
        if let exactID = profiles.first(where: { $0.id.lowercased() == needle }) {
            return exactID
        }
        if let exactName = profiles.first(where: { $0.name.lowercased() == needle }) {
            return exactName
        }
        let normalized = needle.replacingOccurrences(of: "_", with: "-").replacingOccurrences(of: " ", with: "-")
        if let slugMatch = profiles.first(where: { $0.id.lowercased() == normalized }) {
            return slugMatch
        }
        return profiles.first(where: {
            $0.id.lowercased().contains(normalized) || $0.name.lowercased().contains(needle)
        })
    }
}

public enum ThermalLevel: String, Codable, Sendable, CaseIterable, Equatable {
    case nominal
    case fair
    case serious
    case critical

    public var displayName: String {
        switch self {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        }
    }

    public var shortLabel: String {
        switch self {
        case .nominal: return "Cool"
        case .fair: return "Warm"
        case .serious: return "Hot"
        case .critical: return "Crit"
        }
    }
}

public struct SystemVitalsSnapshot: Codable, Sendable, Equatable {
    public let timestamp: Date
    public let hostCpuPercent: Double
    public let memoryUsedBytes: UInt64
    public let memoryTotalBytes: UInt64
    public let networkRxBytesPerSec: Double
    public let networkTxBytesPerSec: Double
    public let batteryPercent: Int?
    public let isOnACPower: Bool?
    /// Signed battery power in Watts: negative when discharging, positive when charging.
    public let batteryWatts: Double?
    public let batteryTimeRemainingMinutes: Int?
    public let thermalLevel: ThermalLevel

    public init(
        timestamp: Date = Date(),
        hostCpuPercent: Double = 0,
        memoryUsedBytes: UInt64 = 0,
        memoryTotalBytes: UInt64 = 0,
        networkRxBytesPerSec: Double = 0,
        networkTxBytesPerSec: Double = 0,
        batteryPercent: Int? = nil,
        isOnACPower: Bool? = nil,
        batteryWatts: Double? = nil,
        batteryTimeRemainingMinutes: Int? = nil,
        thermalLevel: ThermalLevel = .nominal
    ) {
        self.timestamp = timestamp
        self.hostCpuPercent = max(0, min(100, hostCpuPercent))
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryTotalBytes = memoryTotalBytes
        self.networkRxBytesPerSec = max(0, networkRxBytesPerSec)
        self.networkTxBytesPerSec = max(0, networkTxBytesPerSec)
        self.batteryPercent = batteryPercent
        self.isOnACPower = isOnACPower
        self.batteryWatts = batteryWatts
        self.batteryTimeRemainingMinutes = batteryTimeRemainingMinutes
        self.thermalLevel = thermalLevel
    }

    public var memoryUsedGB: Double {
        Double(memoryUsedBytes) / 1_073_741_824.0
    }

    public var memoryTotalGB: Double {
        Double(memoryTotalBytes) / 1_073_741_824.0
    }

    public var formattedWatts: String? {
        guard let batteryWatts else { return nil }
        let absVal = abs(batteryWatts)
        if absVal < 0.05 { return "0.0W" }
        let prefix = batteryWatts > 0 ? "+" : "-"
        return String(format: "%@%.1fW", prefix, absVal)
    }

    public var formattedBatteryETA: String? {
        guard let mins = batteryTimeRemainingMinutes, mins > 0 else { return nil }
        let h = mins / 60
        let m = mins % 60
        if h > 0 {
            return "\(h)h\(String(format: "%02d", m))m"
        }
        return "\(m)m"
    }

    public var formattedMemory: String {
        if memoryTotalBytes == 0 { return "0 GB" }
        return String(format: "%.1f/%.0f GB", memoryUsedGB, memoryTotalGB)
    }

    public var formattedNetworkRate: String {
        let total = networkRxBytesPerSec + networkTxBytesPerSec
        if total >= 1_048_576 {
            return String(format: "%.1f MB/s", total / 1_048_576)
        } else if total >= 1024 {
            return String(format: "%.0f KB/s", total / 1024)
        }
        return String(format: "%.0f B/s", total)
    }
}

public enum AgentRunState: String, Codable, Sendable, CaseIterable, Equatable {
    case running
    case thinking
    case waitingInput
    case idle
    case done
    case error

    public var isActive: Bool {
        switch self {
        case .running, .thinking, .waitingInput:
            return true
        case .idle, .done, .error:
            return false
        }
    }

    public var displayName: String {
        switch self {
        case .running: return "Running"
        case .thinking: return "Thinking"
        case .waitingInput: return "Needs Input"
        case .idle: return "Idle"
        case .done: return "Done"
        case .error: return "Error"
        }
    }
}

public enum AgentTelemetrySource: String, Codable, Sendable, Equatable {
    case passive
    case pushed
    case merged
}

public struct AgentActivitySnapshot: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public let source: AgentTelemetrySource
    public let state: AgentRunState
    public let pid: Int32?
    public let childProcessCount: Int
    public let cpuPercent: Double
    public let memoryBytes: UInt64
    public let diskBytesPerSec: Double
    public let isDrivingGUI: Bool
    public let lastGUIEventAt: Date?
    public let statusText: String?
    public let progress: Double?
    public let tokensIn: Int?
    public let tokensOut: Int?
    public let costUSD: Double?
    public let startedAt: Date?
    public let updatedAt: Date
    public let recentLogLines: [String]

    public init(
        id: String,
        name: String,
        source: AgentTelemetrySource = .passive,
        state: AgentRunState = .running,
        pid: Int32? = nil,
        childProcessCount: Int = 0,
        cpuPercent: Double = 0,
        memoryBytes: UInt64 = 0,
        diskBytesPerSec: Double = 0,
        isDrivingGUI: Bool = false,
        lastGUIEventAt: Date? = nil,
        statusText: String? = nil,
        progress: Double? = nil,
        tokensIn: Int? = nil,
        tokensOut: Int? = nil,
        costUSD: Double? = nil,
        startedAt: Date? = nil,
        updatedAt: Date = Date(),
        recentLogLines: [String] = []
    ) {
        self.id = id
        self.name = name
        self.source = source
        self.state = state
        self.pid = pid
        self.childProcessCount = max(0, childProcessCount)
        self.cpuPercent = max(0, cpuPercent)
        self.memoryBytes = memoryBytes
        self.diskBytesPerSec = max(0, diskBytesPerSec)
        self.isDrivingGUI = isDrivingGUI
        self.lastGUIEventAt = lastGUIEventAt
        self.statusText = statusText
        self.progress = progress.map { max(0.0, min(1.0, $0)) }
        self.tokensIn = tokensIn.map { max(0, $0) }
        self.tokensOut = tokensOut.map { max(0, $0) }
        self.costUSD = costUSD.map { max(0, $0) }
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.recentLogLines = Array(recentLogLines.suffix(6))
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, source, state, pid, childProcessCount
        case cpuPercent, memoryBytes, diskBytesPerSec, isDrivingGUI, lastGUIEventAt
        case statusText, progress, tokensIn, tokensOut, costUSD
        case startedAt, updatedAt, recentLogLines
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id),
            name: try c.decode(String.self, forKey: .name),
            source: try c.decodeIfPresent(AgentTelemetrySource.self, forKey: .source) ?? .passive,
            state: try c.decodeIfPresent(AgentRunState.self, forKey: .state) ?? .running,
            pid: try c.decodeIfPresent(Int32.self, forKey: .pid),
            childProcessCount: try c.decodeIfPresent(Int.self, forKey: .childProcessCount) ?? 0,
            cpuPercent: try c.decodeIfPresent(Double.self, forKey: .cpuPercent) ?? 0,
            memoryBytes: try c.decodeIfPresent(UInt64.self, forKey: .memoryBytes) ?? 0,
            diskBytesPerSec: try c.decodeIfPresent(Double.self, forKey: .diskBytesPerSec) ?? 0,
            isDrivingGUI: try c.decodeIfPresent(Bool.self, forKey: .isDrivingGUI) ?? false,
            lastGUIEventAt: try c.decodeIfPresent(Date.self, forKey: .lastGUIEventAt),
            statusText: try c.decodeIfPresent(String.self, forKey: .statusText),
            progress: try c.decodeIfPresent(Double.self, forKey: .progress),
            tokensIn: try c.decodeIfPresent(Int.self, forKey: .tokensIn),
            tokensOut: try c.decodeIfPresent(Int.self, forKey: .tokensOut),
            costUSD: try c.decodeIfPresent(Double.self, forKey: .costUSD),
            startedAt: try c.decodeIfPresent(Date.self, forKey: .startedAt),
            updatedAt: try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date(),
            recentLogLines: try c.decodeIfPresent([String].self, forKey: .recentLogLines) ?? []
        )
    }

    public var totalTokens: Int? {
        if tokensIn == nil && tokensOut == nil { return nil }
        return (tokensIn ?? 0) + (tokensOut ?? 0)
    }

    public var formattedTokens: String? {
        guard let total = totalTokens else { return nil }
        if total >= 1_000_000 {
            return String(format: "%.1fM", Double(total) / 1_000_000.0)
        } else if total >= 1_000 {
            return String(format: "%.1fk", Double(total) / 1_000.0)
        }
        return "\(total)"
    }

    public var formattedCost: String? {
        guard let costUSD else { return nil }
        return String(format: "$%.2f", costUSD)
    }

    public var memoryMB: Double {
        Double(memoryBytes) / 1_048_576.0
    }

    public func displayName(redacted: Bool, index: Int = 0) -> String {
        redacted ? "Agent #\(index + 1)" : name
    }
}

public struct AgentPushPayload: Codable, Sendable, Equatable {
    public static let maxStatusLength = 120
    public static let maxNameLength = 64
    public static let maxTrackedPushedAgents = 32
    public static let defaultTTLSeconds = 600

    public let id: String
    public let name: String
    public let statusText: String?
    public let state: AgentRunState
    public let progress: Double?
    public let tokensIn: Int?
    public let tokensOut: Int?
    public let costUSD: Double?
    public let pid: Int32?
    public let ttlSeconds: Int?
    public let logLines: [String]?

    public init(
        id: String,
        name: String,
        statusText: String? = nil,
        state: AgentRunState = .running,
        progress: Double? = nil,
        tokensIn: Int? = nil,
        tokensOut: Int? = nil,
        costUSD: Double? = nil,
        pid: Int32? = nil,
        ttlSeconds: Int? = nil,
        logLines: [String]? = nil
    ) {
        self.id = id
        self.name = name
        self.statusText = statusText
        self.state = state
        self.progress = progress
        self.tokensIn = tokensIn
        self.tokensOut = tokensOut
        self.costUSD = costUSD
        self.pid = pid
        self.ttlSeconds = ttlSeconds
        self.logLines = logLines
    }

    public static func sanitizeLogLines(_ rawLines: [String], maxLines: Int = 6, maxLength: Int = 140) -> [String] {
        var out: [String] = []
        for raw in rawLines {
            // Strip basic ANSI CSI escape sequences and control chars
            let stripped = raw.replacingOccurrences(
                of: "\u{001B}\\[[0-9;?]*[ -/]*[@-~]",
                with: "",
                options: .regularExpression
            )
            let singleLine = stripped
                .replacingOccurrences(of: "\r", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !singleLine.isEmpty else { continue }
            out.append(String(singleLine.prefix(maxLength)))
        }
        return Array(out.suffix(maxLines))
    }

    public func sanitized() -> AgentPushPayload {
        let cleanID = String(id.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
        let cleanName = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxNameLength))
        let cleanStatus: String? = statusText.flatMap { raw in
            let trimmed = raw
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return String(trimmed.prefix(Self.maxStatusLength))
        }
        let clampedProgress = progress.map { max(0.0, min(1.0, $0)) }
        let clampedTTL = ttlSeconds.map { max(10, min(86_400, $0)) }
        let cleanLogs = logLines.map { Self.sanitizeLogLines($0) }
        return AgentPushPayload(
            id: cleanID.isEmpty ? "agent-\(pid ?? 0)" : cleanID,
            name: cleanName.isEmpty ? "Agent" : cleanName,
            statusText: cleanStatus,
            state: state,
            progress: clampedProgress,
            tokensIn: tokensIn.map { max(0, $0) },
            tokensOut: tokensOut.map { max(0, $0) },
            costUSD: costUSD.map { max(0, $0) },
            pid: pid.flatMap { $0 > 0 ? $0 : nil },
            ttlSeconds: clampedTTL,
            logLines: cleanLogs
        )
    }
}

public enum AlertKind: String, Codable, Sendable, CaseIterable, Equatable {
    case done
    case blocked
    case error
    case info

    public var displayTitle: String {
        switch self {
        case .done: return "Agent Completed"
        case .blocked: return "Agent Needs Input"
        case .error: return "Agent Error"
        case .info: return "Agent Update"
        }
    }
}

public struct AlertNotificationPayload: Codable, Sendable, Equatable {
    public static let maxMessageLength = 240

    public let agentName: String?
    public let kind: AlertKind
    public let title: String?
    public let message: String
    public let timestamp: Date

    public init(
        agentName: String? = nil,
        kind: AlertKind,
        title: String? = nil,
        message: String,
        timestamp: Date = Date()
    ) {
        self.agentName = agentName.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64)) }
        self.kind = kind
        self.title = title.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)) }
        let cleanMsg = message
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.message = String(cleanMsg.prefix(Self.maxMessageLength))
        self.timestamp = timestamp
    }

    private enum CodingKeys: String, CodingKey {
        case agentName, kind, title, message, timestamp
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let agentName = try c.decodeIfPresent(String.self, forKey: .agentName)
        let kind = try c.decodeIfPresent(AlertKind.self, forKey: .kind) ?? .info
        let title = try c.decodeIfPresent(String.self, forKey: .title)
        let message = try c.decodeIfPresent(String.self, forKey: .message) ?? ""
        let timestamp = try c.decodeIfPresent(Date.self, forKey: .timestamp) ?? Date()
        self.init(agentName: agentName, kind: kind, title: title, message: message, timestamp: timestamp)
    }
}
