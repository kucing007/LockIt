import Foundation
import os

final class FocusDNDManager: Sendable {
    private static let shortcutsBinary = "/usr/bin/shortcuts"

    /// Runs an Apple Shortcut asynchronously off `@MainActor` with a strict timeout.
    /// Supports either a single shortcut name (receiving `"on"` or `"off"` on stdin)
    /// or a pipe-separated pair `"Lock Focus On|Lock Focus Off"`.
    @discardableResult
    func setFocusEnabled(_ enabled: Bool, shortcutName: String?, timeoutSeconds: TimeInterval = 5.0) async -> Bool {
        guard let raw = shortcutName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return false
        }

        let targetName: String
        let inputText: String
        if raw.contains("|") {
            let parts = raw.split(separator: "|", maxSplits: 1).map {
                String($0).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            targetName = enabled ? (parts.first ?? "") : (parts.count > 1 ? parts[1] : "")
            inputText = enabled ? "on" : "off"
        } else {
            targetName = raw
            inputText = enabled ? "on" : "off"
        }

        guard !targetName.isEmpty else { return false }
        return await runShortcut(named: targetName, inputText: inputText, timeoutSeconds: timeoutSeconds)
    }

    @discardableResult
    func runShortcut(named name: String, inputText: String? = nil, timeoutSeconds: TimeInterval = 5.0) async -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              FileManager.default.isExecutableFile(atPath: Self.shortcutsBinary) else {
            return false
        }

        let clampedTimeout = max(1.0, timeoutSeconds)

        return await Task.detached(priority: .utility) {
            await withCheckedContinuation { continuation in
                let finished = OSAllocatedUnfairLock(initialState: false)
                let resumeOnce: @Sendable (Bool) -> Void = { ok in
                    let shouldResume = finished.withLock { already -> Bool in
                        if already { return false }
                        already = true
                        return true
                    }
                    if shouldResume {
                        continuation.resume(returning: ok)
                    }
                }

                let process = Process()
                process.executableURL = URL(fileURLWithPath: Self.shortcutsBinary)
                process.arguments = ["run", trimmed]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice

                let stdinPipe: Pipe?
                if inputText != nil {
                    let pipe = Pipe()
                    process.standardInput = pipe
                    stdinPipe = pipe
                } else {
                    process.standardInput = FileHandle.nullDevice
                    stdinPipe = nil
                }

                let timeoutTask = Task.detached(priority: .utility) {
                    try? await Task.sleep(nanoseconds: UInt64(clampedTimeout * 1_000_000_000))
                    if !Task.isCancelled {
                        if process.isRunning {
                            process.terminate()
                        }
                        resumeOnce(false)
                    }
                }

                process.terminationHandler = { proc in
                    timeoutTask.cancel()
                    resumeOnce(proc.terminationStatus == 0)
                }

                do {
                    try process.run()
                    if let stdinPipe, let inputText, let data = inputText.data(using: .utf8) {
                        stdinPipe.fileHandleForWriting.write(data)
                        try? stdinPipe.fileHandleForWriting.close()
                    }
                } catch {
                    timeoutTask.cancel()
                    if let stdinPipe {
                        try? stdinPipe.fileHandleForWriting.close()
                    }
                    resumeOnce(false)
                }
            }
        }.value
    }
}
