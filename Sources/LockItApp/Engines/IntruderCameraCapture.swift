import Foundation
@preconcurrency import AVFoundation
import LockItCore
import os

private final class SinglePhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let continuationLock: OSAllocatedUnfairLock<CheckedContinuation<Data?, Never>?>

    init(continuation: CheckedContinuation<Data?, Never>) {
        self.continuationLock = OSAllocatedUnfairLock(initialState: continuation)
    }

    func finish(with data: Data?) {
        let cont = continuationLock.withLock { current -> CheckedContinuation<Data?, Never>? in
            let c = current
            current = nil
            return c
        }
        cont?.resume(returning: data)
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        if error != nil {
            finish(with: nil)
            return
        }
        finish(with: photo.fileDataRepresentation())
    }
}

final class IntruderCameraCapture: @unchecked Sendable {
    private static let maxStoredCaptures = 20
    private static let warmUpNanoseconds: UInt64 = 600_000_000 // 0.6s auto-exposure warm-up

    private let sessionQueue = DispatchQueue(label: "com.fahri.LockIt.intruder.camera", qos: .utility)
    private let inFlightLock = OSAllocatedUnfairLock(initialState: false)

    static func authorizationStatus() -> AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .video)
    }

    static func authorizationSummary() -> String {
        switch authorizationStatus() {
        case .authorized: return "Camera Authorized (Built-in Only)"
        case .notDetermined: return "Not Requested (Opt-in)"
        case .denied: return "Camera Denied in System Settings"
        case .restricted: return "Camera Restricted"
        @unknown default: return "Unknown"
        }
    }

    static func requestAccessIfNeeded() async -> Bool {
        switch authorizationStatus() {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video)
        default:
            return false
        }
    }

    /// Opt-in single-frame intruder snapshot using strictly the Mac's built-in front camera
    /// (never Continuity Camera / iPhone). Returns the saved `0600` JPEG path, or `nil`.
    func captureSnapshot() async -> String? {
        guard Self.authorizationStatus() == .authorized else {
            return nil
        }

        let acquired = inFlightLock.withLock { busy -> Bool in
            if busy { return false }
            busy = true
            return true
        }
        guard acquired else { return nil }
        defer { inFlightLock.withLock { $0 = false } }

        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera],
            mediaType: .video,
            position: .front
        )
        guard let camera = discovery.devices.first else {
            return nil
        }

        let session = AVCaptureSession()
        session.beginConfiguration()
        session.sessionPreset = .medium

        guard let input = try? AVCaptureDeviceInput(device: camera),
              session.canAddInput(input) else {
            session.commitConfiguration()
            return nil
        }
        session.addInput(input)

        let photoOutput = AVCapturePhotoOutput()
        guard session.canAddOutput(photoOutput) else {
            session.commitConfiguration()
            return nil
        }
        session.addOutput(photoOutput)
        session.commitConfiguration()

        sessionQueue.sync {
            session.startRunning()
        }
        defer {
            sessionQueue.sync {
                if session.isRunning {
                    session.stopRunning()
                }
            }
        }

        // Wait 0.6s for sensor auto-exposure & white balance before firing shutter.
        try? await Task.sleep(nanoseconds: Self.warmUpNanoseconds)

        let jpegData: Data? = await withCheckedContinuation { continuation in
            let delegate = SinglePhotoCaptureDelegate(continuation: continuation)
            sessionQueue.async {
                let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                photoOutput.capturePhoto(with: settings, delegate: delegate)
            }
            // Safety timeout (4s) so continuation can never hang if hardware stalls.
            sessionQueue.asyncAfter(deadline: .now() + 4.0) {
                delegate.finish(with: nil)
            }
        }

        guard let jpegData, !jpegData.isEmpty else { return nil }
        return Self.saveAndPrune(jpegData: jpegData)
    }

    private static func saveAndPrune(jpegData: Data) -> String? {
        do {
            let dir = try AppPaths.ensureCapturesDirectory()
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
            let filename = "intruder-\(formatter.string(from: Date())).jpg"
            let fileURL = dir.appendingPathComponent(filename)

            try jpegData.write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)

            pruneCapturesDirectory(dir)
            return fileURL.path
        } catch {
            return nil
        }
    }

    private static func pruneCapturesDirectory(_ dir: URL) {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        let jpegs = urls.filter { $0.pathExtension.lowercased() == "jpg" }
        guard jpegs.count > maxStoredCaptures else { return }

        let sorted = jpegs.sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return lDate > rDate
        }
        for obsolete in sorted.dropFirst(maxStoredCaptures) {
            try? fm.removeItem(at: obsolete)
        }
    }
}
