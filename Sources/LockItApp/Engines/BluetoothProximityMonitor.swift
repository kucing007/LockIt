import Foundation
import IOBluetooth

@MainActor
final class BluetoothProximityMonitor: NSObject {
    private var targetAddressNormalized: String?
    private var graceSeconds: TimeInterval = 15.0
    private var onDeviceDisconnectedAway: (@MainActor () -> Void)?

    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotification: IOBluetoothUserNotification?
    private var graceTimer: Timer?
    private var pollTimer: Timer?
    private var wasConnected: Bool = false
    private var hasTriggeredForCurrentDisconnect: Bool = false

    nonisolated static func pairedDevices() -> [(address: String, name: String)] {
        guard let rawDevices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else {
            return []
        }
        var seen: Set<String> = []
        var result: [(address: String, name: String)] = []
        for device in rawDevices {
            guard let address = device.addressString, !address.isEmpty else { continue }
            let key = normalizeAddress(address)
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            let displayName = device.nameOrAddress ?? address
            result.append((address: address, name: displayName))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    nonisolated static func fetchPairedDevicesAsync() async -> [(address: String, name: String)] {
        await Task.detached(priority: .userInitiated) {
            Self.pairedDevices()
        }.value
    }

    func startMonitoring(
        deviceAddress: String,
        graceSeconds: TimeInterval = 15.0,
        onDeviceDisconnectedAway: @escaping @MainActor () -> Void
    ) {
        stopMonitoring()

        let normalized = Self.normalizeAddress(deviceAddress)
        guard !normalized.isEmpty else { return }

        self.targetAddressNormalized = normalized
        self.graceSeconds = max(3.0, graceSeconds)
        self.onDeviceDisconnectedAway = onDeviceDisconnectedAway
        self.hasTriggeredForCurrentDisconnect = false

        connectNotification = IOBluetoothDevice.register(
            forConnectNotifications: self,
            selector: #selector(handleBluetoothConnect(_:device:))
        )

        if let device = findTargetDevice(normalizedAddress: normalized) {
            wasConnected = device.isConnected()
            if wasConnected {
                attachDisconnectObserver(to: device)
            }
        } else {
            wasConnected = false
        }

        // Gentle 5s poll catches silent audio-profile/BLE disconnects where IOBluetooth skips a callback.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.evaluateConnectionState()
            }
        }
    }

    func stopMonitoring() {
        connectNotification?.unregister()
        connectNotification = nil
        disconnectNotification?.unregister()
        disconnectNotification = nil
        graceTimer?.invalidate()
        graceTimer = nil
        pollTimer?.invalidate()
        pollTimer = nil
        targetAddressNormalized = nil
        onDeviceDisconnectedAway = nil
        wasConnected = false
        hasTriggeredForCurrentDisconnect = false
    }

    private func attachDisconnectObserver(to device: IOBluetoothDevice) {
        disconnectNotification?.unregister()
        disconnectNotification = device.register(
            forDisconnectNotification: self,
            selector: #selector(handleBluetoothDisconnect(_:device:))
        )
    }

    private func findTargetDevice(normalizedAddress: String) -> IOBluetoothDevice? {
        guard let rawDevices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else {
            return nil
        }
        return rawDevices.first { dev in
            guard let addr = dev.addressString else { return false }
            return Self.normalizeAddress(addr) == normalizedAddress
        }
    }

    private func evaluateConnectionState() {
        guard let targetAddressNormalized,
              let device = findTargetDevice(normalizedAddress: targetAddressNormalized) else {
            return
        }
        let connectedNow = device.isConnected()
        if connectedNow {
            if !wasConnected {
                handleConnected(device: device)
            }
        } else if wasConnected {
            handleDisconnected()
        }
    }

    private func handleConnected(device: IOBluetoothDevice) {
        wasConnected = true
        hasTriggeredForCurrentDisconnect = false
        graceTimer?.invalidate()
        graceTimer = nil
        attachDisconnectObserver(to: device)
    }

    private func handleDisconnected() {
        guard wasConnected else { return }
        wasConnected = false
        guard !hasTriggeredForCurrentDisconnect else { return }

        graceTimer?.invalidate()
        graceTimer = Timer.scheduledTimer(withTimeInterval: graceSeconds, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Re-verify device is still disconnected after grace window.
                if let addr = self.targetAddressNormalized,
                   let device = self.findTargetDevice(normalizedAddress: addr),
                   device.isConnected() {
                    self.handleConnected(device: device)
                    return
                }
                self.graceTimer = nil
                self.hasTriggeredForCurrentDisconnect = true
                self.onDeviceDisconnectedAway?()
            }
        }
    }

    @objc nonisolated private func handleBluetoothConnect(
        _ notification: IOBluetoothUserNotification?,
        device: IOBluetoothDevice?
    ) {
        let addr = device?.addressString
        Task { @MainActor [weak self] in
            guard let self,
                  let addr,
                  let target = self.targetAddressNormalized,
                  Self.normalizeAddress(addr) == target,
                  let matched = self.findTargetDevice(normalizedAddress: target) else {
                return
            }
            self.handleConnected(device: matched)
        }
    }

    @objc nonisolated private func handleBluetoothDisconnect(
        _ notification: IOBluetoothUserNotification?,
        device: IOBluetoothDevice?
    ) {
        let addr = device?.addressString
        Task { @MainActor [weak self] in
            guard let self,
                  let addr,
                  let target = self.targetAddressNormalized,
                  Self.normalizeAddress(addr) == target else {
                return
            }
            self.handleDisconnected()
        }
    }

    private nonisolated static func normalizeAddress(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: ":", with: "-")
    }
}
