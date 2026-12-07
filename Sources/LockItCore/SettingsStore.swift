import Foundation

public final class SettingsStore {
    public private(set) var settings: LockSettings
    private let fileURL: URL

    private let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return enc
    }()

    private let decoder = JSONDecoder()

    public init(fileURL: URL = AppPaths.settingsURL) {
        self.fileURL = fileURL
        self.settings = LockSettings()
        load()
    }

    public func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? decoder.decode(LockSettings.self, from: data) else {
            settings = LockSettings()
            return
        }
        settings = decoded
    }

    public func save(_ newSettings: LockSettings) {
        settings = newSettings
        do {
            let fm = FileManager.default
            let dir = fileURL.deletingLastPathComponent()
            if !fm.fileExists(atPath: dir.path) {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            } else {
                try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            }
            let data = try encoder.encode(newSettings)
            try data.write(to: fileURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            // Non-fatal: keep updated settings in memory even if disk write fails.
        }
    }

    public func update(_ transform: (inout LockSettings) -> Void) {
        var copy = settings
        transform(&copy)
        save(copy)
    }
}
