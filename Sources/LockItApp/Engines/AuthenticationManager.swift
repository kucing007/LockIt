import Foundation
import LocalAuthentication

enum AuthResult: Sendable, Equatable {
    case success
    case cancelled
    case failed(String)
}

@MainActor
final class AuthenticationManager {
    private var activeContext: LAContext?

    func biometrySummary() -> String {
        let context = LAContext()
        var error: NSError?

        let watchReady: Bool
        if #available(macOS 15.0, *) {
            var watchErr: NSError?
            watchReady = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithCompanion, error: &watchErr)
        } else {
            watchReady = false
        }

        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            let bioLabel: String
            switch context.biometryType {
            case .touchID:
                bioLabel = "Touch ID"
            case .opticID:
                bioLabel = "Optic ID"
            case .faceID:
                bioLabel = "Face ID"
            default:
                bioLabel = "Biometrics"
            }
            return watchReady ? "\(bioLabel) + Apple Watch Ready" : "\(bioLabel) Ready"
        }
        if watchReady {
            return "Apple Watch + Mac Password Ready"
        }
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) {
            return "Mac Password / Apple Watch Fallback"
        }
        return "Authentication Unavailable"
    }

    func authenticate(reason: String) async -> AuthResult {
        cancelActive()
        let context = LAContext()
        context.localizedCancelTitle = "Keep Locked"
        context.touchIDAuthenticationAllowableReuseDuration = 0
        activeContext = context

        var canError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &canError) else {
            activeContext = nil
            return .failed(canError?.localizedDescription ?? "Device authentication is not available.")
        }

        let result: AuthResult = await withCheckedContinuation { continuation in
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, error in
                if success {
                    continuation.resume(returning: .success)
                    return
                }
                if let laError = error as? LAError {
                    switch laError.code {
                    case .userCancel, .appCancel, .systemCancel:
                        continuation.resume(returning: .cancelled)
                    default:
                        continuation.resume(returning: .failed(laError.localizedDescription))
                    }
                } else {
                    continuation.resume(returning: .failed(error?.localizedDescription ?? "Authentication failed."))
                }
            }
        }

        if activeContext === context {
            activeContext = nil
        }
        return result
    }

    func cancelActive() {
        activeContext?.invalidate()
        activeContext = nil
    }
}
