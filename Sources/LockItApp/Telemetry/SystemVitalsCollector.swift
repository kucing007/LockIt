import Foundation
import Darwin
import os
import LockItCore

final class SystemVitalsCollector: @unchecked Sendable {
    private struct CPUTickSample: Sendable {
        var user: UInt64
        var system: UInt64
        var idle: UInt64
        var nice: UInt64
    }

    private struct InterfaceByteCounter: Sendable {
        var rx: UInt32
        var tx: UInt32
    }

    private struct NetSample: Sendable {
        var timestamp: TimeInterval
        var counters: [String: InterfaceByteCounter]
    }

    private struct State: Sendable {
        var previousCPU: CPUTickSample?
        var previousNet: NetSample?
    }

    private let stateLock = OSAllocatedUnfairLock(initialState: State())

    init() {
        // Prime initial baselines so the first scheduled collect() produces meaningful rates.
        let cpu = Self.readCPUTicks()
        let net = NetSample(timestamp: CFAbsoluteTimeGetCurrent(), counters: Self.readNetworkCounters())
        stateLock.withLock { state in
            state.previousCPU = cpu
            state.previousNet = net
        }
    }

    func resetBaselines() {
        let cpu = Self.readCPUTicks()
        let net = NetSample(timestamp: CFAbsoluteTimeGetCurrent(), counters: Self.readNetworkCounters())
        stateLock.withLock { state in
            state.previousCPU = cpu
            state.previousNet = net
        }
    }

    func collect(
        batteryPercent: Int?,
        isOnACPower: Bool?,
        batteryWatts: Double?,
        batteryTimeRemainingMinutes: Int?
    ) -> SystemVitalsSnapshot {
        let nowMono = CFAbsoluteTimeGetCurrent()
        let currentCPU = Self.readCPUTicks()
        let currentNetCounters = Self.readNetworkCounters()
        let (memUsed, memTotal) = Self.readMemoryBytes()
        let thermal = Self.readThermalLevel()

        let (cpuPercent, rxRate, txRate): (Double, Double, Double) = stateLock.withLock { state in
            let cpuPct: Double
            if let currentCPU, let prevCPU = state.previousCPU {
                let userDelta = currentCPU.user &- prevCPU.user
                let sysDelta = currentCPU.system &- prevCPU.system
                let idleDelta = currentCPU.idle &- prevCPU.idle
                let niceDelta = currentCPU.nice &- prevCPU.nice
                let active = userDelta &+ sysDelta &+ niceDelta
                let total = active &+ idleDelta
                cpuPct = total > 0 ? (Double(active) / Double(total)) * 100.0 : 0.0
            } else {
                cpuPct = 0.0
            }
            if let currentCPU {
                state.previousCPU = currentCPU
            }

            var rxPerSec = 0.0
            var txPerSec = 0.0
            if let prevNet = state.previousNet {
                let elapsed = nowMono - prevNet.timestamp
                if elapsed >= 0.1 {
                    var totalRxDelta: UInt64 = 0
                    var totalTxDelta: UInt64 = 0
                    for (iface, curr) in currentNetCounters {
                        guard let prev = prevNet.counters[iface] else { continue }
                        // UInt32 wrapping subtraction handles 4 GiB counter wrap cleanly.
                        totalRxDelta &+= UInt64(curr.rx &- prev.rx)
                        totalTxDelta &+= UInt64(curr.tx &- prev.tx)
                    }
                    rxPerSec = Double(totalRxDelta) / elapsed
                    txPerSec = Double(totalTxDelta) / elapsed
                }
            }
            state.previousNet = NetSample(timestamp: nowMono, counters: currentNetCounters)

            return (cpuPct, rxPerSec, txPerSec)
        }

        return SystemVitalsSnapshot(
            timestamp: Date(),
            hostCpuPercent: cpuPercent,
            memoryUsedBytes: memUsed,
            memoryTotalBytes: memTotal,
            networkRxBytesPerSec: rxRate,
            networkTxBytesPerSec: txRate,
            batteryPercent: batteryPercent,
            isOnACPower: isOnACPower,
            batteryWatts: batteryWatts,
            batteryTimeRemainingMinutes: batteryTimeRemainingMinutes,
            thermalLevel: thermal
        )
    }

    // MARK: - Darwin / Mach Telemetry Readers

    private static func readCPUTicks() -> CPUTickSample? {
        var loadInfo = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }

        let result = withUnsafeMutablePointer(to: &loadInfo) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(host, HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        return CPUTickSample(
            user: UInt64(loadInfo.cpu_ticks.0),
            system: UInt64(loadInfo.cpu_ticks.1),
            idle: UInt64(loadInfo.cpu_ticks.2),
            nice: UInt64(loadInfo.cpu_ticks.3)
        )
    }

    private static func readMemoryBytes() -> (used: UInt64, total: UInt64) {
        let total = ProcessInfo.processInfo.physicalMemory
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }

        var pageSize: vm_size_t = 0
        guard host_page_size(host, &pageSize) == KERN_SUCCESS, pageSize > 0 else {
            return (0, total)
        }

        var vmStats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let result = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(host, HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            return (0, total)
        }

        // Matches Activity Monitor's "Memory Used": App Memory + Wired + Compressed.
        let internalPages = UInt64(vmStats.internal_page_count)
        let purgeablePages = UInt64(vmStats.purgeable_count)
        let appPages = internalPages > purgeablePages ? (internalPages - purgeablePages) : 0
        let wiredPages = UInt64(vmStats.wire_count)
        let compressedPages = UInt64(vmStats.compressor_page_count)
        let used = min(total, (appPages &+ wiredPages &+ compressedPages) &* UInt64(pageSize))
        return (used, total)
    }

    private static func readThermalLevel() -> ThermalLevel {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .nominal
        }
    }

    private static func readNetworkCounters() -> [String: InterfaceByteCounter] {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>? = nil
        guard getifaddrs(&ifaddrPtr) == 0, let firstAddr = ifaddrPtr else {
            return [:]
        }
        defer { freeifaddrs(ifaddrPtr) }

        var primaryCounters: [String: InterfaceByteCounter] = [:]
        var fallbackCounters: [String: InterfaceByteCounter] = [:]

        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }

            guard let addr = current.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_LINK),
                  let dataPtr = current.pointee.ifa_data else {
                continue
            }

            let flags = current.pointee.ifa_flags
            let isUp = (flags & UInt32(IFF_UP)) != 0
            let isRunning = (flags & UInt32(IFF_RUNNING)) != 0
            let isLoopback = (flags & UInt32(IFF_LOOPBACK)) != 0
            guard isUp && isRunning && !isLoopback else { continue }

            let name = String(cString: current.pointee.ifa_name)
            // Skip Apple internal peer-to-peer / tunnel / virtual interfaces to avoid double-counting.
            if name.hasPrefix("lo") || name.hasPrefix("awdl") || name.hasPrefix("llw")
                || name.hasPrefix("utun") || name.hasPrefix("anpi") || name.hasPrefix("gif")
                || name.hasPrefix("stf") || name.hasPrefix("ap") {
                continue
            }

            let ifData = dataPtr.assumingMemoryBound(to: if_data.self).pointee
            let counter = InterfaceByteCounter(rx: ifData.ifi_ibytes, tx: ifData.ifi_obytes)

            if name.hasPrefix("en") || name.hasPrefix("pdp_ip") {
                primaryCounters[name] = counter
            } else {
                fallbackCounters[name] = counter
            }
        }

        return primaryCounters.isEmpty ? fallbackCounters : primaryCounters
    }
}
