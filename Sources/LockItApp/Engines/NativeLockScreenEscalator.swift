import Foundation
import Darwin

enum NativeLockScreenEscalator {
    enum EscalationOutcome: Sendable, Equatable {
        case triggeredNativeLockScreen
        case triggeredDisplaySleepFallback
        case failed
    }

    /// `SACLockScreenImmediate` has a `void` C signature on Apple Silicon / macOS.
    private typealias LockScreenVoidFn = @convention(c) () -> Void

    @discardableResult
    static func lockScreenNow() -> Bool {
        lockScreenWithOutcome() != .failed
    }

    @discardableResult
    static func lockScreenWithOutcome() -> EscalationOutcome {
        let path = "/System/Library/PrivateFrameworks/login.framework/Versions/Current/login"
        if let handle = dlopen(path, RTLD_NOW) {
            defer { dlclose(handle) }
            if let sym = dlsym(handle, "SACLockScreenImmediate") {
                let fn = unsafeBitCast(sym, to: LockScreenVoidFn.self)
                fn()
                return .triggeredNativeLockScreen
            }
        }

        // Fallback: sleep display via pmset (respects macOS lock-on-display-sleep setting).
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["displaysleepnow"]
        do {
            try process.run()
            return .triggeredDisplaySleepFallback
        } catch {
            return .failed
        }
    }
}
