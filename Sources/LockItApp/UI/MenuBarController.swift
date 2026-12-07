import Cocoa
import SwiftUI
import LockItCore

private struct PopoverActionButtonStyle: ButtonStyle {
    var prominent: Bool
    var tint: Color

    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(backgroundColor(pressed: configuration.isPressed))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(borderColor, lineWidth: 1)
                    )
            )
            .foregroundStyle(foregroundColor)
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .onHover { isHovered = $0 }
    }

    private func backgroundColor(pressed: Bool) -> Color {
        if prominent {
            let base: Double = isEnabled ? (pressed ? 0.78 : (isHovered ? 1.0 : 0.92)) : 0.42
            return tint.opacity(base)
        }
        let base: Double = isEnabled ? (pressed ? 0.16 : (isHovered ? 0.12 : 0.08)) : 0.05
        return Color.primary.opacity(base)
    }

    private var borderColor: Color {
        if prominent {
            return Color.white.opacity(isEnabled ? (isHovered ? 0.24 : 0.16) : 0.08)
        }
        return Color.primary.opacity(isEnabled ? (isHovered ? 0.18 : 0.12) : 0.07)
    }

    private var foregroundColor: Color {
        if prominent {
            return Color.white.opacity(isEnabled ? 1.0 : 0.65)
        }
        return Color.primary.opacity(isEnabled ? 1.0 : 0.50)
    }
}

private struct TimerChipButtonStyle: ButtonStyle {
    var selected: Bool

    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected
                          ? Color.indigo.opacity(configuration.isPressed ? 0.78 : (isHovered ? 0.96 : 0.88))
                          : Color.primary.opacity(configuration.isPressed ? 0.16 : (isHovered ? 0.11 : 0.07)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(selected ? Color.white.opacity(0.22) : Color.primary.opacity(isHovered ? 0.16 : 0.10), lineWidth: 1)
                    )
            )
            .foregroundStyle(selected ? .white : .primary)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

private struct ProfileChipButtonStyle: ButtonStyle {
    var highlighted: Bool

    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.vertical, 7)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(highlighted
                          ? Color.cyan.opacity(isHovered ? 0.24 : 0.18)
                          : Color.primary.opacity(configuration.isPressed ? 0.15 : (isHovered ? 0.11 : 0.065)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(
                                highlighted
                                    ? Color.cyan.opacity(0.45)
                                    : Color.primary.opacity(isHovered ? 0.18 : 0.10),
                                lineWidth: 1
                            )
                    )
            )
            .foregroundStyle(Color.primary.opacity(isEnabled ? 1.0 : 0.45))
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

private struct HoverFooterButtonStyle: ButtonStyle {
    var muted: Bool = false
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.14 : (isHovered ? 0.08 : 0.0)))
            )
            .foregroundStyle(muted ? (isHovered ? Color.primary : Color.secondary) : Color.primary)
            .animation(.easeOut(duration: 0.10), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

private struct PopoverToggleRow: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }
}

struct MenuBarPopoverView: View {
    static let fixedWidth: CGFloat = 364

    var coordinator: LockCoordinator
    var onClosePopover: () -> Void
    var onOpenOnboarding: () -> Void
    var onOpenPreferences: (PreferencesTab) -> Void
    var onQuit: () -> Void
    var onPreferredSizeChange: () -> Void = {}

    private let durationPresets: [(label: String, seconds: Int?)] = [
        ("Indefinite", nil),
        ("30m", 30 * 60),
        ("1h", 60 * 60),
        ("2h", 2 * 60 * 60)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Header
            HStack(spacing: 10) {
                AppBrandIconView(
                    size: 34,
                    cornerRadius: 9,
                    showLockedAccent: coordinator.state != .unlocked
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text("LockIt")
                        .font(.system(size: 14, weight: .bold))
                    Text(statusSubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                statusBadge
            }

            if coordinator.state != .unlocked {
                // P0 Hard-Gated Locked View: strictly read-only status + Touch ID unlock ONLY.
                // Never exposes Quit, Preferences, Clear Log, toggles, or Blur -> Watch downgrade while locked!
                lockedHardGatedBody
            } else {
                unlockedFullBody
            }
        }
        .padding(16)
        .frame(width: Self.fixedWidth)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: coordinator.state) { _, _ in onPreferredSizeChange() }
        .onChange(of: coordinator.accessibilityGranted) { _, _ in onPreferredSizeChange() }
        .onChange(of: coordinator.lastErrorMessage) { _, _ in onPreferredSizeChange() }
        .onChange(of: coordinator.unreadTamperCount) { _, _ in onPreferredSizeChange() }
        .onChange(of: coordinator.activeAgents.count) { _, _ in onPreferredSizeChange() }
        .onChange(of: coordinator.latestVitals != nil) { _, _ in onPreferredSizeChange() }
    }

    // MARK: - Hard-Gated Locked Popover Body

    @ViewBuilder
    private var lockedHardGatedBody: some View {
        Divider()

        if let profileName = coordinator.activeProfileName {
            HStack(spacing: 6) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.cyan)
                Text("Profile: \(profileName)")
                    .font(.system(size: 11.5, weight: .semibold))
                if let pinned = coordinator.pinnedAppName {
                    Text("• Pinned: \(pinned)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
        }

        if let vitals = coordinator.latestVitals {
            vitalsMiniStrip(vitals)
        }

        Button {
            onClosePopover()
            Task { @MainActor in
                await coordinator.beginUnlockAuthentication()
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "touchid")
                    .font(.system(size: 13, weight: .semibold))
                Text(coordinator.state == .authenticating ? "Authenticating…" : "Unlock with Touch ID")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Text(coordinator.settings.lockHotkey.displayLabel)
                    .font(.system(size: 11, weight: .medium))
            }
        }
        .buttonStyle(PopoverActionButtonStyle(prominent: true, tint: .cyan))
        .disabled(coordinator.state == .authenticating)

        Text("Controls, mode switching, and Quit are locked until Touch ID or Mac password authentication completes.")
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Full Unlocked Popover Body

    @ViewBuilder
    private var unlockedFullBody: some View {
        // Accessibility banner if missing
        if !coordinator.accessibilityGranted {
            Button {
                onClosePopover()
                onOpenOnboarding()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Accessibility Permission Needed")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("Click to enable input locking")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(9)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.orange.opacity(0.14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.orange.opacity(0.32), lineWidth: 1)
                        )
                )
            }
            .buttonStyle(.plain)
        }

        // Compact System Vitals Mini-Strip (v1.1/v1.2)
        if let vitals = coordinator.latestVitals {
            vitalsMiniStrip(vitals)
        }

        // Compact Active Agents Preview (up to 3 rows, v1.2)
        if !coordinator.activeAgents.isEmpty {
            activeAgentsCard(Array(coordinator.activeAgents.prefix(3)))
        }

        Divider()

        // 1-Click Smart Lock Profiles (v1.1)
        let profiles = Array(coordinator.settings.profiles.prefix(4))
        if !profiles.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Quick Profiles")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    ForEach(profiles) { profile in
                        Button {
                            onClosePopover()
                            coordinator.lockWithProfile(profile)
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: profile.iconName)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(profile.visualMode == .blur ? Color.cyan : Color.indigo)
                                Text(shortProfileLabel(profile.name))
                                    .font(.system(size: 10, weight: .semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                        }
                        .buttonStyle(ProfileChipButtonStyle(highlighted: coordinator.settings.activeProfileId == profile.id))
                        .disabled(!coordinator.accessibilityGranted)
                        .help("\(profile.name) — \(profile.visualMode.displayName)")
                    }
                }
            }
        }

        // Primary Actions
        VStack(spacing: 7) {
            Button {
                onClosePopover()
                _ = coordinator.lock(mode: .watch)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "eye.fill")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Lock • Transparent Watch")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    Text(coordinator.settings.lockHotkey.displayLabel)
                        .font(.system(size: 11, weight: .medium))
                        .opacity(0.85)
                }
            }
            .buttonStyle(PopoverActionButtonStyle(prominent: true, tint: .indigo))
            .disabled(!coordinator.accessibilityGranted)

            Button {
                onClosePopover()
                _ = coordinator.lock(mode: .blur)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "eye.slash.fill")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Lock • Privacy Blur")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    Text(coordinator.settings.blurLockHotkey.displayLabel)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(PopoverActionButtonStyle(prominent: false, tint: .secondary))
            .disabled(!coordinator.accessibilityGranted)
        }

        Divider()

        // Quick toggles (switches aligned flush right)
        VStack(alignment: .leading, spacing: 8) {
            PopoverToggleRow(
                title: "Strict Input Lock",
                subtitle: "Also block synthetic agent events (CLI-only runs)",
                isOn: Binding(
                    get: { coordinator.settings.strictInputLock },
                    set: { val in coordinator.updateSettings { $0.strictInputLock = val } }
                )
            )

            PopoverToggleRow(
                title: "Dim Display in Privacy Blur",
                isOn: Binding(
                    get: { coordinator.settings.dimDisplayInBlur },
                    set: { val in coordinator.updateSettings { $0.dimDisplayInBlur = val } }
                )
            )

            PopoverToggleRow(
                title: "Auto-Escalate on Heavy Tamper",
                isOn: Binding(
                    get: { coordinator.settings.autoEscalateOnHeavyTamper },
                    set: { val in coordinator.updateSettings { $0.autoEscalateOnHeavyTamper = val } }
                )
            )
        }

        // Timer presets
        VStack(alignment: .leading, spacing: 6) {
            Text("Auto OS Lock Timer")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                ForEach(durationPresets, id: \.label) { preset in
                    let selected = coordinator.settings.defaultDurationSeconds == preset.seconds
                    Button {
                        coordinator.updateSettings { $0.defaultDurationSeconds = preset.seconds }
                    } label: {
                        Text(preset.label)
                            .font(.system(size: 11, weight: selected ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .buttonStyle(TimerChipButtonStyle(selected: selected))
                }
            }

            Text("Escalates to macOS Lock Screen when timer expires.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        if let err = coordinator.lastErrorMessage {
            Text(err)
                .font(.system(size: 10.5))
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }

        Divider()

        // Footer
        HStack(spacing: 4) {
            Button {
                onClosePopover()
                coordinator.markTamperLogRead()
                onOpenPreferences(.tamperLog)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "list.bullet.rectangle")
                    Text("Log")
                    if coordinator.unreadTamperCount > 0 {
                        Text("\(coordinator.unreadTamperCount)")
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule(style: .circular).fill(Color.orange))
                            .foregroundStyle(.white)
                    }
                }
                .font(.system(size: 11.5))
            }
            .buttonStyle(HoverFooterButtonStyle())

            Button {
                onClosePopover()
                onOpenOnboarding()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "questionmark.circle")
                    Text("Guide")
                }
                .font(.system(size: 11.5))
            }
            .buttonStyle(HoverFooterButtonStyle())

            Spacer()

            Button("Preferences…") {
                onClosePopover()
                onOpenPreferences(.general)
            }
            .font(.system(size: 11.5))
            .buttonStyle(HoverFooterButtonStyle())

            Text("•")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)

            Button("Quit") {
                onClosePopover()
                onQuit()
            }
            .font(.system(size: 11.5))
            .buttonStyle(HoverFooterButtonStyle(muted: true))
        }
    }

    // MARK: - Vitals & Agents Subviews

    private func vitalsMiniStrip(_ vitals: SystemVitalsSnapshot) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 3) {
                Image(systemName: "cpu")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                Text(String(format: "%.0f%%", vitals.hostCpuPercent))
            }

            if let watts = vitals.formattedWatts {
                Text("·").foregroundStyle(.tertiary)
                HStack(spacing: 2) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                    Text(watts)
                }
            }

            if let eta = vitals.formattedBatteryETA {
                Text(eta)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Text(vitals.thermalLevel.shortLabel)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(thermalColor(vitals.thermalLevel))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule(style: .circular).fill(thermalColor(vitals.thermalLevel).opacity(0.15)))
        }
        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
        .monospacedDigit()
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )
        )
    }

    private func activeAgentsCard(_ agents: [AgentActivitySnapshot]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Detected Agents (\(coordinator.activeAgents.count))")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                let active = coordinator.activeAgents.filter { $0.state.isActive }.count
                if active > 0 {
                    Text("\(active) active")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.cyan)
                }
            }

            ForEach(Array(agents.enumerated()), id: \.element.id) { idx, agent in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(agentStateColor(agent.state))
                            .frame(width: 6, height: 6)

                        Text(agent.displayName(redacted: false, index: idx))
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)

                        if agent.isDrivingGUI {
                            Text("GUI")
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(.cyan)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Capsule(style: .circular).fill(Color.cyan.opacity(0.15)))
                        }

                        Spacer(minLength: 4)

                        if let tokens = agent.formattedTokens {
                            Text(tokens)
                                .foregroundStyle(.cyan)
                        }
                        if let cost = agent.formattedCost {
                            Text(cost)
                                .foregroundStyle(.mint)
                        }
                        Text(String(format: "%.0f%%", agent.cpuPercent))
                            .foregroundStyle(.secondary)
                    }
                    .font(.system(size: 10, design: .monospaced))
                    .monospacedDigit()

                    if let progress = agent.progress {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule(style: .circular).fill(Color.primary.opacity(0.10))
                                Capsule(style: .circular)
                                    .fill(agentStateColor(agent.state))
                                    .frame(width: max(4, geo.size.width * CGFloat(progress)))
                            }
                        }
                        .frame(height: 2.5)
                        .padding(.leading, 12)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )
        )
    }

    private func shortProfileLabel(_ name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("coffee") { return "Coffee" }
        if lower.contains("overnight") { return "Overnight" }
        if lower.contains("cafe") { return "Cafe" }
        if lower.contains("strict") { return "Strict" }
        return String(name.prefix(10))
    }

    private func thermalColor(_ level: ThermalLevel) -> Color {
        switch level {
        case .nominal: return .mint
        case .fair: return .yellow
        case .serious: return .orange
        case .critical: return .red
        }
    }

    private func agentStateColor(_ state: AgentRunState) -> Color {
        switch state {
        case .running: return .cyan
        case .thinking: return .indigo
        case .waitingInput: return .orange
        case .idle: return .secondary
        case .done: return .mint
        case .error: return .red
        }
    }

    private var statusSubtitle: String {
        var parts: [String] = []
        switch coordinator.state {
        case .unlocked:
            parts.append("Ready • Awake on lock")
        case .locked:
            parts.append("\(coordinator.visualMode.displayName) • Awake")
        case .authenticating:
            parts.append("Waiting for Touch ID / Password")
        }
        if let pct = coordinator.batteryStatus.percent {
            let ac = (coordinator.batteryStatus.isOnACPower == true) ? "⚡" : ""
            parts.append("\(pct)%\(ac)")
        }
        return parts.joined(separator: " • ")
    }

    @ViewBuilder
    private var statusBadge: some View {
        let (text, color): (String, Color) = {
            switch coordinator.state {
            case .unlocked: return ("IDLE", .secondary)
            case .locked: return ("LOCKED", .cyan)
            case .authenticating: return ("AUTH", .orange)
            }
        }()

        Text(text)
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule(style: .circular).fill(color.opacity(0.16)))
            .foregroundStyle(color)
    }
}

@MainActor
final class MenuBarController: NSObject {
    private let coordinator: LockCoordinator
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private var hostingController: NSHostingController<MenuBarPopoverView>!
    private let onOpenOnboarding: () -> Void
    private let onOpenPreferences: (PreferencesTab) -> Void
    private let onQuit: () -> Void

    init(
        coordinator: LockCoordinator,
        onOpenOnboarding: @escaping () -> Void,
        onOpenPreferences: @escaping (PreferencesTab) -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.onOpenOnboarding = onOpenOnboarding
        self.onOpenPreferences = onOpenPreferences
        self.onQuit = onQuit
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()
        super.init()

        configurePopover()
        configureStatusButton()
        refreshIcon()
    }

    func closePopoverIfShown() {
        if popover.isShown {
            popover.performClose(nil)
        }
    }

    @discardableResult
    func openPopover(activateApp: Bool = true) -> Bool {
        if popover.isShown {
            if activateApp && coordinator.state == .unlocked {
                NSApp.activate()
            }
            return true
        }
        guard let button = statusItem.button,
              let btnWindow = button.window,
              btnWindow.isVisible,
              btnWindow.occlusionState.contains(.visible),
              btnWindow.frame.width > 0,
              btnWindow.frame.height > 0 else {
            return false
        }

        // On notched MacBooks, macOS hides overflow status items left of auxiliaryTopRightArea.
        if let screen = btnWindow.screen,
           let rightArea = screen.auxiliaryTopRightArea,
           rightArea.width > 0,
           btnWindow.frame.maxX <= rightArea.minX + 2 {
            return false
        }

        if coordinator.state == .unlocked {
            coordinator.refreshPermissions()
            if activateApp {
                NSApp.activate()
            }
        }

        updatePopoverSize(animated: false)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        return true
    }

    func refreshIcon() {
        guard let button = statusItem.button else { return }
        let symbolName: String
        switch coordinator.state {
        case .unlocked:
            symbolName = coordinator.unreadTamperCount > 0 ? "lock.trianglebadge.exclamationmark.fill" : "lock.open"
        case .locked, .authenticating:
            symbolName = coordinator.activeStrictLock ? "lock.shield.fill" : "lock.fill"
        }

        // Keep isTemplate = true so AppKit actually applies contentTintColor across macOS menu bar vibrancy!
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "LockIt")
        image?.isTemplate = true
        button.image = image

        if coordinator.unreadTamperCount > 0 && coordinator.state == .unlocked {
            button.contentTintColor = .systemOrange
        } else if coordinator.state != .unlocked {
            button.contentTintColor = .systemCyan
        } else {
            button.contentTintColor = nil
        }

        button.toolTip = "LockIt — \(coordinator.state.rawValue.capitalized)"

        // If lock engaged while unlocked menu was open, close immediately so stale unlocked controls disappear.
        if coordinator.state != .unlocked && popover.isShown {
            updatePopoverSize(animated: true)
        }
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        if popover.isShown {
            popover.performClose(sender)
            return
        }
        guard let button = statusItem.button else { return }

        // While locked or authenticating, never activate LockIt aggressively over the Touch ID sheet;
        // open only the strictly hard-gated read-only/Touch-ID-unlock sheet.
        if coordinator.state == .unlocked {
            coordinator.refreshPermissions()
            NSApp.activate()
        }

        updatePopoverSize(animated: false)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    static func measurePopoverSize(for controller: NSHostingController<MenuBarPopoverView>) -> NSSize {
        let measured = controller.sizeThatFits(in: CGSize(width: MenuBarPopoverView.fixedWidth, height: 2400))
        return NSSize(
            width: MenuBarPopoverView.fixedWidth,
            height: ceil(measured.height)
        )
    }

    private func updatePopoverSize(animated: Bool = false) {
        let targetSize = Self.measurePopoverSize(for: hostingController)
        guard popover.contentSize != targetSize else { return }
        if animated && popover.isShown {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                popover.contentSize = targetSize
            }
        } else {
            popover.contentSize = targetSize
        }
    }

    private func configureStatusButton() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(togglePopover(_:))
    }

    private func configurePopover() {
        popover.behavior = .transient
        popover.animates = true
        let rootView = MenuBarPopoverView(
            coordinator: coordinator,
            onClosePopover: { [weak self] in
                self?.popover.performClose(nil)
            },
            onOpenOnboarding: onOpenOnboarding,
            onOpenPreferences: onOpenPreferences,
            onQuit: onQuit,
            onPreferredSizeChange: { [weak self] in
                DispatchQueue.main.async {
                    self?.updatePopoverSize(animated: true)
                }
            }
        )
        let controller = NSHostingController(rootView: rootView)
        // Single sizing authority: manual exact measurement avoids sizingOptions vs contentSize twitch.
        controller.sizingOptions = []
        self.hostingController = controller
        popover.contentViewController = controller
        updatePopoverSize(animated: false)
    }
}
