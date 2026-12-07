import Foundation
import IOKit
import IOKit.ps

struct BatteryStatus: Sendable, Equatable {
    let percent: Int?
    let isOnACPower: Bool?
    /// Signed battery wattage from AppleSmartBattery (negative = discharging, positive = charging).
    let batteryWatts: Double?
    let timeRemainingMinutes: Int?

    init(
        percent: Int?,
        isOnACPower: Bool?,
        batteryWatts: Double? = nil,
        timeRemainingMinutes: Int? = nil
    ) {
        self.percent = percent
        self.isOnACPower = isOnACPower
        self.batteryWatts = batteryWatts
        self.timeRemainingMinutes = timeRemainingMinutes
    }
}

private func iopsPowerSourceCallback(_ context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    let monitor = Unmanaged<BatteryMonitor>.fromOpaque(context).takeUnretainedValue()
    Task { @MainActor in
        monitor.handlePowerSourceNotification()
    }
}

@MainActor
final class BatteryMonitor {
    private var runLoopSource: CFRunLoopSource?
    private var fallbackTimer: Timer?
    private var onUpdate: ((BatteryStatus) -> Void)?

    func currentStatus() -> BatteryStatus {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            return BatteryStatus(percent: nil, isOnACPower: nil)
        }

        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any] else {
                continue
            }
            // Strictly match ONLY the Mac's built-in battery so Bluetooth mice/keyboards/UPS
            // can never trigger false low-battery lock escalations.
            let type = desc[kIOPSTypeKey as String] as? String
            guard type == (kIOPSInternalBatteryType as String) else {
                continue
            }

            let current = desc[kIOPSCurrentCapacityKey as String] as? Int
            let maxCap = desc[kIOPSMaxCapacityKey as String] as? Int
            let percent: Int?
            if let current, let maxCap, maxCap > 0 {
                percent = max(0, min(100, Int((Double(current) / Double(maxCap)) * 100.0)))
            } else {
                percent = current
            }

            let powerState = desc[kIOPSPowerSourceStateKey as String] as? String
            let isOnAC = powerState.map { $0 == (kIOPSACPowerValue as String) }

            let smart = Self.readSmartBatteryDetails()
            var etaMinutes = smart.timeRemainingMinutes
            if etaMinutes == nil {
                if let psTime = desc[kIOPSTimeToEmptyKey as String] as? Int, psTime > 0 && psTime < 65_535 {
                    etaMinutes = psTime
                }
            }
            if isOnAC == true {
                etaMinutes = nil
            }

            return BatteryStatus(
                percent: percent,
                isOnACPower: isOnAC,
                batteryWatts: smart.watts,
                timeRemainingMinutes: etaMinutes
            )
        }

        // Desktop Mac without internal battery (always AC power).
        return BatteryStatus(percent: nil, isOnACPower: true, batteryWatts: nil, timeRemainingMinutes: nil)
    }

    /// Starts event-driven `IOPSNotificationCreateRunLoopSource` monitoring plus a gentle fallback timer
    /// for wattage/ETA refreshes. Deliberately does NOT fire `onUpdate` synchronously inside `startMonitoring`
    /// so callers can pre-check `currentStatus()` before engaging a lock session.
    func startMonitoring(interval: TimeInterval = 30.0, onUpdate: @escaping (BatteryStatus) -> Void) {
        stopMonitoring()
        self.onUpdate = onUpdate

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource(iopsPowerSourceCallback, selfPtr)?.takeRetainedValue() {
            runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }

        fallbackTimer = Timer.scheduledTimer(withTimeInterval: max(5.0, interval), repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.onUpdate?(self.currentStatus())
            }
        }
    }

    func stopMonitoring() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        fallbackTimer?.invalidate()
        fallbackTimer = nil
        onUpdate = nil
    }

    fileprivate func handlePowerSourceNotification() {
        onUpdate?(currentStatus())
    }

    private static func readSmartBatteryDetails() -> (watts: Double?, timeRemainingMinutes: Int?) {
        let matching = IOServiceMatching("AppleSmartBattery")
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return (nil, nil) }
        defer { IOObjectRelease(service) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let props = propsRef?.takeRetainedValue() as? [String: Any] else {
            return (nil, nil)
        }

        var watts: Double? = nil
        if let voltageNum = props["Voltage"] as? NSNumber,
           let amperageNum = props["InstantAmperage"] as? NSNumber {
            let voltageMV = Double(voltageNum.int64Value)
            // Apple Silicon stores discharging InstantAmperage as signed two's-complement 64-bit integer.
            let amperageMA = Double(Int64(bitPattern: amperageNum.uint64Value))
            let computed = (voltageMV * amperageMA) / 1_000_000.0
            if computed.isFinite && abs(computed) <= 250.0 {
                watts = computed
            }
        }

        var etaMinutes: Int? = nil
        if let avgEmpty = props["AvgTimeToEmpty"] as? Int, avgEmpty > 0 && avgEmpty < 65_535 {
            etaMinutes = avgEmpty
        } else if let remaining = props["TimeRemaining"] as? Int, remaining > 0 && remaining < 65_535 {
            etaMinutes = remaining
        }

        return (watts, etaMinutes)
    }
}
