import Cocoa
import CoreGraphics
import ScreenCaptureKit
import LockItCore

/// Feature 1: Safe, throttled Mini Live PiP Thumbnail capture of the pinned agent window
/// using macOS 14+ ScreenCaptureKit (`SCScreenshotManager`).
/// Strictly checks `CGPreflightScreenCaptureAccess()` first so it NEVER triggers an
/// unsolicited Screen Recording prompt while locked.
@MainActor
final class WindowPiPCaptureEngine {
    var onThumbnailUpdated: ((NSImage?) -> Void)?

    private var timer: Timer?
    private var targetPID: pid_t?
    private var isCapturing: Bool = false

    static var hasScreenRecordingPermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    static func requestScreenRecordingPermission() {
        _ = CGRequestScreenCaptureAccess()
    }

    func start(targetPID: pid_t, interval: TimeInterval = 2.0) {
        stop()
        guard Self.hasScreenRecordingPermission else {
            onThumbnailUpdated?(nil)
            return
        }
        self.targetPID = targetPID
        triggerCapture()

        let t = Timer.scheduledTimer(withTimeInterval: max(1.2, interval), repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.triggerCapture()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        self.timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        targetPID = nil
        isCapturing = false
        onThumbnailUpdated?(nil)
    }

    private func triggerCapture() {
        guard !isCapturing, let pid = targetPID, Self.hasScreenRecordingPermission else { return }
        isCapturing = true

        Task.detached(priority: .utility) { [weak self] in
            let capturedImage = await Self.captureThumbnail(forPID: pid)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isCapturing = false
                guard self.targetPID == pid else { return }
                self.onThumbnailUpdated?(capturedImage)
            }
        }
    }

    private nonisolated static func captureThumbnail(forPID pid: pid_t) async -> NSImage? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard let targetWindow = content.windows.first(where: { win in
                win.owningApplication?.processID == pid
                    && win.windowLayer == 0
                    && win.frame.width >= 120
                    && win.frame.height >= 80
            }) else {
                return nil
            }

            let filter = SCContentFilter(desktopIndependentWindow: targetWindow)
            let config = SCStreamConfiguration()
            let aspect = targetWindow.frame.width / max(1, targetWindow.frame.height)
            let targetHeight: CGFloat = 240
            let targetWidth = max(200, min(480, targetHeight * aspect))
            config.width = Int(targetWidth)
            config.height = Int(targetHeight)
            config.showsCursor = false
            config.scalesToFit = true

            let cgImage = try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: config
            )
            return NSImage(cgImage: cgImage, size: NSSize(width: targetWidth, height: targetHeight))
        } catch {
            return nil
        }
    }
}
