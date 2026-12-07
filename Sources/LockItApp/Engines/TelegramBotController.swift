import Foundation
import LockItCore

/// Feature 2B: Zero-dependency Telegram Bot Controller (long-polling + outbound alerts).
/// Authorizes ONLY the explicitly configured Chat ID from Keychain.
/// NEVER unlocks the Mac remotely — supports `/status`, `/agents`, `/watch`, `/blur`, `/escalate`, `/help`.
@MainActor
final class TelegramBotController {
    var onHandleCommand: (@MainActor (_ command: String) -> String)?

    private var pollTask: Task<Void, Never>?
    private var lastUpdateID: Int64 = 0
    private(set) var isRunning: Bool = false

    deinit {
        pollTask?.cancel()
    }

    func startIfConfigured() {
        stop()
        guard let token = KeychainHelper.loadTelegramBotToken(),
              let allowedChatID = KeychainHelper.loadTelegramChatID(),
              !token.isEmpty, !allowedChatID.isEmpty else {
            return
        }

        isRunning = true
        pollTask = Task.detached(priority: .utility) { [weak self] in
            var offset: Int64 = 0
            while !Task.isCancelled {
                let updates = await Self.fetchUpdates(token: token, offset: offset)
                for upd in updates {
                    offset = max(offset, upd.updateID + 1)
                    guard upd.chatID == allowedChatID else { continue }
                    let cmd = upd.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard cmd.hasPrefix("/") else { continue }

                    let reply: String? = await MainActor.run { [weak self] in
                        self?.onHandleCommand?(cmd)
                    }
                    if let reply, !reply.isEmpty {
                        _ = await Self.sendMessage(token: token, chatID: allowedChatID, text: reply)
                    }
                }
                if updates.isEmpty {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        isRunning = false
    }

    func sendAlert(_ alert: AlertNotificationPayload) {
        guard let token = KeychainHelper.loadTelegramBotToken(),
              let chatID = KeychainHelper.loadTelegramChatID(),
              !token.isEmpty, !chatID.isEmpty else {
            return
        }
        let prefix: String
        switch alert.kind {
        case .done: prefix = "✅"
        case .blocked: prefix = "⚠️"
        case .error: prefix = "🚨"
        case .info: prefix = "ℹ️"
        }
        let header = alert.agentName.map { "\($0) — \(alert.title ?? alert.kind.displayTitle)" }
            ?? (alert.title ?? alert.kind.displayTitle)
        let text = "\(prefix) LockIt: \(header)\n\(alert.message)"

        Task.detached(priority: .utility) {
            _ = await Self.sendMessage(token: token, chatID: chatID, text: text)
        }
    }

    func testConnection() async -> String {
        guard let token = KeychainHelper.loadTelegramBotToken(), !token.isEmpty else {
            return "No Telegram Bot Token saved in Keychain."
        }
        guard let chatID = KeychainHelper.loadTelegramChatID(), !chatID.isEmpty else {
            return "No Telegram Chat ID saved in Keychain."
        }
        let ok = await Self.sendMessage(
            token: token,
            chatID: chatID,
            text: "🔒 LockIt v\(LockItVersion.current) connected!\nCommands: /status /agents /watch /blur /escalate /help"
        )
        return ok
            ? "Telegram test message sent successfully."
            : "Telegram test failed — verify Bot Token, Chat ID, and internet connection."
    }

    // MARK: - Bot API Calls

    private struct TelegramUpdate: Sendable {
        let updateID: Int64
        let chatID: String
        let text: String
    }

    private nonisolated static func fetchUpdates(token: String, offset: Int64) async -> [TelegramUpdate] {
        guard let url = URL(string: "https://api.telegram.org/bot\(token)/getUpdates?timeout=25&offset=\(offset)") else {
            return []
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 32
        config.timeoutIntervalForResource = 35
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        do {
            let (data, response) = try await session.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                return []
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let ok = json["ok"] as? Bool, ok,
                  let results = json["result"] as? [[String: Any]] else {
                return []
            }
            var parsed: [TelegramUpdate] = []
            for item in results {
                guard let updateID = (item["update_id"] as? NSNumber)?.int64Value,
                      let msg = item["message"] as? [String: Any],
                      let chat = msg["chat"] as? [String: Any],
                      let chatIDNum = chat["id"] as? NSNumber,
                      let text = msg["text"] as? String else {
                    continue
                }
                parsed.append(TelegramUpdate(updateID: updateID, chatID: chatIDNum.stringValue, text: text))
            }
            return parsed
        } catch {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            return []
        }
    }

    private nonisolated static func sendMessage(token: String, chatID: String, text: String) async -> Bool {
        guard let url = URL(string: "https://api.telegram.org/bot\(token)/sendMessage") else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 12

        let payload: [String: Any] = [
            "chat_id": chatID,
            "text": String(text.prefix(3500))
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return false }
        req.httpBody = body

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        do {
            let (_, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            return (200...299).contains(code)
        } catch {
            return false
        }
    }
}
