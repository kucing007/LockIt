import Foundation

public enum DurationParseError: Error, LocalizedError, Equatable, Sendable {
    case empty
    case invalidFormat(String)
    case nonPositive

    public var errorDescription: String? {
        switch self {
        case .empty:
            return "Duration cannot be empty."
        case .invalidFormat(let value):
            return "Invalid duration '\(value)'. Use formats like 30s, 15m, 1h, or 2h30m."
        case .nonPositive:
            return "Duration must be greater than zero."
        }
    }
}

public enum DurationParser {
    /// Parses duration strings like "30s", "15m", "1h", "2h30m", "1h30m15s", or plain seconds "90".
    public static func parseSeconds(_ raw: String) throws -> Int {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else {
            throw DurationParseError.empty
        }

        if let plainSeconds = Int(trimmed) {
            guard plainSeconds > 0 else { throw DurationParseError.nonPositive }
            return plainSeconds
        }

        var totalSeconds = 0
        var currentDigits = ""
        var parsedAnyUnit = false

        for ch in trimmed {
            if ch.isNumber {
                currentDigits.append(ch)
            } else if ch == "h" || ch == "m" || ch == "s" {
                guard !currentDigits.isEmpty, let value = Int(currentDigits) else {
                    throw DurationParseError.invalidFormat(raw)
                }
                let multiplier: Int
                switch ch {
                case "h": multiplier = 3600
                case "m": multiplier = 60
                case "s": multiplier = 1
                default: multiplier = 1
                }
                let (product, overflowMul) = value.multipliedReportingOverflow(by: multiplier)
                let (sum, overflowAdd) = totalSeconds.addingReportingOverflow(product)
                if overflowMul || overflowAdd {
                    throw DurationParseError.invalidFormat(raw)
                }
                totalSeconds = sum
                currentDigits = ""
                parsedAnyUnit = true
            } else {
                throw DurationParseError.invalidFormat(raw)
            }
        }

        guard parsedAnyUnit && currentDigits.isEmpty else {
            throw DurationParseError.invalidFormat(raw)
        }
        guard totalSeconds > 0 else {
            throw DurationParseError.nonPositive
        }
        return totalSeconds
    }

    public static func formatClock(_ interval: TimeInterval) -> String {
        let clamped = max(0, Int(interval.rounded(.down)))
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let seconds = clamped % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    public static func formatShort(_ seconds: Int) -> String {
        guard seconds > 0 else { return "0s" }
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        var parts: [String] = []
        if hours > 0 { parts.append("\(hours)h") }
        if minutes > 0 { parts.append("\(minutes)m") }
        if secs > 0 || parts.isEmpty { parts.append("\(secs)s") }
        return parts.joined(separator: " ")
    }
}
