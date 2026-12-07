import Foundation
import Network
import Darwin
import os
import LockItCore

/// Feature 2A: Zero-dependency Local / Tailscale Web Dashboard & Token-Auth REST API.
/// Strictly read-only + safe remote protective actions (`lock_watch`, `lock_blur`, `switch_blur`, `escalate_os_lock`).
/// NEVER exposes unlock — unlocking always requires physical Touch ID / Apple Watch / Mac password.
@MainActor
final class RemoteControlServer {
    struct SnapshotProviderPayload: Codable, Sendable {
        let status: LockStatusSnapshot
        let vitals: SystemVitalsSnapshot?
        let agents: [AgentActivitySnapshot]
        let recentLogs: [String]
        let tamperEvents: [TamperEvent]
    }

    enum RemoteAction: String, Sendable {
        case lockWatch = "lock_watch"
        case lockBlur = "lock_blur"
        case switchBlur = "switch_blur"
        case escalateOSLock = "escalate_os_lock"
    }

    private struct RuntimeBox: @unchecked Sendable {
        var listener: NWListener?
        var token: String = ""
        var port: UInt16 = 47832
        var bindAll: Bool = false
    }

    private let queue = DispatchQueue(label: "com.fahri.LockIt.remote.web", qos: .utility)
    private let box = OSAllocatedUnfairLock(initialState: RuntimeBox())

    private(set) var isRunning: Bool = false
    private(set) var lastError: String? = nil

    var onFetchSnapshot: (@MainActor () -> SnapshotProviderPayload)?
    var onPerformAction: (@MainActor (RemoteAction) -> (ok: Bool, message: String))?

    nonisolated deinit {
        stopInternal()
    }

    func start(port: Int, bindAllInterfaces: Bool, token: String) {
        stop()
        let clampedPort = UInt16(max(1024, min(65535, port)))
        guard let nwPort = NWEndpoint.Port(rawValue: clampedPort) else {
            lastError = "Invalid port \(port)."
            return
        }

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        if !bindAllInterfaces {
            params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)
        }

        do {
            let listener = try NWListener(using: params, on: bindAllInterfaces ? nwPort : .any)
            box.withLockUnchecked { state in
                state.listener = listener
                state.token = token
                state.port = clampedPort
                state.bindAll = bindAllInterfaces
            }

            listener.stateUpdateHandler = { [weak self] newState in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch newState {
                    case .ready:
                        self.isRunning = true
                        self.lastError = nil
                    case .failed(let err):
                        self.isRunning = false
                        self.lastError = err.localizedDescription
                    case .cancelled:
                        self.isRunning = false
                    default:
                        break
                    }
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }

            listener.start(queue: queue)
            isRunning = true
            lastError = nil
        } catch {
            isRunning = false
            lastError = error.localizedDescription
        }
    }

    func updateToken(_ token: String) {
        box.withLockUnchecked { $0.token = token }
    }

    func stop() {
        stopInternal()
        isRunning = false
    }

    private nonisolated func stopInternal() {
        let listener = box.withLockUnchecked { state -> NWListener? in
            let l = state.listener
            state.listener = nil
            return l
        }
        listener?.cancel()
    }

    /// Discovers ready-to-use local, Tailscale (`100.64.0.0/10`), and LAN IPv4 addresses for phone access.
    static func suggestedURLs(port: Int, bindAllInterfaces: Bool, token: String) -> [(label: String, url: String)] {
        var results: [(String, String)] = []
        let query = "?token=\(token)"
        if bindAllInterfaces {
            let addrs = discoverLocalIPv4Addresses()
            for item in addrs {
                results.append((item.label, "http://\(item.ip):\(port)/\(query)"))
            }
        }
        results.append(("Localhost", "http://127.0.0.1:\(port)/\(query)"))
        return results
    }

    private static func discoverLocalIPv4Addresses() -> [(label: String, ip: String)] {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        var tailscale: [(String, String)] = []
        var lan: [(String, String)] = []
        var seen = Set<String>()

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            defer { ptr = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0,
                  let sa = current.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else {
                continue
            }
            let name = String(cString: current.pointee.ifa_name)
            var addr = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil else { continue }
            let ip = buf.withUnsafeBufferPointer { b -> String in
                guard let base = b.baseAddress else { return "" }
                return String(cString: base)
            }
            guard !ip.isEmpty, !seen.contains(ip) else { continue }
            seen.insert(ip)

            // Tailscale CGNAT range 100.64.0.0/10 (100.64.x.x - 100.127.x.x)
            let octets = ip.split(separator: ".").compactMap { Int($0) }
            if octets.count == 4 && octets[0] == 100 && (64...127).contains(octets[1]) {
                tailscale.append(("Tailscale", ip))
            } else if name.hasPrefix("en") {
                lan.append(("LAN (\(name))", ip))
            }
        }
        return tailscale + lan
    }

    // MARK: - HTTP Connection Handling

    private nonisolated func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, error in
            guard let self, let data, !data.isEmpty, error == nil else {
                connection.cancel()
                return
            }
            self.processRawHTTPRequest(data: data, connection: connection)
        }
    }

    private nonisolated func processRawHTTPRequest(data: Data, connection: NWConnection) {
        guard let raw = String(data: data, encoding: .utf8) else {
            sendHTTP(connection: connection, status: "400 Bad Request", contentType: "text/plain", body: Data("Bad Request".utf8))
            return
        }

        let sections = raw.components(separatedBy: "\r\n\r\n")
        let headerPart = sections.first ?? ""
        let bodyPart = sections.count > 1 ? sections.dropFirst().joined(separator: "\r\n\r\n") : ""

        let headerLines = headerPart.components(separatedBy: "\r\n")
        guard let requestLine = headerLines.first else {
            sendHTTP(connection: connection, status: "400 Bad Request", contentType: "text/plain", body: Data("Bad Request".utf8))
            return
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            sendHTTP(connection: connection, status: "400 Bad Request", contentType: "text/plain", body: Data("Bad Request".utf8))
            return
        }

        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        let comps = URLComponents(string: "http://localhost" + rawTarget)
        let path = comps?.path ?? "/"
        let queryToken = comps?.queryItems?.first(where: { $0.name == "token" })?.value

        var headers: [String: String] = [:]
        for line in headerLines.dropFirst() {
            if let idx = line.firstIndex(of: ":") {
                let key = line[..<idx].trimmingCharacters(in: .whitespaces).lowercased()
                let val = line[line.index(after: idx)...].trimmingCharacters(in: .whitespaces)
                headers[key] = val
            }
        }

        let expectedToken = box.withLockUnchecked { $0.token }
        let authHeader = headers["authorization"] ?? ""
        let bearerToken: String? = authHeader.lowercased().hasPrefix("bearer ")
            ? String(authHeader.dropFirst(7)).trimmingCharacters(in: .whitespaces)
            : nil
        let suppliedToken = bearerToken ?? queryToken ?? ""

        guard !expectedToken.isEmpty, Self.constantTimeEquals(suppliedToken, expectedToken) else {
            let unauthBody = #"{"ok":false,"error":"Unauthorized. Provide valid Bearer token or ?token= parameter."}"#
            sendHTTP(connection: connection, status: "401 Unauthorized", contentType: "application/json", body: Data(unauthBody.utf8))
            return
        }

        if method == "GET" && (path == "/" || path == "/index.html") {
            let html = Self.renderDashboardHTML(token: expectedToken)
            sendHTTP(connection: connection, status: "200 OK", contentType: "text/html; charset=utf-8", body: Data(html.utf8))
            return
        }

        if method == "GET" && path == "/api/status" {
            Task { @MainActor [weak self] in
                guard let self, let payload = self.onFetchSnapshot?() else {
                    self?.sendHTTP(
                        connection: connection,
                        status: "503 Service Unavailable",
                        contentType: "application/json",
                        body: Data(#"{"ok":false,"error":"Coordinator unavailable"}"#.utf8)
                    )
                    return
                }
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                let jsonData = (try? encoder.encode(payload)) ?? Data("{}".utf8)
                self.sendHTTP(connection: connection, status: "200 OK", contentType: "application/json", body: jsonData)
            }
            return
        }

        if method == "POST" && path == "/api/action" {
            struct ActionBody: Decodable { let action: String }
            guard let bodyData = bodyPart.data(using: .utf8),
                  let parsed = try? JSONDecoder().decode(ActionBody.self, from: bodyData),
                  let action = RemoteAction(rawValue: parsed.action) else {
                let err = #"{"ok":false,"message":"Unsupported action. Allowed: lock_watch, lock_blur, switch_blur, escalate_os_lock (unlock is never allowed remotely)."}"#
                sendHTTP(connection: connection, status: "400 Bad Request", contentType: "application/json", body: Data(err.utf8))
                return
            }

            Task { @MainActor [weak self] in
                guard let self, let res = self.onPerformAction?(action) else {
                    self?.sendHTTP(
                        connection: connection,
                        status: "503 Service Unavailable",
                        contentType: "application/json",
                        body: Data(#"{"ok":false,"message":"Coordinator unavailable"}"#.utf8)
                    )
                    return
                }
                let reply: [String: Any] = ["ok": res.ok, "message": res.message]
                let data = (try? JSONSerialization.data(withJSONObject: reply)) ?? Data("{}".utf8)
                self.sendHTTP(connection: connection, status: res.ok ? "200 OK" : "409 Conflict", contentType: "application/json", body: data)
            }
            return
        }

        sendHTTP(connection: connection, status: "404 Not Found", contentType: "application/json", body: Data(#"{"ok":false,"error":"Not found"}"#.utf8))
    }

    private nonisolated func sendHTTP(
        connection: NWConnection,
        status: String,
        contentType: String,
        body: Data
    ) {
        let header = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Cache-Control: no-store",
            "X-Content-Type-Options: nosniff",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")
        var responseData = Data(header.utf8)
        responseData.append(body)

        connection.send(content: responseData, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private nonisolated static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let lhs = Array(a.utf8)
        let rhs = Array(b.utf8)
        guard lhs.count == rhs.count, !lhs.isEmpty else { return false }
        var diff: UInt8 = 0
        for i in 0..<lhs.count {
            diff |= lhs[i] ^ rhs[i]
        }
        return diff == 0
    }

    // MARK: - Responsive Obsidian-Glass Mobile Web Dashboard

    private nonisolated static func renderDashboardHTML(token: String) -> String {
        let escapedToken = token.replacingOccurrences(of: "\"", with: "")
        return """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover" />
        <title>LockIt Remote Monitor</title>
        <style>
          :root { --bg:#070a12; --card:#101626; --border:rgba(255,255,255,.10); --cyan:#22d3ee; --indigo:#6366f1; --orange:#fb923c; --red:#f87171; --mint:#34d399; --text:#f1f5f9; --muted:#94a3b8; }
          * { box-sizing:border-box; }
          body { margin:0; font-family:-apple-system,BlinkMacSystemFont,"SF Pro Text",system-ui,sans-serif; background:radial-gradient(circle at top,#111a32 0%,var(--bg) 58%); color:var(--text); min-height:100vh; padding:18px 14px 36px; }
          .wrap { max-width:560px; margin:0 auto; display:flex; flex-direction:column; gap:12px; }
          .card { background:rgba(16,22,38,.88); border:1px solid var(--border); border-radius:16px; padding:14px 16px; backdrop-filter:blur(16px); }
          .row { display:flex; align-items:center; justify-content:space-between; gap:10px; }
          .title { font-size:18px; font-weight:700; letter-spacing:-.02em; }
          .sub { font-size:12px; color:var(--muted); }
          .pill { font:700 11px/1 ui-monospace,SFMono-Regular,Menlo,monospace; padding:5px 10px; border-radius:999px; background:rgba(34,211,238,.16); color:var(--cyan); border:1px solid rgba(34,211,238,.35); }
          .pill.idle { background:rgba(148,163,184,.16); color:var(--muted); border-color:rgba(148,163,184,.3); }
          .pill.warn { background:rgba(251,146,60,.16); color:var(--orange); border-color:rgba(251,146,60,.35); }
          .grid { display:grid; grid-template-columns:repeat(3,1fr); gap:8px; margin-top:10px; }
          .stat { background:rgba(255,255,255,.04); border:1px solid rgba(255,255,255,.07); border-radius:12px; padding:10px; }
          .stat .k { font:600 10px/1.2 ui-monospace,monospace; color:var(--muted); text-transform:uppercase; }
          .stat .v { font:700 15px/1.3 ui-monospace,monospace; margin-top:4px; }
          .btns { display:grid; grid-template-columns:1fr 1fr; gap:8px; margin-top:8px; }
          button { appearance:none; border:1px solid var(--border); border-radius:12px; padding:11px 12px; font-size:13px; font-weight:600; color:var(--text); background:rgba(255,255,255,.06); cursor:pointer; }
          button.primary { background:rgba(99,102,241,.86); border-color:rgba(255,255,255,.22); }
          button.cyan { background:rgba(34,211,238,.20); border-color:rgba(34,211,238,.45); color:#cffafe; }
          button.danger { background:rgba(248,113,113,.20); border-color:rgba(248,113,113,.45); color:#fecaca; grid-column:1 / -1; }
          .agent { padding:9px 10px; border-radius:10px; background:rgba(255,255,255,.04); border:1px solid rgba(255,255,255,.07); margin-top:7px; }
          .mono { font-family:ui-monospace,SFMono-Regular,Menlo,monospace; }
          .logs { margin-top:8px; background:#050811; border:1px solid rgba(255,255,255,.09); border-radius:10px; padding:10px; font:11px/1.5 ui-monospace,monospace; color:#cbd5e1; white-space:pre-wrap; word-break:break-word; }
          #toast { font-size:12px; color:var(--mint); min-height:16px; }
        </style>
        </head>
        <body>
        <div class="wrap">
          <div class="card">
            <div class="row">
              <div><div class="title">LockIt Remote</div><div class="sub" id="sub">Connecting…</div></div>
              <div class="pill idle" id="statePill">IDLE</div>
            </div>
            <div class="grid">
              <div class="stat"><div class="k">CPU / RAM</div><div class="v" id="cpuRam">--</div></div>
              <div class="stat"><div class="k">Battery</div><div class="v" id="bat">--</div></div>
              <div class="stat"><div class="k">Tamper / Thermal</div><div class="v" id="tamper">--</div></div>
            </div>
          </div>

          <div class="card">
            <div class="row"><div style="font-weight:700;font-size:13px;">Safe Remote Controls</div><div class="sub">Unlock is Mac Touch ID only</div></div>
            <div class="btns">
              <button class="primary" onclick="act('lock_watch')">Lock • Watch</button>
              <button class="cyan" onclick="act('lock_blur')">Lock / Upgrade • Blur</button>
              <button class="danger" onclick="act('escalate_os_lock')">Escalate to macOS Lock Screen</button>
            </div>
            <div id="toast" style="margin-top:8px;"></div>
          </div>

          <div class="card">
            <div class="row"><div style="font-weight:700;font-size:13px;">Detected Agents</div><div class="sub mono" id="agentCount">0</div></div>
            <div id="agents"></div>
            <div id="logWrap" style="display:none;margin-top:10px;">
              <div class="sub" style="margin-bottom:4px;">Live Agent Log Tail</div>
              <div class="logs" id="logs"></div>
            </div>
          </div>
        </div>
        <script>
        const TOKEN = "\(escapedToken)";
        const H = { "Authorization": "Bearer " + TOKEN, "Content-Type": "application/json" };
        async function refresh() {
          try {
            const r = await fetch("/api/status", { headers: H });
            const d = await r.json();
            const s = d.status || {};
            const v = d.vitals || {};
            const pill = document.getElementById("statePill");
            pill.textContent = (s.state || "idle").toUpperCase();
            pill.className = "pill " + (s.state === "locked" ? "" : (s.state === "authenticating" ? "warn" : "idle"));
            document.getElementById("sub").textContent = (s.visualMode || "watch").toUpperCase() + (s.activeProfileName ? " · " + s.activeProfileName : "") + (s.keepAwakeActive ? " · Awake" : "");
            const ram = v.memoryTotalBytes ? ((v.memoryUsedBytes/1073741824).toFixed(1) + "/" + (v.memoryTotalBytes/1073741824).toFixed(0) + "G") : "--";
            document.getElementById("cpuRam").textContent = (v.hostCpuPercent != null ? Math.round(v.hostCpuPercent) + "% " : "") + ram;
            document.getElementById("bat").textContent = (s.batteryPercent != null ? s.batteryPercent + "%" : "--") + (s.isOnACPower ? " ⚡" : "");
            document.getElementById("tamper").textContent = (s.blockedInputCount || 0) + " · " + (v.thermalLevel || "ok");
            const agents = d.agents || [];
            document.getElementById("agentCount").textContent = agents.length + " detected";
            const box = document.getElementById("agents");
            box.innerHTML = agents.length ? agents.slice(0,8).map(a => `<div class="agent"><div class="row"><b>${esc(a.name)}</b><span class="mono sub">${Math.round(a.cpuPercent||0)}% · ${esc(a.state)}</span></div>${a.statusText ? `<div class="sub" style="margin-top:3px;">${esc(a.statusText)}</div>` : ""}</div>`).join("") : `<div class="sub" style="margin-top:8px;">No active agents detected.</div>`;
            const logs = d.recentLogs || [];
            const lw = document.getElementById("logWrap");
            if (logs.length) { lw.style.display = "block"; document.getElementById("logs").textContent = logs.join("\\n"); } else { lw.style.display = "none"; }
          } catch (e) { document.getElementById("sub").textContent = "Disconnected"; }
        }
        async function act(action) {
          const t = document.getElementById("toast");
          t.textContent = "Sending…";
          try {
            const r = await fetch("/api/action", { method:"POST", headers:H, body:JSON.stringify({action}) });
            const d = await r.json();
            t.style.color = d.ok ? "var(--mint)" : "var(--orange)";
            t.textContent = d.message || (d.ok ? "Done" : "Failed");
            refresh();
          } catch (e) { t.style.color = "var(--red)"; t.textContent = "Request failed"; }
        }
        function esc(s){ return String(s||"").replace(/[&<>"]/g, c => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;"}[c])); }
        refresh();
        setInterval(refresh, 2500);
        </script>
        </body>
        </html>
        """
    }
}
