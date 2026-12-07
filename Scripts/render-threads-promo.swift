#!/usr/bin/env swift
import Cocoa
import SwiftUI

let cwd = FileManager.default.currentDirectoryPath
let previewDir = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "\(cwd)/build/ui-previews"
let outputDir = CommandLine.arguments.count > 2
    ? CommandLine.arguments[2]
    : "\(cwd)/Promo/Threads"
let iconPath = CommandLine.arguments.count > 3
    ? CommandLine.arguments[3]
    : "\(cwd)/Resources/AppBrandIcon.png"

let canvasSize = CGSize(width: 540, height: 675) // Rendered at 2x Retina -> crisp 1080x1350 px (Threads 4:5)

func loadImage(_ path: String) -> NSImage {
    guard let img = NSImage(contentsOfFile: path) else {
        fatalError("Missing image at \(path)")
    }
    return img
}

let brandIcon = loadImage(iconPath)
let imgPopover = loadImage("\(previewDir)/01-popover-unlocked.png")
let imgNotchWatch = loadImage("\(previewDir)/03-watch-notch-idle.png")
let imgBlurFull = loadImage("\(previewDir)/06-blur-telemetry-full.png")
let imgSummaryClean = loadImage("\(previewDir)/19-session-summary-clean.png")
let imgSummaryAlert = loadImage("\(previewDir)/20-session-summary-alert.png")

// MARK: - Shared Obsidian Promo Chrome

struct PromoCanvas<Content: View>: View {
    let slideNumber: Int
    let totalSlides: Int
    let accentA: Color
    let accentB: Color
    let footerTag: String
    @ViewBuilder let content: Content

    var body: some View {
        ZStack {
            // Deep Space Black Obsidian Background
            LinearGradient(
                colors: [
                    Color(red: 0.032, green: 0.042, blue: 0.078),
                    Color(red: 0.020, green: 0.026, blue: 0.050),
                    Color(red: 0.015, green: 0.018, blue: 0.036)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Ambient Dual-Tone Aurora Glows
            RadialGradient(
                colors: [accentA.opacity(0.28), accentA.opacity(0.06), Color.clear],
                center: UnitPoint(x: 0.18, y: 0.12),
                startRadius: 10,
                endRadius: 340
            )
            RadialGradient(
                colors: [accentB.opacity(0.24), accentB.opacity(0.05), Color.clear],
                center: UnitPoint(x: 0.85, y: 0.82),
                startRadius: 10,
                endRadius: 360
            )

            // Subtle Developer Dot Grid Overlay
            Canvas { ctx, size in
                let step: CGFloat = 24
                for x in stride(from: 12.0, to: size.width, by: step) {
                    for y in stride(from: 12.0, to: size.height, by: step) {
                        ctx.fill(
                            Path(ellipseIn: CGRect(x: x - 0.65, y: y - 0.65, width: 1.3, height: 1.3)),
                            with: .color(Color.white.opacity(0.055))
                        )
                    }
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                // Top Brand Bar
                HStack(spacing: 8) {
                    Image(nsImage: brandIcon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 24, height: 24)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
                        )

                    Text("LockIt")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(.white)

                    Text("v2.1 · macOS")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.cyan)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule(style: .circular).fill(Color.cyan.opacity(0.14)))

                    Spacer()

                    Text("0\(slideNumber) / 0\(totalSlides)")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.45))
                }
                .padding(.horizontal, 28)
                .padding(.top, 24)
                .padding(.bottom, 16)

                // Slide Main Body
                content
                    .padding(.horizontal, 28)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                // Bottom Footer Strip
                HStack {
                    Text(footerTag)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.48))
                    Spacer()
                    if slideNumber < totalSlides {
                        HStack(spacing: 4) {
                            Text("SWIPE")
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            Image(systemName: "arrow.right")
                                .font(.system(size: 9.5, weight: .bold))
                        }
                        .foregroundStyle(.cyan.opacity(0.85))
                    } else {
                        Text("PURE SWIFT · ZERO CLOUD")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.mint.opacity(0.9))
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 22)
                .padding(.top, 10)
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .clipped()
    }
}

struct GlassPill: View {
    let icon: String
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(color)
            Text(text)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5.5)
        .background(
            Capsule(style: .circular)
                .fill(color.opacity(0.14))
                .overlay(
                    Capsule(style: .circular)
                        .strokeBorder(color.opacity(0.32), lineWidth: 0.9)
                )
        )
    }
}

struct CleanDynamicIslandBanner: View {
    var body: some View {
        ZStack(alignment: .top) {
            // Subtle simulated macOS desktop wallpaper top edge
            LinearGradient(
                colors: [Color(red: 0.12, green: 0.17, blue: 0.28), Color(red: 0.06, green: 0.08, blue: 0.14)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Crisp translucent macOS Menu Bar
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "apple.logo").font(.system(size: 8.5))
                    Text("Antigravity").font(.system(size: 8.5, weight: .semibold))
                }
                .foregroundStyle(.white.opacity(0.72))
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "wifi").font(.system(size: 8)).foregroundStyle(.white.opacity(0.68))
                    Image(systemName: "battery.75").font(.system(size: 9)).foregroundStyle(.white.opacity(0.68))
                    Text("12:48").font(.system(size: 8, weight: .medium, design: .monospaced)).foregroundStyle(.white.opacity(0.72))
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 24)
            .background(Color.black.opacity(0.28))

            // Authentic Glowing Dynamic Island Wrapping the MacBook Notch
            HStack(spacing: 0) {
                HStack(spacing: 4) {
                    Circle().fill(Color.cyan).frame(width: 5, height: 5)
                    Image(systemName: "lock.fill").font(.system(size: 7.5, weight: .bold)).foregroundStyle(.cyan)
                    Text("LOCKED").font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundStyle(.white)
                    Text("· 3 AGT").font(.system(size: 7.5, weight: .semibold, design: .monospaced)).foregroundStyle(.cyan)
                }
                .padding(.leading, 10)
                .padding(.trailing, 6)

                // Hardware camera notch center
                Color.clear.frame(width: 44, height: 26)

                HStack(spacing: 5) {
                    Text("04:18").font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundStyle(.white.opacity(0.92))
                    Text("⌃⌥⌘L")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.88))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule(style: .circular).fill(Color.white.opacity(0.16)))
                }
                .padding(.leading, 6)
                .padding(.trailing, 10)
            }
            .frame(height: 26)
            .background(
                UnevenRoundedRectangle(
                    topLeadingRadius: 0,
                    bottomLeadingRadius: 11,
                    bottomTrailingRadius: 11,
                    topTrailingRadius: 0,
                    style: .continuous
                )
                .fill(Color.black)
                .overlay(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 0,
                        bottomLeadingRadius: 11,
                        bottomTrailingRadius: 11,
                        topTrailingRadius: 0,
                        style: .continuous
                    )
                    .strokeBorder(Color.cyan.opacity(0.55), lineWidth: 1)
                )
            )
            .shadow(color: .cyan.opacity(0.24), radius: 10, y: 3)
        }
        .frame(height: 54)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.cyan.opacity(0.35), lineWidth: 1)
        )
    }
}

func cropBlurCardImage(_ source: NSImage) -> NSImage {
    // 06-blur-telemetry-full.png is 960x680 with the centered shield card spanning roughly x: 195..765, y: 0..680
    guard let cg = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return source }
    let w = CGFloat(cg.width)
    let h = CGFloat(cg.height)
    let cropRect = CGRect(x: w * 0.20, y: 0, width: w * 0.60, height: h)
    guard let cropped = cg.cropping(to: cropRect) else { return source }
    return NSImage(cgImage: cropped, size: NSSize(width: cropRect.width, height: cropRect.height))
}

let imgBlurCard = cropBlurCardImage(imgBlurFull)

// MARK: - Slide 1: Hero Hook

struct Slide1Hero: View {
    var body: some View {
        PromoCanvas(
            slideNumber: 1,
            totalSlides: 4,
            accentA: .indigo,
            accentB: .cyan,
            footerTag: "LOCKIT FOR MACOS · BUILT FOR AI AGENTS"
        ) {
            VStack(alignment: .leading, spacing: 16) {
                // Hero Icon + Tagline
                HStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(Color.cyan.opacity(0.22))
                            .frame(width: 72, height: 72)
                            .blur(radius: 14)
                        Image(nsImage: brandIcon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .strokeBorder(Color.cyan.opacity(0.45), lineWidth: 1.2)
                            )
                            .shadow(color: .black.opacity(0.6), radius: 14, y: 6)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("NATIVE MACOS UTILITY")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.cyan)
                        Text("Mac Tetap Awake.\nInput Terkunci.")
                            .font(.system(size: 26, weight: .heavy))
                            .foregroundStyle(.white)
                            .lineSpacing(1)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Text("Tinggalin MacBook saat Claude Code, Codex, atau browser agent lagi kerja — tanpa sleep, tanpa bisa disentuh orang lain.")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.76))
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)

                // Key Benefit Pills
                HStack(spacing: 7) {
                    GlassPill(icon: "bolt.shield.fill", text: "Zero Sleep", color: .indigo)
                    GlassPill(icon: "cpu.fill", text: "Agents Keep Running", color: .cyan)
                    GlassPill(icon: "touchid", text: "Touch ID Unlock", color: .mint)
                }

                // Visual Showcase: Clean Dynamic Island Bar + Tightly-Cropped Real Privacy Blur Shield
                VStack(spacing: 11) {
                    CleanDynamicIslandBanner()
                        .shadow(color: .black.opacity(0.55), radius: 12, y: 6)

                    Image(nsImage: imgBlurCard)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .frame(height: 304)
                        .shadow(color: .black.opacity(0.65), radius: 20, y: 10)
                }
                .padding(.top, 2)
            }
        }
    }
}

// MARK: - Slide 2: Two Modes (Dynamic Island Watch vs Privacy Blur + Live PiP)

struct Slide2Modes: View {
    var body: some View {
        PromoCanvas(
            slideNumber: 2,
            totalSlides: 4,
            accentA: .cyan,
            accentB: .indigo,
            footerTag: "TRANSPARENT WATCH  ·  PRIVACY BLUR  ·  LIVE PIP"
        ) {
            VStack(alignment: .leading, spacing: 12) {
                Text("2 Mode Shield.\nSesuai Situasi.")
                    .font(.system(size: 25, weight: .heavy))
                    .foregroundStyle(.white)
                    .lineSpacing(1)
                    .fixedSize(horizontal: false, vertical: true)

                // Card 1: Transparent Watch (Dynamic Island)
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Label("Transparent Watch", systemImage: "eye.fill")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(.white)
                        Spacer()
                        Text("⌃⌥⌘L")
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.indigo)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.indigo.opacity(0.22)))
                    }

                    Text("Dynamic Island menyatu persis dengan notch MacBook. Pantau agent GUI/browser jalan secara live — keyboard & trackpad fisik diblokir total, event sintetis agent (PID > 0) tetap tembus.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.76))
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)

                    // Clean Dynamic Island visual
                    CleanDynamicIslandBanner()
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.indigo.opacity(0.10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.indigo.opacity(0.32), lineWidth: 1)
                        )
                )

                // Card 2: Privacy Blur + Live PiP + Log Tail
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Label("Privacy Blur + Live PiP & Log Tail", systemImage: "eye.slash.fill")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(.white)
                        Spacer()
                        Text("⌃⌥⌘B")
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.cyan)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.cyan.opacity(0.20)))
                    }

                    Text("Blur & redupkan layar untuk di kafe atau ditinggal semalaman. Tetap tampilkan CPU, Watt baterai, daftar agent, mini PiP jendela yang di-pin, dan live log terminal.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.76))
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Image(nsImage: imgBlurCard)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .frame(height: 204)
                        .shadow(color: .black.opacity(0.55), radius: 14, y: 6)
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.cyan.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.cyan.opacity(0.30), lineWidth: 1)
                        )
                )
            }
        }
    }
}

// MARK: - Slide 3: Hardware Guards, Remote Control & Post-Unlock Summary

struct Slide3Security: View {
    var body: some View {
        PromoCanvas(
            slideNumber: 3,
            totalSlides: 4,
            accentA: .orange,
            accentB: .teal,
            footerTag: "HARDWARE TAMPER GUARD  ·  TELEGRAM BOT  ·  SESSION AUDIT"
        ) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Anti-Iseng Level Hardware\n+ Pantau dari HP.")
                    .font(.system(size: 26, weight: .heavy))
                    .foregroundStyle(.white)
                    .lineSpacing(1)

                // 3 Security Feature Rows
                VStack(spacing: 9) {
                    guardRow(
                        icon: "bolt.slash.fill",
                        color: .red,
                        title: "USB & Charger Unplug Guard (IOKit)",
                        detail: "Charger dicabut, flashdisk/keyboard USB baru dicolok, atau monitor ditambah? Otomatis Privacy Blur / OS Lock + foto kamera + alert."
                    )
                    guardRow(
                        icon: "antenna.radiowaves.left.and.right",
                        color: .cyan,
                        title: "Remote Control via HP (Tailscale Web & Telegram Bot)",
                        detail: "Cek /status, /agents, upgrade ke /blur, atau /escalate ke OS Lock Screen dari HP. Unlock tetap 100% wajib Touch ID fisik."
                    )
                    guardRow(
                        icon: "thermometer.high",
                        color: .orange,
                        title: "Agent Stuck, Runaway CPU & Thermal Watchdog",
                        detail: "Deteksi otomatis jika agent nyangkut, CPU 95%+ kelamaan, atau suhu Critical — langsung kirim alert & lindungi MacBook."
                    )
                }

                // Real Post-Unlock Session Summary HUDs
                VStack(alignment: .leading, spacing: 7) {
                    Text("POST-UNLOCK SESSION SUMMARY HUD")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(.mint)

                    ZStack(alignment: .topTrailing) {
                        Image(nsImage: imgSummaryClean)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 290)
                            .shadow(color: .black.opacity(0.65), radius: 14, y: 8)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Image(nsImage: imgSummaryAlert)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 274)
                            .shadow(color: .black.opacity(0.75), radius: 18, y: 10)
                            .padding(.top, 44)
                    }
                    .frame(height: 212)
                }
            }
        }
    }

    private func guardRow(icon: String, color: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(color.opacity(0.18))
                    .frame(width: 34, height: 34)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.system(size: 10.8))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.white.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.11), lineWidth: 0.9)
                )
        )
    }
}

// MARK: - Slide 4: Zero-Config Agent Discovery, CLI & MCP

struct Slide4CLI: View {
    var body: some View {
        PromoCanvas(
            slideNumber: 4,
            totalSlides: 4,
            accentA: .purple,
            accentB: .cyan,
            footerTag: "LOCKIT v2.1  ·  OPEN SOURCE / NATIVE MACOS"
        ) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Zero-Config Agent\nDiscovery + CLI & MCP.")
                    .font(.system(size: 26, weight: .heavy))
                    .foregroundStyle(.white)
                    .lineSpacing(1)

                Text("Otomatis deteksi Claude Code, Codex, Antigravity, Orca, Cursor, Playwright & script lokal tanpa perlu setting keyword.")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.74))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)

                // Left: Real Menu Bar Popover | Right: Terminal CLI + Specs
                HStack(alignment: .top, spacing: 12) {
                    Image(nsImage: imgPopover)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 222)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.65), radius: 16, y: 8)

                    VStack(alignment: .leading, spacing: 10) {
                        // Terminal Mock Card
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 5) {
                                Circle().fill(Color.red.opacity(0.85)).frame(width: 7, height: 7)
                                Circle().fill(Color.yellow.opacity(0.85)).frame(width: 7, height: 7)
                                Circle().fill(Color.green.opacity(0.85)).frame(width: 7, height: 7)
                                Spacer()
                                Text("lockit CLI")
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.45))
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                cliLine("$ lockit lock --blur --duration 1h", accent: .cyan)
                                cliLine("$ lockit agents", accent: .purple)
                                cliLine("$ lockit run --name \"Agent\" \\", accent: .mint)
                                Text("    -- swift test")
                                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.82))
                                cliLine("$ lockit history", accent: .orange)
                                cliLine("$ lockit mcp", accent: .indigo)
                            }
                        }
                        .padding(11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(red: 0.03, green: 0.04, blue: 0.08))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                                )
                        )

                        // Architecture Highlights
                        VStack(alignment: .leading, spacing: 7) {
                            specBullet(icon: "swift", color: .orange, text: "100% Pure Swift 6 & AppKit")
                            specBullet(icon: "lock.shield.fill", color: .cyan, text: "Zero dependencies, 100% local")
                            specBullet(icon: "key.fill", color: .mint, text: "Tokens & webhooks in Keychain")
                            specBullet(icon: "sparkles", color: .purple, text: "Built-in stdio MCP server")
                        }
                        .padding(11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.white.opacity(0.055))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.11), lineWidth: 0.9)
                                )
                        )

                        // Mini CTA Box
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Mau coba di Mac kamu?")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(.white)
                            Text("Drop komentar di bawah 👇")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.cyan)
                        }
                        .padding(11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [Color.indigo.opacity(0.32), Color.cyan.opacity(0.20)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(Color.cyan.opacity(0.40), lineWidth: 1)
                                )
                        )
                    }
                }
            }
        }
    }

    private func cliLine(_ text: String, accent: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(accent)
            .lineLimit(1)
    }

    private func specBullet(icon: String, color: Color, text: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 14)
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.88))
        }
    }
}

// MARK: - 2x Retina Offscreen Renderer (1080x1350 px PNG)

@MainActor
func renderRetinaPNG<V: View>(_ view: V, to path: String) throws {
    let scale: CGFloat = 2.0
    let pixelW = Int(canvasSize.width * scale)
    let pixelH = Int(canvasSize.height * scale)

    let win = NSWindow(
        contentRect: NSRect(origin: CGPoint(x: -10000, y: -10000), size: canvasSize),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    win.appearance = NSAppearance(named: .darkAqua)
    win.isOpaque = true
    win.backgroundColor = .black

    let hosting = NSHostingView(rootView: view)
    hosting.safeAreaRegions = []
    hosting.frame = NSRect(origin: .zero, size: canvasSize)
    win.contentView = hosting
    win.orderFront(nil)

    RunLoop.main.run(until: Date().addingTimeInterval(0.12))
    hosting.layoutSubtreeIfNeeded()
    hosting.displayIfNeeded()

    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelW,
        pixelsHigh: pixelH,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fatalError("Failed to allocate 2x bitmap rep")
    }
    rep.size = canvasSize

    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    win.orderOut(nil)
    win.close()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG")
    }
    try pngData.write(to: URL(fileURLWithPath: path))
    print("Rendered \(path) (\(pixelW)x\(pixelH))")
}

@MainActor
func main() throws {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)

    try FileManager.default.createDirectory(atPath: outputDir, withIntermediateDirectories: true)
    try renderRetinaPNG(Slide1Hero(), to: "\(outputDir)/01-lockit-hero.png")
    try renderRetinaPNG(Slide2Modes(), to: "\(outputDir)/02-lockit-modes.png")
    try renderRetinaPNG(Slide3Security(), to: "\(outputDir)/03-lockit-security.png")
    try renderRetinaPNG(Slide4CLI(), to: "\(outputDir)/04-lockit-cli-mcp.png")
}

try MainActor.assumeIsolated {
    try main()
}
