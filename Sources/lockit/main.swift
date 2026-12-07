import Foundation
import Darwin
import os
import LockItCore

// MARK: - Output Helpers

private func printStderr(_ message: String) {
    if let data = (message + "\n").data(using: .utf8) {
        FileHandle.standardError.write(data)
    }
}

private func encodeJSONString<T: Encodable>(_ value: T, pretty: Bool = true) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    guard let data = try? encoder.encode(value),
          let str = String(data: data, encoding: .utf8) else {
        return "{}"
    }
    return str
}

private func printJSON<T: Encodable>(_ value: T) {
    print(encodeJSONString(value, pretty: true))
}

private func parseTokenCount(_ raw: String) -> Int? {
    let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: ",", with: "")
        .lowercased()
    guard !clean.isEmpty else { return nil }
    if clean.hasSuffix("m"), let num = Double(clean.dropLast()), num >= 0 {
        return Int((num * 1_000_000.0).rounded())
    }
    if clean.hasSuffix("k"), let num = Double(clean.dropLast()), num >= 0 {
        return Int((num * 1_000.0).rounded())
    }
    if let exact = Int(clean), exact >= 0 {
        return exact
    }
    return nil
}

private func parseCostUSD(_ raw: String) -> Double? {
    let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "$", with: "")
        .replacingOccurrences(of: ",", with: "")
    guard let val = Double(clean), val >= 0 else { return nil }
    return val
}

private func parseAgentState(_ raw: String) -> AgentRunState? {
    switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "running", "active", "working":
        return .running
    case "thinking", "streaming":
        return .thinking
    case "waiting", "waitinginput", "waiting-input", "waiting_input", "blocked", "needs-input":
        return .waitingInput
    case "idle":
        return .idle
    case "done", "completed", "complete", "finished", "success":
        return .done
    case "error", "failed", "fail":
        return .error
    default:
        return nil
    }
}

private func parseAlertKind(_ raw: String) -> AlertKind? {
    switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "done", "completed", "complete", "success":
        return .done
    case "blocked", "waiting", "input", "needs-input", "attention":
        return .blocked
    case "error", "failed", "fail":
        return .error
    case "info", "update":
        return .info
    default:
        return nil
    }
}

private func slugifyID(_ raw: String) -> String {
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
    let lowered = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    var out = ""
    var prevDash = false
    for scalar in lowered.unicodeScalars {
        if allowed.contains(scalar) {
            out.unicodeScalars.append(scalar)
            prevDash = false
        } else if !prevDash && !out.isEmpty {
            out.append("-")
            prevDash = true
        }
    }
    while out.hasSuffix("-") {
        out.removeLast()
    }
    return out.isEmpty ? "agent" : String(out.prefix(48))
}

private func padRight(_ text: String, width: Int) -> String {
    if text.count >= width {
        if width <= 1 { return String(text.prefix(width)) }
        return String(text.prefix(width - 1)) + "…"
    }
    return text + String(repeating: " ", count: width - text.count)
}

// MARK: - Usage & Human Formatting

private func printUsage() {
    let text = """
    LockIt CLI v\(LockItVersion.current) — Control LockIt.app & report agent telemetry

    USAGE:
      lockit <command> [options]

    COMMANDS:
      status [--json]
          Show lock state, active profile, pinned app/Space, system vitals, and agents count.

      lock [--watch | --blur] [--strict | --no-strict] [--profile <name>]
           [--duration <30m|1h|2h30m>] [--pin-frontmost] [--pin-app <name>]
           [--spotlight] [--json]
          Engage LockIt input lock and keep-awake shield.
            --watch            Transparent Watch mode (GUI/vision agent friendly)
            --blur             Privacy Blur mode (hides screen from passersby)
            --strict           Also block synthetic programmatic input (PID > 0)
            --profile <name>   Apply a configured Lock Profile (e.g. coffee, cafe, overnight, strict)
            --duration <dur>   Auto-escalate to macOS Lock Screen after duration
            --pin-frontmost    Pin current frontmost app for Focus Guard / Spotlight Cutout
            --pin-app <name>   Pin a specific running app by name
            --spotlight        Enable single-window Spotlight Cutout Privacy Shield

      mode <watch|blur> [--json]
          Switch visual shield mode (live while locked, or default when unlocked).

      unlock [--json]
          Trigger Touch ID / Mac password prompt on the Mac.
          (Never bypasses authentication from terminal or agent.)

      log [--limit <N>] [--clear] [--json]
          Show or clear recorded tamper, escalation, and Focus Guard events.

      agents [--json]
          List passive monitored & explicitly pushed AI/coding agents with CPU, RAM, and status.

      agent update --id <id> --name <name> [options] [--json]
          Push live agent progress, state, token usage, and cost to LockIt HUD.
            --status <text>        Current task description (max 120 chars)
            --state <state>        running | thinking | waiting | idle | done | error
            --progress <0..1>      Completion progress (0.0 to 1.0, or 0%..100%)
            --tokens-in <N>        Input tokens (supports 42k / 1.2m shorthand)
            --tokens-out <N>       Output tokens (supports 42k / 1.2m shorthand)
            --cost <USD>           Estimated session cost (e.g. 0.42 or $0.42)
            --pid <N>              Associate with process ID for live CPU/RAM merging
            --ttl <seconds>        Auto-expire after N seconds (default 600)

      agent remove --id <id> [--json]
          Remove an explicitly pushed agent record from the LockIt HUD.

      agent log --id <id> [--name <name>] "<line>" [--json]
          Append a live log line to the agent's Privacy Blur & Remote Dashboard tail.

      history [--limit <N>] [--json]
          Show recent Post-Unlock Lock Session Summaries (duration, battery delta, blocked inputs).

      notify --state <done|blocked|error|info> "<message>" [--agent <name>] [--title <title>] [--json]
          Send an agent completion/attention alert (Dynamic Island banner, chime, macOS & webhook).

      run --name "<name>" [--id <id>] [--lock-mode <watch|blur>] [--profile <name>]
          [--strict] [--duration <dur>] -- <command...>
          Wrap any CLI/agent command: tracks live PID, reports running/done/error + alert on exit,
          and forwards stdout, stderr, signals, and exit code seamlessly.

      profiles [--json]
          List configured Smart Lock Profiles.

      mcp
          Run LockIt as a zero-dependency stdio JSON-RPC 2.0 MCP server for AI coding agents.
          (Read/telemetry/notify/lock tools only — unlock is never exposed via MCP.)

      start
          Launch LockIt.app if it is not already running (or reveal it if already running).

      guide [--json]
          Open the LockIt Welcome & Short Tutorial window.

      help, --help, -h
          Show this help message.

      --version, -v
          Show LockIt CLI version.
    """
    print(text)
}

private func printStatusHuman(_ status: LockStatusSnapshot, fallbackVitals: SystemVitalsSnapshot?) {
    print("State:           \(status.state.rawValue)")
    print("Visual Mode:     \(status.visualMode.displayName) (\(status.visualMode.rawValue))")
    if let profileName = status.activeProfileName {
        let idSuffix = status.activeProfileId.map { " (\($0))" } ?? ""
        print("Profile:         \(profileName)\(idSuffix)")
    }
    print("Strict Lock:     \(status.strictInputLock ? "on (all events blocked)" : "off (agent PID > 0 allowed)")")
    print("Keep-Awake:      \(status.keepAwakeActive ? "active" : "inactive")")
    print("Accessibility:   \(status.accessibilityGranted ? "granted" : "NOT GRANTED")")

    if let pinnedApp = status.pinnedAppName {
        let cutoutTag = status.spotlightCutoutActive ? " • Spotlight Cutout" : ""
        print("Pinned App:      \(pinnedApp)\(cutoutTag)")
    } else if status.spotlightCutoutActive {
        print("Spotlight:       active")
    }
    if status.state != .unlocked {
        print("Pinned Space:    \(status.pinnedSpaceActive ? "on pinned Space" : "away (auto-blur active)")")
    }

    if let lockedSince = status.lockedSince {
        let elapsed = DurationParser.formatClock(Date().timeIntervalSince(lockedSince))
        print("Locked For:      \(elapsed)")
    }
    if let escalateAt = status.escalateAt {
        let remaining = max(0, escalateAt.timeIntervalSinceNow)
        print("OS Lock Timer:   \(DurationParser.formatClock(remaining)) remaining")
    }
    if status.blockedInputCount > 0 || status.spaceSwitchCount > 0 {
        print("Blocked Events:  \(status.blockedInputCount) inputs, \(status.spaceSwitchCount) space switches")
    }

    print("Active Agents:   \(status.activeAgentCount)")

    if let vitals = status.vitals ?? fallbackVitals {
        var batteryParts: [String] = []
        if let pct = vitals.batteryPercent ?? status.batteryPercent {
            let source = ((vitals.isOnACPower ?? status.isOnACPower) == true) ? "AC" : "Battery"
            batteryParts.append("\(pct)% (\(source))")
        }
        if let watts = vitals.formattedWatts {
            batteryParts.append(watts)
        }
        if let eta = vitals.formattedBatteryETA {
            batteryParts.append("\(eta) left")
        }
        if !batteryParts.isEmpty {
            print("Power:           \(batteryParts.joined(separator: " • "))")
        }
        print(String(
            format: "System Vitals:   CPU %.1f%% • RAM %@ • Net %@ • Thermal %@",
            vitals.hostCpuPercent,
            vitals.formattedMemory,
            vitals.formattedNetworkRate,
            vitals.thermalLevel.displayName
        ))
    } else if let pct = status.batteryPercent {
        let source = (status.isOnACPower == true) ? "AC Power" : "Battery"
        print("Battery:         \(pct)% (\(source))")
    }

    print("Tamper Log:      \(status.tamperLogCount) entries")
    print("App PID:         \(status.appPID)")
}

private func printEventsHuman(_ events: [TamperEvent]) {
    if events.isEmpty {
        print("No tamper events recorded.")
        return
    }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withFullDate, .withTime, .withSpaceBetweenDateAndTime]
    for event in events {
        let ts = formatter.string(from: event.timestamp)
        let snapSuffix = event.intruderSnapshotPath != nil ? " [snapshot]" : ""
        print("[\(ts)] \(event.kind.displayName): \(event.detail)\(snapSuffix)")
    }
}

private func printAgentsHuman(_ agents: [AgentActivitySnapshot]) {
    if agents.isEmpty {
        print("No active or pushed agents detected.")
        return
    }

    let header = [
        padRight("NAME", width: 20),
        padRight("SOURCE", width: 8),
        padRight("STATE", width: 12),
        padRight("CPU", width: 8),
        padRight("RAM", width: 9),
        padRight("USAGE", width: 17),
        "STATUS"
    ].joined(separator: "  ")
    print(header)
    print(String(repeating: "-", count: 96))

    for agent in agents {
        let nameLabel = agent.isDrivingGUI ? "\(agent.name) [GUI]" : agent.name
        let cpuText = String(format: "%.1f%%", agent.cpuPercent)
        let ramText: String = {
            if agent.memoryBytes == 0 { return "-" }
            if agent.memoryMB >= 1024 {
                return String(format: "%.1f GB", agent.memoryMB / 1024.0)
            }
            return String(format: "%.0f MB", agent.memoryMB)
        }()

        var usageParts: [String] = []
        if let prog = agent.progress {
            usageParts.append("\(Int((prog * 100.0).rounded()))%")
        }
        if let tok = agent.formattedTokens {
            usageParts.append(tok)
        }
        if let cost = agent.formattedCost {
            usageParts.append(cost)
        }
        let usageText = usageParts.isEmpty ? "-" : usageParts.joined(separator: " ")

        let statusText = agent.statusText ?? (agent.childProcessCount > 0 ? "\(agent.childProcessCount + 1) procs" : "-")

        let row = [
            padRight(nameLabel, width: 20),
            padRight(agent.source.rawValue, width: 8),
            padRight(agent.state.displayName, width: 12),
            padRight(cpuText, width: 8),
            padRight(ramText, width: 9),
            padRight(usageText, width: 17),
            statusText
        ].joined(separator: "  ")
        print(row)
    }
}

private func printProfilesHuman(_ profiles: [LockProfile]) {
    if profiles.isEmpty {
        print("No lock profiles configured.")
        return
    }

    let header = [
        padRight("ID", width: 18),
        padRight("NAME", width: 18),
        padRight("MODE", width: 7),
        padRight("STRICT", width: 7),
        padRight("DURATION", width: 10),
        "PROTECTIONS"
    ].joined(separator: "  ")
    print(header)
    print(String(repeating: "-", count: 92))

    for p in profiles {
        var flags: [String] = []
        if p.autoEscalateOnHeavyTamper { flags.append("tamper-esc") }
        if p.autoEscalateWhenAgentsIdle { flags.append("idle-esc") }
        if p.privacyRedactMode { flags.append("redact") }
        if p.pinSpaceAutoBlur { flags.append("space-blur") }
        if p.focusGuardEnabled { flags.append("focus-guard") }
        if p.spotlightCutoutEnabled { flags.append("spotlight") }
        if p.strictKioskMode { flags.append("kiosk") }
        if p.enableDNDShortcut { flags.append("dnd") }

        let durText = p.durationSeconds.map { DurationParser.formatShort($0) } ?? "indef"
        let row = [
            padRight(p.id, width: 18),
            padRight(p.name, width: 18),
            padRight(p.visualMode.rawValue, width: 7),
            padRight(p.strictInputLock ? "yes" : "no", width: 7),
            padRight(durText, width: 10),
            flags.isEmpty ? "-" : flags.joined(separator: ", ")
        ].joined(separator: "  ")
        print(row)
    }
}

// MARK: - App Launcher

private func launchApp() -> Int32 {
    let candidates = [
        "/Applications/LockIt.app",
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/LockIt.app").path,
        URL(fileURLWithPath: CommandLine.arguments[0])
            .resolvingSymlinksInPath()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .path,
        FileManager.default.currentDirectoryPath + "/build/LockIt.app"
    ]

    let appPath = candidates.first { path in
        path.hasSuffix(".app") && FileManager.default.fileExists(atPath: path)
    }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    if let appPath {
        process.arguments = [appPath]
    } else {
        process.arguments = ["-a", "LockIt"]
    }

    do {
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus == 0 {
            print("Launched LockIt.app.")
            return 0
        } else {
            printStderr("Failed to launch LockIt.app (exit \(process.terminationStatus)).")
            return 1
        }
    } catch {
        printStderr("Failed to launch LockIt.app: \(error.localizedDescription)")
        return 1
    }
}

// MARK: - `lockit agent` Subcommand

private func handleAgentCommand(_ rest: [String], client: IPCClient, jsonOutput: Bool) -> Int32 {
    guard let subcommand = rest.first else {
        printStderr("Usage: lockit agent <update|remove> [options]")
        return 2
    }
    let args = Array(rest.dropFirst())

    switch subcommand {
    case "update", "upsert":
        var id: String? = nil
        var name: String? = nil
        var statusText: String? = nil
        var state: AgentRunState = .running
        var progress: Double? = nil
        var tokensIn: Int? = nil
        var tokensOut: Int? = nil
        var costUSD: Double? = nil
        var pid: Int32? = nil
        var ttlSeconds: Int? = nil

        var idx = 0
        while idx < args.count {
            let arg = args[idx]
            func requireValue(_ flag: String) -> String? {
                guard idx + 1 < args.count else {
                    printStderr("Missing value for \(flag).")
                    return nil
                }
                idx += 1
                return args[idx]
            }

            switch arg {
            case "--id":
                guard let v = requireValue(arg) else { return 2 }
                id = v
            case "--name":
                guard let v = requireValue(arg) else { return 2 }
                name = v
            case "--status":
                guard let v = requireValue(arg) else { return 2 }
                statusText = v
            case "--state":
                guard let v = requireValue(arg) else { return 2 }
                guard let parsed = parseAgentState(v) else {
                    printStderr("Invalid --state '\(v)'. Use: running, thinking, waiting, idle, done, error.")
                    return 2
                }
                state = parsed
            case "--progress":
                guard let v = requireValue(arg) else { return 2 }
                let trimmed = v.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasSuffix("%"), let pct = Double(trimmed.dropLast()) {
                    progress = max(0.0, min(1.0, pct / 100.0))
                } else if let num = Double(trimmed) {
                    progress = num > 1.0 && num <= 100.0 ? (num / 100.0) : max(0.0, min(1.0, num))
                } else {
                    printStderr("Invalid --progress '\(v)'. Provide a value in 0.0..1.0 or 0%..100%.")
                    return 2
                }
            case "--tokens-in":
                guard let v = requireValue(arg) else { return 2 }
                guard let n = parseTokenCount(v) else {
                    printStderr("Invalid --tokens-in '\(v)'.")
                    return 2
                }
                tokensIn = n
            case "--tokens-out":
                guard let v = requireValue(arg) else { return 2 }
                guard let n = parseTokenCount(v) else {
                    printStderr("Invalid --tokens-out '\(v)'.")
                    return 2
                }
                tokensOut = n
            case "--tokens":
                guard let v = requireValue(arg) else { return 2 }
                guard let n = parseTokenCount(v) else {
                    printStderr("Invalid --tokens '\(v)'.")
                    return 2
                }
                if tokensOut == nil {
                    tokensOut = n
                } else {
                    tokensIn = n
                }
            case "--cost":
                guard let v = requireValue(arg) else { return 2 }
                guard let c = parseCostUSD(v) else {
                    printStderr("Invalid --cost '\(v)'.")
                    return 2
                }
                costUSD = c
            case "--pid":
                guard let v = requireValue(arg) else { return 2 }
                guard let p = Int32(v), p > 0 else {
                    printStderr("Invalid --pid '\(v)'.")
                    return 2
                }
                pid = p
            case "--ttl":
                guard let v = requireValue(arg) else { return 2 }
                if let sec = Int(v), sec > 0 {
                    ttlSeconds = sec
                } else if let parsed = try? DurationParser.parseSeconds(v) {
                    ttlSeconds = parsed
                } else {
                    printStderr("Invalid --ttl '\(v)'.")
                    return 2
                }
            case "--json":
                break
            default:
                printStderr("Unknown option for 'agent update': \(arg)")
                return 2
            }
            idx += 1
        }

        guard let resolvedName = name?.trimmingCharacters(in: .whitespacesAndNewlines), !resolvedName.isEmpty else {
            printStderr("Missing required option --name for 'lockit agent update'.")
            return 2
        }
        let resolvedID = id?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? id!
            : slugifyID(resolvedName)

        let payload = AgentPushPayload(
            id: resolvedID,
            name: resolvedName,
            statusText: statusText,
            state: state,
            progress: progress,
            tokensIn: tokensIn,
            tokensOut: tokensOut,
            costUSD: costUSD,
            pid: pid,
            ttlSeconds: ttlSeconds
        ).sanitized()

        do {
            let response = try client.send(.agentUpsert(payload))
            if jsonOutput {
                printJSON(response)
            } else if response.ok {
                print(response.message)
            } else {
                printStderr(response.message)
            }
            return response.ok ? 0 : 1
        } catch {
            printStderr(error.localizedDescription)
            return 1
        }

    case "remove", "rm", "clear", "delete":
        var id: String? = nil
        var idx = 0
        while idx < args.count {
            let arg = args[idx]
            switch arg {
            case "--id":
                guard idx + 1 < args.count else {
                    printStderr("Missing value for --id.")
                    return 2
                }
                idx += 1
                id = args[idx]
            case "--json":
                break
            default:
                if !arg.hasPrefix("--") && id == nil {
                    id = arg
                } else {
                    printStderr("Unknown option for 'agent remove': \(arg)")
                    return 2
                }
            }
            idx += 1
        }

        guard let targetID = id?.trimmingCharacters(in: .whitespacesAndNewlines), !targetID.isEmpty else {
            printStderr("Usage: lockit agent remove --id <id> [--json]")
            return 2
        }

        do {
            let response = try client.send(.agentRemove(id: targetID))
            if jsonOutput {
                printJSON(response)
            } else if response.ok {
                print(response.message)
            } else {
                printStderr(response.message)
            }
            return response.ok ? 0 : 1
        } catch {
            printStderr(error.localizedDescription)
            return 1
        }

    case "log":
        var id: String? = nil
        var name: String? = nil
        var lineParts: [String] = []
        var idx = 0
        while idx < args.count {
            let arg = args[idx]
            switch arg {
            case "--id":
                guard idx + 1 < args.count else {
                    printStderr("Missing value for --id.")
                    return 2
                }
                idx += 1
                id = args[idx]
            case "--name":
                guard idx + 1 < args.count else {
                    printStderr("Missing value for --name.")
                    return 2
                }
                idx += 1
                name = args[idx]
            case "--json":
                break
            default:
                if arg.hasPrefix("--") {
                    printStderr("Unknown option for 'agent log': \(arg)")
                    return 2
                }
                lineParts.append(arg)
            }
            idx += 1
        }

        let targetID = id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let targetName = (name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? name! : targetID
        let rawLine = lineParts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetID.isEmpty, !rawLine.isEmpty else {
            printStderr("Usage: lockit agent log --id <id> [--name <name>] \"<line>\" [--json]")
            return 2
        }

        do {
            let response = try client.send(.agentAppendLog(id: targetID, name: targetName, lines: [rawLine]))
            if jsonOutput {
                printJSON(response)
            } else if response.ok {
                print(response.message)
            } else {
                printStderr(response.message)
            }
            return response.ok ? 0 : 1
        } catch {
            printStderr(error.localizedDescription)
            return 1
        }

    default:
        printStderr("Unknown 'agent' subcommand '\(subcommand)'. Use 'update', 'log', or 'remove'.")
        return 2
    }
}

// MARK: - `lockit notify` Subcommand

private func handleNotifyCommand(_ rest: [String], client: IPCClient, jsonOutput: Bool) -> Int32 {
    var kind: AlertKind = .info
    var agentName: String? = nil
    var title: String? = nil
    var messageParts: [String] = []

    var idx = 0
    while idx < rest.count {
        let arg = rest[idx]
        switch arg {
        case "--state", "--kind":
            guard idx + 1 < rest.count else {
                printStderr("Missing value for \(arg).")
                return 2
            }
            idx += 1
            guard let parsed = parseAlertKind(rest[idx]) else {
                printStderr("Invalid \(arg) '\(rest[idx])'. Use: done, blocked, error, info.")
                return 2
            }
            kind = parsed
        case "--done":
            kind = .done
        case "--blocked":
            kind = .blocked
        case "--error":
            kind = .error
        case "--info":
            kind = .info
        case "--agent", "--name":
            guard idx + 1 < rest.count else {
                printStderr("Missing value for \(arg).")
                return 2
            }
            idx += 1
            agentName = rest[idx]
        case "--title":
            guard idx + 1 < rest.count else {
                printStderr("Missing value for \(arg).")
                return 2
            }
            idx += 1
            title = rest[idx]
        case "--message", "-m":
            guard idx + 1 < rest.count else {
                printStderr("Missing value for \(arg).")
                return 2
            }
            idx += 1
            messageParts.append(rest[idx])
        case "--json":
            break
        default:
            if arg.hasPrefix("--") {
                printStderr("Unknown option for 'notify': \(arg)")
                return 2
            }
            messageParts.append(arg)
        }
        idx += 1
    }

    let message = messageParts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    let resolvedMessage = message.isEmpty ? kind.displayTitle : message
    let payload = AlertNotificationPayload(
        agentName: agentName,
        kind: kind,
        title: title,
        message: resolvedMessage
    )

    do {
        let response = try client.send(.notify(payload))
        if jsonOutput {
            printJSON(response)
        } else if response.ok {
            print(response.message)
        } else {
            printStderr(response.message)
        }
        return response.ok ? 0 : 1
    } catch {
        printStderr(error.localizedDescription)
        return 1
    }
}

// MARK: - `lockit run` Wrapper Command

private func handleRunCommand(_ rest: [String], client: IPCClient) -> Int32 {
    var name: String? = nil
    var customID: String? = nil
    var lockMode: VisualMode? = nil
    var profile: String? = nil
    var strict: Bool? = nil
    var durationSeconds: Int? = nil
    var commandArgs: [String] = []

    var idx = 0
    while idx < rest.count {
        let arg = rest[idx]
        if arg == "--" {
            commandArgs = Array(rest[(idx + 1)...])
            break
        }
        switch arg {
        case "--name":
            guard idx + 1 < rest.count else {
                printStderr("Missing value for --name.")
                return 2
            }
            idx += 1
            name = rest[idx]
        case "--id":
            guard idx + 1 < rest.count else {
                printStderr("Missing value for --id.")
                return 2
            }
            idx += 1
            customID = rest[idx]
        case "--lock-mode":
            guard idx + 1 < rest.count else {
                printStderr("Missing value for --lock-mode (watch|blur).")
                return 2
            }
            idx += 1
            guard let m = VisualMode(rawValue: rest[idx].lowercased()) else {
                printStderr("Invalid --lock-mode '\(rest[idx])'. Use 'watch' or 'blur'.")
                return 2
            }
            lockMode = m
        case "--profile":
            guard idx + 1 < rest.count else {
                printStderr("Missing value for --profile.")
                return 2
            }
            idx += 1
            profile = rest[idx]
        case "--strict":
            strict = true
        case "--duration", "-d":
            guard idx + 1 < rest.count else {
                printStderr("Missing value for \(arg).")
                return 2
            }
            idx += 1
            do {
                durationSeconds = try DurationParser.parseSeconds(rest[idx])
            } catch {
                printStderr(error.localizedDescription)
                return 2
            }
        default:
            printStderr("Unknown option before '--' in 'lockit run': \(arg)")
            printStderr("Usage: lockit run --name \"<name>\" [--lock-mode watch|blur] -- <command...>")
            return 2
        }
        idx += 1
    }

    guard let executable = commandArgs.first, !executable.isEmpty else {
        printStderr("Missing command after '--'. Example: lockit run --name \"Swift Tests\" -- swift test")
        return 2
    }

    let resolvedName = (name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
        ? name!.trimmingCharacters(in: .whitespacesAndNewlines)
        : URL(fileURLWithPath: executable).lastPathComponent
    let commandSummary = String(commandArgs.joined(separator: " ").prefix(100))

    // Optionally engage LockIt before spawning wrapped command
    if lockMode != nil || profile != nil || strict != nil || durationSeconds != nil {
        do {
            let lockResp = try client.send(
                .lock(
                    mode: lockMode,
                    strict: strict,
                    durationSeconds: durationSeconds,
                    profile: profile
                )
            )
            if !lockResp.ok {
                printStderr("[lockit run] Warning: could not engage lock: \(lockResp.message)")
            }
        } catch {
            printStderr("[lockit run] Warning: LockIt.app not reachable for auto-lock (\(error.localizedDescription))")
        }
    }

    let process = Process()
    if executable.contains("/") {
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = Array(commandArgs.dropFirst())
    } else {
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = commandArgs
    }
    process.standardInput = FileHandle.standardInput

    let stdoutPipe = Pipe()
    let stderrPipe = Pipe()
    process.standardOutput = stdoutPipe
    process.standardError = stderrPipe

    let logBufferLock = OSAllocatedUnfairLock<[String]>(initialState: [])
    let appendPipeChunk: @Sendable (Data, FileHandle) -> Void = { data, dest in
        guard !data.isEmpty else { return }
        dest.write(data)
        if let str = String(data: data, encoding: .utf8) {
            let newLines = str.components(separatedBy: .newlines).compactMap { raw -> String? in
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
            if !newLines.isEmpty {
                logBufferLock.withLock { buf in
                    buf.append(contentsOf: newLines)
                    if buf.count > 12 {
                        buf = Array(buf.suffix(12))
                    }
                }
            }
        }
    }

    stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
        let data = handle.availableData
        if data.isEmpty {
            handle.readabilityHandler = nil
            return
        }
        appendPipeChunk(data, FileHandle.standardOutput)
    }
    stderrPipe.fileHandleForReading.readabilityHandler = { handle in
        let data = handle.availableData
        if data.isEmpty {
            handle.readabilityHandler = nil
            return
        }
        appendPipeChunk(data, FileHandle.standardError)
    }

    do {
        try process.run()
    } catch {
        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil
        printStderr("[lockit run] Failed to start '\(executable)': \(error.localizedDescription)")
        return 127
    }

    let childPID = process.processIdentifier
    let agentID = customID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        ? customID!
        : "\(slugifyID(resolvedName))-\(childPID)"

    // Forward SIGINT / SIGTERM cleanly to child process
    let childPIDLock = OSAllocatedUnfairLock<pid_t>(initialState: childPID)
    Darwin.signal(SIGINT, SIG_IGN)
    Darwin.signal(SIGTERM, SIG_IGN)
    let sigQueue = DispatchQueue(label: "com.fahri.LockIt.cli.signals")
    let sigIntSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: sigQueue)
    let sigTermSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: sigQueue)
    sigIntSource.setEventHandler {
        let pid = childPIDLock.withLock { $0 }
        if pid > 0 { _ = Darwin.kill(pid, SIGINT) }
    }
    sigTermSource.setEventHandler {
        let pid = childPIDLock.withLock { $0 }
        if pid > 0 { _ = Darwin.kill(pid, SIGTERM) }
    }
    sigIntSource.resume()
    sigTermSource.resume()

    let startTime = Date()
    let sendRunningUpdate: @Sendable () -> Void = {
        let payload = AgentPushPayload(
            id: agentID,
            name: resolvedName,
            statusText: "Running: \(commandSummary)",
            state: .running,
            pid: childPID,
            ttlSeconds: 3600
        ).sanitized()
        _ = try? client.send(.agentUpsert(payload))
    }

    // Initial push + periodic heartbeat & throttled live log tail flush (1.5s)
    sendRunningUpdate()
    let heartbeatQueue = DispatchQueue(label: "com.fahri.LockIt.cli.heartbeat", qos: .utility)
    let heartbeat = DispatchSource.makeTimerSource(queue: heartbeatQueue)
    heartbeat.schedule(deadline: .now() + 60.0, repeating: 60.0)
    heartbeat.setEventHandler {
        sendRunningUpdate()
    }
    heartbeat.resume()

    let logFlusher = DispatchSource.makeTimerSource(queue: heartbeatQueue)
    logFlusher.schedule(deadline: .now() + 1.5, repeating: 1.5)
    logFlusher.setEventHandler {
        let pending = logBufferLock.withLock { buf -> [String] in
            let copy = buf
            buf.removeAll()
            return copy
        }
        if !pending.isEmpty {
            _ = try? client.send(.agentAppendLog(id: agentID, name: resolvedName, lines: Array(pending.suffix(6))))
        }
    }
    logFlusher.resume()

    process.waitUntilExit()

    stdoutPipe.fileHandleForReading.readabilityHandler = nil
    stderrPipe.fileHandleForReading.readabilityHandler = nil
    let remainingOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
    if !remainingOut.isEmpty { appendPipeChunk(remainingOut, FileHandle.standardOutput) }
    let remainingErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
    if !remainingErr.isEmpty { appendPipeChunk(remainingErr, FileHandle.standardError) }

    logFlusher.cancel()
    let finalLogs = logBufferLock.withLock { buf -> [String] in
        let copy = buf
        buf.removeAll()
        return copy
    }
    if !finalLogs.isEmpty {
        _ = try? client.send(.agentAppendLog(id: agentID, name: resolvedName, lines: Array(finalLogs.suffix(6))))
    }

    heartbeat.cancel()
    childPIDLock.withLock { $0 = 0 }
    sigIntSource.cancel()
    sigTermSource.cancel()

    let exitCode = process.terminationStatus
    let elapsed = DurationParser.formatClock(Date().timeIntervalSince(startTime))
    let succeeded = (exitCode == 0 && process.terminationReason == .exit)
    let finalState: AgentRunState = succeeded ? .done : .error
    let finalAlertKind: AlertKind = succeeded ? .done : .error
    let finalDetail = succeeded
        ? "Completed in \(elapsed): \(commandSummary)"
        : "Exited with code \(exitCode) after \(elapsed): \(commandSummary)"

    let finalPayload = AgentPushPayload(
        id: agentID,
        name: resolvedName,
        statusText: finalDetail,
        state: finalState,
        progress: succeeded ? 1.0 : nil,
        pid: childPID,
        ttlSeconds: 600
    ).sanitized()
    _ = try? client.send(.agentUpsert(finalPayload))

    let alert = AlertNotificationPayload(
        agentName: resolvedName,
        kind: finalAlertKind,
        title: succeeded ? "\(resolvedName) Done" : "\(resolvedName) Failed",
        message: finalDetail
    )
    _ = try? client.send(.notify(alert))

    return exitCode
}

// MARK: - Zero-Dependency Stdio MCP Server (`lockit mcp`)

private enum MCPServer {
    private static let protocolVersion = "2024-11-05"

    static func run(client: IPCClient) -> Int32 {
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            guard let data = trimmed.data(using: .utf8),
                  let rawObj = try? JSONSerialization.jsonObject(with: data),
                  let req = rawObj as? [String: Any] else {
                writeJSONLine(errorResponse(id: NSNull(), code: -32700, message: "Parse error: invalid JSON"))
                continue
            }

            let id = req["id"]
            guard let method = req["method"] as? String else {
                if let id {
                    writeJSONLine(errorResponse(id: id, code: -32600, message: "Invalid Request: missing method"))
                }
                continue
            }

            // Notifications (no `id`) must never receive a JSON-RPC response.
            if id == nil || method.hasPrefix("notifications/") {
                continue
            }
            let reqID = id!
            let params = req["params"] as? [String: Any] ?? [:]

            switch method {
            case "initialize":
                let requestedVersion = (params["protocolVersion"] as? String) ?? protocolVersion
                let result: [String: Any] = [
                    "protocolVersion": requestedVersion,
                    "capabilities": [
                        "tools": [:] as [String: Any]
                    ],
                    "serverInfo": [
                        "name": "lockit-mcp",
                        "version": LockItVersion.current
                    ]
                ]
                writeJSONLine(successResponse(id: reqID, result: result))

            case "ping":
                writeJSONLine(successResponse(id: reqID, result: [:] as [String: Any]))

            case "tools/list":
                writeJSONLine(successResponse(id: reqID, result: ["tools": toolDefinitions()]))

            case "tools/call":
                guard let toolName = params["name"] as? String else {
                    writeJSONLine(errorResponse(id: reqID, code: -32602, message: "Missing tool name"))
                    continue
                }
                let args = params["arguments"] as? [String: Any] ?? [:]
                let toolResult = executeTool(name: toolName, arguments: args, client: client)
                writeJSONLine(successResponse(id: reqID, result: toolResult))

            default:
                writeJSONLine(errorResponse(id: reqID, code: -32601, message: "Method not found: \(method)"))
            }
        }
        return 0
    }

    private static func toolDefinitions() -> [[String: Any]] {
        [
            [
                "name": "lockit_status",
                "description": "Read LockIt lock state, active profile, pinned app/Space, battery/wattage/thermal vitals, and active agent count.",
                "inputSchema": [
                    "type": "object",
                    "properties": [:] as [String: Any],
                    "additionalProperties": false
                ]
            ],
            [
                "name": "lockit_agents",
                "description": "List monitored passive and explicitly reported AI/coding agents with live CPU%, memory, progress, token counts, and status.",
                "inputSchema": [
                    "type": "object",
                    "properties": [:] as [String: Any],
                    "additionalProperties": false
                ]
            ],
            [
                "name": "lockit_report_agent",
                "description": "Report or remove live AI agent status, task progress, token usage, and estimated cost to the LockIt HUD. Read/status telemetry only.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "id": ["type": "string", "description": "Stable agent session identifier"],
                        "name": ["type": "string", "description": "Display name (e.g. Claude Code, Antigravity, Codex)"],
                        "status": ["type": "string", "description": "Short task status text (max 120 chars)"],
                        "state": [
                            "type": "string",
                            "enum": ["running", "thinking", "waiting", "idle", "done", "error"],
                            "description": "Current agent run state"
                        ],
                        "progress": ["type": "number", "minimum": 0, "maximum": 1, "description": "Optional completion fraction (0.0 to 1.0)"],
                        "tokens_in": ["type": "integer", "minimum": 0, "description": "Optional input token count"],
                        "tokens_out": ["type": "integer", "minimum": 0, "description": "Optional output token count"],
                        "cost_usd": ["type": "number", "minimum": 0, "description": "Optional estimated USD cost"],
                        "pid": ["type": "integer", "minimum": 1, "description": "Optional process ID for passive CPU/RAM merging"],
                        "ttl_seconds": ["type": "integer", "minimum": 10, "maximum": 86400, "description": "TTL before auto-expiry (default 600)"],
                        "remove": ["type": "boolean", "description": "If true, remove the agent record with this id"]
                    ],
                    "required": ["id"],
                    "additionalProperties": false
                ]
            ],
            [
                "name": "lockit_notify",
                "description": "Send a user alert (Dynamic Island banner, optional chime, macOS notification, and configured webhook) when an agent finishes, needs input, or hits an error.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "kind": [
                            "type": "string",
                            "enum": ["done", "blocked", "error", "info"],
                            "description": "Alert severity/kind"
                        ],
                        "message": ["type": "string", "description": "Short alert message (max 240 chars)"],
                        "agent": ["type": "string", "description": "Optional agent display name"],
                        "title": ["type": "string", "description": "Optional custom alert title"]
                    ],
                    "required": ["kind", "message"],
                    "additionalProperties": false
                ]
            ],
            [
                "name": "lockit_lock",
                "description": "Engage LockIt input lock and keep-awake shield. Note: unlocking is NEVER exposed via MCP and always requires physical Touch ID / Mac password.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "mode": ["type": "string", "enum": ["watch", "blur"], "description": "Visual shield mode"],
                        "profile": ["type": "string", "description": "Optional lock profile ID or name (e.g. coffee-break, public-cafe, overnight-agent, strict-cli)"],
                        "strict": ["type": "boolean", "description": "Also block synthetic programmatic input"],
                        "duration": ["type": "string", "description": "Auto OS-lock timer (e.g. 30m, 1h, 2h30m)"],
                        "pin_frontmost": ["type": "boolean", "description": "Pin current frontmost app for Focus Guard / Spotlight"],
                        "pin_app": ["type": "string", "description": "Pin a named running application"],
                        "spotlight_cutout": ["type": "boolean", "description": "Enable Spotlight Cutout Privacy Shield around pinned window"]
                    ],
                    "additionalProperties": false
                ]
            ]
        ]
    }

    private static func executeTool(name: String, arguments: [String: Any], client: IPCClient) -> [String: Any] {
        switch name {
        case "lockit_status":
            return sendIPC(client: client, request: .status)

        case "lockit_agents":
            return sendIPC(client: client, request: .listAgents)

        case "lockit_report_agent":
            guard let id = (arguments["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else {
                return mcpToolResult(text: "Missing required argument 'id'.", isError: true)
            }
            if (arguments["remove"] as? Bool) == true {
                return sendIPC(client: client, request: .agentRemove(id: id))
            }
            let agentName = (arguments["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedName = (agentName?.isEmpty == false) ? agentName! : id
            let stateRaw = (arguments["state"] as? String) ?? "running"
            let state = parseAgentState(stateRaw) ?? .running
            let statusText = arguments["status"] as? String
            let progress = asDouble(arguments["progress"])
            let tokensIn = asInt(arguments["tokens_in"])
            let tokensOut = asInt(arguments["tokens_out"])
            let costUSD = asDouble(arguments["cost_usd"])
            let pid = asInt(arguments["pid"]).map { Int32($0) }
            let ttl = asInt(arguments["ttl_seconds"])

            let payload = AgentPushPayload(
                id: id,
                name: resolvedName,
                statusText: statusText,
                state: state,
                progress: progress,
                tokensIn: tokensIn,
                tokensOut: tokensOut,
                costUSD: costUSD,
                pid: pid,
                ttlSeconds: ttl
            ).sanitized()
            return sendIPC(client: client, request: .agentUpsert(payload))

        case "lockit_notify":
            guard let kindRaw = arguments["kind"] as? String, let kind = parseAlertKind(kindRaw) else {
                return mcpToolResult(text: "Invalid or missing 'kind' (use done, blocked, error, or info).", isError: true)
            }
            guard let message = (arguments["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !message.isEmpty else {
                return mcpToolResult(text: "Missing required argument 'message'.", isError: true)
            }
            let payload = AlertNotificationPayload(
                agentName: arguments["agent"] as? String,
                kind: kind,
                title: arguments["title"] as? String,
                message: message
            )
            return sendIPC(client: client, request: .notify(payload))

        case "lockit_lock":
            let mode = (arguments["mode"] as? String).flatMap { VisualMode(rawValue: $0.lowercased()) }
            let profile = arguments["profile"] as? String
            let strict = arguments["strict"] as? Bool
            let pinFrontmost = arguments["pin_frontmost"] as? Bool
            let pinAppName = arguments["pin_app"] as? String
            let spotlightCutout = arguments["spotlight_cutout"] as? Bool
            var durationSeconds: Int? = nil
            if let durStr = arguments["duration"] as? String, !durStr.isEmpty {
                do {
                    durationSeconds = try DurationParser.parseSeconds(durStr)
                } catch {
                    return mcpToolResult(text: error.localizedDescription, isError: true)
                }
            }
            return sendIPC(
                client: client,
                request: .lock(
                    mode: mode,
                    strict: strict,
                    durationSeconds: durationSeconds,
                    profile: profile,
                    pinFrontmost: pinFrontmost,
                    pinAppName: pinAppName,
                    spotlightCutout: spotlightCutout
                )
            )

        default:
            return mcpToolResult(text: "Unknown tool '\(name)'. (Note: unlock is intentionally not exposed over MCP.)", isError: true)
        }
    }

    private static func sendIPC(client: IPCClient, request: IPCRequest) -> [String: Any] {
        do {
            let response = try client.send(request)
            return mcpToolResult(text: encodeJSONString(response, pretty: false), isError: !response.ok)
        } catch {
            return mcpToolResult(text: error.localizedDescription, isError: true)
        }
    }

    private static func mcpToolResult(text: String, isError: Bool) -> [String: Any] {
        [
            "content": [
                [
                    "type": "text",
                    "text": text
                ]
            ],
            "isError": isError
        ]
    }

    private static func successResponse(id: Any, result: Any) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": id,
            "result": result
        ]
    }

    private static func errorResponse(id: Any, code: Int, message: String) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": id,
            "error": [
                "code": code,
                "message": message
            ]
        ]
    }

    private static func writeJSONLine(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]),
              let line = String(data: data, encoding: .utf8) else {
            return
        }
        print(line)
        fflush(stdout)
    }

    private static func asInt(_ raw: Any?) -> Int? {
        if let v = raw as? Int { return v }
        if let v = raw as? NSNumber { return v.intValue }
        if let s = raw as? String { return parseTokenCount(s) }
        return nil
    }

    private static func asDouble(_ raw: Any?) -> Double? {
        if let v = raw as? Double { return v }
        if let v = raw as? NSNumber { return v.doubleValue }
        if let s = raw as? String { return Double(s) }
        return nil
    }
}

// MARK: - Main CLI Dispatch

private func runCLI() -> Int32 {
    let args = Array(CommandLine.arguments.dropFirst())
    guard let command = args.first else {
        printUsage()
        return 0
    }

    let rest = Array(args.dropFirst())
    let jsonOutput = rest.contains("--json")
    let client = IPCClient(socketPath: AppPaths.socketPath)

    switch command {
    case "help", "--help", "-h":
        printUsage()
        return 0

    case "--version", "-v", "version":
        print("lockit \(LockItVersion.current)")
        return 0

    case "start":
        return launchApp()

    case "guide", "tutorial":
        do {
            let response = try client.send(.presentApp(showOnboarding: true))
            if jsonOutput {
                printJSON(response)
            } else {
                print(response.message)
            }
            return response.ok ? 0 : 1
        } catch {
            printStderr(error.localizedDescription)
            return 1
        }

    case "mcp":
        return MCPServer.run(client: client)

    case "status":
        do {
            let response = try client.send(.status)
            if jsonOutput {
                if let status = response.status {
                    printJSON(status)
                } else {
                    printJSON(response)
                }
            } else if let status = response.status {
                printStatusHuman(status, fallbackVitals: response.vitals)
            } else {
                print(response.message)
            }
            return response.ok ? 0 : 1
        } catch {
            printStderr(error.localizedDescription)
            return 1
        }

    case "lock":
        var mode: VisualMode? = nil
        var strict: Bool? = nil
        var durationSeconds: Int? = nil
        var profile: String? = nil
        var pinFrontmost: Bool? = nil
        var pinAppName: String? = nil
        var spotlightCutout: Bool? = nil

        var idx = 0
        while idx < rest.count {
            let arg = rest[idx]
            switch arg {
            case "--watch":
                mode = .watch
            case "--blur":
                mode = .blur
            case "--strict":
                strict = true
            case "--no-strict":
                strict = false
            case "--profile":
                guard idx + 1 < rest.count else {
                    printStderr("Missing value for --profile. Example: --profile cafe")
                    return 2
                }
                idx += 1
                profile = rest[idx]
            case "--duration", "-d":
                guard idx + 1 < rest.count else {
                    printStderr("Missing value for \(arg). Example: --duration 1h")
                    return 2
                }
                idx += 1
                do {
                    durationSeconds = try DurationParser.parseSeconds(rest[idx])
                } catch {
                    printStderr(error.localizedDescription)
                    return 2
                }
            case "--pin-frontmost":
                pinFrontmost = true
            case "--pin-app":
                guard idx + 1 < rest.count else {
                    printStderr("Missing value for --pin-app. Example: --pin-app \"Google Chrome\"")
                    return 2
                }
                idx += 1
                pinAppName = rest[idx]
            case "--spotlight":
                spotlightCutout = true
            case "--json":
                break
            default:
                printStderr("Unknown option for 'lock': \(arg)")
                return 2
            }
            idx += 1
        }

        do {
            let response = try client.send(
                .lock(
                    mode: mode,
                    strict: strict,
                    durationSeconds: durationSeconds,
                    profile: profile,
                    pinFrontmost: pinFrontmost,
                    pinAppName: pinAppName,
                    spotlightCutout: spotlightCutout
                )
            )
            if jsonOutput {
                printJSON(response)
            } else if response.ok {
                print(response.message)
            } else {
                printStderr(response.message)
            }
            return response.ok ? 0 : 1
        } catch {
            printStderr(error.localizedDescription)
            return 1
        }

    case "mode":
        let positional = rest.filter { !$0.hasPrefix("--") }
        guard let rawMode = positional.first, let visualMode = VisualMode(rawValue: rawMode.lowercased()) else {
            printStderr("Usage: lockit mode <watch|blur> [--json]")
            return 2
        }
        do {
            let response = try client.send(.setMode(visualMode))
            if jsonOutput {
                printJSON(response)
            } else if response.ok {
                print(response.message)
            } else {
                printStderr(response.message)
            }
            return response.ok ? 0 : 1
        } catch {
            printStderr(error.localizedDescription)
            return 1
        }

    case "unlock":
        do {
            let response = try client.send(.triggerUnlock)
            if jsonOutput {
                printJSON(response)
            } else if response.ok {
                print(response.message)
            } else {
                printStderr(response.message)
            }
            return response.ok ? 0 : 1
        } catch {
            printStderr(error.localizedDescription)
            return 1
        }

    case "log":
        var limit = 25
        var clear = false
        var idx = 0
        while idx < rest.count {
            let arg = rest[idx]
            switch arg {
            case "--clear":
                clear = true
            case "--limit", "-n":
                guard idx + 1 < rest.count, let parsed = Int(rest[idx + 1]), parsed > 0 else {
                    printStderr("Invalid value for \(arg). Provide a positive integer.")
                    return 2
                }
                idx += 1
                limit = parsed
            case "--json":
                break
            default:
                printStderr("Unknown option for 'log': \(arg)")
                return 2
            }
            idx += 1
        }

        do {
            let response = try client.send(clear ? .clearLog : .getLog(limit: limit))
            if jsonOutput {
                printJSON(response)
            } else if clear {
                print(response.message)
            } else {
                printEventsHuman(response.events ?? [])
            }
            return response.ok ? 0 : 1
        } catch {
            printStderr(error.localizedDescription)
            return 1
        }

    case "agents":
        do {
            let response = try client.send(.listAgents)
            if jsonOutput {
                if let agents = response.agents {
                    printJSON(agents)
                } else {
                    printJSON(response)
                }
            } else if response.ok {
                printAgentsHuman(response.agents ?? [])
            } else {
                printStderr(response.message)
            }
            return response.ok ? 0 : 1
        } catch {
            printStderr(error.localizedDescription)
            return 1
        }

    case "agent":
        return handleAgentCommand(rest, client: client, jsonOutput: jsonOutput)

    case "notify":
        return handleNotifyCommand(rest, client: client, jsonOutput: jsonOutput)

    case "run":
        return handleRunCommand(rest, client: client)

    case "history":
        var limit = 10
        var idx = 0
        while idx < rest.count {
            let arg = rest[idx]
            switch arg {
            case "--limit", "-n":
                guard idx + 1 < rest.count, let parsed = Int(rest[idx + 1]), parsed > 0 else {
                    printStderr("Invalid value for \(arg). Provide a positive integer.")
                    return 2
                }
                idx += 1
                limit = parsed
            case "--json":
                break
            default:
                printStderr("Unknown option for 'history': \(arg)")
                return 2
            }
            idx += 1
        }
        do {
            let response = try client.send(.getSessionHistory(limit: limit))
            if jsonOutput {
                if let sessions = response.sessions {
                    printJSON(sessions)
                } else {
                    printJSON(response)
                }
            } else {
                let sessions = response.sessions ?? []
                if sessions.isEmpty {
                    print("No lock session history recorded yet.")
                } else {
                    let df = DateFormatter()
                    df.dateFormat = "yyyy-MM-dd HH:mm"
                    for s in sessions {
                        let bat = s.batteryDeltaText.map { " · Bat \($0)" } ?? ""
                        let prof = s.profileName.map { " [\($0)]" } ?? ""
                        print("\(df.string(from: s.startedAt))  \(s.formattedDuration)  \(s.visualMode.shortName)\(prof)\(bat) · \(s.blockedInputCount) blocked · \(s.endedReason.displayLabel)")
                    }
                }
            }
            return response.ok ? 0 : 1
        } catch {
            printStderr(error.localizedDescription)
            return 1
        }

    case "profiles":
        do {
            let response = try client.send(.listProfiles)
            if jsonOutput {
                if let profiles = response.profiles {
                    printJSON(profiles)
                } else {
                    printJSON(response)
                }
            } else if response.ok {
                printProfilesHuman(response.profiles ?? [])
            } else {
                printStderr(response.message)
            }
            return response.ok ? 0 : 1
        } catch {
            printStderr(error.localizedDescription)
            return 1
        }

    default:
        printStderr("Unknown command '\(command)'. Run 'lockit --help' for usage.")
        return 2
    }
}

exit(runCLI())
