import Cocoa
import ApplicationServices

public enum AccessibilityChecker {
    public static func isTrusted(prompt: Bool = false) -> Bool {
        let options: NSDictionary = [
            "AXTrustedCheckOptionPrompt": prompt
        ]
        return AXIsProcessTrustedWithOptions(options)
    }

    @MainActor
    public static func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}
