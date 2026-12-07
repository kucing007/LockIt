import Cocoa
import SwiftUI
import QuartzCore
import LockItCore

@MainActor
@Observable
final class OverlayDisplayState {
    var mode: VisualMode = .watch
    var lockState: LockState = .unlocked
    var strictInputLock: Bool = false
    var dimInBlur: Bool = true
    var unlockHotkeyLabel: String = HotkeySpec.defaultLock.displayLabel
    var elapsedText: String = "00:00"
    var remainingText: String? = nil
    var blockedInputCount: Int = 0 {
        didSet { explicitTotalBlockedCount = nil }
    }
    var spaceSwitchCount: Int = 0 {
        didSet { explicitTotalBlockedCount = nil }
    }
    var tamperBanner: String? = nil
    var isPresented: Bool = false
    var tamperShakeToken: Int = 0

    // v1.2 + v2.0 telemetry, alerts & protection state
    var vitals: SystemVitalsSnapshot? = nil
    var agents: [AgentActivitySnapshot] = []
    var privacyRedactMode: Bool = false
    var activeProfileName: String? = nil
    var pinnedAppName: String? = nil
    var alertBanner: AlertNotificationPayload? = nil
    var pushedProgress: Double? = nil
    var idleCountdownSeconds: Int? = nil
    var forceBlurForNonPinnedSpace: Bool = false
    var spotlightCutoutRect: CGRect? = nil
    var spotlightCutoutDisplayID: CGDirectDisplayID? = nil
    var hideWatchFromCapture: Bool = false
    var recentLogLines: [String] = []
    var pinnedPiPImage: NSImage? = nil
    var usePreviewFrostedBackdrop: Bool = false

    private var explicitTotalBlockedCount: Int? = nil

    var totalBlockedCount: Int {
        get { explicitTotalBlockedCount ?? (blockedInputCount + spaceSwitchCount) }
        set { explicitTotalBlockedCount = newValue }
    }

    var effectiveMode: VisualMode {
        forceBlurForNonPinnedSpace ? .blur : mode
    }

    var activeAgentCount: Int {
        agents.filter { $0.state.isActive }.count
    }

    var effectiveProgress: Double? {
        if let pushedProgress { return max(0, min(1, pushedProgress)) }
        return agents.first(where: { $0.state.isActive && $0.progress != nil })?.progress
    }
}

@MainActor
@Observable
final class PanelDisplayContext {
    var isPrimaryDisplay: Bool
    var notchMetrics: ScreenNotchMetrics
    var displayID: CGDirectDisplayID

    init(isPrimaryDisplay: Bool, notchMetrics: ScreenNotchMetrics, displayID: CGDirectDisplayID) {
        self.isPrimaryDisplay = isPrimaryDisplay
        self.notchMetrics = notchMetrics
        self.displayID = displayID
    }
}

private final class ShieldPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // Never allow macOS to push borderless shield overlays down below the notch or menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

extension ScreenNotchMetrics {
    static func from(screen: NSScreen) -> ScreenNotchMetrics {
        ScreenNotchMetrics(
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame,
            safeAreaTop: screen.safeAreaInsets.top,
            auxTopLeft: screen.auxiliaryTopLeftArea,
            auxTopRight: screen.auxiliaryTopRightArea
        )
    }
}

private extension NSScreen {
    var lockItDisplayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

/// Closed cubic-Bezier Dynamic Island silhouette (pure black fill) with G2-like concave ears
/// and continuous convex bottom corners matching MacBook Pro hardware curvature.
private struct DynamicIslandNotchFillShape: Shape {
    var earRadius: CGFloat = 7
    var bottomRadius: CGFloat = 12

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(earRadius, bottomRadius) }
        set {
            earRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var p = DynamicIslandNotchGeometry.openOutlinePath(
            in: rect,
            earRadius: earRadius,
            bottomRadius: bottomRadius,
            inset: 0
        )
        p.closeSubpath()
        return p
    }
}

/// Open-top cubic-Bezier stroke path (NO top horizontal segment at y=0) so the glowing outline
/// never leaks across the hardware bezel.
private struct DynamicIslandBorderShape: Shape {
    var earRadius: CGFloat = 7
    var bottomRadius: CGFloat = 12
    var inset: CGFloat = 0.5

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(earRadius, bottomRadius) }
        set {
            earRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        DynamicIslandNotchGeometry.openOutlinePath(
            in: rect,
            earRadius: earRadius,
            bottomRadius: bottomRadius,
            inset: inset
        )
    }
}

private enum DynamicIslandNotchGeometry {
    static let cubicHandleFactor: CGFloat = 0.60

    static func openOutlinePath(
        in rect: CGRect,
        earRadius: CGFloat,
        bottomRadius: CGFloat,
        inset: CGFloat
    ) -> Path {
        let ear = min(earRadius, rect.width * 0.14, rect.height * 0.45)
        let innerWidth = max(0, rect.width - ear * 2 - inset * 2)
        let br = min(bottomRadius, innerWidth / 2, max(0, rect.height - ear - inset))
        let k = cubicHandleFactor

        let leftTipX = rect.minX + inset
        let leftWallX = rect.minX + ear + inset
        let rightWallX = rect.maxX - ear - inset
        let rightTipX = rect.maxX - inset
        let topY = rect.minY
        let bottomY = rect.maxY - inset
        let earEndY = topY + ear

        var p = Path()
        // Outer top-left ear tip flush against hardware bezel
        p.move(to: CGPoint(x: leftTipX, y: topY))
        // Concave left ear down into left vertical wall
        p.addCurve(
            to: CGPoint(x: leftWallX, y: earEndY),
            control1: CGPoint(x: leftTipX + ear * k, y: topY),
            control2: CGPoint(x: leftWallX, y: topY + ear * (1 - k))
        )
        // Left vertical wall
        p.addLine(to: CGPoint(x: leftWallX, y: bottomY - br))
        // Bottom-left convex corner
        p.addCurve(
            to: CGPoint(x: leftWallX + br, y: bottomY),
            control1: CGPoint(x: leftWallX, y: bottomY - br * (1 - k)),
            control2: CGPoint(x: leftWallX + br * (1 - k), y: bottomY)
        )
        // Flat bottom edge
        p.addLine(to: CGPoint(x: rightWallX - br, y: bottomY))
        // Bottom-right convex corner
        p.addCurve(
            to: CGPoint(x: rightWallX, y: bottomY - br),
            control1: CGPoint(x: rightWallX - br * (1 - k), y: bottomY),
            control2: CGPoint(x: rightWallX, y: bottomY - br * (1 - k))
        )
        // Right vertical wall
        p.addLine(to: CGPoint(x: rightWallX, y: earEndY))
        // Concave right ear up to top-right ear tip (intentionally OPEN at top!)
        p.addCurve(
            to: CGPoint(x: rightTipX, y: topY),
            control1: CGPoint(x: rightWallX, y: topY + ear * (1 - k)),
            control2: CGPoint(x: rightTipX - ear * k, y: topY)
        )
        return p
    }
}

/// Spotlight cutout mask: fills the entire display EXCEPT a rounded hole over the pinned window.
private struct SpotlightCutoutMaskShape: Shape {
    var cutoutRect: CGRect
    var cornerRadius: CGFloat = 12

    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addRect(rect)
        let clamped = cutoutRect.intersection(rect)
        if !clamped.isNull && clamped.width > 12 && clamped.height > 12 {
            p.addRoundedRect(
                in: clamped,
                cornerSize: CGSize(width: cornerRadius, height: cornerRadius),
                style: .continuous
            )
        }
        return p
    }
}

/// Low-power status indicator dot: static soft glow with event-driven spring pulse
/// (zero perpetual 120Hz ProMotion redraws during hours-long battery runs).
private struct StatusIndicatorDot: View {
    var color: Color
    var pulseTrigger: Int = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let suppressMotion = reduceMotion
        ZStack {
            Circle()
                .fill(color.opacity(0.28))
                .frame(width: 11, height: 11)
                .keyframeAnimator(initialValue: CGFloat(1.0), trigger: pulseTrigger) { content, scale in
                    content.scaleEffect(suppressMotion ? 1.0 : scale)
                } keyframes: { _ in
                    KeyframeTrack {
                        SpringKeyframe(1.42, duration: 0.14, spring: .snappy)
                        SpringKeyframe(1.0, duration: 0.28, spring: .smooth)
                    }
                }

            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
        }
        .animation(.easeInOut(duration: 0.22), value: color)
    }
}

private struct CrispDivider: View {
    var height: CGFloat = 12
    var opacity: Double = 0.22

    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(opacity))
            .frame(width: 1, height: height)
    }
}

private struct VisualEffectBlurView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .fullScreenUI
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.isEmphasized = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

struct ShieldOverlayRootView: View {
    var state: OverlayDisplayState
    var panelContext: PanelDisplayContext

    init(state: OverlayDisplayState, panelContext: PanelDisplayContext) {
        self.state = state
        self.panelContext = panelContext
    }

    init(state: OverlayDisplayState, isPrimaryDisplay: Bool, notchMetrics: ScreenNotchMetrics, displayID: CGDirectDisplayID = 0) {
        self.state = state
        self.panelContext = PanelDisplayContext(
            isPrimaryDisplay: isPrimaryDisplay,
            notchMetrics: notchMetrics,
            displayID: displayID
        )
    }

    var body: some View {
        ZStack {
            if state.effectiveMode == .watch {
                WatchOverlayView(
                    state: state,
                    isPrimaryDisplay: panelContext.isPrimaryDisplay,
                    notchMetrics: panelContext.notchMetrics,
                    displayID: panelContext.displayID
                )
                .transition(.opacity)
            } else {
                BlurOverlayView(
                    state: state,
                    isPrimaryDisplay: panelContext.isPrimaryDisplay
                )
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.all)
        .animation(.easeInOut(duration: 0.28), value: state.effectiveMode)
    }
}

// MARK: - Dynamic Island (Notched MacBook Display)

private struct DynamicIslandNotchView: View {
    var state: OverlayDisplayState
    var notchMetrics: ScreenNotchMetrics
    var isCompactSecondary: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum TrayContent: Equatable {
        case authenticating
        case idleCountdown(Int)
        case tamper(String)
        case alert(AlertNotificationPayload)
    }

    private var trayContent: TrayContent? {
        guard state.isPresented, !isCompactSecondary else { return nil }
        if state.lockState == .authenticating {
            return .authenticating
        }
        if let secs = state.idleCountdownSeconds, secs > 0 {
            return .idleCountdown(secs)
        }
        if let tamper = state.tamperBanner {
            return .tamper(tamper)
        }
        if let alert = state.alertBanner {
            return .alert(alert)
        }
        return nil
    }

    private var showExpandedTray: Bool {
        trayContent != nil
    }

    private var accentColor: Color {
        if state.tamperBanner != nil { return .orange }
        if state.lockState == .authenticating { return .cyan }
        if state.idleCountdownSeconds != nil { return .yellow }
        if let alert = state.alertBanner {
            switch alert.kind {
            case .done: return .mint
            case .blocked: return .orange
            case .error: return .red
            case .info: return .cyan
            }
        }
        return .cyan
    }

    private var activeEarRadius: CGFloat {
        state.isPresented ? 7 : 6
    }

    private var activeBottomRadius: CGFloat {
        if !state.isPresented { return 10 }
        return showExpandedTray ? 18 : 12
    }

    private var barHeight: CGFloat {
        if !state.isPresented {
            return max(28, notchMetrics.notchHeight)
        }
        return max(32, notchMetrics.idleIslandHeight)
    }

    private var notchGapWidth: CGFloat {
        state.isPresented ? (notchMetrics.notchWidth + 12) : notchMetrics.notchWidth
    }

    private var formattedBlockedBadge: String? {
        let count = state.totalBlockedCount
        guard count > 0 else { return nil }
        return count > 999 ? "•999+" : "•\(count)"
    }

    private static func measuredTextWidth(_ text: String, font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// Exact font-measured symmetric wing width (~108pt idle -> ~427pt total vs old 541pt),
    /// expanding cleanly when agent count, long duration, blocked count, or 4-mod hotkey appear
    /// so neither wing ever truncates with "...".
    private var dynamicWingWidth: CGFloat {
        let statusFont = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .bold)
        let agentFont = NSFont.monospacedSystemFont(ofSize: 9.5, weight: .semibold)
        let timeFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)
        let blockedFont = NSFont.monospacedSystemFont(ofSize: 10, weight: .bold)
        let keyFont = NSFont.systemFont(ofSize: 10, weight: .semibold)

        let statusText = state.strictInputLock ? "STRICT" : "LOCKED"
        // 16pt horizontal padding + 11pt dot + 6pt gap + 13pt lock icon + 6pt gap + measured label + 8pt cushion
        var leftWidth: CGFloat = 16 + 11 + 6 + 13 + 6 + Self.measuredTextWidth(statusText, font: statusFont) + 8
        if !isCompactSecondary && state.activeAgentCount > 0 {
            let agentText = "· \(state.activeAgentCount) AGT"
            leftWidth += 6 + Self.measuredTextWidth(agentText, font: agentFont)
        }

        let keyText = state.lockState == .authenticating ? "Auth…" : state.unlockHotkeyLabel
        // Key capsule = measured glyph width + 12pt horizontal capsule padding + 4pt modifier glyph slack
        let keyCapsuleWidth = Self.measuredTextWidth(keyText, font: keyFont) + 16

        let rightWidth: CGFloat
        if isCompactSecondary {
            rightWidth = 16 + keyCapsuleWidth + 8
        } else {
            let timeText = state.remainingText ?? state.elapsedText
            var rw: CGFloat = 16 + Self.measuredTextWidth(timeText, font: timeFont) + 5 + keyCapsuleWidth + 8
            if let blocked = formattedBlockedBadge {
                rw += 5 + Self.measuredTextWidth(blocked, font: blockedFont)
            }
            rightWidth = rw
        }

        let minWing: CGFloat = isCompactSecondary ? 96 : 108
        return max(minWing, ceil(max(leftWidth, rightWidth)))
    }

    var estimatedTotalWidth: CGFloat {
        if !state.isPresented {
            return notchMetrics.notchWidth + activeEarRadius * 2
        }
        return dynamicWingWidth * 2 + notchGapWidth + activeEarRadius * 2
    }

    var body: some View {
        let suppressMotion = reduceMotion
        VStack(spacing: 0) {
            // Top bar flush with hardware notch & Desktop/Fullscreen menu bar
            HStack(spacing: 0) {
                // Left wing
                HStack(spacing: 6) {
                    StatusIndicatorDot(color: accentColor, pulseTrigger: state.tamperShakeToken)

                    Image(systemName: state.strictInputLock ? "lock.shield.fill" : "lock.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(accentColor)

                    Text(state.strictInputLock ? "STRICT" : "LOCKED")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    if !isCompactSecondary && state.activeAgentCount > 0 {
                        Text("· \(state.activeAgentCount) AGT")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.cyan.opacity(0.88))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .contentTransition(.numericText())
                    }

                    Spacer(minLength: 0)
                }
                .padding(.leading, 12)
                .padding(.trailing, 4)
                .frame(width: state.isPresented ? dynamicWingWidth : 0, height: barHeight, alignment: .leading)
                .opacity(state.isPresented ? 1 : 0)
                .offset(x: state.isPresented ? 0 : 10)
                .clipped()

                // Center physical camera notch spacer (locked to hardware notch width)
                Color.clear
                    .frame(width: notchGapWidth, height: barHeight)

                // Right wing (exact mirror width for mathematical centering around notchCenterX)
                HStack(spacing: 5) {
                    Spacer(minLength: 0)

                    if !isCompactSecondary {
                        Text(state.remainingText ?? state.elapsedText)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)

                        if let blocked = formattedBlockedBadge {
                            Text(blocked)
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .foregroundStyle(.orange)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }

                        Text(state.lockState == .authenticating ? "Auth…" : state.unlockHotkeyLabel)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.84))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule(style: .circular).fill(Color.white.opacity(0.14)))
                    } else {
                        Text(state.unlockHotkeyLabel)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.76))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule(style: .circular).fill(Color.white.opacity(0.12)))
                    }
                }
                .padding(.leading, 4)
                .padding(.trailing, 12)
                .frame(width: state.isPresented ? dynamicWingWidth : 0, height: barHeight, alignment: .trailing)
                .opacity(state.isPresented ? 1 : 0)
                .offset(x: state.isPresented ? 0 : -10)
                .clipped()
            }

            // Expandable Dynamic Island tray cleanly below the physical notch (y >= barHeight)
            if let tray = trayContent {
                trayView(for: tray)
                    .padding(.horizontal, 18)
                    .padding(.top, 5)
                    .padding(.bottom, 10)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, activeEarRadius)
        .overlay(alignment: .bottom) {
            if state.isPresented, !isCompactSecondary, let progress = state.effectiveProgress {
                GeometryReader { geo in
                    let inset = activeEarRadius + activeBottomRadius
                    let trackWidth = max(0, geo.size.width - inset * 2)
                    ZStack(alignment: .leading) {
                        Capsule(style: .circular)
                            .fill(Color.white.opacity(0.10))
                            .frame(width: trackWidth, height: 2)
                        Capsule(style: .circular)
                            .fill(accentColor.opacity(0.92))
                            .frame(width: trackWidth * CGFloat(progress), height: 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                .frame(height: 2)
                .padding(.bottom, 2)
                .transition(.opacity)
            }
        }
        .background(
            DynamicIslandNotchFillShape(earRadius: activeEarRadius, bottomRadius: activeBottomRadius)
                .fill(Color.black)
                .shadow(color: .black.opacity(state.isPresented ? 0.48 : 0.0), radius: 12, y: 4)
        )
        .overlay(
            DynamicIslandBorderShape(earRadius: activeEarRadius, bottomRadius: activeBottomRadius, inset: 0.5)
                .stroke(
                    accentColor.opacity(state.isPresented ? (showExpandedTray ? 0.72 : 0.36) : 0.0),
                    lineWidth: 1
                )
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .white.opacity(0.30), location: 0.08),
                            .init(color: .white, location: 0.22),
                            .init(color: .white, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
        )
        .offset(x: notchMetrics.notchCenterX - notchMetrics.screenWidth / 2)
        .keyframeAnimator(initialValue: CGFloat.zero, trigger: state.tamperShakeToken) { content, offset in
            content.offset(x: suppressMotion ? 0 : offset)
        } keyframes: { _ in
            KeyframeTrack {
                SpringKeyframe(-5.5, duration: 0.055, spring: .snappy)
                SpringKeyframe(5.0, duration: 0.075, spring: .snappy)
                SpringKeyframe(-3.0, duration: 0.075, spring: .snappy)
                SpringKeyframe(1.5, duration: 0.075, spring: .snappy)
                SpringKeyframe(0, duration: 0.12, spring: .smooth)
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: showExpandedTray)
        .animation(.spring(response: 0.30, dampingFraction: 0.85), value: dynamicWingWidth)
        .animation(.easeOut(duration: 0.25), value: state.effectiveProgress)
    }

    @ViewBuilder
    private func trayView(for tray: TrayContent) -> some View {
        switch tray {
        case .authenticating:
            HStack(spacing: 8) {
                Image(systemName: "touchid")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.cyan)
                Text("Complete Touch ID or Mac password prompt…")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }

        case .idleCountdown(let secs):
            HStack(spacing: 8) {
                Image(systemName: "moon.zzz.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.yellow)
                Text("Agents idle — OS Lock in \(secs)s • Press \(state.unlockHotkeyLabel) to unlock")
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }

        case .tamper(let message):
            HStack(spacing: 8) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }

        case .alert(let alert):
            HStack(spacing: 8) {
                Image(systemName: alertIcon(alert.kind))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(accentColor)
                Text(formattedAlertText(alert))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
        }
    }

    private func alertIcon(_ kind: AlertKind) -> String {
        switch kind {
        case .done: return "checkmark.circle.fill"
        case .blocked: return "exclamationmark.bubble.fill"
        case .error: return "xmark.octagon.fill"
        case .info: return "info.circle.fill"
        }
    }

    private func formattedAlertText(_ alert: AlertNotificationPayload) -> String {
        if state.privacyRedactMode {
            return alert.kind.displayTitle
        }
        if let name = alert.agentName, !name.isEmpty {
            return "\(name): \(alert.message)"
        }
        return alert.message.isEmpty ? alert.kind.displayTitle : alert.message
    }
}

// MARK: - Floating Pill (Non-Notched & Secondary Non-Notched Displays)

private struct FloatingWatchPillView: View {
    var state: OverlayDisplayState
    var topOffset: CGFloat
    var isCompactSecondary: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var accentColor: Color {
        if state.tamperBanner != nil { return .orange }
        if state.lockState == .authenticating { return .cyan }
        if state.idleCountdownSeconds != nil { return .yellow }
        if let alert = state.alertBanner {
            switch alert.kind {
            case .done: return .mint
            case .blocked: return .orange
            case .error: return .red
            case .info: return .cyan
            }
        }
        return .cyan
    }

    private var formattedBlocked: String? {
        let count = state.totalBlockedCount
        guard count > 0 else { return nil }
        return count > 999 ? "• 999+ blocked" : "• \(count) blocked"
    }

    var body: some View {
        let suppressMotion = reduceMotion
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                StatusIndicatorDot(color: accentColor, pulseTrigger: state.tamperShakeToken)

                Image(systemName: state.strictInputLock ? "lock.shield.fill" : "lock.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accentColor)

                if isCompactSecondary {
                    Text(state.strictInputLock ? "LOCKED • STRICT" : "LOCKED")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)

                    CrispDivider(height: 12)

                    Text("\(state.unlockHotkeyLabel) to Unlock")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                } else {
                    Text(state.strictInputLock ? "LOCKED • STRICT" : "LOCKED • AGENT ACTIVE")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)

                    if state.activeAgentCount > 0 {
                        Text("\(state.activeAgentCount) AGT")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(.cyan)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule(style: .circular).fill(Color.cyan.opacity(0.16)))
                    }

                    CrispDivider(height: 12)

                    if let remaining = state.remainingText {
                        Text("OS Lock in \(remaining)")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(.white.opacity(0.88))
                    } else {
                        Text(state.elapsedText)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(.white.opacity(0.88))
                    }

                    if let blocked = formattedBlocked {
                        Text(blocked)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.orange.opacity(0.95))
                    }

                    CrispDivider(height: 12)

                    Text(state.lockState == .authenticating ? "Authenticating…" : "\(state.unlockHotkeyLabel) to Unlock")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 8)
            .background(Capsule(style: .circular).fill(Color.black.opacity(0.86)))
            .overlay(
                Capsule(style: .circular)
                    .strokeBorder(
                        accentColor.opacity(state.tamperBanner != nil ? 0.80 : 0.30),
                        lineWidth: 1
                    )
            )
            .shadow(color: .black.opacity(0.38), radius: 12, y: 4)
            .keyframeAnimator(initialValue: CGFloat.zero, trigger: state.tamperShakeToken) { content, offset in
                content.offset(x: suppressMotion ? 0 : offset)
            } keyframes: { _ in
                KeyframeTrack {
                    SpringKeyframe(-5.5, duration: 0.055, spring: .snappy)
                    SpringKeyframe(5.0, duration: 0.075, spring: .snappy)
                    SpringKeyframe(-3.0, duration: 0.075, spring: .snappy)
                    SpringKeyframe(1.5, duration: 0.075, spring: .snappy)
                    SpringKeyframe(0, duration: 0.12, spring: .smooth)
                }
            }

            if !isCompactSecondary {
                if let secs = state.idleCountdownSeconds, secs > 0 {
                    bannerCapsule(
                        icon: "moon.zzz.fill",
                        text: "Agents idle — OS Lock in \(secs)s",
                        fill: Color.yellow.opacity(0.92),
                        foreground: .black
                    )
                } else if let banner = state.tamperBanner {
                    bannerCapsule(
                        icon: "hand.raised.fill",
                        text: banner,
                        fill: Color.orange.opacity(0.92),
                        foreground: .white
                    )
                } else if let alert = state.alertBanner {
                    let msg = state.privacyRedactMode
                        ? alert.kind.displayTitle
                        : ((alert.agentName.map { "\($0): " } ?? "") + (alert.message.isEmpty ? alert.kind.displayTitle : alert.message))
                    bannerCapsule(
                        icon: alert.kind == .done ? "checkmark.circle.fill" : "bell.fill",
                        text: msg,
                        fill: accentColor.opacity(0.90),
                        foreground: .white
                    )
                }
            }
        }
        .padding(.top, topOffset)
        .offset(y: state.isPresented ? 0 : -20)
        .scaleEffect(state.isPresented ? 1.0 : 0.94)
        .opacity(state.isPresented ? 1.0 : 0.0)
        .animation(.spring(response: 0.30, dampingFraction: 0.82), value: state.tamperBanner)
        .animation(.spring(response: 0.30, dampingFraction: 0.82), value: state.alertBanner)
        .animation(.spring(response: 0.30, dampingFraction: 0.82), value: state.idleCountdownSeconds)
    }

    private func bannerCapsule(icon: String, text: String, fill: Color, foreground: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Capsule(style: .circular).fill(fill))
        .transition(.opacity.combined(with: .scale(scale: 0.95)))
    }
}

// MARK: - Watch Overlay (Rim + Spotlight Cutout + Dynamic Island / Floating Pill)

private struct WatchOverlayView: View {
    var state: OverlayDisplayState
    var isPrimaryDisplay: Bool
    var notchMetrics: ScreenNotchMetrics
    var displayID: CGDirectDisplayID

    private var spotlightRectForThisDisplay: CGRect? {
        guard let rect = state.spotlightCutoutRect else { return nil }
        if let targetID = state.spotlightCutoutDisplayID, targetID != 0 {
            return targetID == displayID ? rect : nil
        }
        return isPrimaryDisplay ? rect : nil
    }

    private var islandCutoutWidth: CGFloat {
        guard notchMetrics.hasNotch else { return 0 }
        let island = DynamicIslandNotchView(
            state: state,
            notchMetrics: notchMetrics,
            isCompactSecondary: !isPrimaryDisplay
        )
        return island.estimatedTotalWidth + 28
    }

    var body: some View {
        ZStack(alignment: .top) {
            // v2.0 Spotlight Cutout Privacy Shield (frosted blur everywhere except pinned agent window)
            if let cutout = spotlightRectForThisDisplay {
                ZStack(alignment: .topLeading) {
                    ZStack {
                        VisualEffectBlurView(material: .hudWindow, blendingMode: .behindWindow)
                        Color.black.opacity(0.56)
                    }
                    .mask(
                        SpotlightCutoutMaskShape(cutoutRect: cutout, cornerRadius: 12)
                            .fill(style: FillStyle(eoFill: true))
                    )

                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            (state.tamperBanner != nil ? Color.orange : Color.cyan).opacity(0.75),
                            lineWidth: 2
                        )
                        .frame(width: cutout.width, height: cutout.height)
                        .position(x: cutout.midX, y: cutout.midY)

                    if let pinned = state.pinnedAppName, !state.privacyRedactMode {
                        HStack(spacing: 5) {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9, weight: .bold))
                            Text("Spotlight: \(pinned)")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Capsule(style: .circular).fill(Color.black.opacity(0.78)))
                        .overlay(Capsule(style: .circular).strokeBorder(Color.cyan.opacity(0.45), lineWidth: 1))
                        .position(x: cutout.midX, y: max(notchMetrics.idleIslandHeight + 18, cutout.minY - 14))
                    }
                }
                .opacity(state.isPresented ? 1.0 : 0.0)
            }

            // Hardware-matched display rim (top-rounded 10pt on notched MBP, square 0pt bottom)
            // with top edge cleanly masked across the Dynamic Island + ear zone so there is ZERO collision.
            UnevenRoundedRectangle(
                topLeadingRadius: notchMetrics.hasTopRoundedCorners ? 10 : 0,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: notchMetrics.hasTopRoundedCorners ? 10 : 0,
                style: .continuous
            )
            .strokeBorder(
                state.tamperBanner != nil
                    ? Color.orange.opacity(0.82)
                    : Color.cyan.opacity(0.38),
                lineWidth: state.tamperBanner != nil ? 2.5 : 1.5
            )
            .mask(
                ZStack(alignment: .top) {
                    Color.white
                    if notchMetrics.hasNotch {
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: .black, location: 0.08),
                                .init(color: .black, location: 0.92),
                                .init(color: .clear, location: 1.0)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: islandCutoutWidth, height: 14)
                        .offset(x: notchMetrics.notchCenterX - notchMetrics.screenWidth / 2)
                        .blendMode(.destinationOut)
                    }
                }
                .compositingGroup()
            )
            .opacity(state.isPresented ? 1.0 : 0.0)
            .animation(.easeInOut(duration: 0.22), value: state.tamperBanner != nil)

            // Primary or Secondary HUD
            if notchMetrics.hasNotch {
                DynamicIslandNotchView(
                    state: state,
                    notchMetrics: notchMetrics,
                    isCompactSecondary: !isPrimaryDisplay
                )
            } else {
                let topOffset: CGFloat = notchMetrics.topSafeInset > 0
                    ? notchMetrics.topSafeInset + 10
                    : 14
                FloatingWatchPillView(
                    state: state,
                    topOffset: topOffset,
                    isCompactSecondary: !isPrimaryDisplay
                )
            }
        }
    }
}

// MARK: - Privacy Blur Overlay & Telemetry Dashboard

private struct BlurOverlayView: View {
    var state: OverlayDisplayState
    var isPrimaryDisplay: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var accentColor: Color {
        if state.tamperBanner != nil { return .orange }
        if state.lockState == .authenticating { return .cyan }
        if state.idleCountdownSeconds != nil { return .yellow }
        return .cyan
    }

    private var cardBorderGradient: LinearGradient {
        if state.tamperBanner != nil {
            return LinearGradient(
                colors: [Color.orange.opacity(0.65), Color.orange.opacity(0.18)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        if state.lockState == .authenticating {
            return LinearGradient(
                colors: [Color.cyan.opacity(0.65), Color.indigo.opacity(0.22)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LinearGradient(
            colors: [Color.white.opacity(0.24), Color.white.opacity(0.06)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    var body: some View {
        let suppressMotion = reduceMotion
        ZStack {
            if !state.usePreviewFrostedBackdrop {
                VisualEffectBlurView(material: .fullScreenUI, blendingMode: .behindWindow)
            }

            // On secondary displays in dimInBlur, use a deep dark scrim for effective external-display dimming
            Color.black.opacity(
                state.dimInBlur
                    ? (isPrimaryDisplay ? 0.56 : 0.88)
                    : (isPrimaryDisplay ? 0.34 : 0.55)
            )

            if isPrimaryDisplay {
                // Subtle ambient radial halo behind shield card
                RadialGradient(
                    colors: [
                        accentColor.opacity(state.lockState == .authenticating ? 0.16 : 0.10),
                        Color.clear
                    ],
                    center: .center,
                    startRadius: 30,
                    endRadius: 340
                )
                .allowsHitTesting(false)

                VStack(spacing: 16) {
                    // Medallion + Header
                    VStack(spacing: 12) {
                        ZStack {
                            if state.lockState == .authenticating {
                                Circle()
                                    .strokeBorder(Color.cyan.opacity(0.45), lineWidth: 2)
                                    .frame(width: 82, height: 82)
                                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                            }

                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: state.lockState == .authenticating
                                            ? [Color.cyan.opacity(0.45), Color.indigo.opacity(0.32)]
                                            : [Color.indigo.opacity(0.45), Color.cyan.opacity(0.26)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                                )
                                .frame(width: 68, height: 68)

                            Image(systemName: medallionSymbolName)
                                .font(.system(size: 28, weight: .semibold))
                                .foregroundStyle(.white)
                                .contentTransition(.symbolEffect(.replace))
                        }

                        VStack(spacing: 5) {
                            HStack(spacing: 8) {
                                Text("LockIt • Privacy Shield")
                                    .font(.system(size: 21, weight: .bold))
                                    .foregroundStyle(.white)

                                if let profile = state.activeProfileName, !profile.isEmpty {
                                    Text(profile.uppercased())
                                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(.cyan)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(Capsule(style: .circular).fill(Color.cyan.opacity(0.16)))
                                }
                            }

                            Text(subtitleText)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.74))
                        }
                    }

                    // Primary Telemetry Counters
                    HStack(spacing: 22) {
                        metricColumn(
                            label: state.remainingText == nil ? "ELAPSED" : "OS LOCK IN",
                            value: state.remainingText ?? state.elapsedText,
                            valueColor: .white
                        )

                        if state.totalBlockedCount > 0 {
                            CrispDivider(height: 28, opacity: 0.20)
                            metricColumn(
                                label: "BLOCKED",
                                value: state.totalBlockedCount > 999 ? "999+" : "\(state.totalBlockedCount)",
                                valueColor: .orange
                            )
                        }

                        if !state.agents.isEmpty {
                            CrispDivider(height: 28, opacity: 0.20)
                            metricColumn(
                                label: "AGENTS",
                                value: "\(state.activeAgentCount)/\(state.agents.count)",
                                valueColor: state.activeAgentCount > 0 ? .cyan : .white.opacity(0.75)
                            )
                        }
                    }
                    .padding(.vertical, 2)

                    // v1.2 System Vitals Strip
                    if let vitals = state.vitals {
                        vitalsStrip(vitals)
                    }

                    // v1.2 Live Agent Activity List (respects privacyRedactMode)
                    if !state.agents.isEmpty {
                        agentsPanel(Array(state.agents.prefix(4)))
                    }

                    // v2.1 Feature 1: Live Pinned Window PiP Thumbnail & Agent Log Tail (strictly hidden in Redact Mode)
                    if !state.privacyRedactMode && (state.pinnedPiPImage != nil || !state.recentLogLines.isEmpty) {
                        livePiPAndLogPanel
                    }

                    // Dynamic Status / Tamper / Alert Banners
                    if let secs = state.idleCountdownSeconds, secs > 0 {
                        blurBanner(
                            icon: "moon.zzz.fill",
                            text: "All agents idle — escalating to OS Lock Screen in \(secs)s",
                            fill: Color.yellow.opacity(0.90),
                            foreground: .black
                        )
                    } else if let banner = state.tamperBanner {
                        blurBanner(
                            icon: "exclamationmark.triangle.fill",
                            text: banner,
                            fill: Color.orange.opacity(0.88),
                            foreground: .white
                        )
                    } else if let alert = state.alertBanner {
                        let text = state.privacyRedactMode
                            ? alert.kind.displayTitle
                            : ((alert.agentName.map { "\($0): " } ?? "") + (alert.message.isEmpty ? alert.kind.displayTitle : alert.message))
                        blurBanner(
                            icon: alert.kind == .done ? "checkmark.circle.fill" : "bell.fill",
                            text: text,
                            fill: accentColor.opacity(0.85),
                            foreground: .white
                        )
                    }

                    // Footer Unlock Keycap Hint
                    HStack(spacing: 6) {
                        if state.lockState == .authenticating {
                            Image(systemName: "touchid")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.cyan)
                            Text("Complete Touch ID or Mac password prompt…")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white.opacity(0.82))
                        } else {
                            Text("Press")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white.opacity(0.65))
                            Text(state.unlockHotkeyLabel)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.92))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(Color.white.opacity(0.14))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.75)
                                        )
                                )
                            Text("to unlock with Touch ID")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white.opacity(0.65))
                        }
                    }
                    .padding(.top, 2)
                }
                .padding(.horizontal, 30)
                .padding(.vertical, 26)
                .frame(minWidth: 390, maxWidth: (!state.privacyRedactMode && (state.pinnedPiPImage != nil || !state.recentLogLines.isEmpty)) ? 560 : 480)
                .background(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color.black.opacity(0.50))
                        .overlay(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(cardBorderGradient, lineWidth: 1)
                        )
                )
                .shadow(color: .black.opacity(0.48), radius: 26, y: 12)
                .scaleEffect(state.isPresented ? 1.0 : 0.94)
                .opacity(state.isPresented ? 1.0 : 0.0)
                .keyframeAnimator(initialValue: CGFloat.zero, trigger: state.tamperShakeToken) { content, offset in
                    content.offset(x: suppressMotion ? 0 : offset)
                } keyframes: { _ in
                    KeyframeTrack {
                        SpringKeyframe(-6.0, duration: 0.055, spring: .snappy)
                        SpringKeyframe(5.5, duration: 0.075, spring: .snappy)
                        SpringKeyframe(-3.5, duration: 0.075, spring: .snappy)
                        SpringKeyframe(1.5, duration: 0.075, spring: .snappy)
                        SpringKeyframe(0, duration: 0.12, spring: .smooth)
                    }
                }
                .animation(.spring(response: 0.32, dampingFraction: 0.82), value: state.tamperBanner)
                .animation(.spring(response: 0.32, dampingFraction: 0.82), value: state.alertBanner)
                .animation(.spring(response: 0.32, dampingFraction: 0.82), value: state.idleCountdownSeconds)
                .animation(.easeInOut(duration: 0.24), value: state.lockState)
            } else {
                // Minimal subtle emblem on secondary displays in Privacy Blur
                VStack(spacing: 8) {
                    Image(systemName: state.strictInputLock ? "lock.shield.fill" : "lock.fill")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(.white.opacity(0.28))
                    Text("LockIt Protected")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.22))
                }
                .opacity(state.isPresented ? 1.0 : 0.0)
            }
        }
    }

    private var livePiPAndLogPanel: some View {
        HStack(alignment: .top, spacing: 10) {
            if let pipImage = state.pinnedPiPImage {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color.cyan)
                            .frame(width: 5.5, height: 5.5)
                        Text("LIVE PIP")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.cyan)
                        if let pinned = state.pinnedAppName {
                            Text("· \(pinned)")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(.white.opacity(0.65))
                                .lineLimit(1)
                        }
                    }

                    Image(nsImage: pipImage)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 176, height: 106)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.cyan.opacity(0.35), lineWidth: 1)
                        )
                }
            }

            if !state.recentLogLines.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Image(systemName: "terminal.fill")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.cyan)
                        Text("LIVE LOG TAIL")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.65))
                        Spacer(minLength: 0)
                    }

                    VStack(alignment: .leading, spacing: 2.5) {
                        ForEach(Array(state.recentLogLines.suffix(5).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.84))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.black.opacity(0.55))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
                            )
                    )
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
                )
        )
    }

    private var medallionSymbolName: String {
        if state.lockState == .authenticating { return "touchid" }
        return state.strictInputLock ? "lock.shield.fill" : "lock.fill"
    }

    private var subtitleText: String {
        if state.forceBlurForNonPinnedSpace {
            return "Non-Pinned Space Protected • Return to pinned Space or unlock"
        }
        if state.strictInputLock {
            return "Awake • All Input Blocked (Strict)"
        }
        return "Awake • Agents Running • Human Input Blocked"
    }

    private func metricColumn(label: String, value: String, valueColor: Color) -> some View {
        VStack(spacing: 2) {
            Text(label)
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.55))
            Text(value)
                .font(.system(size: 18, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(valueColor)
        }
    }

    private func vitalsStrip(_ vitals: SystemVitalsSnapshot) -> some View {
        HStack(spacing: 10) {
            vitalItem(icon: "cpu", text: String(format: "%.0f%%", vitals.hostCpuPercent))
            CrispDivider(height: 10, opacity: 0.18)
            vitalItem(icon: "memorychip", text: vitals.formattedMemory)

            if let watts = vitals.formattedWatts {
                CrispDivider(height: 10, opacity: 0.18)
                vitalItem(icon: "bolt.fill", text: watts)
            }
            if let eta = vitals.formattedBatteryETA {
                Text(eta)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.70))
            }

            CrispDivider(height: 10, opacity: 0.18)
            Text(vitals.thermalLevel.shortLabel)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(thermalColor(vitals.thermalLevel))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule(style: .circular).fill(thermalColor(vitals.thermalLevel).opacity(0.16)))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
                )
        )
    }

    private func vitalItem(icon: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
            Text(text)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.88))
        }
    }

    private func thermalColor(_ level: ThermalLevel) -> Color {
        switch level {
        case .nominal: return .mint
        case .fair: return .yellow
        case .serious: return .orange
        case .critical: return .red
        }
    }

    private func agentsPanel(_ rows: [AgentActivitySnapshot]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(state.privacyRedactMode ? "ACTIVE WORKLOADS (REDACTED)" : "LIVE AGENTS")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.52))
                Spacer()
                if state.agents.count > rows.count {
                    Text("+\(state.agents.count - rows.count) more")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }

            ForEach(Array(rows.enumerated()), id: \.element.id) { idx, agent in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(agentStateColor(agent.state))
                            .frame(width: 6, height: 6)

                        Text(agent.displayName(redacted: state.privacyRedactMode, index: idx))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(1)

                        if agent.isDrivingGUI {
                            Text("GUI")
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(.cyan)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Capsule(style: .circular).fill(Color.cyan.opacity(0.18)))
                        }

                        Spacer(minLength: 8)

                        HStack(spacing: 6) {
                            if let tokens = agent.formattedTokens {
                                Text(tokens)
                                    .foregroundStyle(.cyan.opacity(0.88))
                            }
                            if let cost = agent.formattedCost {
                                Text(cost)
                                    .foregroundStyle(.mint.opacity(0.88))
                            }
                            if agent.cpuPercent > 0.1 || agent.memoryBytes > 0 {
                                Text(String(format: "%.0f%%", agent.cpuPercent))
                                    .foregroundStyle(.white.opacity(0.74))
                            }
                        }
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                    }

                    if !state.privacyRedactMode, let status = agent.statusText, !status.isEmpty {
                        Text(status)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.62))
                            .lineLimit(1)
                            .padding(.leading, 13)
                    }

                    if let progress = agent.progress {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule(style: .circular)
                                    .fill(Color.white.opacity(0.10))
                                Capsule(style: .circular)
                                    .fill(agentStateColor(agent.state))
                                    .frame(width: max(4, geo.size.width * CGFloat(progress)))
                            }
                        }
                        .frame(height: 3)
                        .padding(.leading, 13)
                    }
                }
                .padding(.vertical, 3)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
                )
        )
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

    private func blurBanner(icon: String, text: String, fill: Color, foreground: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
            Text(text)
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(2)
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 13)
        .padding(.vertical, 6)
        .background(Capsule(style: .circular).fill(fill))
        .transition(.opacity.combined(with: .scale(scale: 0.95)))
    }
}

// MARK: - ShieldOverlayController

@MainActor
final class ShieldOverlayController {
    let displayState = OverlayDisplayState()

    private struct ManagedPanel {
        let panel: ShieldPanel
        let context: PanelDisplayContext
        let screenDisplayID: CGDirectDisplayID
    }

    private var managedPanels: [ManagedPanel] = []
    private var isVisible = false
    private var visibilityGeneration: UInt64 = 0
    private var lastAuthWindowLevel: Int32? = nil
    private var screenObserver: NSObjectProtocol?

    init() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isVisible else { return }
                self.rebuildPanels(initialAlphaForWatchNotch: 1.0, initialAlphaForOther: 1.0)
                self.applyWindowBehaviorForCurrentState(authWindowLevel: self.lastAuthWindowLevel)
            }
        }
    }

    func show() {
        visibilityGeneration &+= 1
        let gen = visibilityGeneration
        isVisible = true
        lastAuthWindowLevel = nil
        displayState.isPresented = false

        let isNotchedWatch = displayState.effectiveMode == .watch
        // Notched Watch panels start at alpha 1.0 with the island collapsed invisibly inside
        // the physical camera notch; non-notched & Blur panels fade smoothly 0 -> 1.
        rebuildPanels(
            initialAlphaForWatchNotch: isNotchedWatch ? 1.0 : 0.0,
            initialAlphaForOther: 0.0
        )
        applyWindowBehaviorForCurrentState(authWindowLevel: nil)

        // Commit an initial layout pass at isPresented == false before animating expansion
        // so SwiftUI never coalesces false -> true into frame 1.
        for item in managedPanels {
            item.panel.contentView?.layoutSubtreeIfNeeded()
        }
        CATransaction.flush()

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in
            guard let self, self.isVisible, self.visibilityGeneration == gen else { return }

            let panelsNeedingFade = self.managedPanels.map(\.panel).filter { $0.alphaValue < 0.99 }
            if !panelsNeedingFade.isEmpty {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = reduceMotion ? 0.14 : 0.26
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    for panel in panelsNeedingFade {
                        panel.animator().alphaValue = 1.0
                    }
                }
            }

            let anim: Animation = reduceMotion
                ? .easeOut(duration: 0.16)
                : .spring(response: 0.44, dampingFraction: 0.80)
            withAnimation(anim) {
                self.displayState.isPresented = true
            }
        }
    }

    func hide(animated: Bool = true) {
        visibilityGeneration &+= 1
        let gen = visibilityGeneration
        isVisible = false
        lastAuthWindowLevel = nil

        guard !managedPanels.isEmpty else {
            displayState.isPresented = false
            return
        }

        if !animated {
            displayState.isPresented = false
            closePanels(managedPanels)
            managedPanels.removeAll()
            return
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let retractAnim: Animation = reduceMotion
            ? .easeIn(duration: 0.14)
            : .spring(response: 0.26, dampingFraction: 0.92)
        withAnimation(retractAnim) {
            displayState.isPresented = false
        }

        // Fade non-notched & Blur panels to alpha 0 while notched Watch panels retract cleanly
        // into the matte-black hardware notch at full opacity (no gray-ghost fade).
        let isBlur = displayState.effectiveMode == .blur
        let panelsToFade = managedPanels.compactMap { item -> ShieldPanel? in
            if isBlur || !item.context.notchMetrics.hasNotch {
                return item.panel
            }
            return nil
        }
        if !panelsToFade.isEmpty {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = reduceMotion ? 0.14 : 0.24
                ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                for panel in panelsToFade {
                    panel.animator().alphaValue = 0.0
                }
            }
        }

        let closeDelay = reduceMotion ? 0.16 : 0.28
        DispatchQueue.main.asyncAfter(deadline: .now() + closeDelay) { [weak self] in
            guard let self, self.visibilityGeneration == gen else { return }
            self.closePanels(self.managedPanels)
            self.managedPanels.removeAll()
        }
    }

    /// Recomputes ScreenNotchMetrics in-place on Space switches (e.g., Desktop 33pt <-> Fullscreen 32pt)
    /// without destroying or blinking existing overlay panels.
    func refreshMetricsForActiveSpace() {
        guard isVisible else { return }
        let screens = NSScreen.screens
        let primaryScreen = screens.first
        let byID = Dictionary(screens.map { ($0.lockItDisplayID, $0) }, uniquingKeysWith: { first, _ in first })

        for item in managedPanels {
            guard let screen = byID[item.screenDisplayID] else { continue }
            let updatedMetrics = ScreenNotchMetrics.from(screen: screen)
            if item.context.notchMetrics != updatedMetrics {
                withAnimation(.easeOut(duration: 0.18)) {
                    item.context.notchMetrics = updatedMetrics
                }
            }
            item.context.isPrimaryDisplay = (screen == primaryScreen)
            if item.panel.frame != screen.frame {
                item.panel.setFrame(screen.frame, display: false)
            }
        }
    }

    func applyWindowBehaviorForCurrentState(authWindowLevel: Int32? = nil) {
        guard isVisible else { return }
        lastAuthWindowLevel = authWindowLevel

        let isAuth = displayState.lockState == .authenticating
        let statusBarLevel = Int(CGWindowLevelForKey(.statusWindow))
        let popUpMenuLevel = NSWindow.Level.popUpMenu.rawValue

        // During .locked: sit above apps/Dock/Menu Bar (.popUpMenu = 101) with click-through for agent events.
        // During .authenticating: stay ABOVE Menu Bar & Dock (statusBar + 1 = 26) and below the active
        // coreautha/SecurityAgent dialog so the Dynamic Island top bar is never chopped and the Menu Bar
        // cannot be clicked to bypass the lock.
        let targetLevel: NSWindow.Level
        if isAuth {
            if let authLevel = authWindowLevel {
                let belowAuth = Int(authLevel) - 1
                let resolved = belowAuth > statusBarLevel
                    ? min(belowAuth, popUpMenuLevel)
                    : max(NSWindow.Level.floating.rawValue, belowAuth)
                targetLevel = NSWindow.Level(rawValue: resolved)
            } else {
                targetLevel = NSWindow.Level(rawValue: statusBarLevel + 1)
            }
        } else {
            targetLevel = .popUpMenu
        }

        let ignoresMouse = !isAuth
        let sharingType: NSWindow.SharingType = (displayState.effectiveMode == .watch && displayState.hideWatchFromCapture)
            ? .none
            : .readOnly

        for item in managedPanels {
            item.panel.level = targetLevel
            item.panel.ignoresMouseEvents = ignoresMouse
            item.panel.sharingType = sharingType
            item.panel.orderFrontRegardless()
        }
    }

    private func closePanels(_ list: [ManagedPanel]) {
        for item in list {
            item.panel.orderOut(nil)
            item.panel.close()
        }
    }

    private func rebuildPanels(initialAlphaForWatchNotch: CGFloat, initialAlphaForOther: CGFloat) {
        let previousPanels = managedPanels
        var replacements: [ManagedPanel] = []

        let screens = NSScreen.screens
        let primaryScreen = screens.first

        for screen in screens {
            let isPrimary = (screen == primaryScreen)
            let metrics = ScreenNotchMetrics.from(screen: screen)
            let displayID = screen.lockItDisplayID
            let context = PanelDisplayContext(
                isPrimaryDisplay: isPrimary,
                notchMetrics: metrics,
                displayID: displayID
            )

            let panel = ShieldPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.setFrame(screen.frame, display: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.alphaValue = (metrics.hasNotch && displayState.effectiveMode == .watch)
                ? initialAlphaForWatchNotch
                : initialAlphaForOther
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

            let rootView = ShieldOverlayRootView(state: displayState, panelContext: context)
            let hostingView = NSHostingView(rootView: rootView)
            hostingView.safeAreaRegions = []
            hostingView.frame = NSRect(origin: .zero, size: screen.frame.size)
            hostingView.autoresizingMask = [.width, .height]
            panel.contentView = hostingView

            replacements.append(ManagedPanel(panel: panel, context: context, screenDisplayID: displayID))
        }

        // Swap in new panels BEFORE closing old ones so display hot-plug never flashes unprotected content.
        managedPanels = replacements
        if isVisible {
            applyWindowBehaviorForCurrentState(authWindowLevel: lastAuthWindowLevel)
        }
        closePanels(previousPanels)
    }
}
