import Foundation
import AppKit
import UserNotifications
import LockItCore

@MainActor
final class AlertDispatcher {
    var onSendTelegramAlert: ((AlertNotificationPayload) -> Void)?

    private static var isRunningInAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
            && Bundle.main.bundleIdentifier != nil
    }

    func requestNotificationPermissionIfNeeded() {
        guard Self.isRunningInAppBundle else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func dispatch(_ alert: AlertNotificationPayload, settings: LockSettings) {
        if settings.playCompletionSound {
            playSound(for: alert.kind)
        }

        if settings.sendLocalNotifications && Self.isRunningInAppBundle {
            sendLocalNotification(alert)
        }

        if settings.webhookEnabled {
            let capturedAlert = alert
            Task.detached(priority: .utility) {
                _ = await Self.postWebhook(alert: capturedAlert)
            }
        }

        if settings.telegramBotEnabled {
            onSendTelegramAlert?(alert)
        }
    }

    func testWebhook() async -> String {
        guard let urlString = KeychainHelper.loadWebhookURL(), !urlString.isEmpty else {
            return "No webhook URL saved in Keychain."
        }
        guard let url = URL(string: urlString), let scheme = url.scheme?.lowercased(),
              scheme == "https" || (scheme == "http" && Self.isLoopbackHost(url.host)) else {
            return "Webhook URL must use https:// (or http://localhost for local testing)."
        }

        let testAlert = AlertNotificationPayload(
            agentName: "LockIt",
            kind: .info,
            title: "LockIt Test Alert",
            message: "Webhook connection verified from LockIt v\(LockItVersion.current)."
        )

        let result = await Self.postWebhook(alert: testAlert, overrideURL: url)
        switch result {
        case .success(let statusCode):
            return "Webhook succeeded (HTTP \(statusCode))."
        case .failure(let error):
            return "Webhook failed: \(error.localizedDescription)"
        }
    }

    // MARK: - Local Audio & macOS Notifications

    private func playSound(for kind: AlertKind) {
        let name: NSSound.Name
        switch kind {
        case .done: name = NSSound.Name("Glass")
        case .blocked: name = NSSound.Name("Ping")
        case .error: name = NSSound.Name("Basso")
        case .info: name = NSSound.Name("Pop")
        }
        if let sound = NSSound(named: name) {
            sound.play()
        } else {
            NSSound.beep()
        }
    }

    private func sendLocalNotification(_ alert: AlertNotificationPayload) {
        guard Self.isRunningInAppBundle else { return }
        let content = UNMutableNotificationContent()
        let baseTitle = alert.title ?? alert.kind.displayTitle
        if let agentName = alert.agentName, !agentName.isEmpty {
            content.title = "\(agentName) — \(baseTitle)"
        } else {
            content.title = "LockIt — \(baseTitle)"
        }
        content.body = alert.message.isEmpty ? baseTitle : alert.message
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "lockit-alert-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    // MARK: - Outbound HTTPS Webhook (ntfy / Slack / Discord / Generic JSON)

    private nonisolated static func isLoopbackHost(_ host: String?) -> Bool {
        guard let lower = host?.lowercased() else { return false }
        return lower == "localhost" || lower == "127.0.0.1" || lower == "::1"
    }

    private nonisolated static func postWebhook(
        alert: AlertNotificationPayload,
        overrideURL: URL? = nil
    ) async -> Result<Int, Error> {
        let targetURL: URL
        if let overrideURL {
            targetURL = overrideURL
        } else {
            guard let raw = KeychainHelper.loadWebhookURL(),
                  let parsed = URL(string: raw),
                  let scheme = parsed.scheme?.lowercased(),
                  scheme == "https" || (scheme == "http" && isLoopbackHost(parsed.host)) else {
                return .failure(NSError(
                    domain: "com.fahri.LockIt.webhook",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Invalid or missing HTTPS webhook URL."]
                ))
            }
            targetURL = parsed
        }

        let host = targetURL.host?.lowercased() ?? ""
        let path = targetURL.path.lowercased()
        let resolvedTitle: String = {
            let base = alert.title ?? alert.kind.displayTitle
            if let agent = alert.agentName, !agent.isEmpty {
                return "\(agent): \(base)"
            }
            return "LockIt: \(base)"
        }()
        let resolvedBody = alert.message.isEmpty ? resolvedTitle : alert.message

        var request = URLRequest(url: targetURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 10.0

        do {
            if host == "ntfy.sh" || host.hasSuffix(".ntfy.sh") {
                request.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
                request.setValue(resolvedTitle, forHTTPHeaderField: "Title")
                request.setValue(ntfyPriority(for: alert.kind), forHTTPHeaderField: "Priority")
                request.setValue(ntfyTags(for: alert.kind), forHTTPHeaderField: "Tags")
                request.httpBody = resolvedBody.data(using: .utf8)
            } else if host.contains("hooks.slack.com") || host.contains("hooks.slack-gov.com") {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                let payload = ["text": "*\(resolvedTitle)*\n\(resolvedBody)"]
                request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            } else if (host.contains("discord.com") || host.contains("discordapp.com")) && path.contains("/api/webhooks") {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                let payload = ["content": "**\(resolvedTitle)**\n\(resolvedBody)"]
                request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            } else if host == "api.telegram.org" && path.contains("sendmessage") {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                let payload = ["text": "\(resolvedTitle)\n\(resolvedBody)"]
                request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            } else {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                let formatter = ISO8601DateFormatter()
                var payload: [String: Any] = [
                    "source": "lockit",
                    "version": LockItVersion.current,
                    "kind": alert.kind.rawValue,
                    "title": resolvedTitle,
                    "message": resolvedBody,
                    "timestamp": formatter.string(from: alert.timestamp)
                ]
                if let agent = alert.agentName, !agent.isEmpty {
                    payload["agent"] = agent
                }
                request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            }

            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 10.0
            config.timeoutIntervalForResource = 15.0
            let session = URLSession(configuration: config)
            defer { session.finishTasksAndInvalidate() }

            let (_, response) = try await session.data(for: request)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            if (200...299).contains(statusCode) {
                return .success(statusCode)
            }
            return .failure(NSError(
                domain: "com.fahri.LockIt.webhook",
                code: statusCode,
                userInfo: [NSLocalizedDescriptionKey: "HTTP \(statusCode)"]
            ))
        } catch {
            return .failure(error)
        }
    }

    private nonisolated static func ntfyPriority(for kind: AlertKind) -> String {
        switch kind {
        case .done: return "default"
        case .blocked: return "high"
        case .error: return "urgent"
        case .info: return "low"
        }
    }

    private nonisolated static func ntfyTags(for kind: AlertKind) -> String {
        switch kind {
        case .done: return "white_check_mark"
        case .blocked: return "warning"
        case .error: return "rotating_light"
        case .info: return "robot"
        }
    }
}
