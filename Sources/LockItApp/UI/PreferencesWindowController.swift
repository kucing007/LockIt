import Cocoa
import SwiftUI
import AVFoundation
import LockItCore

enum PreferencesTab: String, Hashable, CaseIterable, Identifiable {
    case general = "General"
    case protection = "Protection"
    case agentsAlerts = "Agents & Alerts"
    case remoteGuards = "Remote & Guards"
    case tamperLog = "Tamper Log"
    case permissions = "Permissions"

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .general: return "gearshape.fill"
        case .protection: return "shield.lefthalf.filled"
        case .agentsAlerts: return "cpu.fill"
        case .remoteGuards: return "antenna.radiowaves.left.and.right"
        case .tamperLog: return "list.bullet.rectangle.fill"
        case .permissions: return "checkmark.shield.fill"
        }
    }

    var accentColor: Color {
        switch self {
        case .general: return .indigo
        case .protection: return .cyan
        case .agentsAlerts: return .purple
        case .remoteGuards: return .teal
        case .tamperLog: return .orange
        case .permissions: return .green
        }
    }

    var subtitle: String {
        switch self {
        case .general:
            return "Lock defaults, quick profiles, global hotkeys, and CLI / MCP integration."
        case .protection:
            return "Privacy dimming, tamper & battery guards, Space/Focus protection, and safeguards."
        case .agentsAlerts:
            return "Agent discovery, live log tail/PiP, stuck/runaway watchdog, alerts, and webhooks."
        case .remoteGuards:
            return "USB & charger anti-tamper guards, Tailscale/LAN remote web dashboard, and Telegram bot."
        case .tamperLog:
            return "Chronological log of blocked inputs, hardware tamper, escalations, and captures."
        case .permissions:
            return "Accessibility trust, code signing identity, biometrics, camera, and Bluetooth."
        }
    }
}

private struct SidebarBackdropView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .withinWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = .sidebar
        nsView.blendingMode = .withinWindow
        nsView.state = .active
    }
}

private struct SidebarNavRow: View {
    let tab: PreferencesTab
    let isSelected: Bool
    var badgeCount: Int = 0
    var statusDotColor: Color? = nil
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isSelected ? tab.accentColor : tab.accentColor.opacity(0.18))
                        .frame(width: 24, height: 24)
                    Image(systemName: tab.iconName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isSelected ? .white : tab.accentColor)
                }

                Text(tab.rawValue)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)

                Spacer(minLength: 4)

                if badgeCount > 0 {
                    Text(badgeCount > 99 ? "99+" : "\(badgeCount)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.orange))
                } else if let dotColor = statusDotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 7, height: 7)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.accentColor.opacity(0.20)
                            : (isHovering ? Color.primary.opacity(0.07) : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                isSelected ? Color.accentColor.opacity(0.35) : Color.clear,
                                lineWidth: 1
                            )
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

private struct HotkeyPickerRow: View {
    let title: String
    let spec: HotkeySpec
    let onChange: (HotkeySpec) -> Void

    @State private var useCtrl: Bool
    @State private var useOpt: Bool
    @State private var useShift: Bool
    @State private var useCmd: Bool
    @State private var selectedKeyCode: UInt16

    init(title: String, spec: HotkeySpec, onChange: @escaping (HotkeySpec) -> Void) {
        self.title = title
        self.spec = spec
        self.onChange = onChange
        _useCtrl = State(initialValue: spec.modifiers.contains(.control))
        _useOpt = State(initialValue: spec.modifiers.contains(.option))
        _useShift = State(initialValue: spec.modifiers.contains(.shift))
        _useCmd = State(initialValue: spec.modifiers.contains(.command))
        _selectedKeyCode = State(initialValue: spec.keyCode)
    }

    private var activeModifierCount: Int {
        [useCtrl, useOpt, useShift, useCmd].filter { $0 }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Text(spec.displayLabel)
                    .font(.system(size: 12, weight: .bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.secondary.opacity(0.16)))
            }

            HStack(spacing: 10) {
                // Disable removing a checked modifier when at minimum 2 modifiers so checkboxes never desync from spec.
                Toggle("⌃ Ctrl", isOn: $useCtrl)
                    .toggleStyle(.checkbox)
                    .disabled(useCtrl && activeModifierCount <= 2)
                Toggle("⌥ Opt", isOn: $useOpt)
                    .toggleStyle(.checkbox)
                    .disabled(useOpt && activeModifierCount <= 2)
                Toggle("⇧ Shift", isOn: $useShift)
                    .toggleStyle(.checkbox)
                    .disabled(useShift && activeModifierCount <= 2)
                Toggle("⌘ Cmd", isOn: $useCmd)
                    .toggleStyle(.checkbox)
                    .disabled(useCmd && activeModifierCount <= 2)

                Spacer()

                Picker("Key", selection: $selectedKeyCode) {
                    ForEach(HotkeySpec.presetKeyChoices, id: \.keyCode) { item in
                        Text(item.label).tag(item.keyCode)
                    }
                }
                .labelsHidden()
                .frame(width: 68)
            }
            .onChange(of: useCtrl) { _, _ in emitIfValid() }
            .onChange(of: useOpt) { _, _ in emitIfValid() }
            .onChange(of: useShift) { _, _ in emitIfValid() }
            .onChange(of: useCmd) { _, _ in emitIfValid() }
            .onChange(of: selectedKeyCode) { _, _ in emitIfValid() }
            .onChange(of: spec) { _, updated in
                syncFromSpec(updated)
            }
        }
    }

    private func syncFromSpec(_ updated: HotkeySpec) {
        let nextCtrl = updated.modifiers.contains(.control)
        let nextOpt = updated.modifiers.contains(.option)
        let nextShift = updated.modifiers.contains(.shift)
        let nextCmd = updated.modifiers.contains(.command)
        if useCtrl != nextCtrl { useCtrl = nextCtrl }
        if useOpt != nextOpt { useOpt = nextOpt }
        if useShift != nextShift { useShift = nextShift }
        if useCmd != nextCmd { useCmd = nextCmd }
        if selectedKeyCode != updated.keyCode { selectedKeyCode = updated.keyCode }
    }

    private func emitIfValid() {
        var mods: HotkeyModifiers = []
        if useCtrl { mods.insert(.control) }
        if useOpt { mods.insert(.option) }
        if useShift { mods.insert(.shift) }
        if useCmd { mods.insert(.command) }
        guard activeModifierCount >= 2 else {
            syncFromSpec(spec)
            return
        }
        let label = HotkeySpec.presetKeyChoices.first(where: { $0.keyCode == selectedKeyCode })?.label ?? "L"
        let next = HotkeySpec(keyCode: selectedKeyCode, modifiers: mods, keyLabel: label)
        if next != spec {
            onChange(next)
        }
    }
}

@MainActor
@Observable
final class PreferencesViewModel {
    var selectedTab: PreferencesTab = .general
}

struct PreferencesRootView: View {
    var coordinator: LockCoordinator
    @Bindable var viewModel: PreferencesViewModel

    @State private var webhookInput: String = ""
    @State private var webhookStatusText: String? = nil
    @State private var isTestingWebhook: Bool = false
    @State private var telegramTokenInput: String = ""
    @State private var telegramChatIDInput: String = ""
    @State private var telegramStatusText: String? = nil
    @State private var isTestingTelegram: Bool = false
    @State private var copiedLabel: String? = nil
    @State private var cameraAuthStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)

    var body: some View {
        HStack(spacing: 0) {
            // Left Sidebar (never overflows into a toolbar chevron on macOS 26/27)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 9) {
                    AppBrandIconView(size: 30, cornerRadius: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("LockIt")
                            .font(.system(size: 13.5, weight: .bold))
                        Text("Settings")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 14)
                .padding(.bottom, 10)

                VStack(spacing: 3) {
                    ForEach(PreferencesTab.allCases) { tab in
                        SidebarNavRow(
                            tab: tab,
                            isSelected: viewModel.selectedTab == tab,
                            badgeCount: tab == .tamperLog ? coordinator.unreadTamperCount : 0,
                            statusDotColor: tab == .permissions
                                ? (coordinator.accessibilityGranted ? .green : .orange)
                                : nil
                        ) {
                            viewModel.selectedTab = tab
                        }
                    }
                }
                .padding(.horizontal, 10)

                Spacer()

                Divider()
                    .padding(.horizontal, 12)

                HStack(spacing: 6) {
                    Circle()
                        .fill(coordinator.signingIsPersistent ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text("v\(LockItVersion.current) • \(coordinator.signingIsPersistent ? "Local Cert" : "Ad-Hoc")")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .frame(width: 196)
            .frame(maxHeight: .infinity)
            .background(SidebarBackdropView())

            Rectangle()
                .fill(Color.primary.opacity(0.10))
                .frame(width: 1)

            // Right Detail Pane
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(viewModel.selectedTab.rawValue)
                            .font(.system(size: 18, weight: .bold))
                        Text(viewModel.selectedTab.subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 12)

                Divider()

                Group {
                    switch viewModel.selectedTab {
                    case .general:
                        generalTab
                    case .protection:
                        protectionTab
                    case .agentsAlerts:
                        agentsAlertsTab
                    case .remoteGuards:
                        remoteGuardsTab
                    case .tamperLog:
                        tamperLogTab
                    case .permissions:
                        permissionsTab
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            syncLocalInputs()
        }
        .onChange(of: viewModel.selectedTab) { _, newTab in
            if newTab == .tamperLog {
                coordinator.markTamperLogRead()
            } else if newTab == .protection {
                if coordinator.settings.bluetoothAutoLockDeviceAddress != nil {
                    coordinator.refreshPairedBluetoothDevices()
                }
            } else if newTab == .permissions {
                coordinator.refreshPermissions()
                cameraAuthStatus = AVCaptureDevice.authorizationStatus(for: .video)
            } else if newTab == .agentsAlerts {
                syncLocalInputs()
                coordinator.refreshAgentsNow()
            }
        }
    }

    private func syncLocalInputs() {
        cameraAuthStatus = AVCaptureDevice.authorizationStatus(for: .video)
    }

    private func copyToPasteboard(_ value: String, tag: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        copiedLabel = tag
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            if copiedLabel == tag {
                copiedLabel = nil
            }
        }
    }

    // MARK: - Tab 1: General

    private var generalTab: some View {
        Form {
            Section("Lock Defaults") {
                Picker("Default Visual Mode", selection: Binding(
                    get: { coordinator.settings.defaultMode },
                    set: { val in coordinator.updateSettings { $0.defaultMode = val } }
                )) {
                    ForEach(VisualMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                Toggle("Strict Input Lock (block synthetic PID > 0 events too)", isOn: Binding(
                    get: { coordinator.settings.strictInputLock },
                    set: { val in coordinator.updateSettings { $0.strictInputLock = val } }
                ))

                Toggle("Launch LockIt at Login", isOn: Binding(
                    get: { coordinator.settings.launchAtLogin },
                    set: { val in coordinator.updateSettings { $0.launchAtLogin = val } }
                ))

                Toggle("Show Welcome & Tutorial on Launch", isOn: Binding(
                    get: { coordinator.settings.showWelcomeOnLaunch },
                    set: { val in coordinator.updateSettings { $0.showWelcomeOnLaunch = val } }
                ))

                Toggle("Show Session Summary HUD after Unlock", isOn: Binding(
                    get: { coordinator.settings.showPostUnlockSummary },
                    set: { val in coordinator.updateSettings { $0.showPostUnlockSummary = val } }
                ))

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Welcome Guide & Short Tutorial")
                        Text("Reopen the quick tour of Menu Bar, Lock Modes, and Agent Discovery.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Open Tutorial…") {
                        coordinator.onOpenOnboarding?()
                    }
                }
            }

            Section("Smart Lock Profiles") {
                ForEach(coordinator.settings.profiles) { profile in
                    HStack(spacing: 10) {
                        Image(systemName: profile.iconName)
                            .foregroundStyle(profile.visualMode == .blur ? .cyan : .indigo)
                            .frame(width: 18)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(profile.name)
                                .font(.system(size: 12, weight: .semibold))
                            Text(profileSummary(profile))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        if coordinator.settings.activeProfileId == profile.id {
                            Text("ACTIVE")
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(.cyan)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule(style: .circular).fill(Color.cyan.opacity(0.16)))
                        }
                    }
                }
            }

            Section("Global Hotkeys (require ≥ 2 modifiers)") {
                HotkeyPickerRow(
                    title: "Lock / Unlock (Touch ID)",
                    spec: coordinator.settings.lockHotkey
                ) { updated in
                    coordinator.updateSettings { $0.lockHotkey = updated }
                }

                HotkeyPickerRow(
                    title: "Quick Lock in Privacy Blur",
                    spec: coordinator.settings.blurLockHotkey
                ) { updated in
                    coordinator.updateSettings { $0.blurLockHotkey = updated }
                }

                if coordinator.settings.lockHotkey == coordinator.settings.blurLockHotkey {
                    Label("Lock and Privacy Blur shortcuts cannot be identical. Pick a different key.", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.orange)
                }

                if let warning = coordinator.hotkeyWarningMessage, !warning.isEmpty {
                    Label(warning, systemImage: "exclamationmark.circle.fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.red)
                }
            }

            Section("Companion CLI, Hooks & MCP") {
                LabeledContent("Socket Path") {
                    HStack(spacing: 6) {
                        Text(AppPaths.socketPath)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Button(copiedLabel == "socket" ? "Copied" : "Copy") {
                            copyToPasteboard(AppPaths.socketPath, tag: "socket")
                        }
                        .controlSize(.small)
                    }
                }

                LabeledContent("Claude / Codex Hook") {
                    HStack(spacing: 6) {
                        let hookCmd = "lockit agent update --id agent --name \"Claude Code\" --state running --status \"Working\""
                        Text(hookCmd)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Button(copiedLabel == "hook" ? "Copied" : "Copy") {
                            copyToPasteboard(hookCmd, tag: "hook")
                        }
                        .controlSize(.small)
                    }
                }

                LabeledContent("MCP Server Command") {
                    HStack(spacing: 6) {
                        Text("lockit mcp")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Button(copiedLabel == "mcp" ? "Copied" : "Copy") {
                            copyToPasteboard("lockit mcp", tag: "mcp")
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Tab 2: Protection

    private var protectionTab: some View {
        Form {
            Section("Privacy Blur Dimming") {
                Toggle("Dim built-in display in Privacy Blur mode", isOn: Binding(
                    get: { coordinator.settings.dimDisplayInBlur },
                    set: { val in coordinator.updateSettings { $0.dimDisplayInBlur = val } }
                ))

                HStack {
                    Text("Dimmed Brightness")
                    Slider(
                        value: Binding(
                            get: { Double(coordinator.settings.dimBrightnessLevel) },
                            set: { val in coordinator.updateSettings { $0.dimBrightnessLevel = Float(val) } }
                        ),
                        in: 0.02...0.50
                    )
                    Text("\(Int(coordinator.settings.dimBrightnessLevel * 100))%")
                        .font(.system(size: 11, design: .monospaced))
                        .monospacedDigit()
                        .frame(width: 38, alignment: .trailing)
                }
                .disabled(!coordinator.settings.dimDisplayInBlur)
            }

            Section("Tamper & Battery Guards") {
                Toggle("Auto-escalate to macOS Lock Screen on heavy tamper", isOn: Binding(
                    get: { coordinator.settings.autoEscalateOnHeavyTamper },
                    set: { val in coordinator.updateSettings { $0.autoEscalateOnHeavyTamper = val } }
                ))

                Stepper(
                    value: Binding(
                        get: { coordinator.settings.tamperEscalationThreshold },
                        set: { val in coordinator.updateSettings { $0.tamperEscalationThreshold = val } }
                    ),
                    in: 2...25
                ) {
                    Text("Escalate after \(coordinator.settings.tamperEscalationThreshold) tamper events in 60s")
                }
                .disabled(!coordinator.settings.autoEscalateOnHeavyTamper)

                Toggle("Auto-escalate to macOS Lock Screen on critical battery", isOn: Binding(
                    get: { coordinator.settings.lowBatteryGuardEnabled },
                    set: { val in coordinator.updateSettings { $0.lowBatteryGuardEnabled = val } }
                ))

                Stepper(
                    value: Binding(
                        get: { coordinator.settings.lowBatteryThresholdPercent },
                        set: { val in coordinator.updateSettings { $0.lowBatteryThresholdPercent = val } }
                    ),
                    in: 5...30
                ) {
                    Text("Escalate at ≤ \(coordinator.settings.lowBatteryThresholdPercent)% while unplugged")
                }
                .disabled(!coordinator.settings.lowBatteryGuardEnabled)
            }

            Section("Space, Window & Capture Safeguards") {
                Toggle("Non-Pinned Space Auto-Blur Curtain", isOn: Binding(
                    get: { coordinator.settings.pinSpaceAutoBlur },
                    set: { val in coordinator.updateSettings { $0.pinSpaceAutoBlur = val } }
                ))

                Toggle("Focus Guard (re-activate pinned app if focus is stolen)", isOn: Binding(
                    get: { coordinator.settings.focusGuardEnabled },
                    set: { val in coordinator.updateSettings { $0.focusGuardEnabled = val } }
                ))

                Toggle("Spotlight Cutout (blur everything around pinned window)", isOn: Binding(
                    get: { coordinator.settings.spotlightCutoutEnabled },
                    set: { val in coordinator.updateSettings { $0.spotlightCutoutEnabled = val } }
                ))

                Toggle("Strict Kiosk Mode (hide Dock/Menu Bar & ⌘Tab in Strict Blur)", isOn: Binding(
                    get: { coordinator.settings.strictKioskMode },
                    set: { val in coordinator.updateSettings { $0.strictKioskMode = val } }
                ))

                Toggle("Hide Watch overlay from agent screen captures", isOn: Binding(
                    get: { coordinator.settings.hideWatchOverlayFromScreenCapture },
                    set: { val in coordinator.updateSettings { $0.hideWatchOverlayFromScreenCapture = val } }
                ))

                HStack {
                    Text("Focus / DND Shortcut Name")
                    Spacer()
                    TextField(
                        "",
                        text: Binding(
                            get: { coordinator.settings.dndShortcutName ?? "" },
                            set: { raw in
                                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                                coordinator.updateSettings { $0.dndShortcutName = trimmed.isEmpty ? nil : trimmed }
                            }
                        ),
                        prompt: Text(verbatim: "Optional Apple Shortcut name")
                    )
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                }
            }

            Section("Intruder Capture & Walk-Away Auto-Lock") {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Capture built-in camera snapshot on failed unlock / heavy tamper", isOn: Binding(
                        get: { coordinator.settings.intruderSnapshotEnabled },
                        set: { val in coordinator.updateSettings { $0.intruderSnapshotEnabled = val } }
                    ))
                    Text("Opt-in local 0600 storage only (latest 20 kept). Uses built-in FaceTime camera only — never hijacks iPhone Continuity Camera.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Picker("Bluetooth Walk-Away Device", selection: Binding<String>(
                        get: { coordinator.settings.bluetoothAutoLockDeviceAddress ?? "" },
                        set: { addr in
                            if addr.isEmpty {
                                coordinator.updateSettings {
                                    $0.bluetoothAutoLockDeviceAddress = nil
                                    $0.bluetoothAutoLockDeviceName = nil
                                }
                            } else {
                                let name = coordinator.pairedBluetoothDevices.first(where: { $0.address == addr })?.name ?? addr
                                coordinator.updateSettings {
                                    $0.bluetoothAutoLockDeviceAddress = addr
                                    $0.bluetoothAutoLockDeviceName = name
                                }
                            }
                        }
                    )) {
                        Text("Disabled").tag("")
                        ForEach(coordinator.pairedBluetoothDevices, id: \.address) { dev in
                            Text(dev.name).tag(dev.address)
                        }
                        if let savedAddr = coordinator.settings.bluetoothAutoLockDeviceAddress,
                           !savedAddr.isEmpty,
                           !coordinator.pairedBluetoothDevices.contains(where: { $0.address == savedAddr }) {
                            Text(coordinator.settings.bluetoothAutoLockDeviceName ?? savedAddr).tag(savedAddr)
                        }
                    }

                    Button("Refresh") {
                        coordinator.refreshPairedBluetoothDevices()
                    }
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Tab 3: Agents & Alerts

    private var agentsAlertsTab: some View {
        Form {
            Section("Agent Discovery & Privacy") {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Privacy Redact Mode (hide agent names & task text on Blur screen)", isOn: Binding(
                        get: { coordinator.settings.privacyRedactMode },
                        set: { val in coordinator.updateSettings { $0.privacyRedactMode = val } }
                    ))
                    Text("Recommended for public cafes: Blur dashboard shows only generic \"Agent #1\" labels and numeric metrics.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 7, height: 7)
                        Text("Automatic Agent Discovery")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("\(coordinator.activeAgents.count) detected")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.cyan)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.cyan.opacity(0.14)))
                        Spacer()
                        Button("Refresh") {
                            coordinator.refreshAgentsNow()
                        }
                        .controlSize(.small)
                    }

                    Text("Automatically discovers AI agents, agentic IDEs, local LLMs, GUI automation, and active dev workloads — no manual keywords required.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if coordinator.activeAgents.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "waveform.path.ecg")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Text("No active agents or dev workloads detected right now.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    } else {
                        VStack(spacing: 5) {
                            ForEach(coordinator.activeAgents.prefix(6)) { agent in
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(agentDotColor(for: agent.state))
                                        .frame(width: 6.5, height: 6.5)

                                    Text(agent.name)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .lineLimit(1)

                                    if agent.isDrivingGUI {
                                        Text("GUI")
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                            .foregroundStyle(.cyan)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(Color.cyan.opacity(0.16)))
                                    } else if agent.source != .passive {
                                        Text("PUSH")
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                            .foregroundStyle(.purple)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(Color.purple.opacity(0.16)))
                                    }

                                    if let status = agent.statusText, !status.isEmpty {
                                        Text("— \(status)")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }

                                    Spacer(minLength: 6)

                                    Text(String(format: "%.0f%%", agent.cpuPercent))
                                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                        .foregroundStyle(.secondary)

                                    if agent.memoryMB >= 1 {
                                        Text(String(format: "%.0f MB", agent.memoryMB))
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .frame(minWidth: 52, alignment: .trailing)
                                    }
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(Color.primary.opacity(0.05))
                                )
                            }
                        }
                        .padding(.top, 2)
                    }
                }
            }

            Section("Smart Idle Auto-Escalation") {
                Toggle("Auto-escalate to macOS Lock Screen when all agents finish or go idle", isOn: Binding(
                    get: { coordinator.settings.autoEscalateWhenAgentsIdle },
                    set: { val in coordinator.updateSettings { $0.autoEscalateWhenAgentsIdle = val } }
                ))

                Stepper(
                    value: Binding(
                        get: { coordinator.settings.agentIdleMinutesThreshold },
                        set: { val in coordinator.updateSettings { $0.agentIdleMinutesThreshold = val } }
                    ),
                    in: 1...60
                ) {
                    Text("Escalate after \(coordinator.settings.agentIdleMinutesThreshold) min of agent inactivity (with 60s countdown)")
                }
                .disabled(!coordinator.settings.autoEscalateWhenAgentsIdle)
            }

            Section("Privacy Blur Live Feed & PiP Thumbnail") {
                Toggle("Show live agent log tail on Privacy Blur shield (hidden in Redact Mode)", isOn: Binding(
                    get: { coordinator.settings.showBlurLiveLogTail },
                    set: { val in coordinator.updateSettings { $0.showBlurLiveLogTail = val } }
                ))

                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Show mini Live PiP preview of pinned window in Privacy Blur", isOn: Binding(
                        get: { coordinator.settings.showBlurPinnedPiP },
                        set: { val in coordinator.updateSettings { $0.showBlurPinnedPiP = val } }
                    ))
                    HStack(spacing: 8) {
                        Text(
                            WindowPiPCaptureEngine.hasScreenRecordingPermission
                                ? "Screen Recording granted — live thumbnail active when a window is pinned."
                                : "Optional: grant Screen Recording for live window thumbnail (Log Tail works without it)."
                        )
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        Spacer()
                        if !WindowPiPCaptureEngine.hasScreenRecordingPermission {
                            Button("Enable Screen Recording") {
                                WindowPiPCaptureEngine.requestScreenRecordingPermission()
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }

            Section("Agent Watchdog & Thermal Guard") {
                Toggle("Enable Agent Stuck / Runaway CPU Watchdog", isOn: Binding(
                    get: { coordinator.settings.watchdogEnabled },
                    set: { val in coordinator.updateSettings { $0.watchdogEnabled = val } }
                ))

                Stepper(
                    value: Binding(
                        get: { coordinator.settings.watchdogCPUPercentThreshold },
                        set: { val in coordinator.updateSettings { $0.watchdogCPUPercentThreshold = val } }
                    ),
                    in: 60...100,
                    step: 5
                ) {
                    Text("Runaway CPU alert threshold: ≥ \(coordinator.settings.watchdogCPUPercentThreshold)%")
                }
                .disabled(!coordinator.settings.watchdogEnabled)

                Stepper(
                    value: Binding(
                        get: { coordinator.settings.watchdogRunawayMinutes },
                        set: { val in coordinator.updateSettings { $0.watchdogRunawayMinutes = val } }
                    ),
                    in: 2...60
                ) {
                    Text("Alert after \(coordinator.settings.watchdogRunawayMinutes) min sustained runaway CPU")
                }
                .disabled(!coordinator.settings.watchdogEnabled)

                Stepper(
                    value: Binding(
                        get: { coordinator.settings.watchdogStuckMinutes },
                        set: { val in coordinator.updateSettings { $0.watchdogStuckMinutes = val } }
                    ),
                    in: 3...120
                ) {
                    Text("Alert when tracked agent has no status/log progress for \(coordinator.settings.watchdogStuckMinutes) min")
                }
                .disabled(!coordinator.settings.watchdogEnabled)

                Toggle("Auto-escalate to macOS Lock Screen on sustained Thermal Critical", isOn: Binding(
                    get: { coordinator.settings.thermalCriticalAutoEscalate },
                    set: { val in coordinator.updateSettings { $0.thermalCriticalAutoEscalate = val } }
                ))
                .disabled(!coordinator.settings.watchdogEnabled)
            }

            Section("Completion & Blocked Alerts") {
                Toggle("Play chime when an agent finishes or needs input", isOn: Binding(
                    get: { coordinator.settings.playCompletionSound },
                    set: { val in coordinator.updateSettings { $0.playCompletionSound = val } }
                ))

                Toggle("Send local macOS notifications", isOn: Binding(
                    get: { coordinator.settings.sendLocalNotifications },
                    set: { val in coordinator.updateSettings { $0.sendLocalNotifications = val } }
                ))

                Toggle("Send HTTPS webhook notifications (ntfy / Slack / Discord / JSON)", isOn: Binding(
                    get: { coordinator.settings.webhookEnabled },
                    set: { val in coordinator.updateSettings { $0.webhookEnabled = val } }
                ))

                VStack(alignment: .leading, spacing: 6) {
                    if !coordinator.webhookURLDisplay.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "key.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.cyan)
                            Text("Keychain: \(coordinator.webhookURLDisplay)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button("Clear") {
                                coordinator.saveWebhookURL("")
                                webhookInput = ""
                                webhookStatusText = "Cleared webhook URL from Keychain."
                            }
                            .controlSize(.small)
                        }
                    }

                    HStack(spacing: 8) {
                        TextField("", text: $webhookInput, prompt: Text(verbatim: "https://ntfy.sh/your-topic or Slack/Discord webhook URL"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))
                            .disabled(!coordinator.settings.webhookEnabled)

                        Button("Save") {
                            let trimmed = webhookInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            coordinator.saveWebhookURL(trimmed)
                            webhookInput = ""
                            webhookStatusText = trimmed.isEmpty
                                ? "Cleared webhook URL from Keychain."
                                : "Saved securely to macOS Keychain."
                        }
                        .controlSize(.small)
                        .disabled(!coordinator.settings.webhookEnabled || webhookInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Button(isTestingWebhook ? "Testing…" : "Test Webhook") {
                            let trimmed = webhookInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmed.isEmpty {
                                coordinator.saveWebhookURL(trimmed)
                                webhookInput = ""
                            }
                            isTestingWebhook = true
                            webhookStatusText = nil
                            Task { @MainActor in
                                let result = await coordinator.testWebhook()
                                webhookStatusText = result
                                isTestingWebhook = false
                            }
                        }
                        .controlSize(.small)
                        .disabled(!coordinator.settings.webhookEnabled || isTestingWebhook || (coordinator.webhookURLDisplay.isEmpty && webhookInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                    }

                    Text("Webhook URL is stored in your macOS Login Keychain, never written in plaintext to settings.json.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)

                    if let status = webhookStatusText {
                        Text(status)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(status.lowercased().contains("fail") || status.lowercased().contains("error") ? .red : .cyan)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Tab 4: Remote & Hardware Guards

    private var remoteGuardsTab: some View {
        Form {
            Section("Hardware Anti-Tamper Guards (While Locked)") {
                Toggle("Charger / AC Power Unplug Guard", isOn: Binding(
                    get: { coordinator.settings.powerUnplugGuardEnabled },
                    set: { val in coordinator.updateSettings { $0.powerUnplugGuardEnabled = val } }
                ))

                Toggle("USB Device Attach Guard (detects new USB drives / HID keyboards via IOKit)", isOn: Binding(
                    get: { coordinator.settings.usbAttachGuardEnabled },
                    set: { val in coordinator.updateSettings { $0.usbAttachGuardEnabled = val } }
                ))

                Toggle("External Display Attach Guard (detects new monitor plugged in)", isOn: Binding(
                    get: { coordinator.settings.displayAttachGuardEnabled },
                    set: { val in coordinator.updateSettings { $0.displayAttachGuardEnabled = val } }
                ))

                VStack(alignment: .leading, spacing: 3) {
                    Toggle("Escalate immediately to macOS Lock Screen on hardware tamper", isOn: Binding(
                        get: { coordinator.settings.hardwareTamperImmediateOSLock },
                        set: { val in coordinator.updateSettings { $0.hardwareTamperImmediateOSLock = val } }
                    ))
                    Text("When off: instantly switches to Privacy Blur, logs tamper, captures camera snapshot (if enabled), and sends alerts.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }

            Section("Remote Web Dashboard (Phone / Tailscale / LAN)") {
                HStack {
                    Toggle("Enable Remote Web Dashboard (status + Lock/Blur/Escalate only)", isOn: Binding(
                        get: { coordinator.settings.remoteWebEnabled },
                        set: { val in coordinator.updateSettings { $0.remoteWebEnabled = val } }
                    ))
                    if coordinator.remoteWebRunning {
                        Text("LIVE")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule(style: .circular).fill(Color.green.opacity(0.16)))
                    }
                }

                Toggle("Expose on LAN & Tailscale interfaces (0.0.0.0, token-protected)", isOn: Binding(
                    get: { coordinator.settings.remoteWebBindAllInterfaces },
                    set: { val in coordinator.updateSettings { $0.remoteWebBindAllInterfaces = val } }
                ))
                .disabled(!coordinator.settings.remoteWebEnabled)

                Stepper(
                    value: Binding(
                        get: { coordinator.settings.remoteWebPort },
                        set: { val in coordinator.updateSettings { $0.remoteWebPort = val } }
                    ),
                    in: 1024...65535
                ) {
                    Text(verbatim: "TCP Port: \(coordinator.settings.remoteWebPort)")
                        .font(.system(size: 12, design: .monospaced))
                }
                .disabled(!coordinator.settings.remoteWebEnabled)

                if coordinator.settings.remoteWebEnabled {
                    let urls = coordinator.remoteWebAccessURLs()
                    ForEach(urls, id: \.url) { item in
                        LabeledContent(item.label) {
                            HStack(spacing: 6) {
                                Text(item.url.components(separatedBy: "?").first ?? item.url)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Button(copiedLabel == "url-\(item.label)" ? "Copied" : "Copy Auth URL") {
                                    copyToPasteboard(item.url, tag: "url-\(item.label)")
                                }
                                .controlSize(.small)
                            }
                        }
                    }

                    HStack {
                        Text("Bearer Token: \(coordinator.remoteWebTokenDisplay.isEmpty ? "Keychain" : coordinator.remoteWebTokenDisplay)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Rotate Token") {
                            coordinator.rotateRemoteWebToken()
                        }
                        .controlSize(.small)
                    }
                }

                if let err = coordinator.remoteWebError, !err.isEmpty {
                    Text("Server error: \(err)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.red)
                }

                Text("Security invariant: Remote Web NEVER exposes unlock — unlocking always requires physical Touch ID or Mac password.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Section("Telegram Bot Control & Alerts") {
                HStack {
                    Toggle("Enable Telegram Bot (/status, /agents, /watch, /blur, /escalate)", isOn: Binding(
                        get: { coordinator.settings.telegramBotEnabled },
                        set: { val in coordinator.updateSettings { $0.telegramBotEnabled = val } }
                    ))
                    if coordinator.telegramRunning {
                        Text("POLLING")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.cyan)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule(style: .circular).fill(Color.cyan.opacity(0.16)))
                    }
                }

                HStack(spacing: 8) {
                    SecureField("", text: $telegramTokenInput, prompt: Text(verbatim: "Bot Token from @BotFather"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                    TextField("", text: $telegramChatIDInput, prompt: Text(verbatim: "Chat ID (numeric)"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(width: 170)
                }

                HStack(spacing: 8) {
                    Button("Save to Keychain") {
                        coordinator.saveTelegramCredentials(token: telegramTokenInput, chatID: telegramChatIDInput)
                        telegramTokenInput = ""
                        telegramChatIDInput = ""
                        telegramStatusText = coordinator.telegramConfigured
                            ? "Saved Bot Token & Chat ID securely in macOS Keychain."
                            : "Please provide both Bot Token and numeric Chat ID."
                    }
                    .controlSize(.small)
                    .disabled(telegramTokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && telegramChatIDInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button(isTestingTelegram ? "Testing…" : "Test Bot") {
                        if !telegramTokenInput.isEmpty || !telegramChatIDInput.isEmpty {
                            coordinator.saveTelegramCredentials(token: telegramTokenInput, chatID: telegramChatIDInput)
                            telegramTokenInput = ""
                            telegramChatIDInput = ""
                        }
                        isTestingTelegram = true
                        telegramStatusText = nil
                        Task { @MainActor in
                            let res = await coordinator.testTelegramBot()
                            telegramStatusText = res
                            isTestingTelegram = false
                        }
                    }
                    .controlSize(.small)
                    .disabled(isTestingTelegram || (!coordinator.telegramConfigured && telegramTokenInput.isEmpty))

                    if coordinator.telegramConfigured {
                        Button("Clear") {
                            coordinator.clearTelegramCredentials()
                            telegramStatusText = "Cleared Telegram credentials from Keychain."
                        }
                        .controlSize(.small)
                    }

                    Spacer()

                    Text(coordinator.telegramConfigured ? "Keychain configured" : "Not configured")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(coordinator.telegramConfigured ? .green : .secondary)
                }

                if let status = telegramStatusText {
                    Text(status)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(status.lowercased().contains("fail") ? .red : .cyan)
                }

                Text("Only messages from your authorized numeric Chat ID are accepted. Alerts (Agent Done/Blocked, Watchdog, Hardware Tamper) are pushed directly to your chat.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Tab 5: Tamper Log (Unified Grouped Form Chrome)

    private var tamperLogTab: some View {
        Form {
            Section {
                HStack {
                    Text("Recent Security & Lifecycle Events (\(coordinator.recentTamperEvents.count))")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    Button("Clear Log") {
                        coordinator.clearTamperLog()
                    }
                    .controlSize(.small)
                    .disabled(coordinator.recentTamperEvents.isEmpty)
                }
            }

            if coordinator.recentTamperEvents.isEmpty {
                Section {
                    ContentUnavailableView(
                        "No Events Recorded",
                        systemImage: "checkmark.shield",
                        description: Text("Blocked touch bursts, Space switches, Focus Guard saves, failed unlocks, and escalations appear here.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 280)
                }
            } else {
                Section("History") {
                    ForEach(coordinator.recentTamperEvents) { event in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: iconName(for: event.kind))
                                .foregroundStyle(iconColor(for: event.kind))
                                .frame(width: 18)
                                .padding(.top, 1)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(event.kind.displayName)
                                        .font(.system(size: 12, weight: .semibold))
                                    Spacer()
                                    Text(event.timestamp.formatted(date: .abbreviated, time: .standard))
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                Text(event.detail)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)

                                if let path = event.intruderSnapshotPath,
                                   FileManager.default.fileExists(atPath: path) {
                                    HStack(spacing: 8) {
                                        if let thumb = NSImage(contentsOfFile: path) {
                                            Image(nsImage: thumb)
                                                .resizable()
                                                .aspectRatio(contentMode: .fill)
                                                .frame(width: 64, height: 40)
                                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75)
                                                )
                                        }
                                        Button("Reveal Snapshot") {
                                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                                        }
                                        .controlSize(.small)
                                    }
                                    .padding(.top, 3)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Tab 5: Permissions

    private var permissionsTab: some View {
        Form {
            Section("Required & Optional System Permissions") {
                HStack(spacing: 10) {
                    Image(systemName: coordinator.accessibilityGranted ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(coordinator.accessibilityGranted ? .green : .orange)
                        .font(.system(size: 18))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Accessibility (CGEventTap)")
                            .font(.system(size: 13, weight: .semibold))
                        Text(coordinator.accessibilityGranted
                             ? "Granted — LockIt can block physical input while allowing agent events."
                             : "Not granted — required to intercept physical keyboard, mouse, and trackpad input.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !coordinator.accessibilityGranted {
                        Button("Open Settings") {
                            AccessibilityChecker.openAccessibilitySettings()
                        }
                        .controlSize(.small)
                    }
                }

                HStack(spacing: 10) {
                    Image(systemName: coordinator.signingIsPersistent ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(coordinator.signingIsPersistent ? .green : .orange)
                        .font(.system(size: 18))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Code Signing Identity")
                            .font(.system(size: 13, weight: .semibold))
                        Text(coordinator.signingStatusSummary)
                            .font(.system(size: 11))
                            .foregroundStyle(coordinator.signingIsPersistent ? Color.secondary : Color.orange)
                        if !coordinator.signingIsPersistent && !coordinator.signingStatusSummary.contains("setup-dev-cert.sh") {
                            Text("Tip: run ./Scripts/setup-dev-cert.sh once so Accessibility never resets across rebuilds.")
                                .font(.system(size: 10))
                                .foregroundStyle(.orange)
                        }
                    }
                    Spacer()
                }

                HStack(spacing: 10) {
                    Image(systemName: "touchid")
                        .foregroundStyle(.cyan)
                        .font(.system(size: 18))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("LocalAuthentication (Touch ID / Apple Watch)")
                            .font(.system(size: 13, weight: .semibold))
                        Text(coordinator.biometrySummary)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                HStack(spacing: 10) {
                    Image(systemName: cameraAuthStatus == .authorized ? "camera.fill" : "camera")
                        .foregroundStyle(cameraAuthStatus == .authorized ? .green : .secondary)
                        .font(.system(size: 17))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Camera (Opt-In Intruder Snapshot)")
                            .font(.system(size: 13, weight: .semibold))
                        Text(cameraStatusLabel)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if cameraAuthStatus != .authorized {
                        Button("Camera Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .controlSize(.small)
                    }
                }

                HStack(spacing: 10) {
                    Image(systemName: "wave.3.right")
                        .foregroundStyle(coordinator.settings.bluetoothAutoLockDeviceAddress != nil ? .cyan : .secondary)
                        .font(.system(size: 17))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Bluetooth (Opt-In Walk-Away Auto-Lock)")
                            .font(.system(size: 13, weight: .semibold))
                        Text(coordinator.settings.bluetoothAutoLockDeviceName.map { "Monitoring paired device: \($0)" } ?? "Disabled — configure a paired Bluetooth accessory in Protection tab.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Bluetooth Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .controlSize(.small)
                }
            }

            Section("Actions") {
                HStack(spacing: 8) {
                    Button("Request Prompt") {
                        coordinator.requestAccessibilityPrompt()
                    }
                    .disabled(coordinator.accessibilityGranted)

                    Button("Accessibility Settings") {
                        AccessibilityChecker.openAccessibilitySettings()
                    }

                    Spacer()

                    Button("Refresh") {
                        coordinator.refreshPermissions()
                        cameraAuthStatus = AVCaptureDevice.authorizationStatus(for: .video)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Helpers

    private func agentDotColor(for state: AgentRunState) -> Color {
        switch state {
        case .running, .thinking: return .cyan
        case .waitingInput: return .orange
        case .done: return .green
        case .error: return .red
        case .idle: return .secondary
        }
    }

    private func profileSummary(_ profile: LockProfile) -> String {
        var bits: [String] = [profile.visualMode.shortName]
        if let dur = profile.durationSeconds {
            bits.append(DurationParser.formatShort(dur))
        } else {
            bits.append("Indefinite")
        }
        if profile.strictInputLock { bits.append("Strict") }
        if profile.privacyRedactMode { bits.append("Redacted") }
        if profile.autoEscalateWhenAgentsIdle { bits.append("Idle OS Lock") }
        if profile.strictKioskMode { bits.append("Kiosk") }
        return bits.joined(separator: " · ")
    }

    private var cameraStatusLabel: String {
        switch cameraAuthStatus {
        case .authorized: return "Authorized — ready if Intruder Snapshot is enabled."
        case .notDetermined: return "Not requested yet (only requested when opt-in capture triggers)."
        case .denied, .restricted: return "Denied or restricted in macOS Privacy & Security."
        @unknown default: return "Unknown status."
        }
    }

    private func iconName(for kind: TamperKind) -> String {
        switch kind {
        case .physicalInputBurst: return "hand.raised.fill"
        case .spaceSwitch: return "rectangle.3.group"
        case .authCancelled: return "xmark.circle"
        case .authFailed: return "exclamationmark.triangle.fill"
        case .lowBatteryEscalation: return "battery.25"
        case .tamperEscalation: return "lock.shield.fill"
        case .timerEscalation: return "timer"
        case .agentIdleEscalation: return "moon.zzz.fill"
        case .focusStealBlocked: return "pin.fill"
        case .bluetoothAutoLock: return "wave.3.right"
        case .powerUnplugged: return "bolt.slash.fill"
        case .usbDeviceAttached: return "cable.connector"
        case .displayAttached: return "display.2"
        case .watchdogAlert: return "exclamationmark.arrow.trianglehead.2.clockwise.rotate.90"
        case .thermalEscalation: return "thermometer.high"
        }
    }

    private func iconColor(for kind: TamperKind) -> Color {
        switch kind {
        case .physicalInputBurst, .spaceSwitch, .focusStealBlocked, .watchdogAlert: return .orange
        case .authCancelled: return .secondary
        case .authFailed, .tamperEscalation, .powerUnplugged, .usbDeviceAttached, .displayAttached, .thermalEscalation: return .red
        case .lowBatteryEscalation, .timerEscalation, .agentIdleEscalation, .bluetoothAutoLock: return .cyan
        }
    }
}

@MainActor
final class PreferencesWindowController {
    private let coordinator: LockCoordinator
    private let viewModel = PreferencesViewModel()
    private var window: NSWindow?

    init(coordinator: LockCoordinator) {
        self.coordinator = coordinator
    }

    var isVisible: Bool {
        window?.isVisible == true
    }

    func bringToFront() {
        guard let existing = window else { return }
        presentAccessoryWindowFrontmost(existing)
    }

    func show(tab: PreferencesTab = .general) {
        viewModel.selectedTab = tab
        if tab == .tamperLog {
            coordinator.markTamperLogRead()
        }

        if let existing = window {
            presentAccessoryWindowFrontmost(existing)
            return
        }

        let targetSize = NSSize(width: 840, height: 640)
        let hostingController = NSHostingController(
            rootView: PreferencesRootView(coordinator: coordinator, viewModel: viewModel)
        )
        // Prevent NSHostingController from overriding our explicit window size on macOS 26/27.
        hostingController.sizingOptions = []

        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: targetSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "LockIt Settings"
        win.toolbar = nil
        win.isReleasedWhenClosed = false
        win.collectionBehavior = [.moveToActiveSpace]
        win.contentViewController = hostingController
        win.setContentSize(targetSize)
        win.contentMinSize = NSSize(width: 760, height: 560)
        win.center()

        self.window = win
        presentAccessoryWindowFrontmost(win)
    }
}
