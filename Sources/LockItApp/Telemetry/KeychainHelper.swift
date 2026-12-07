import Foundation
import Security

enum KeychainHelper {
    static let webhookService = "com.fahri.LockIt.webhook"
    static let webhookAccount = "default"

    static let remoteTokenService = "com.fahri.LockIt.remote.token"
    static let remoteTokenAccount = "bearer"

    static let telegramTokenService = "com.fahri.LockIt.telegram.token"
    static let telegramTokenAccount = "bot"

    static let telegramChatIDService = "com.fahri.LockIt.telegram.chatid"
    static let telegramChatIDAccount = "allowed"

    // MARK: - Generic Secret Storage

    @discardableResult
    static func saveSecret(service: String, account: String, label: String, value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return deleteSecret(service: service, account: account)
        }
        guard let data = trimmed.data(using: .utf8) else { return false }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributesToUpdate: [String: Any] = [kSecValueData as String: data]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        if updateStatus != errSecItemNotFound {
            _ = SecItemDelete(query as CFDictionary)
        }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        addQuery[kSecAttrLabel as String] = label
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }

    static func loadSecret(service: String, account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let raw = String(data: data, encoding: .utf8) else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    @discardableResult
    static func deleteSecret(service: String, account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    // MARK: - Webhook URL

    @discardableResult
    static func saveWebhookURL(_ urlString: String) -> Bool {
        saveSecret(service: webhookService, account: webhookAccount, label: "LockIt Webhook URL", value: urlString)
    }

    static func loadWebhookURL() -> String? {
        loadSecret(service: webhookService, account: webhookAccount)
    }

    @discardableResult
    static func deleteWebhookURL() -> Bool {
        deleteSecret(service: webhookService, account: webhookAccount)
    }

    static func maskedWebhookDisplay(_ rawURL: String? = nil) -> String {
        guard let raw = (rawURL ?? loadWebhookURL())?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return ""
        }
        guard let components = URLComponents(string: raw),
              let scheme = components.scheme,
              let host = components.host, !host.isEmpty else {
            return "Configured (masked)"
        }
        let portSuffix = components.port.map { ":\($0)" } ?? ""
        let pathSuffix = (components.path.isEmpty || components.path == "/") ? "" : "/••••"
        return "\(scheme)://\(host)\(portSuffix)\(pathSuffix)"
    }

    // MARK: - Remote Web Bearer Token (256-bit random)

    static func generateRandomHexToken(byteCount: Int = 24) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        if status == errSecSuccess {
            return bytes.map { String(format: "%02x", $0) }.joined()
        }
        return UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    static func loadOrCreateRemoteWebToken() -> String {
        if let existing = loadSecret(service: remoteTokenService, account: remoteTokenAccount),
           existing.count >= 24 {
            return existing
        }
        let fresh = generateRandomHexToken(byteCount: 24)
        _ = saveSecret(service: remoteTokenService, account: remoteTokenAccount, label: "LockIt Remote Web Token", value: fresh)
        return fresh
    }

    static func regenerateRemoteWebToken() -> String {
        let fresh = generateRandomHexToken(byteCount: 24)
        _ = saveSecret(service: remoteTokenService, account: remoteTokenAccount, label: "LockIt Remote Web Token", value: fresh)
        return fresh
    }

    static func maskedToken(_ token: String?) -> String {
        guard let token, token.count >= 8 else { return "" }
        return "\(token.prefix(4))••••••••\(token.suffix(4))"
    }

    // MARK: - Telegram Bot Credentials

    @discardableResult
    static func saveTelegramBotToken(_ token: String) -> Bool {
        saveSecret(service: telegramTokenService, account: telegramTokenAccount, label: "LockIt Telegram Bot Token", value: token)
    }

    static func loadTelegramBotToken() -> String? {
        loadSecret(service: telegramTokenService, account: telegramTokenAccount)
    }

    @discardableResult
    static func saveTelegramChatID(_ chatID: String) -> Bool {
        saveSecret(service: telegramChatIDService, account: telegramChatIDAccount, label: "LockIt Telegram Allowed Chat ID", value: chatID)
    }

    static func loadTelegramChatID() -> String? {
        loadSecret(service: telegramChatIDService, account: telegramChatIDAccount)
    }

    @discardableResult
    static func clearTelegramCredentials() -> Bool {
        let a = deleteSecret(service: telegramTokenService, account: telegramTokenAccount)
        let b = deleteSecret(service: telegramChatIDService, account: telegramChatIDAccount)
        return a && b
    }
}
