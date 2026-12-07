import Cocoa
import Darwin
import LockItCore

@MainActor
final class LockItAppDelegate: NSObject, NSApplicationDelegate {
    private let instanceLock: SingleInstanceLock
    private var coordinator: LockCoordinator!
    private var menuBarController: MenuBarController!
    private var preferencesController: PreferencesWindowController!
    private var onboardingController: OnboardingWindowController!
    private var sessionSummaryController: SessionSummaryWindowController!
    private var sigIntSource: DispatchSourceSignal?
    private var sigTermSource: DispatchSourceSignal?
    private var allowTerminateWhileLocked = false

    init(instanceLock: SingleInstanceLock) {
        self.instanceLock = instanceLock
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        coordinator = LockCoordinator()
        preferencesController = PreferencesWindowController(coordinator: coordinator)
        sessionSummaryController = SessionSummaryWindowController(
            onOpenTamperLog: { [weak self] in
                guard let self, self.coordinator.state == .unlocked else { return }
                self.preferencesController.show(tab: .tamperLog)
            }
        )
        onboardingController = OnboardingWindowController(
            coordinator: coordinator,
            onOpenMenuBarPopover: { [weak self] in
                guard let self, self.coordinator.state == .unlocked else { return }
                _ = self.menuBarController.openPopover(activateApp: true)
            },
            onOpenPreferences: { [weak self] tab in
                guard let self, self.coordinator.state == .unlocked else { return }
                self.preferencesController.show(tab: tab)
            }
        )
        menuBarController = MenuBarController(
            coordinator: coordinator,
            onOpenOnboarding: { [weak self] in
                guard let self, self.coordinator.state == .unlocked else { return }
                self.onboardingController.show(step: .welcome)
            },
            onOpenPreferences: { [weak self] tab in
                guard let self, self.coordinator.state == .unlocked else { return }
                self.preferencesController.show(tab: tab)
            },
            onQuit: { [weak self] in
                // Defense-in-depth alongside MenuBarController hard-gate:
                // UI Quit is strictly forbidden while locked or authenticating.
                guard let self, self.coordinator.state == .unlocked else { return }
                self.performCleanExit()
            }
        )

        coordinator.onOpenOnboarding = { [weak self] in
            guard let self, self.coordinator.state == .unlocked else { return }
            self.onboardingController.show(step: .welcome)
        }
        coordinator.onOpenPreferences = { [weak self] tab in
            guard let self, self.coordinator.state == .unlocked else { return }
            self.preferencesController.show(tab: tab)
        }
        coordinator.onPresentApp = { [weak self] showOnboarding in
            self?.presentAppInterface(forceOnboarding: showOnboarding)
        }
        coordinator.onShowSessionSummary = { [weak self] summary in
            self?.sessionSummaryController.show(summary: summary)
        }
        coordinator.onStatusIconNeedsRefresh = { [weak self] in
            self?.menuBarController.refreshIcon()
        }
        coordinator.onCloseMenuBarPopover = { [weak self] in
            self?.menuBarController.closePopoverIfShown()
        }

        installSignalHandlers()

        let isHeadlessSmoke = ProcessInfo.processInfo.environment["LOCKIT_HEADLESS_SMOKE"] == "1"
        if !isHeadlessSmoke {
            if !coordinator.settings.hasCompletedOnboarding || coordinator.settings.showWelcomeOnLaunch {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                    self?.onboardingController.show(step: .welcome)
                }
            } else if !coordinator.accessibilityGranted {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                    self?.onboardingController.show(step: .permissions)
                }
            } else {
                // Give NSStatusBar a brief moment to attach the status item button before popping open.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) { [weak self] in
                    self?.presentAppInterface(forceOnboarding: false)
                }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        presentAppInterface(forceOnboarding: false)
        return true
    }

    private func presentAppInterface(forceOnboarding: Bool) {
        guard coordinator.state == .unlocked else { return }
        if forceOnboarding {
            onboardingController.show(step: .welcome)
            return
        }
        if onboardingController.isVisible {
            onboardingController.bringToFront()
            return
        }
        if preferencesController.isVisible {
            preferencesController.bringToFront()
            return
        }
        if !coordinator.settings.hasCompletedOnboarding || coordinator.settings.showWelcomeOnLaunch {
            onboardingController.show(step: .welcome)
            return
        }
        if !menuBarController.openPopover(activateApp: true) {
            // Fallback when the Menu Bar status icon is occluded (e.g. crowded notch bar).
            onboardingController.show(step: .welcome)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            coordinator.handleURL(url)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if !allowTerminateWhileLocked, let coordinator, coordinator.state != .unlocked {
            return .terminateCancel
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator?.shutdown()
        instanceLock.release()
    }

    private func performCleanExit() {
        allowTerminateWhileLocked = true
        coordinator?.shutdown()
        instanceLock.release()
        NSApp.terminate(nil)
    }

    private func installSignalHandlers() {
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)

        let intSrc = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intSrc.setEventHandler { [weak self] in
            self?.performCleanExit()
        }
        intSrc.resume()
        sigIntSource = intSrc

        let termSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSrc.setEventHandler { [weak self] in
            self?.performCleanExit()
        }
        termSrc.resume()
        sigTermSource = termSrc
    }
}

@main
struct LockItAppEntry {
    @MainActor
    static func main() {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--render-preview"), idx + 1 < args.count {
            let outputDir = args[idx + 1]
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            do {
                try VisualPreviewRenderer.renderAll(to: outputDir)
                exit(0)
            } catch {
                fputs("Preview render failed: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        }

        if let idx = args.firstIndex(of: "--render-locked-shots"), idx + 1 < args.count {
            let outputDir = args[idx + 1]
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            do {
                try VisualPreviewRenderer.renderLockedShowcase(to: outputDir)
                exit(0)
            } catch {
                fputs("Locked showcase render failed: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        }

        // Acquire exclusive single-instance flock BEFORE touching IPC socket or UI.
        let instanceLock = SingleInstanceLock(lockPath: AppPaths.lockFilePath)
        guard instanceLock.tryAcquire() else {
            let isHeadlessSmoke = ProcessInfo.processInfo.environment["LOCKIT_HEADLESS_SMOKE"] == "1"
            if !isHeadlessSmoke {
                _ = try? IPCClient(socketPath: AppPaths.socketPath, timeoutSeconds: 2).send(.presentApp(showOnboarding: false))
            }
            fputs("LockIt.app is already running (single-instance lock held at \(AppPaths.lockFilePath)).\n", stderr)
            exit(0)
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = LockItAppDelegate(instanceLock: instanceLock)
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
