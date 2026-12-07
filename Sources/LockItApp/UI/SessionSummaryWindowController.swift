import Cocoa
import SwiftUI
import LockItCore

/// Feature 4: Post-Unlock Session Summary HUD Toast
/// Appears neatly in the top-right below the Menu Bar right after Touch ID unlock.
struct SessionSummaryHUDView: View {
    static let fixedWidth: CGFloat = 384

    let summary: LockSessionSummary
    var onOpenTamperLog: () -> Void
    var onDismiss: () -> Void
    var onHoverChanged: (Bool) -> Void = { _ in }

    private var statusColor: Color {
        if summary.hardwareTamperCount > 0 || summary.intruderSnapshotCount > 0 { return .red }
        if summary.totalSecurityEvents > 0 || summary.watchdogAlertCount > 0 { return .orange }
        return .mint
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack(spacing: 10) {
                AppBrandIconView(size: 34, cornerRadius: 9)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Session Summary")
                            .font(.system(size: 13.5, weight: .bold))
                        Text(summary.formattedDuration)
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(.cyan)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule(style: .circular).fill(Color.cyan.opacity(0.16)))
                    }
                    Text(subtitleLine)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }

            // 3 Compact Stat Tiles
            HStack(spacing: 8) {
                statTile(
                    icon: "hand.raised.fill",
                    title: "BLOCKED",
                    value: "\(summary.totalSecurityEvents)",
                    color: summary.totalSecurityEvents > 0 ? .orange : .mint
                )
                statTile(
                    icon: "battery.75",
                    title: "BATTERY",
                    value: compactBatteryText,
                    color: .cyan
                )
                statTile(
                    icon: "shield.lefthalf.filled",
                    title: "ALERTS",
                    value: "\(summary.hardwareTamperCount + summary.watchdogAlertCount)",
                    color: (summary.hardwareTamperCount + summary.watchdogAlertCount) > 0 ? .red : .secondary
                )
            }

            // Agents & Captures Details
            if !summary.completedAgentNames.isEmpty || !summary.activeAgentNames.isEmpty || summary.intruderSnapshotCount > 0 {
                VStack(alignment: .leading, spacing: 4) {
                    if !summary.completedAgentNames.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.mint)
                            Text("Completed: \(summary.completedAgentNames.prefix(3).joined(separator: ", "))")
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                        }
                    } else if !summary.activeAgentNames.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "cpu.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.cyan)
                            Text("Running: \(summary.activeAgentNames.prefix(3).joined(separator: ", "))")
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                        }
                    }

                    if summary.intruderSnapshotCount > 0 {
                        HStack(spacing: 6) {
                            Image(systemName: "camera.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.orange)
                            Text("\(summary.intruderSnapshotCount) intruder snapshot(s) captured")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.orange)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.055))
                )
            }

            // Footer Actions
            HStack(spacing: 8) {
                Button {
                    onDismiss()
                    onOpenTamperLog()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "list.bullet.rectangle")
                            .font(.system(size: 11, weight: .semibold))
                        Text(summary.hasSecurityAlert ? "Review Security Log" : "View Tamper Log")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(summary.hasSecurityAlert ? statusColor.opacity(0.20) : Color.primary.opacity(0.08))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(summary.hasSecurityAlert ? statusColor.opacity(0.45) : Color.primary.opacity(0.12), lineWidth: 1)
                            )
                    )
                    .foregroundStyle(summary.hasSecurityAlert ? statusColor : Color.primary)
                }
                .buttonStyle(.plain)

                Spacer()

                Button("Dismiss") {
                    onDismiss()
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
            }
        }
        .padding(16)
        .frame(width: Self.fixedWidth)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(statusColor.opacity(summary.hasSecurityAlert ? 0.45 : 0.22), lineWidth: 1)
                )
        )
        .onHover { onHoverChanged($0) }
    }

    private var subtitleLine: String {
        var parts = [summary.visualMode.displayName]
        if let profile = summary.profileName, !profile.isEmpty {
            parts.append(profile)
        }
        parts.append(summary.hasSecurityAlert ? "Attention needed" : "Clean session")
        return parts.joined(separator: " • ")
    }

    private var compactBatteryText: String {
        guard let start = summary.startBatteryPercent, let end = summary.endBatteryPercent else {
            return summary.endBatteryPercent.map { "\($0)%" } ?? "—"
        }
        let delta = end - start
        let sign = delta > 0 ? "+" : ""
        return delta == 0 ? "\(end)%" : "\(end)% (\(sign)\(delta)%)"
    }

    private func statTile(icon: String, title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(color)
                Text(title)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                .foregroundStyle(color == .secondary ? Color.primary : color)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )
        )
    }
}

private final class SessionSummaryPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class SessionSummaryWindowController {
    private let onOpenTamperLog: () -> Void
    private var panel: SessionSummaryPanel?
    private var dismissTimer: Timer?
    private var isHovered: Bool = false

    init(onOpenTamperLog: @escaping () -> Void) {
        self.onOpenTamperLog = onOpenTamperLog
    }

    func show(summary: LockSessionSummary) {
        dismiss()

        let view = SessionSummaryHUDView(
            summary: summary,
            onOpenTamperLog: { [weak self] in
                self?.onOpenTamperLog()
            },
            onDismiss: { [weak self] in
                self?.dismiss()
            },
            onHoverChanged: { [weak self] hovering in
                self?.isHovered = hovering
                if !hovering {
                    self?.scheduleAutoDismiss(seconds: 6.0)
                } else {
                    self?.dismissTimer?.invalidate()
                    self?.dismissTimer = nil
                }
            }
        )

        let hc = NSHostingController(rootView: view)
        let measured = hc.sizeThatFits(in: CGSize(width: SessionSummaryHUDView.fixedWidth, height: 600))
        let targetSize = NSSize(width: SessionSummaryHUDView.fixedWidth, height: ceil(measured.height))
        hc.sizingOptions = []

        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = NSPoint(
            x: visible.maxX - targetSize.width - 16,
            y: visible.maxY - targetSize.height - 16
        )

        let win = SessionSummaryPanel(
            contentRect: NSRect(origin: origin, size: targetSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = true
        win.level = .floating
        win.collectionBehavior = [.moveToActiveSpace, .ignoresCycle]
        win.isReleasedWhenClosed = false
        win.contentViewController = hc
        win.setContentSize(targetSize)
        win.alphaValue = 0.0
        win.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            win.animator().alphaValue = 1.0
        }

        self.panel = win
        scheduleAutoDismiss(seconds: 12.0)
    }

    func dismiss() {
        dismissTimer?.invalidate()
        dismissTimer = nil
        isHovered = false
        guard let existing = panel else { return }
        panel = nil
        existing.orderOut(nil)
        existing.close()
    }

    private func scheduleAutoDismiss(seconds: TimeInterval) {
        dismissTimer?.invalidate()
        dismissTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isHovered else { return }
                self.dismiss()
            }
        }
    }
}
