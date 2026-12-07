import Cocoa
import ApplicationServices
import LockItCore

private final class SpaceAnchorWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class SpaceAndFocusGuard {
    private(set) var pinnedAppPID: pid_t?
    private(set) var pinnedAppName: String?
    private(set) var isKioskEngaged: Bool = false

    private var spaceAnchorWindow: SpaceAnchorWindow?
    private var appActivationObserver: NSObjectProtocol?
    private var onFocusStealBlocked: ((String) -> Void)?
    private var lastSnapBackTime: CFAbsoluteTime = 0
    private var focusGuardSuspendedForAuth: Bool = false

    // MARK: - 1. Non-Pinned Space Auto-Blur Curtain (Public AppKit isOnActiveSpace)

    /// Creates an invisible 1x1 click-through window bound strictly to the starting Space
    /// (NO `.canJoinAllSpaces`) so `isPinnedSpaceActive()` reliably detects leaked 3/4-finger Space swipes.
    func pinCurrentSpace() {
        releaseSpaceAnchor()
        let origin = NSScreen.main?.frame.origin ?? .zero
        let anchor = SpaceAnchorWindow(
            contentRect: NSRect(x: origin.x, y: origin.y, width: 1, height: 1),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        anchor.isOpaque = false
        anchor.backgroundColor = .clear
        anchor.alphaValue = 0.0
        anchor.hasShadow = false
        anchor.ignoresMouseEvents = true
        anchor.hidesOnDeactivate = false
        anchor.isReleasedWhenClosed = false
        anchor.level = .normal
        anchor.collectionBehavior = [.stationary, .ignoresCycle]
        anchor.orderFrontRegardless()
        spaceAnchorWindow = anchor
    }

    func releaseSpaceAnchor() {
        spaceAnchorWindow?.orderOut(nil)
        spaceAnchorWindow?.close()
        spaceAnchorWindow = nil
    }

    func isPinnedSpaceActive() -> Bool {
        guard let anchor = spaceAnchorWindow else { return true }
        return anchor.isOnActiveSpace
    }

    // MARK: - 2. Pinned App Focus Guard & AXRaise Snap-Back

    @discardableResult
    func pinFrontmostApp() -> String? {
        let myPID = ProcessInfo.processInfo.processIdentifier
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != myPID else {
            return nil
        }
        pinnedAppPID = app.processIdentifier
        pinnedAppName = app.localizedName ?? app.bundleIdentifier ?? "Pinned App"
        return pinnedAppName
    }

    @discardableResult
    func pinApp(named query: String) -> String? {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return nil }
        let myPID = ProcessInfo.processInfo.processIdentifier

        let candidates = NSWorkspace.shared.runningApplications.filter {
            $0.processIdentifier != myPID && !$0.isTerminated
        }
        let matched = candidates.first(where: {
            ($0.localizedName?.lowercased() == needle) || ($0.bundleIdentifier?.lowercased() == needle)
        }) ?? candidates.first(where: {
            ($0.localizedName?.lowercased().contains(needle) == true) ||
            ($0.bundleIdentifier?.lowercased().contains(needle) == true)
        })

        guard let app = matched else { return nil }
        pinnedAppPID = app.processIdentifier
        pinnedAppName = app.localizedName ?? app.bundleIdentifier ?? query
        return pinnedAppName
    }

    func clearPinnedApp() {
        stopFocusGuard()
        pinnedAppPID = nil
        pinnedAppName = nil
    }

    func setSuspendedForAuth(_ suspended: Bool) {
        focusGuardSuspendedForAuth = suspended
    }

    func startFocusGuard(onFocusStealBlocked: @escaping (String) -> Void) {
        stopFocusGuard()
        guard pinnedAppPID != nil else { return }
        self.onFocusStealBlocked = onFocusStealBlocked

        appActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let pid = app?.processIdentifier ?? 0
            let name = app?.localizedName ?? app?.bundleIdentifier ?? "Unknown App"
            Task { @MainActor [weak self] in
                self?.handleActivatedApplication(pid: pid, name: name)
            }
        }
    }

    func stopFocusGuard() {
        if let observer = appActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            appActivationObserver = nil
        }
        onFocusStealBlocked = nil
    }

    /// Raises the pinned app's front window via Accessibility (`kAXRaiseAction`) and re-activates
    /// the app, snapping macOS back to the pinned Space when `workspaces-auto-swoosh` is enabled.
    @discardableResult
    func snapBackToPinnedApp(respectDebounce: Bool = true) -> Bool {
        guard let pid = pinnedAppPID else { return false }
        let now = CFAbsoluteTimeGetCurrent()
        if respectDebounce && (now - lastSnapBackTime) < 1.5 {
            return false
        }
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else {
            return false
        }

        lastSnapBackTime = now

        let appElement = AXUIElementCreateApplication(pid)
        var focusedWindowRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindowRef) == .success,
           let winRef = focusedWindowRef {
            // swiftlint:disable:next force_cast
            let winEl = winRef as! AXUIElement
            _ = AXUIElementPerformAction(winEl, kAXRaiseAction as CFString)
        } else {
            var windowsRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
               let windows = windowsRef as? [AXUIElement],
               let firstWin = windows.first {
                _ = AXUIElementPerformAction(firstWin, kAXRaiseAction as CFString)
            }
        }

        _ = AXUIElementSetAttributeValue(appElement, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        app.activate()
        return true
    }

    private func handleActivatedApplication(pid: pid_t, name: String) {
        guard !focusGuardSuspendedForAuth,
              let pinnedPID = pinnedAppPID,
              pid != pinnedPID else {
            return
        }
        let myPID = ProcessInfo.processInfo.processIdentifier
        if pid == myPID { return }

        // Never fight macOS LocalAuthentication / LoginWindow system prompts.
        if EventDecisionEngine.systemAuthWindowOwners.contains(name) ||
            name == "loginwindow" ||
            name == "WindowServer" ||
            name == "UserNotificationCenter" {
            return
        }

        if snapBackToPinnedApp(respectDebounce: true) {
            onFocusStealBlocked?(name)
        }
    }

    // MARK: - 3. Spotlight Cutout Window Bounds (Public CGWindowList, No Screen Recording Needed)

    /// Returns the pinned app's front normal-layer window frame in local top-left SwiftUI coordinates
    /// relative to `screen`, or `nil` if the window is not visible on `screen`.
    func currentPinnedWindowCutoutRect(on screen: NSScreen) -> CGRect? {
        guard let targetPID = pinnedAppPID,
              let primaryScreen = NSScreen.screens.first,
              let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        let primaryHeight = primaryScreen.frame.height
        // Screen origin in CoreGraphics global top-left coordinate system.
        let screenCGMinX = screen.frame.minX
        let screenCGMinY = primaryHeight - screen.frame.maxY
        let screenCGRect = CGRect(
            x: screenCGMinX,
            y: screenCGMinY,
            width: screen.frame.width,
            height: screen.frame.height
        )

        for info in windowList {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? Int32,
                  ownerPID == targetPID else {
                continue
            }
            let layer = (info[kCGWindowLayer as String] as? Int32) ?? 0
            guard layer == 0 else { continue }

            let alpha = (info[kCGWindowAlpha as String] as? Double) ?? 1.0
            guard alpha > 0.05 else { continue }

            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let cgRect = CGRect(dictionaryRepresentation: boundsDict),
                  cgRect.width >= 80, cgRect.height >= 60 else {
                continue
            }

            let clipped = cgRect.intersection(screenCGRect)
            guard !clipped.isNull, clipped.width >= 40, clipped.height >= 40 else {
                continue
            }

            return CGRect(
                x: clipped.minX - screenCGMinX,
                y: clipped.minY - screenCGMinY,
                width: clipped.width,
                height: clipped.height
            )
        }
        return nil
    }

    // MARK: - 4. Strict CLI-Only Kiosk Mode

    /// Engages WindowServer-level kiosk restrictions (`Cmd+Tab`, Force Quit, Dock, Menu Bar disabled).
    /// MUST ONLY be called in Strict Blur (CLI-only) mode where no GUI agent requires app focus.
    func engageStrictKiosk() {
        guard !isKioskEngaged else { return }
        NSApp.activate()
        NSApp.presentationOptions = [
            .hideDock,
            .hideMenuBar,
            .disableProcessSwitching,
            .disableForceQuit,
            .disableSessionTermination
        ]
        isKioskEngaged = true
    }

    func disengageStrictKiosk() {
        guard isKioskEngaged else { return }
        NSApp.presentationOptions = []
        isKioskEngaged = false
    }

    func resetAll() {
        focusGuardSuspendedForAuth = false
        disengageStrictKiosk()
        clearPinnedApp()
        releaseSpaceAnchor()
    }
}
