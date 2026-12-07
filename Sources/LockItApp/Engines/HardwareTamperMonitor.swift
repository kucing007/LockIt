import Cocoa
import IOKit
import IOKit.usb
import os
import LockItCore

/// Feature 5: Hardware Anti-Tamper Monitor
/// Detects charger/AC unplug, newly plugged USB devices (via IOKit `IOUSBHostDevice`),
/// and newly attached external displays while LockIt is locked.
@MainActor
final class HardwareTamperMonitor {
    var onPowerUnplugged: (() -> Void)?
    var onUSBDeviceAttached: ((String) -> Void)?
    var onDisplayAttached: ((Int) -> Void)?

    private var isArmed: Bool = false
    private var watchPowerUnplug: Bool = false
    private var watchUSBAttach: Bool = false
    private var watchDisplayAttach: Bool = false

    private var wasOnACPower: Bool = false
    private var baselineDisplayIDs: Set<CGDirectDisplayID> = []

    private let usbQueue = DispatchQueue(label: "com.fahri.LockIt.usb.monitor", qos: .utility)

    private struct USBMonitorBox: @unchecked Sendable {
        var notifyPort: IONotificationPortRef?
        var iterator: io_iterator_t = 0
        var active: Bool = false
    }
    private let usbBox = OSAllocatedUnfairLock(initialState: USBMonitorBox())

    nonisolated deinit {
        teardownUSBMonitor()
    }

    func arm(
        initialOnACPower: Bool?,
        watchPowerUnplug: Bool,
        watchUSBAttach: Bool,
        watchDisplayAttach: Bool
    ) {
        disarm()
        self.isArmed = true
        self.watchPowerUnplug = watchPowerUnplug
        self.watchUSBAttach = watchUSBAttach
        self.watchDisplayAttach = watchDisplayAttach
        self.wasOnACPower = (initialOnACPower == true)
        self.baselineDisplayIDs = Self.currentDisplayIDs()

        if watchUSBAttach {
            installUSBMonitor()
        }
    }

    func disarm() {
        isArmed = false
        watchPowerUnplug = false
        watchUSBAttach = false
        watchDisplayAttach = false
        wasOnACPower = false
        baselineDisplayIDs.removeAll()
        teardownUSBMonitor()
    }

    /// Feed updated AC power state from `BatteryMonitor` callbacks / ticks.
    func handleBatteryUpdate(isOnACPower: Bool?) {
        guard isArmed, watchPowerUnplug, let nowOnAC = isOnACPower else { return }
        if wasOnACPower && !nowOnAC {
            wasOnACPower = false
            onPowerUnplugged?()
        } else if nowOnAC {
            wasOnACPower = true
        }
    }

    /// Call from `NSApplication.didChangeScreenParametersNotification`.
    func handleScreenParametersChanged() {
        guard isArmed, watchDisplayAttach else { return }
        let current = Self.currentDisplayIDs()
        let newlyAdded = current.subtracting(baselineDisplayIDs)
        baselineDisplayIDs = current
        if !newlyAdded.isEmpty {
            onDisplayAttached?(newlyAdded.count)
        }
    }

    private static func currentDisplayIDs() -> Set<CGDirectDisplayID> {
        var ids = Set<CGDirectDisplayID>()
        for screen in NSScreen.screens {
            if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                ids.insert(num.uint32Value)
            }
        }
        return ids
    }

    // MARK: - IOKit USB Attach Monitoring

    private nonisolated func installUSBMonitor() {
        usbQueue.async { [weak self] in
            guard let self else { return }
            guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
            IONotificationPortSetDispatchQueue(port, self.usbQueue)

            guard let matching = IOServiceMatching("IOUSBHostDevice") else {
                IONotificationPortDestroy(port)
                return
            }

            var iterator: io_iterator_t = 0
            let refcon = Unmanaged.passUnretained(self).toOpaque()
            let kr = IOServiceAddMatchingNotification(
                port,
                kIOFirstMatchNotification,
                matching,
                HardwareTamperMonitor.usbMatchedCallback,
                refcon,
                &iterator
            )
            guard kr == KERN_SUCCESS else {
                IONotificationPortDestroy(port)
                return
            }

            // Drain initial baseline devices already attached before lock started
            Self.drainUSBIterator(iterator, notify: false, owner: self)

            let oldBox = self.usbBox.withLockUnchecked { box -> USBMonitorBox in
                let prev = box
                box.notifyPort = port
                box.iterator = iterator
                box.active = true
                return prev
            }
            if oldBox.iterator != 0 {
                IOObjectRelease(oldBox.iterator)
            }
            if let oldPort = oldBox.notifyPort {
                IONotificationPortDestroy(oldPort)
            }
        }
    }

    private nonisolated func teardownUSBMonitor() {
        let old = usbBox.withLockUnchecked { box -> USBMonitorBox in
            let prev = box
            box.notifyPort = nil
            box.iterator = 0
            box.active = false
            return prev
        }
        if old.iterator != 0 {
            IOObjectRelease(old.iterator)
        }
        if let port = old.notifyPort {
            IONotificationPortDestroy(port)
        }
    }

    private nonisolated static let usbMatchedCallback: IOServiceMatchingCallback = { refcon, iterator in
        guard let refcon else { return }
        let owner = Unmanaged<HardwareTamperMonitor>.fromOpaque(refcon).takeUnretainedValue()
        let isActive = owner.usbBox.withLockUnchecked { $0.active }
        HardwareTamperMonitor.drainUSBIterator(iterator, notify: isActive, owner: owner)
    }

    private nonisolated static func drainUSBIterator(
        _ iterator: io_iterator_t,
        notify: Bool,
        owner: HardwareTamperMonitor
    ) {
        var service = IOIteratorNext(iterator)
        while service != 0 {
            if notify {
                let deviceName = Self.readUSBDeviceName(service)
                // Ignore virtual/internal Apple root hubs
                let lower = deviceName.lowercased()
                if !lower.contains("root hub") && !lower.contains("virtual") {
                    Task { @MainActor [weak owner] in
                        guard let owner, owner.isArmed, owner.watchUSBAttach else { return }
                        owner.onUSBDeviceAttached?(deviceName)
                    }
                }
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
    }

    private nonisolated static func readUSBDeviceName(_ service: io_service_t) -> String {
        if let prop = IORegistryEntryCreateCFProperty(service, "USB Product Name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
           !prop.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return prop.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let prop = IORegistryEntryCreateCFProperty(service, "kUSBProductString" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
           !prop.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return prop.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var nameBuf = [CChar](repeating: 0, count: 128)
        if IORegistryEntryGetName(service, &nameBuf) == KERN_SUCCESS {
            let raw = nameBuf.withUnsafeBufferPointer { ptr -> String in
                guard let base = ptr.baseAddress else { return "" }
                return String(cString: base)
            }
            if !raw.isEmpty { return raw }
        }
        return "External USB Device"
    }
}
