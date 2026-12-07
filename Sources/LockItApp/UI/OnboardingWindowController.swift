import Cocoa
import SwiftUI
import LockItCore

enum OnboardingStep: Int, CaseIterable, Identifiable {
    case welcome = 0
    case permissions = 1
    case lockModes = 2
    case agentsAndTips = 3

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .welcome: return "Menu Bar"
        case .permissions: return "Permissions"
        case .lockModes: return "Lock Modes"
        case .agentsAndTips: return "Agents & CLI"
        }
    }

    var iconName: String {
        switch self {
        case .welcome: return "menubar.rectangle"
        case .permissions: return "checkmark.shield.fill"
        case .lockModes: return "lock.shield.fill"
        case .agentsAndTips: return "cpu.fill"
        }
    }

    var accentColor: Color {
        switch self {
        case .welcome: return .indigo
        case .permissions: return .green
        case .lockModes: return .cyan
        case .agentsAndTips: return .purple
        }
    }
}

@MainActor
@Observable
final class OnboardingViewModel {
    var currentStep: OnboardingStep

    init(step: OnboardingStep = .welcome) {
        self.currentStep = step
    }
}

private struct OnboardingPrimaryButtonStyle: ButtonStyle {
    var tint: Color = .indigo
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(tint.opacity(isEnabled ? (configuration.isPressed ? 0.78 : (isHovered ? 1.0 : 0.90)) : 0.40))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.white.opacity(isHovered ? 0.28 : 0.16), lineWidth: 1)
                    )
            )
            .foregroundStyle(Color.white.opacity(isEnabled ? 1.0 : 0.65))
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

private struct OnboardingSecondaryButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.16 : (isHovered ? 0.11 : 0.07)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.primary.opacity(isHovered ? 0.20 : 0.12), lineWidth: 1)
                    )
            )
            .foregroundStyle(Color.primary)
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

private struct OnboardingGhostButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.12 : (isHovered ? 0.07 : 0.0)))
            )
            .foregroundStyle(isHovered ? Color.primary : Color.secondary)
            .animation(.easeOut(duration: 0.10), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

struct OnboardingView: View {
    static let windowSize = NSSize(width: 640, height: 500)

    var coordinator: LockCoordinator
    @Bindable var viewModel: OnboardingViewModel
    var onOpenMenuBarPopover: () -> Void
    var onOpenPreferences: (PreferencesTab) -> Void
    var onFinish: (_ revealMenuBar: Bool) -> Void

    var body: some View {
        VStack(spacing: 0) {
            headerSection
            Divider()
            contentStage
            Divider()
            footerSection
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Top Header & Stepper

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                AppBrandIconView(size: 44, cornerRadius: 11)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Welcome to LockIt")
                        .font(.system(size: 18, weight: .bold))
                    Text("Keep your Mac awake for AI agents while locking physical input.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 7, height: 7)
                    Text("Running • Menu Bar")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.green)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .circular)
                        .fill(Color.green.opacity(0.14))
                        .overlay(
                            Capsule(style: .circular)
                                .strokeBorder(Color.green.opacity(0.32), lineWidth: 1)
                        )
                )
            }

            HStack(spacing: 6) {
                ForEach(OnboardingStep.allCases) { step in
                    stepPill(step)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private func stepPill(_ step: OnboardingStep) -> some View {
        let isSelected = viewModel.currentStep == step
        let isPassed = step.rawValue < viewModel.currentStep.rawValue
        let needsAttention = (step == .permissions && !coordinator.accessibilityGranted)

        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                viewModel.currentStep = step
            }
        } label: {
            HStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(
                            isSelected
                                ? step.accentColor
                                : (isPassed ? step.accentColor.opacity(0.22) : Color.primary.opacity(0.10))
                        )
                        .frame(width: 18, height: 18)

                    if isPassed && !needsAttention {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(step.accentColor)
                    } else {
                        Text("\(step.rawValue + 1)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(isSelected ? .white : Color.primary.opacity(0.75))
                    }
                }

                Text(step.title)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.72))
                    .lineLimit(1)

                if needsAttention {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 6, height: 6)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .padding(.horizontal, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? step.accentColor.opacity(0.16) : Color.primary.opacity(0.045))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                isSelected ? step.accentColor.opacity(0.42) : Color.primary.opacity(0.08),
                                lineWidth: 1
                            )
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Center Content Stage

    private var contentStage: some View {
        ZStack(alignment: .topLeading) {
            switch viewModel.currentStep {
            case .welcome:
                stepWelcomeView
                    .transition(.opacity)
            case .permissions:
                stepPermissionsView
                    .transition(.opacity)
            case .lockModes:
                stepLockModesView
                    .transition(.opacity)
            case .agentsAndTips:
                stepAgentsAndTipsView
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Step 1: Welcome & Menu Bar Callout

    private var stepWelcomeView: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Visual Menu Bar Mockup Card
            VStack(alignment: .leading, spacing: 10) {
                // Simulated macOS Top Menu Bar with Notch
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.10, green: 0.12, blue: 0.18), Color(red: 0.07, green: 0.09, blue: 0.14)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(height: 36)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                        )

                    HStack(spacing: 12) {
                        HStack(spacing: 10) {
                            Image(systemName: "apple.logo")
                                .font(.system(size: 11))
                            Text("Finder")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("File")
                                .font(.system(size: 10.5))
                                .opacity(0.65)
                            Text("Edit")
                                .font(.system(size: 10.5))
                                .opacity(0.65)
                        }
                        .foregroundStyle(.white.opacity(0.82))

                        Spacer()

                        // Right Menu Bar Icons with LockIt Highlighted
                        HStack(spacing: 10) {
                            ZStack {
                                Circle()
                                    .fill(Color.cyan.opacity(0.24))
                                    .frame(width: 26, height: 26)
                                Circle()
                                    .strokeBorder(Color.cyan, lineWidth: 1.5)
                                    .frame(width: 26, height: 26)
                                Image(systemName: "lock.open.fill")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.cyan)
                            }

                            Image(systemName: "wifi")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.white.opacity(0.75))
                            Image(systemName: "battery.75")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.white.opacity(0.75))
                            Text("12:40")
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.80))
                        }
                    }
                    .padding(.horizontal, 14)

                    // Centered MacBook Notch Silhouette
                    UnevenRoundedRectangle(
                        topLeadingRadius: 0,
                        bottomLeadingRadius: 7,
                        bottomTrailingRadius: 7,
                        topTrailingRadius: 0,
                        style: .continuous
                    )
                    .fill(Color.black)
                    .frame(width: 92, height: 18)
                    .frame(maxHeight: .infinity, alignment: .top)
                }
                .frame(height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.up.right.circle.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.cyan)
                            Text("Look at the top-right Menu Bar")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        Text("LockIt runs quietly in your Menu Bar so it never clutters your Dock. Click the lock icon anytime.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 8)

                    Button {
                        onOpenMenuBarPopover()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "menubar.arrow.up.rectangle")
                                .font(.system(size: 11, weight: .semibold))
                            Text("Open Popover")
                        }
                    }
                    .buttonStyle(OnboardingSecondaryButtonStyle())
                }
            }
            .padding(14)
            .background(onboardingCardBackground)

            // 3 Core Pillars
            HStack(spacing: 10) {
                featureTile(
                    icon: "bolt.shield.fill",
                    color: .indigo,
                    title: "Stay Awake",
                    detail: "Prevents system & display sleep while your AI agents run unattended."
                )
                featureTile(
                    icon: "hand.raised.slash.fill",
                    color: .cyan,
                    title: "Block Physical Input",
                    detail: "Stops human keyboard, mouse & trackpad; synthetic agents keep working."
                )
                featureTile(
                    icon: "touchid",
                    color: .mint,
                    title: "Biometric Unlock",
                    detail: "Unlock safely with Touch ID, Apple Watch, or your Mac password."
                )
            }

            HStack(spacing: 7) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.indigo)
                Text("Tip: Opening LockIt again from Spotlight or Applications always reveals the Menu Bar popover.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 4)
        }
    }

    private func featureTile(icon: String, color: Color, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(color.opacity(0.16))
                    .frame(width: 28, height: 28)
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(color)
            }
            Text(title)
                .font(.system(size: 12, weight: .semibold))
            Text(detail)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .background(onboardingCardBackground)
    }

    // MARK: - Step 2: Permissions & Security

    private var stepPermissionsView: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Card 1: Accessibility
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill((coordinator.accessibilityGranted ? Color.green : Color.orange).opacity(0.16))
                            .frame(width: 34, height: 34)
                        Image(systemName: coordinator.accessibilityGranted ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(coordinator.accessibilityGranted ? .green : .orange)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("Accessibility Permission")
                                .font(.system(size: 13, weight: .semibold))
                            statusTag(
                                text: coordinator.accessibilityGranted ? "ACTIVE" : "REQUIRED",
                                color: coordinator.accessibilityGranted ? .green : .orange
                            )
                        }
                        Text("Required so LockIt can intercept physical keyboard, mouse, and trackpad input while passing synthetic agent events (PID > 0).")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if coordinator.accessibilityGranted {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.green)
                        Text("Permission Active — Ready to lock physical input immediately.")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.green)
                    }
                    .padding(.leading, 46)
                } else {
                    HStack(spacing: 8) {
                        Button("Request Prompt") {
                            coordinator.requestAccessibilityPrompt()
                        }
                        .buttonStyle(OnboardingPrimaryButtonStyle(tint: .indigo))

                        Button("Open System Settings") {
                            AccessibilityChecker.openAccessibilitySettings()
                        }
                        .buttonStyle(OnboardingSecondaryButtonStyle())

                        Spacer(minLength: 4)

                        Text("Auto-detects when toggled on…")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.leading, 46)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(onboardingCardBackground)

            // Card 2: Biometric Unlock
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.cyan.opacity(0.16))
                        .frame(width: 34, height: 34)
                    Image(systemName: "touchid")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.cyan)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("Unlock Authentication")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Detected: \(coordinator.biometrySummary). Press \(coordinator.settings.lockHotkey.displayLabel) anytime to lock or trigger unlock authentication.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(onboardingCardBackground)

            // Card 3: Code Signing Identity
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill((coordinator.signingIsPersistent ? Color.green : Color.indigo).opacity(0.16))
                        .frame(width: 34, height: 34)
                    Image(systemName: coordinator.signingIsPersistent ? "checkmark.seal.fill" : "signature")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(coordinator.signingIsPersistent ? .green : .indigo)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Code Signing Identity")
                            .font(.system(size: 13, weight: .semibold))
                        statusTag(
                            text: coordinator.signingIsPersistent ? "PERSISTENT" : "AD-HOC",
                            color: coordinator.signingIsPersistent ? .green : .secondary
                        )
                    }
                    Text(
                        coordinator.signingIsPersistent
                            ? "Local signing certificate active — macOS preserves Accessibility trust across rebuilds."
                            : "Tip: Run ./Scripts/setup-dev-cert.sh once if you rebuild locally so macOS remembers Accessibility."
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(onboardingCardBackground)
        }
    }

    // MARK: - Step 3: Short Tutorial — Lock Modes & Shortcuts

    private var stepLockModesView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                // Transparent Watch Card
                VStack(alignment: .leading, spacing: 10) {
                    // Mini Dynamic Island Visual
                    ZStack(alignment: .top) {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.12, green: 0.15, blue: 0.24), Color(red: 0.08, green: 0.10, blue: 0.15)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(height: 62)
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(Color.indigo.opacity(0.32), lineWidth: 1)
                            )

                        HStack(spacing: 8) {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.cyan)
                            Text("04:18")
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white)
                            Text("•")
                                .font(.system(size: 9))
                                .foregroundStyle(.white.opacity(0.45))
                            Text("3 Agents")
                                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.cyan)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(
                            UnevenRoundedRectangle(
                                topLeadingRadius: 0,
                                bottomLeadingRadius: 10,
                                bottomTrailingRadius: 10,
                                topTrailingRadius: 0,
                                style: .continuous
                            )
                            .fill(Color.black)
                        )

                        Text("Live Agent Screen Visible")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                            .padding(.top, 38)
                    }

                    HStack {
                        Label("Transparent Watch", systemImage: "eye.fill")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(Color.primary)
                        Spacer()
                        hotkeyBadge(coordinator.settings.lockHotkey.displayLabel, color: .indigo)
                    }

                    Text("Dynamic Island hugs your MacBook notch. Watch GUI or CLI agents work live while human input stays blocked.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(13)
                .frame(maxWidth: .infinity, minHeight: 196, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.indigo.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.indigo.opacity(0.24), lineWidth: 1)
                        )
                )

                // Privacy Blur Card
                VStack(alignment: .leading, spacing: 10) {
                    // Mini Frosted Dashboard Visual
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.08, green: 0.16, blue: 0.24), Color(red: 0.11, green: 0.09, blue: 0.20)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(height: 62)
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(Color.cyan.opacity(0.32), lineWidth: 1)
                            )

                        VStack(spacing: 4) {
                            HStack(spacing: 5) {
                                Image(systemName: "eye.slash.fill")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(.cyan)
                                Text("Privacy Shield")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                            Text("CPU 48%  ·  74% Bat  ·  3 Agents")
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.72))
                        }
                    }

                    HStack {
                        Label("Privacy Blur", systemImage: "eye.slash.fill")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(Color.primary)
                        Spacer()
                        hotkeyBadge(coordinator.settings.blurLockHotkey.displayLabel, color: .cyan)
                    }

                    Text("Blurs and dims your screen with a live Vitals & Agents dashboard. Enable Redact Mode for public cafes.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(13)
                .frame(maxWidth: .infinity, minHeight: 196, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.cyan.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.cyan.opacity(0.24), lineWidth: 1)
                        )
                )
            }

            // Bottom Unlock Guide Strip
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.mint.opacity(0.16))
                        .frame(width: 34, height: 34)
                    Image(systemName: "touchid")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.mint)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("How to Unlock Safely")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("Press \(coordinator.settings.lockHotkey.displayLabel) while locked to authenticate via Touch ID, Apple Watch, or Mac password. Menu Bar controls and Quit stay hard-locked until authentication succeeds.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(onboardingCardBackground)
        }
    }

    // MARK: - Step 4: Auto-Detected Agents, Smart Profiles & CLI

    private var stepAgentsAndTipsView: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Card 1: Automatic Agent Discovery
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Automatic Agent Discovery", systemImage: "cpu.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    statusTag(
                        text: coordinator.activeAgents.isEmpty ? "ZERO CONFIG" : "\(coordinator.activeAgents.count) DETECTED NOW",
                        color: .purple
                    )
                }

                Text("LockIt automatically detects running AI, coding, and browser-automation agents — no manual keywords required.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !coordinator.activeAgents.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(Array(coordinator.activeAgents.prefix(3))) { agent in
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(agent.state.isActive ? Color.cyan : Color.secondary)
                                    .frame(width: 6, height: 6)
                                Text(agent.name)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Capsule(style: .circular)
                                    .fill(Color.primary.opacity(0.07))
                                    .overlay(
                                        Capsule(style: .circular)
                                            .strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.75)
                                    )
                            )
                        }
                        if coordinator.activeAgents.count > 3 {
                            Text("+\(coordinator.activeAgents.count - 3) more")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                } else {
                    Text("Recognizes Antigravity, Claude Code, Codex, Orca, Cursor, Playwright, and active local automation scripts.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(onboardingCardBackground)

            // Card 2: 1-Click Smart Profiles
            VStack(alignment: .leading, spacing: 8) {
                Text("1-Click Smart Profiles (in Menu Bar Popover)")
                    .font(.system(size: 12, weight: .semibold))

                HStack(spacing: 8) {
                    ForEach(Array(coordinator.settings.profiles.prefix(4))) { profile in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 5) {
                                Image(systemName: profile.iconName)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(profile.visualMode == .blur ? .cyan : .indigo)
                                Text(shortProfileName(profile.name))
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                            }
                            Text(profile.visualMode.shortName)
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(0.055))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75)
                                )
                        )
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(onboardingCardBackground)

            // Card 3: Terminal CLI & Settings
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Terminal CLI & Agent Wrapper")
                        .font(.system(size: 12, weight: .semibold))
                    Text("lockit status · lockit agents · lockit run --name \"Agent\" -- <cmd>")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Button("Open Settings…") {
                    onFinish(false)
                    onOpenPreferences(.general)
                }
                .buttonStyle(OnboardingSecondaryButtonStyle())
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(onboardingCardBackground)
        }
    }

    // MARK: - Bottom Footer Bar

    private var footerSection: some View {
        HStack(spacing: 10) {
            Toggle(
                "Show on launch",
                isOn: Binding(
                    get: { coordinator.settings.showWelcomeOnLaunch },
                    set: { val in coordinator.updateSettings { $0.showWelcomeOnLaunch = val } }
                )
            )
            .toggleStyle(.checkbox)
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)

            Spacer()

            if viewModel.currentStep != .agentsAndTips {
                Button("Skip") {
                    onFinish(false)
                }
                .buttonStyle(OnboardingGhostButtonStyle())
            }

            if viewModel.currentStep.rawValue > 0 {
                Button("Back") {
                    if let prev = OnboardingStep(rawValue: viewModel.currentStep.rawValue - 1) {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            viewModel.currentStep = prev
                        }
                    }
                }
                .buttonStyle(OnboardingSecondaryButtonStyle())
            }

            if let next = OnboardingStep(rawValue: viewModel.currentStep.rawValue + 1) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        viewModel.currentStep = next
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text("Next")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                    }
                }
                .buttonStyle(OnboardingPrimaryButtonStyle(tint: .indigo))
            } else {
                Button {
                    onFinish(true)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Start Using LockIt")
                    }
                }
                .buttonStyle(OnboardingPrimaryButtonStyle(tint: .green))
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    // MARK: - Shared Helpers

    private var onboardingCardBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.primary.opacity(0.055))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            )
    }

    private func statusTag(text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule(style: .circular).fill(color.opacity(0.16)))
    }

    private func hotkeyBadge(_ label: String, color: Color) -> some View {
        Text(label)
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(color.opacity(0.16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(color.opacity(0.30), lineWidth: 1)
                    )
            )
    }

    private func shortProfileName(_ name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("coffee") { return "Coffee" }
        if lower.contains("overnight") { return "Overnight" }
        if lower.contains("cafe") { return "Public Cafe" }
        if lower.contains("strict") { return "Strict CLI" }
        return String(name.prefix(12))
    }
}

@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private let coordinator: LockCoordinator
    private let viewModel = OnboardingViewModel()
    private let onOpenMenuBarPopover: () -> Void
    private let onOpenPreferences: (PreferencesTab) -> Void
    private var window: NSWindow?

    init(
        coordinator: LockCoordinator,
        onOpenMenuBarPopover: @escaping () -> Void,
        onOpenPreferences: @escaping (PreferencesTab) -> Void
    ) {
        self.coordinator = coordinator
        self.onOpenMenuBarPopover = onOpenMenuBarPopover
        self.onOpenPreferences = onOpenPreferences
        super.init()
    }

    var isVisible: Bool {
        window?.isVisible == true
    }

    func bringToFront() {
        guard let existing = window else { return }
        presentAccessoryWindowFrontmost(existing)
    }

    func show(step: OnboardingStep = .welcome) {
        viewModel.currentStep = step
        coordinator.refreshPermissions()
        coordinator.refreshAgentsNow()

        if let existing = window {
            presentAccessoryWindowFrontmost(existing)
            return
        }

        let targetSize = OnboardingView.windowSize
        let hostingController = NSHostingController(
            rootView: OnboardingView(
                coordinator: coordinator,
                viewModel: viewModel,
                onOpenMenuBarPopover: { [weak self] in
                    self?.onOpenMenuBarPopover()
                },
                onOpenPreferences: { [weak self] tab in
                    self?.onOpenPreferences(tab)
                },
                onFinish: { [weak self] revealMenuBar in
                    guard let self else { return }
                    self.markCompletedIfNeeded()
                    self.window?.close()
                    if revealMenuBar {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                            self?.onOpenMenuBarPopover()
                        }
                    }
                }
            )
        )
        // Prevent NSHostingController from overriding our explicit window size on macOS 26/27.
        hostingController.sizingOptions = []

        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: targetSize),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "Welcome to LockIt"
        win.toolbar = nil
        win.isReleasedWhenClosed = false
        win.collectionBehavior = [.moveToActiveSpace]
        win.delegate = self
        win.contentViewController = hostingController
        win.setContentSize(targetSize)
        win.center()

        self.window = win
        presentAccessoryWindowFrontmost(win)
    }

    func windowWillClose(_ notification: Notification) {
        markCompletedIfNeeded()
    }

    private func markCompletedIfNeeded() {
        if !coordinator.settings.hasCompletedOnboarding {
            coordinator.updateSettings { $0.hasCompletedOnboarding = true }
        }
    }
}
