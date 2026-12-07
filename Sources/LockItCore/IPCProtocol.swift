import Foundation

public enum IPCRequest: Codable, Sendable, Equatable {
    case status
    case lock(
        mode: VisualMode?,
        strict: Bool?,
        durationSeconds: Int?,
        profile: String? = nil,
        pinFrontmost: Bool? = nil,
        pinAppName: String? = nil,
        spotlightCutout: Bool? = nil
    )
    case setMode(VisualMode)
    case triggerUnlock
    case getLog(limit: Int)
    case clearLog
    case agentUpsert(AgentPushPayload)
    case agentAppendLog(id: String, name: String, lines: [String])
    case agentRemove(id: String)
    case listAgents
    case notify(AlertNotificationPayload)
    case listProfiles
    case presentApp(showOnboarding: Bool = false)
    case getSessionHistory(limit: Int = 20)
}

public struct IPCResponse: Codable, Sendable, Equatable {
    public let ok: Bool
    public let message: String
    public let status: LockStatusSnapshot?
    public let events: [TamperEvent]?
    public let vitals: SystemVitalsSnapshot?
    public let agents: [AgentActivitySnapshot]?
    public let profiles: [LockProfile]?
    public let sessions: [LockSessionSummary]?

    public init(
        ok: Bool,
        message: String,
        status: LockStatusSnapshot? = nil,
        events: [TamperEvent]? = nil,
        vitals: SystemVitalsSnapshot? = nil,
        agents: [AgentActivitySnapshot]? = nil,
        profiles: [LockProfile]? = nil,
        sessions: [LockSessionSummary]? = nil
    ) {
        self.ok = ok
        self.message = message
        self.status = status
        self.events = events
        self.vitals = vitals
        self.agents = agents
        self.profiles = profiles
        self.sessions = sessions
    }
}

public enum IPCError: Error, LocalizedError, Equatable, Sendable {
    case socketPathTooLong(String)
    case notRunning(String)
    case protocolError(String)
    case ioError(String)

    public var errorDescription: String? {
        switch self {
        case .socketPathTooLong(let path):
            return "IPC socket path exceeds maximum Unix socket length: \(path)"
        case .notRunning(let path):
            return "LockIt.app is not running (could not connect to \(path)). Launch it first with 'lockit start' or 'open -a LockIt'."
        case .protocolError(let detail):
            return "IPC protocol error: \(detail)"
        case .ioError(let detail):
            return "IPC I/O error: \(detail)"
        }
    }
}
