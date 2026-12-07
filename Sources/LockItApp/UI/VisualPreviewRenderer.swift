import Cocoa
import SwiftUI
import CoreImage
import LockItCore

@MainActor
enum VisualPreviewRenderer {
    static func renderAll(to outputDir: String) throws {
        let dirURL = URL(fileURLWithPath: outputDir, isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        let sampleVitals = SystemVitalsSnapshot(
            hostCpuPercent: 48.5,
            memoryUsedBytes: 18_400_000_000,
            memoryTotalBytes: 36_000_000_000,
            networkRxBytesPerSec: 420_000,
            networkTxBytesPerSec: 95_000,
            batteryPercent: 74,
            isOnACPower: false,
            batteryWatts: -16.4,
            batteryTimeRemainingMinutes: 218,
            thermalLevel: .fair
        )

        let sampleAgents: [AgentActivitySnapshot] = [
            AgentActivitySnapshot(
                id: "claude-code",
                name: "Claude Code",
                source: .merged,
                state: .running,
                pid: 4210,
                childProcessCount: 3,
                cpuPercent: 31.4,
                memoryBytes: 640_000_000,
                isDrivingGUI: false,
                statusText: "Running XCTest suite (28/32 passed)…",
                progress: 0.72,
                tokensIn: 31_400,
                tokensOut: 11_200,
                costUSD: 0.42
            ),
            AgentActivitySnapshot(
                id: "playwright-gui",
                name: "Playwright Chromium",
                source: .passive,
                state: .running,
                pid: 5102,
                childProcessCount: 5,
                cpuPercent: 18.2,
                memoryBytes: 1_120_000_000,
                isDrivingGUI: true,
                statusText: "Driving checkout E2E verification"
            ),
            AgentActivitySnapshot(
                id: "codex-cli",
                name: "Codex Worker",
                source: .pushed,
                state: .done,
                pid: 6011,
                cpuPercent: 0.4,
                memoryBytes: 180_000_000,
                statusText: "Refactor complete",
                progress: 1.0,
                tokensIn: 14_000,
                tokensOut: 4_800,
                costUSD: 0.16
            )
        ]

        let coordinator = LockCoordinator(previewMode: true)
        coordinator.setPreviewData(vitals: sampleVitals, agents: sampleAgents, profileName: "Overnight Agent")

        // 1. Popover (Accessibility granted + vitals + agents + quick profiles)
        coordinator.setPreviewAccessibility(true)
        try renderPopover(
            coordinator: coordinator,
            filename: "01-popover-unlocked.png",
            in: dirURL
        )

        // 2. Popover (Accessibility NOT granted — with warning banner)
        coordinator.setPreviewAccessibility(false)
        try renderPopover(
            coordinator: coordinator,
            filename: "02-popover-unlocked-no-ax.png",
            in: dirURL
        )
        coordinator.setPreviewAccessibility(true)

        // Exact MacBook Pro 14" geometry (safeAreaTop = 32, Desktop menuBarInset = 33)
        let notchMetrics = ScreenNotchMetrics(
            screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 89, width: 1512, height: 860),
            safeAreaTop: 32,
            auxTopLeft: CGRect(x: 0, y: 950, width: 663.5, height: 32),
            auxTopRight: CGRect(x: 848.5, y: 950, width: 663.5, height: 32)
        )

        // 3. Watch overlay on MacBook Pro 14" (idle + active agents badge + progress hairline)
        let watchIdleState = OverlayDisplayState()
        watchIdleState.mode = .watch
        watchIdleState.lockState = .locked
        watchIdleState.elapsedText = "04:18"
        watchIdleState.agents = sampleAgents
        watchIdleState.pushedProgress = 0.72
        watchIdleState.isPresented = true

        try renderNotchStrip(
            state: watchIdleState,
            metrics: notchMetrics,
            size: CGSize(width: 1512, height: 180),
            showNotchGuide: true,
            showMenuBarGuide: true,
            filename: "03-watch-notch-idle.png",
            in: dirURL
        )

        // 4. Watch overlay on MacBook Pro 14" (stress test: 1:05:22 + •142 + 4-mod hotkey + tamper tray)
        let watchTamperState = OverlayDisplayState()
        watchTamperState.mode = .watch
        watchTamperState.lockState = .locked
        watchTamperState.elapsedText = "1:05:22"
        watchTamperState.blockedInputCount = 142
        watchTamperState.unlockHotkeyLabel = "⌃⌥⇧⌘L"
        watchTamperState.agents = sampleAgents
        watchTamperState.tamperBanner = "Input Locked — Press ⌃⌥⇧⌘L to Unlock"
        watchTamperState.isPresented = true

        try renderNotchStrip(
            state: watchTamperState,
            metrics: notchMetrics,
            size: CGSize(width: 1512, height: 190),
            showNotchGuide: true,
            showMenuBarGuide: true,
            filename: "04-watch-notch-tamper.png",
            in: dirURL
        )

        // 5. Watch overlay on non-notched external display (menu bar 25pt — circular Capsule verification)
        let nonNotchMetrics = ScreenNotchMetrics(
            screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875),
            safeAreaTop: 0,
            auxTopLeft: nil,
            auxTopRight: nil
        )
        try renderNotchStrip(
            state: watchTamperState,
            metrics: nonNotchMetrics,
            size: CGSize(width: 1440, height: 200),
            showNotchGuide: false,
            showMenuBarGuide: true,
            filename: "05-watch-non-notch.png",
            in: dirURL
        )

        // 6. Privacy Blur Telemetry Dashboard (Full mode + Live PiP Thumbnail + Live Log Tail)
        let blurFullState = OverlayDisplayState()
        blurFullState.mode = .blur
        blurFullState.lockState = .locked
        blurFullState.elapsedText = "1:12:08"
        blurFullState.blockedInputCount = 3
        blurFullState.activeProfileName = "Overnight Agent"
        blurFullState.pinnedAppName = "Playwright"
        blurFullState.vitals = sampleVitals
        blurFullState.agents = sampleAgents
        blurFullState.recentLogLines = [
            "[Claude Code] Running LockItCoreTests (32/38 passed)…",
            "[Claude Code] Verified WatchdogEngine cooldown hysteresis",
            "[Playwright] Navigating to /checkout/payment-confirm",
            "[Codex Worker] Build complete! (3.41s) — 0 warnings"
        ]
        blurFullState.pinnedPiPImage = makeSamplePiPThumbnail()
        blurFullState.privacyRedactMode = false
        blurFullState.isPresented = true

        try renderBlurPreview(
            state: blurFullState,
            metrics: notchMetrics,
            filename: "06-blur-telemetry-full.png",
            in: dirURL
        )

        // 7. Privacy Blur Telemetry Dashboard (Redacted Public Cafe mode)
        let blurRedactedState = OverlayDisplayState()
        blurRedactedState.mode = .blur
        blurRedactedState.lockState = .locked
        blurRedactedState.remainingText = "42:15"
        blurRedactedState.blockedInputCount = 1
        blurRedactedState.activeProfileName = "Public Cafe"
        blurRedactedState.vitals = sampleVitals
        blurRedactedState.agents = sampleAgents
        blurRedactedState.privacyRedactMode = true
        blurRedactedState.isPresented = true

        try renderBlurPreview(
            state: blurRedactedState,
            metrics: notchMetrics,
            filename: "07-blur-telemetry-redacted.png",
            in: dirURL
        )

        // 8. Watch Mode with v2.0 Spotlight Cutout Privacy Shield
        let spotlightState = OverlayDisplayState()
        spotlightState.mode = .watch
        spotlightState.lockState = .locked
        spotlightState.elapsedText = "08:45"
        spotlightState.agents = sampleAgents
        spotlightState.pinnedAppName = "Google Chrome"
        spotlightState.spotlightCutoutRect = CGRect(x: 240, y: 84, width: 720, height: 480)
        spotlightState.isPresented = true

        let spotlightMetrics = ScreenNotchMetrics(
            screenFrame: CGRect(x: 0, y: 0, width: 1200, height: 680),
            visibleFrame: CGRect(x: 0, y: 0, width: 1200, height: 647),
            safeAreaTop: 32,
            auxTopLeft: CGRect(x: 0, y: 648, width: 507.5, height: 32),
            auxTopRight: CGRect(x: 692.5, y: 648, width: 507.5, height: 32)
        )
        let spotlightCanvas = ZStack {
            LinearGradient(
                colors: [Color(red: 0.14, green: 0.22, blue: 0.34), Color(red: 0.10, green: 0.12, blue: 0.18)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            // Simulated desktop window shining cleanly through the Spotlight Cutout
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(red: 0.16, green: 0.20, blue: 0.26))
                .overlay(
                    VStack(spacing: 10) {
                        Text("Pinned Agent Window (Visible Through Spotlight)")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                        Text("Surrounding Slack / Email / Desktop stays blurred")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                )
                .frame(width: 720, height: 480)
                .position(x: 600, y: 324)

            ShieldOverlayRootView(state: spotlightState, isPrimaryDisplay: true, notchMetrics: spotlightMetrics)
        }
        try renderView(spotlightCanvas, size: CGSize(width: 1200, height: 680), opaque: true, filename: "08-watch-spotlight-cutout.png", in: dirURL)

        // 9-14. All 6 Preferences tabs rendered via exact PreferencesWindowController NSHostingController path
        let tabFiles: [(PreferencesTab, String)] = [
            (.general, "09-prefs-general.png"),
            (.protection, "10-prefs-protection.png"),
            (.agentsAlerts, "11-prefs-agents-alerts.png"),
            (.remoteGuards, "11b-prefs-remote-guards.png"),
            (.tamperLog, "12-prefs-tamper.png"),
            (.permissions, "13-prefs-permissions.png")
        ]
        for (tab, file) in tabFiles {
            let vm = PreferencesViewModel()
            vm.selectedTab = tab
            let prefsView = PreferencesRootView(coordinator: coordinator, viewModel: vm)
            try renderTitledWindow(
                prefsView,
                title: "LockIt Settings",
                size: CGSize(width: 840, height: 640),
                filename: file,
                in: dirURL
            )
        }

        // 14-18. Multi-step Welcome & Short Tutorial onboarding windows (all 4 steps + missing AX state)
        let onboardingSpecs: [(OnboardingStep, Bool, String)] = [
            (.welcome, true, "14-onboarding-step1.png"),
            (.permissions, false, "15-onboarding-step2-missing-ax.png"),
            (.permissions, true, "16-onboarding-step2-ready.png"),
            (.lockModes, true, "17-onboarding-step3.png"),
            (.agentsAndTips, true, "18-onboarding-step4.png")
        ]
        for (step, axGranted, file) in onboardingSpecs {
            coordinator.setPreviewAccessibility(axGranted)
            let vm = OnboardingViewModel(step: step)
            let onboardingView = OnboardingView(
                coordinator: coordinator,
                viewModel: vm,
                onOpenMenuBarPopover: {},
                onOpenPreferences: { _ in },
                onFinish: { _ in }
            )
            try renderTitledWindow(
                onboardingView,
                title: "Welcome to LockIt",
                size: OnboardingView.windowSize,
                filename: file,
                in: dirURL
            )
        }
        coordinator.setPreviewAccessibility(true)

        // 19-20. Post-Unlock Session Summary HUD (Clean & Security Alert variants)
        let cleanSummary = LockSessionSummary(
            startedAt: Date().addingTimeInterval(-5040),
            endedAt: Date(),
            visualMode: .blur,
            profileName: "Overnight Agent",
            startBatteryPercent: 88,
            endBatteryPercent: 76,
            blockedInputCount: 0,
            completedAgentNames: ["Claude Code", "Codex Worker"]
        )
        try renderSessionSummaryPreview(summary: cleanSummary, filename: "19-session-summary-clean.png", in: dirURL)

        let alertSummary = LockSessionSummary(
            startedAt: Date().addingTimeInterval(-2700),
            endedAt: Date(),
            visualMode: .blur,
            profileName: "Public Cafe",
            startBatteryPercent: 74,
            endBatteryPercent: 68,
            blockedInputCount: 5,
            hardwareTamperCount: 1,
            intruderSnapshotCount: 1,
            activeAgentNames: ["Antigravity"]
        )
        try renderSessionSummaryPreview(summary: alertSummary, filename: "20-session-summary-alert.png", in: dirURL)

        print("Rendered 21 visual previews to \(dirURL.path)")
    }

    private static func renderSessionSummaryPreview(
        summary: LockSessionSummary,
        filename: String,
        in dirURL: URL
    ) throws {
        let view = SessionSummaryHUDView(summary: summary, onOpenTamperLog: {}, onDismiss: {})
        let hc = NSHostingController(rootView: view)
        let measured = hc.sizeThatFits(in: CGSize(width: SessionSummaryHUDView.fixedWidth, height: 600))
        let size = NSSize(width: SessionSummaryHUDView.fixedWidth, height: ceil(measured.height))
        try renderView(view, size: size, opaque: false, filename: filename, in: dirURL)
    }

    private static func makeSamplePiPThumbnail() -> NSImage {
        let size = NSSize(width: 352, height: 212)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor(calibratedRed: 0.08, green: 0.11, blue: 0.18, alpha: 1.0).setFill()
        NSBezierPath(rect: NSRect(origin: .zero, size: size)).fill()
        NSColor(calibratedRed: 0.14, green: 0.22, blue: 0.34, alpha: 1.0).setFill()
        NSBezierPath(roundedRect: NSRect(x: 14, y: 168, width: 324, height: 28), xRadius: 6, yRadius: 6).fill()
        NSColor(calibratedRed: 0.16, green: 0.85, blue: 0.96, alpha: 0.85).setFill()
        NSBezierPath(roundedRect: NSRect(x: 24, y: 120, width: 210, height: 12), xRadius: 4, yRadius: 4).fill()
        NSColor(calibratedWhite: 1.0, alpha: 0.28).setFill()
        NSBezierPath(roundedRect: NSRect(x: 24, y: 94, width: 280, height: 10), xRadius: 4, yRadius: 4).fill()
        NSBezierPath(roundedRect: NSRect(x: 24, y: 74, width: 240, height: 10), xRadius: 4, yRadius: 4).fill()
        NSColor(calibratedRed: 0.20, green: 0.86, blue: 0.56, alpha: 0.85).setFill()
        NSBezierPath(roundedRect: NSRect(x: 24, y: 34, width: 130, height: 20), xRadius: 6, yRadius: 6).fill()
        image.unlockFocus()
        return image
    }

    private static func renderPopover(
        coordinator: LockCoordinator,
        filename: String,
        in dirURL: URL
    ) throws {
        let view = MenuBarPopoverView(
            coordinator: coordinator,
            onClosePopover: {},
            onOpenOnboarding: {},
            onOpenPreferences: { _ in },
            onQuit: {}
        )
        let hc = NSHostingController(rootView: view)
        let measured = MenuBarController.measurePopoverSize(for: hc)
        print("Measured \(filename): \(Int(measured.width))x\(Int(measured.height))")

        let container = ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
            view
        }
        try renderView(container, size: measured, opaque: false, filename: filename, in: dirURL)
    }

    private static func renderBlurPreview(
        state: OverlayDisplayState,
        metrics: ScreenNotchMetrics,
        filename: String,
        in dirURL: URL
    ) throws {
        let blurView = ZStack {
            LinearGradient(
                colors: [Color(red: 0.09, green: 0.14, blue: 0.24), Color(red: 0.14, green: 0.08, blue: 0.22)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            ShieldOverlayRootView(state: state, isPrimaryDisplay: true, notchMetrics: metrics)
        }
        try renderView(blurView, size: CGSize(width: 960, height: 680), opaque: true, filename: filename, in: dirURL)
    }

    private static func renderNotchStrip(
        state: OverlayDisplayState,
        metrics: ScreenNotchMetrics,
        size: CGSize,
        showNotchGuide: Bool,
        showMenuBarGuide: Bool,
        filename: String,
        in dirURL: URL
    ) throws {
        let strip = ZStack(alignment: .top) {
            LinearGradient(
                colors: [Color(red: 0.14, green: 0.18, blue: 0.25), Color(red: 0.08, green: 0.10, blue: 0.14)],
                startPoint: .top,
                endPoint: .bottom
            )

            if showMenuBarGuide && metrics.menuBarHeight > 0 {
                Rectangle()
                    .fill(Color.white.opacity(0.10))
                    .frame(height: metrics.menuBarHeight)
                    .overlay(alignment: .leading) {
                        Text("Simulated Menu Bar (\(Int(metrics.menuBarHeight))pt)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.55))
                            .padding(.leading, 14)
                    }
            }

            ShieldOverlayRootView(state: state, isPrimaryDisplay: true, notchMetrics: metrics)

            if showNotchGuide && metrics.hasNotch {
                ZStack {
                    Rectangle()
                        .fill(Color.pink.opacity(0.16))
                    Rectangle()
                        .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        .foregroundStyle(Color.pink)
                    Text("PHYSICAL NOTCH (\(Int(metrics.notchWidth))×\(Int(metrics.notchHeight)))")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.pink)
                }
                .frame(width: metrics.notchWidth, height: metrics.notchHeight)
                .position(x: metrics.notchCenterX, y: metrics.notchHeight / 2)
            }
        }
        .frame(width: size.width, height: size.height)

        try renderView(strip, size: size, opaque: true, filename: filename, in: dirURL)
    }

    private static func renderView<V: View>(
        _ view: V,
        size: CGSize,
        opaque: Bool,
        filename: String,
        in dirURL: URL
    ) throws {
        let win = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: -10000, y: -10000), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.appearance = NSAppearance(named: .darkAqua)
        win.isOpaque = opaque
        win.backgroundColor = opaque ? .windowBackgroundColor : .clear

        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        hosting.safeAreaRegions = []
        hosting.frame = NSRect(origin: .zero, size: size)
        win.contentView = hosting
        win.orderFront(nil)

        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            win.orderOut(nil)
            throw NSError(domain: "VisualPreviewRenderer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap rep for \(filename)"])
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        win.orderOut(nil)
        win.close()

        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "VisualPreviewRenderer", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG for \(filename)"])
        }
        try pngData.write(to: dirURL.appendingPathComponent(filename))
    }

    private static func renderTitledWindow<V: View>(
        _ view: V,
        title: String,
        size: CGSize,
        filename: String,
        in dirURL: URL
    ) throws {
        // Mirror PreferencesWindowController's EXACT NSHostingController + sizingOptions=[] + setContentSize path!
        let hc = NSHostingController(rootView: view)
        hc.sizingOptions = []

        let win = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: -10000, y: -10000), size: size),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = title
        win.toolbar = nil
        win.appearance = NSAppearance(named: .darkAqua)
        win.isOpaque = true
        win.backgroundColor = .windowBackgroundColor
        win.contentViewController = hc
        win.setContentSize(size)
        win.orderFront(nil)

        RunLoop.main.run(until: Date().addingTimeInterval(0.10))
        let targetView: NSView = win.contentView?.superview ?? hc.view
        targetView.layoutSubtreeIfNeeded()
        targetView.displayIfNeeded()

        guard let rep = targetView.bitmapImageRepForCachingDisplay(in: targetView.bounds) else {
            win.orderOut(nil)
            throw NSError(domain: "VisualPreviewRenderer", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate titled bitmap rep for \(filename)"])
        }
        targetView.cacheDisplay(in: targetView.bounds, to: rep)
        win.orderOut(nil)
        win.close()

        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "VisualPreviewRenderer", code: 4, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG for \(filename)"])
        }
        try pngData.write(to: dirURL.appendingPathComponent(filename))
    }

    // MARK: - Clean Locked-State Showcase Screenshots (Retina 2x, Zero Debug Guides)

    static func renderLockedShowcase(to outputDir: String) throws {
        let dirURL = URL(fileURLWithPath: outputDir, isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        let sampleVitals = SystemVitalsSnapshot(
            hostCpuPercent: 48.5,
            memoryUsedBytes: 18_400_000_000,
            memoryTotalBytes: 36_000_000_000,
            networkRxBytesPerSec: 420_000,
            networkTxBytesPerSec: 95_000,
            batteryPercent: 74,
            isOnACPower: false,
            batteryWatts: -16.4,
            batteryTimeRemainingMinutes: 218,
            thermalLevel: .fair
        )

        let sampleAgents: [AgentActivitySnapshot] = [
            AgentActivitySnapshot(
                id: "claude-code",
                name: "Claude Code",
                source: .merged,
                state: .running,
                pid: 4210,
                childProcessCount: 3,
                cpuPercent: 31.4,
                memoryBytes: 640_000_000,
                isDrivingGUI: false,
                statusText: "Running XCTest suite (34/36 passed)…",
                progress: 0.78,
                tokensIn: 31_400,
                tokensOut: 11_200,
                costUSD: 0.42
            ),
            AgentActivitySnapshot(
                id: "playwright-gui",
                name: "Playwright Chromium",
                source: .passive,
                state: .running,
                pid: 5102,
                childProcessCount: 5,
                cpuPercent: 18.2,
                memoryBytes: 1_120_000_000,
                isDrivingGUI: true,
                statusText: "Driving checkout E2E verification"
            ),
            AgentActivitySnapshot(
                id: "codex-cli",
                name: "Codex Worker",
                source: .pushed,
                state: .done,
                pid: 6011,
                cpuPercent: 0.4,
                memoryBytes: 180_000_000,
                statusText: "Refactor complete",
                progress: 1.0,
                tokensIn: 14_000,
                tokensOut: 4_800,
                costUSD: 0.16
            )
        ]

        let shotSize = CGSize(width: 1440, height: 900)
        let desktopMetrics = ScreenNotchMetrics(
            screenFrame: CGRect(origin: .zero, size: shotSize),
            visibleFrame: CGRect(x: 0, y: 68, width: shotSize.width, height: shotSize.height - 101),
            safeAreaTop: 32,
            auxTopLeft: CGRect(x: 0, y: shotSize.height - 32, width: (shotSize.width - 185) / 2, height: 32),
            auxTopRight: CGRect(x: (shotSize.width + 185) / 2, y: shotSize.height - 32, width: (shotSize.width - 185) / 2, height: 32)
        )

        // 1. Privacy Shield — Full Telemetry + Live PiP + Live Log Tail
        let blurFull = OverlayDisplayState()
        blurFull.mode = .blur
        blurFull.lockState = .locked
        blurFull.dimInBlur = false
        blurFull.elapsedText = "1:12:08"
        blurFull.blockedInputCount = 0
        blurFull.activeProfileName = "Overnight Agent"
        blurFull.pinnedAppName = "Playwright"
        blurFull.vitals = sampleVitals
        blurFull.agents = sampleAgents
        blurFull.recentLogLines = [
            "[Claude Code] Running LockItCoreTests (34/36 passed)…",
            "[Claude Code] Verified WatchdogEngine cooldown hysteresis",
            "[Playwright] Navigating to /checkout/payment-confirm",
            "[Codex Worker] Build complete! (3.41s) — 0 warnings"
        ]
        blurFull.pinnedPiPImage = makeSamplePiPThumbnail()
        blurFull.privacyRedactMode = false
        blurFull.isPresented = true

        try renderLockedComposite(
            state: blurFull,
            metrics: desktopMetrics,
            size: shotSize,
            blurBackdrop: true,
            filename: "01-privacy-shield-full.png",
            in: dirURL
        )

        // 2. Privacy Shield — Public Cafe (Redacted Anonymous Mode)
        let blurCafe = OverlayDisplayState()
        blurCafe.mode = .blur
        blurCafe.lockState = .locked
        blurCafe.dimInBlur = false
        blurCafe.remainingText = "42:15"
        blurCafe.blockedInputCount = 2
        blurCafe.activeProfileName = "Public Cafe"
        blurCafe.vitals = sampleVitals
        blurCafe.agents = sampleAgents
        blurCafe.privacyRedactMode = true
        blurCafe.isPresented = true

        try renderLockedComposite(
            state: blurCafe,
            metrics: desktopMetrics,
            size: shotSize,
            blurBackdrop: true,
            filename: "02-privacy-shield-cafe-redacted.png",
            in: dirURL
        )

        // 3. Privacy Shield — Tamper / Hardware Guard Alert Active
        let blurTamper = OverlayDisplayState()
        blurTamper.mode = .blur
        blurTamper.lockState = .locked
        blurTamper.dimInBlur = false
        blurTamper.elapsedText = "0:38:14"
        blurTamper.blockedInputCount = 5
        blurTamper.activeProfileName = "Public Cafe"
        blurTamper.vitals = sampleVitals
        blurTamper.agents = sampleAgents
        blurTamper.tamperBanner = "Charger Unplugged — Privacy Blur engaged"
        blurTamper.privacyRedactMode = false
        blurTamper.isPresented = true

        try renderLockedComposite(
            state: blurTamper,
            metrics: desktopMetrics,
            size: shotSize,
            blurBackdrop: true,
            filename: "03-privacy-shield-tamper-alert.png",
            in: dirURL
        )

        // 4. Transparent Watch — Clean MacBook Pro Dynamic Island Locked Screen
        let watchClean = OverlayDisplayState()
        watchClean.mode = .watch
        watchClean.lockState = .locked
        watchClean.elapsedText = "04:18"
        watchClean.agents = sampleAgents
        watchClean.pushedProgress = 0.78
        watchClean.isPresented = true

        try renderLockedComposite(
            state: watchClean,
            metrics: desktopMetrics,
            size: shotSize,
            blurBackdrop: false,
            filename: "04-transparent-watch-notch.png",
            in: dirURL
        )

        print("Rendered 4 Retina locked showcase screenshots to \(dirURL.path)")
    }

    private static func renderLockedComposite(
        state: OverlayDisplayState,
        metrics: ScreenNotchMetrics,
        size: CGSize,
        blurBackdrop: Bool,
        filename: String,
        in dirURL: URL
    ) throws {
        state.usePreviewFrostedBackdrop = blurBackdrop

        let blurredBackdropImg: NSImage? = blurBackdrop
            ? renderBlurredDesktopBackdrop(size: size, blurRadius: 34)
            : nil

        let scene = ZStack {
            if let blurredBackdropImg {
                Image(nsImage: blurredBackdropImg)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size.width, height: size.height)
            } else {
                simulatedMacDesktopScene(size: size)
            }

            ShieldOverlayRootView(state: state, isPrimaryDisplay: true, notchMetrics: metrics)
        }
        .frame(width: size.width, height: size.height)
        .clipped()

        try renderViewRetina2x(scene, size: size, filename: filename, in: dirURL)
    }

    private static func renderBlurredDesktopBackdrop(size: CGSize, blurRadius: Double) -> NSImage? {
        let win = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: -10000, y: -10000), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.appearance = NSAppearance(named: .darkAqua)
        win.isOpaque = true
        win.backgroundColor = .black

        let hosting = NSHostingView(rootView: simulatedMacDesktopScene(size: size))
        hosting.safeAreaRegions = []
        hosting.frame = NSRect(origin: .zero, size: size)
        win.contentView = hosting
        win.orderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            win.orderOut(nil); win.close()
            return nil
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        win.orderOut(nil)
        win.close()

        guard let cg = rep.cgImage else { return nil }
        let ciImage = CIImage(cgImage: cg)
        let clamped = ciImage.clampedToExtent()
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(clamped, forKey: kCIInputImageKey)
        filter.setValue(blurRadius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: ciImage.extent) else { return nil }
        let ciContext = CIContext(options: nil)
        guard let blurredCG = ciContext.createCGImage(output, from: ciImage.extent) else { return nil }
        return NSImage(cgImage: blurredCG, size: size)
    }

    private static func simulatedMacDesktopScene(size: CGSize) -> some View {
        ZStack(alignment: .top) {
            // Rich macOS Sequoia/Tahoe dusk aurora wallpaper
            LinearGradient(
                colors: [
                    Color(red: 0.06, green: 0.12, blue: 0.24),
                    Color(red: 0.14, green: 0.10, blue: 0.28),
                    Color(red: 0.05, green: 0.18, blue: 0.26)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [Color.cyan.opacity(0.32), Color.clear],
                center: UnitPoint(x: 0.22, y: 0.28),
                startRadius: 20,
                endRadius: 480
            )

            RadialGradient(
                colors: [Color.indigo.opacity(0.36), Color.clear],
                center: UnitPoint(x: 0.78, y: 0.65),
                startRadius: 20,
                endRadius: 520
            )

            // Simulated macOS Menu Bar
            HStack {
                HStack(spacing: 16) {
                    Image(systemName: "apple.logo").font(.system(size: 13))
                    Text("Antigravity").font(.system(size: 13, weight: .semibold))
                    Text("File").font(.system(size: 13)).opacity(0.75)
                    Text("Edit").font(.system(size: 13)).opacity(0.75)
                    Text("View").font(.system(size: 13)).opacity(0.75)
                    Text("Terminal").font(.system(size: 13)).opacity(0.75)
                }
                .foregroundStyle(.white.opacity(0.88))
                Spacer()
                HStack(spacing: 14) {
                    Image(systemName: "lock.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(.cyan)
                    Image(systemName: "wifi").font(.system(size: 12.5))
                    Image(systemName: "battery.75").font(.system(size: 14))
                    Text("Mon 7 Dec  13:28").font(.system(size: 12.5, weight: .medium))
                }
                .foregroundStyle(.white.opacity(0.88))
            }
            .padding(.horizontal, 18)
            .frame(height: 33)
            .background(Color.black.opacity(0.32))

            // Simulated IDE + Agent Terminal Windows on Desktop
            HStack(spacing: 22) {
                // Left: Code Editor Window
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Circle().fill(Color.red.opacity(0.85)).frame(width: 11, height: 11)
                        Circle().fill(Color.yellow.opacity(0.85)).frame(width: 11, height: 11)
                        Circle().fill(Color.green.opacity(0.85)).frame(width: 11, height: 11)
                        Spacer()
                        Text("LockCoordinator.swift — LockIt")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.65))
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Color.white.opacity(0.05))

                    VStack(alignment: .leading, spacing: 10) {
                        codeLine("import Cocoa", color: .purple)
                        codeLine("import LockItCore", color: .purple)
                        codeLine("", color: .clear)
                        codeLine("@MainActor final class LockCoordinator {", color: .cyan)
                        codeLine("    func lock(mode: VisualMode) -> Bool {", color: .white.opacity(0.88))
                        codeLine("        powerManager.activate()", color: .mint)
                        codeLine("        hardwareTamperMonitor.arm()", color: .mint)
                        codeLine("        return engageInputTap(policy: .locked)", color: .orange)
                        codeLine("    }", color: .white.opacity(0.88))
                        codeLine("}", color: .cyan)
                        Spacer()
                    }
                    .padding(22)
                }
                .frame(width: 720, height: 640)
                .background(Color(red: 0.07, green: 0.09, blue: 0.14).opacity(0.92))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                .shadow(color: .black.opacity(0.55), radius: 28, y: 14)

                // Right: Autonomous Agent Terminal Window
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Circle().fill(Color.red.opacity(0.85)).frame(width: 11, height: 11)
                        Circle().fill(Color.yellow.opacity(0.85)).frame(width: 11, height: 11)
                        Circle().fill(Color.green.opacity(0.85)).frame(width: 11, height: 11)
                        Spacer()
                        Text("Claude Code · zsh")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.65))
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Color.white.opacity(0.05))

                    VStack(alignment: .leading, spacing: 11) {
                        codeLine("$ lockit run --name \"Claude Code\" -- swift test", color: .cyan)
                        codeLine("Building for debugging... (1.84s)", color: .white.opacity(0.65))
                        codeLine("✔ EventDecisionEngineTests (10/10 passed)", color: .mint)
                        codeLine("✔ WatchdogAndSessionTests (4/4 passed)", color: .mint)
                        codeLine("✔ IPCProtocolTests (4/4 passed)", color: .mint)
                        codeLine("● Playwright E2E checkout verification running…", color: .orange)
                        Spacer()
                    }
                    .padding(20)
                }
                .frame(width: 540, height: 640)
                .background(Color(red: 0.05, green: 0.07, blue: 0.11).opacity(0.94))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                .shadow(color: .black.opacity(0.55), radius: 28, y: 14)
            }
            .padding(.top, 92)
        }
        .frame(width: size.width, height: size.height)
    }

    private static func codeLine(_ text: String, color: Color) -> some View {
        Text(text.isEmpty ? " " : text)
            .font(.system(size: 13.5, weight: .medium, design: .monospaced))
            .foregroundStyle(color)
    }

    private static func renderViewRetina2x<V: View>(
        _ view: V,
        size: CGSize,
        filename: String,
        in dirURL: URL
    ) throws {
        let scale: CGFloat = 2.0
        let win = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: -10000, y: -10000), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.appearance = NSAppearance(named: .darkAqua)
        win.isOpaque = true
        win.backgroundColor = .black

        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        hosting.safeAreaRegions = []
        hosting.frame = NSRect(origin: .zero, size: size)
        win.contentView = hosting
        win.orderFront(nil)

        RunLoop.main.run(until: Date().addingTimeInterval(0.12))
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale),
            pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            win.orderOut(nil)
            throw NSError(domain: "VisualPreviewRenderer", code: 5, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate 2x rep for \(filename)"])
        }
        rep.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        win.orderOut(nil)
        win.close()

        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "VisualPreviewRenderer", code: 6, userInfo: [NSLocalizedDescriptionKey: "Failed to encode 2x PNG for \(filename)"])
        }
        try pngData.write(to: dirURL.appendingPathComponent(filename))
    }
}
