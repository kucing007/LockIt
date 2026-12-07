<p align="center">
  <img src="Resources/AppBrandIcon.png" width="112" height="112" alt="LockIt App Icon" />
</p>

<h1 align="center">LockIt</h1>

<p align="center">
  <strong>Keep your Mac awake and your AI agents running — while physically locking keyboard, mouse, trackpad, and hardware ports behind Touch ID.</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14.0%2B-0A0F1C?style=flat-square&logo=apple&logoColor=white" alt="macOS 14+" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6.0" />
  <img src="https://img.shields.io/badge/Dependencies-Zero-22D3EE?style=flat-square" alt="Zero Dependencies" />
  <img src="https://img.shields.io/badge/Version-2.1.0-6366F1?style=flat-square" alt="Version 2.1.0" />
  <img src="https://img.shields.io/badge/License-MIT-34D399?style=flat-square" alt="MIT License" />
</p>

<p align="center">
  <img src="docs/screenshots/privacy-shield-full.png" alt="LockIt Privacy Shield Full Telemetry Dashboard" width="900" />
</p>

---

## Why LockIt?

Running autonomous AI coding agents, browser automation, or computer-use workflows (like **Claude Code**, **Codex**, **Cursor**, **Playwright**, **Antigravity**, or **Orca**) on a MacBook creates a frustrating dilemma:

- **Lock macOS normally (`⌃⌘Q`)** → macOS suspends display/GUI sessions, breaking computer-use & browser agents or putting long tasks to sleep.
- **Leave your Mac unlocked** → anyone walking past your desk or cafe table can read your screen, touch the keyboard/trackpad, unplug your charger, or plug in a USB device.

**LockIt** solves this cleanly in pure native **Swift 6 / SwiftUI / AppKit** with **zero third-party dependencies** and **zero cloud accounts**:

1. Keeps system & display **awake** (`IOPMAssertion`).
2. **Blocks 100% of physical human input** (`eventSourceUnixProcessID == 0`) while **allowing synthetic agent events (`PID > 0`)** to keep clicking, typing, and driving GUI apps.
3. Wraps your screen in a sleek **Dynamic Island Watch HUD** or frosted **Privacy Shield Dashboard** — and unlocks **only via Touch ID, Apple Watch, or your Mac password** (`LocalAuthentication`).

---

## Visual Showcase

| Privacy Shield — Public Cafe (Redacted) | Privacy Shield — Hardware Tamper Alert |
| :---: | :---: |
| <img src="docs/screenshots/privacy-shield-cafe-redacted.png" alt="LockIt Privacy Shield Cafe Redacted" width="440" /> | <img src="docs/screenshots/privacy-shield-tamper-alert.png" alt="LockIt Privacy Shield Tamper Alert" width="440" /> |

<p align="center">
  <strong>Transparent Watch Mode — Dynamic Island Hugging the MacBook Notch</strong><br/><br/>
  <img src="docs/screenshots/transparent-watch-notch.png" alt="LockIt Transparent Watch Dynamic Island" width="900" />
</p>

---

## Features

### Hardened Agent-Friendly Input Lock
- **Dedicated High-Priority `CGEventTap`**: Runs on an isolated `QOS_CLASS_USER_INTERACTIVE` background thread with a 2-second watchdog so the main UI can never stall input protection.
- **Physical vs. Synthetic Separation**: Blocks physical keyboard, mouse, scroll, media/system keys, and trackpad gestures (`PID == 0`) plus known remapper guards, while letting programmatic GUI/browser agents (`PID > 0`) keep working uninterrupted.
- **Strict Mode & Kiosk Option**: Optional **Strict Input Lock** blocks 100% of events (including synthetic) for CLI-only runs, with optional **Strict Kiosk Mode** (`NSApplication.PresentationOptions`).
- **Biometric-Only Unlock**: Triggered via global hotkey (default `⌃⌥⌘L`) using native macOS `LocalAuthentication` (Touch ID, Apple Watch, or Mac password). Menu Bar controls and Quit remain hard-gated while locked.

### Two Visual Shield Modes + Live PiP & Log Tail
- **Transparent Watch (`⌃⌥⌘L`)**: Seamless open-top **Dynamic Island** hugging the MacBook Pro hardware notch (or floating capsule pill on non-notched displays) + subtle cyan screen rim. Optional *Hide Watch Overlay from Screen Capture* keeps vision-agent screenshots clean.
- **Privacy Blur (`⌃⌥⌘B`)**: Full-screen frosted blur + optional display dimming (with crash-safe brightness recovery) showing:
  - Live **System Vitals** (CPU%, RAM, network throughput, battery Watts & ETA, thermal pressure).
  - **Live Agent Cards** (CPU, RAM, GUI badge, progress bar, tokens & USD cost).
  - **Live PiP Thumbnail** of your pinned window via `ScreenCaptureKit` (strictly respects `CGPreflightScreenCaptureAccess()` — never pops unsolicited permission dialogs while locked).
  - **Live Log Tail** streaming the latest ANSI-cleaned terminal lines from `lockit run` or `lockit agent log`.
  - **Privacy Redact Mode** for public cafes (hides agent names, PiP, and logs — showing only `Agent #1` and numeric metrics).

### Zero-Config Agent Discovery, Watchdog & Post-Unlock Audit
- **Automatic Agent Discovery**: Automatically detects running same-UID AI agents, agentic IDEs, browser automation, and active dev workloads via Darwin `libproc` (`proc_pid_rusage` + `KERN_PROCARGS2` argv inspection — never reads environment variables or secrets) with clean process-tree roll-ups.
- **Agent Stuck, Runaway CPU & Thermal Watchdog**: Alerts you if an agent holds high CPU (e.g. `≥ 95%`) continuously, stops reporting progress/logs for too long, or drives macOS into sustained **Thermal Serious / Critical** (with optional auto-escalation to macOS Lock Screen).
- **Smart Idle Auto-Escalation**: Automatically escalates to the native macOS Lock Screen (after a 60-second visual countdown) once all active agents finish or go idle.
- **Post-Unlock Session Summary HUD & History**: Right after unlocking with Touch ID, a compact floating summary reports session duration, battery delta, blocked inputs, hardware/watchdog alerts, and completed agents — persisted locally (`0600`) and queryable via `lockit history`.

### Hardware Anti-Tamper Guards (IOKit)
- **Charger / AC Power Unplug Guard**: Detects if someone unplugs your MagSafe / USB-C power cable while locked.
- **USB Device Attach Guard**: Real-time `IOKit` (`IOUSBHostDevice`) monitor detects newly plugged flash drives, HID keyboards, or USB dongles while locked.
- **External Display Attach Guard**: Detects newly connected monitors while locked.
- **Automatic Response**: Logs the event, optionally captures a built-in FaceTime webcam snapshot (local `0600` only, never hijacks iPhone Continuity Camera), pushes urgent alerts to your phone, and instantly switches to **Privacy Blur** or escalates straight to the **macOS Lock Screen**.

### Remote Live Monitor & Safe Controls from Your Phone
- **Built-in Web Dashboard (Local / Tailscale / LAN)**: Zero-dependency `Network.framework` server protected by a 256-bit Bearer token stored in macOS Keychain, with auto-discovered Tailscale (`100.64.x.x`) & LAN URLs.
- **Built-in Telegram Bot**: Zero-dependency `URLSession` long-polling locked strictly to your authorized numeric Chat ID (stored in Keychain). Supports `/status`, `/agents`, `/watch`, `/blur`, `/escalate`, and pushes real-time alerts directly to your chat.
- **Strict Security Invariant**: Neither the Web Dashboard, Telegram Bot, CLI, nor MCP server can **ever** unlock the Mac or downgrade `Blur → Watch` while locked. Unlocking always requires physical authentication on the Mac.

### Space Safeguards, Smart Profiles & Extra Protections
- **One-Click Smart Lock Profiles**: *Coffee Break*, *Overnight Agent*, *Public Cafe*, and *Strict CLI*.
- **Non-Pinned Space Auto-Blur Curtain**, **Focus Guard (`AXRaise` snap-back)**, **Spotlight Cutout Privacy Shield (`--spotlight`)**, **Apple Focus / DND Shortcut Hook**, **Battery Safety Guard**, and **Bluetooth Walk-Away Auto-Lock**.

---

## Requirements

- **macOS 14.0 (Sonoma)** or later (tested on Apple Silicon macOS 14–27)
- **Swift 6.0+** toolchain (Xcode 16+ or Xcode Command Line Tools)

---

## Download & Install

### Option A — Download Pre-Built Release (Apple Silicon, macOS 14+)

1. Download **`LockIt-2.1.0-macOS-arm64.dmg`** (or `.zip`) from the [Latest Release](https://github.com/kucing007/LockIt/releases/latest).
2. Drag **`LockIt.app`** into **`/Applications`**.
3. Because this open-source build is ad-hoc signed (not notarized with a paid Apple Developer ID), clear the macOS quarantine attribute once before opening:

```bash
xattr -cr /Applications/LockIt.app
open -a LockIt
```

4. *(Optional)* Link the bundled `lockit` CLI & MCP server into your PATH:

```bash
mkdir -p ~/.local/bin
ln -sf /Applications/LockIt.app/Contents/MacOS/lockit ~/.local/bin/lockit
```

### Option B — Build & Install from Source

```bash
# 1. Clone the repository
git clone https://github.com/kucing007/LockIt.git
cd LockIt

# 2. Run the unit test suite (36 tests)
swift test

# 3. (Recommended once) Create a persistent local Code Signing certificate
#    so macOS Accessibility TCC permission persists across rebuilds:
./Scripts/setup-dev-cert.sh

# 4. Build Release binaries, sign with entitlements, and install:
#    -> /Applications/LockIt.app
#    -> ~/.local/bin/lockit
./Scripts/build-app.sh --install

# 5. Launch LockIt (opens the interactive 4-step Welcome & Quick Tutorial)
open -a LockIt
```

### One-Time Permissions Setup
1. **Accessibility (Required)**: On launch, LockIt opens the interactive Welcome guide — click **Request Prompt** or **Open System Settings** (`System Settings → Privacy & Security → Accessibility`) and enable **LockIt**.
2. **Optional Permissions** (requested *only* when you opt in):
   - **Screen Recording**: Only if you want the live mini PiP window thumbnail inside Privacy Blur (*Live Log Tail* works without it).
   - **Camera**: Only if you enable *Intruder Snapshot* (built-in Mac webcam only).
   - **Bluetooth**: Only if you enable *Bluetooth Walk-Away Auto-Lock*.
   - **Notifications**: Only if you enable local macOS alert banners.

> **Tip:** Make sure `~/.local/bin` is in your `$PATH` (e.g. `export PATH="$HOME/.local/bin:$PATH"`) to run `lockit` from any terminal.

---

## Default Hotkeys & Smart Profiles

| Action | Default Shortcut |
| --- | --- |
| Lock (Default Mode) / Trigger Unlock (Touch ID / Apple Watch) | `⌃⌥⌘L` |
| Quick Lock in Privacy Blur | `⌃⌥⌘B` |

Both shortcuts are customizable in **Settings → General**.

| Profile | Mode | Strict | Timer | Built-in Protections |
| --- | --- | --- | --- | --- |
| `coffee-break` | Transparent Watch | Off | 30m | Space Auto-Blur, Tamper Escalation |
| `overnight-agent` | Privacy Blur (Dim) | Off | Indefinite | Idle Auto-Escalate, Space Auto-Blur, DND |
| `public-cafe` | Privacy Blur (Dim) | Off | 1h | Privacy Redact, Idle Auto-Escalate, Tamper Escalation, DND |
| `strict-cli` | Privacy Blur (Dim) | On | Indefinite | Strict Kiosk, Privacy Redact, Idle Auto-Escalate |

---

## Companion CLI (`lockit`)

`lockit` communicates with `LockIt.app` over a local `0600` Unix domain socket (`~/Library/Application Support/LockIt/lockit.sock`). All commands support `--json`.

```bash
# Lifecycle & Help
lockit start                                         # Launch or reveal LockIt.app
lockit guide                                         # Open the interactive Welcome & Tutorial window
lockit status [--json]                               # Lock state, vitals (CPU/RAM/Watts/ETA/Thermal) & agents
lockit profiles [--json]                             # List configured Smart Lock Profiles
lockit history [--limit 10] [--json]                 # Show Post-Unlock Session Summaries

# Locking, Modes, Window Pinning & Unlock
lockit lock [--watch|--blur] [--strict|--no-strict] \
            [--profile <name>] [--duration 1h] \
            [--pin-frontmost] [--pin-app "Cursor"] \
            [--spotlight] [--json]
lockit mode <watch|blur> [--json]                    # Switch visual mode (never downgrades Blur -> Watch while locked)
lockit unlock [--json]                               # Trigger Touch ID / password prompt on Mac (never bypasses auth)
lockit log [--limit 25] [--clear] [--json]           # Inspect or clear security tamper log

# Agent Telemetry, Live Log Tail & Command Wrapper
lockit agents [--json]                               # Show auto-detected & pushed AI agents
lockit agent update --id claude-1 --name "Claude Code" \
                    --status "Running tests" --state running \
                    --progress 0.72 --tokens-in 31k --tokens-out 11k \
                    --cost 0.42 --pid $$ [--json]
lockit agent log --id claude-1 --name "Claude Code" "34/36 tests passed"
lockit agent remove --id claude-1 [--json]
lockit notify --state <done|blocked|error|info> "Build green!" --agent "Claude Code"

# Wrap any command with live PID tracking, automatic stdout/stderr log tail & completion alerts
lockit run --name "Swift Tests" --lock-mode blur --duration 1h -- swift test
```

### Built-In MCP Server (`lockit mcp`)

LockIt ships a zero-dependency stdio **JSON-RPC 2.0 MCP server** so AI coding agents can query lock status, update progress/tokens, push live alerts, or engage a lock — while strictly never exposing unlock.

Add to your MCP client configuration (Claude Code, Cursor, Antigravity, etc.):

```json
{
  "mcpServers": {
    "lockit": {
      "command": "/Applications/LockIt.app/Contents/MacOS/lockit",
      "args": ["mcp"]
    }
  }
}
```

Available MCP tools: `lockit_status`, `lockit_agents`, `lockit_agent_update`, `lockit_notify`, `lockit_lock`, `lockit_profiles`.

---

## Security & Privacy Architecture

- **100% Local, Zero Telemetry**: No analytics, no third-party SDKs, no cloud backend.
- **Secrets in macOS Keychain Only**: Webhook URLs, Remote Web Bearer Tokens, and Telegram Bot credentials are stored exclusively in the macOS Login Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`) — never written to `settings.json`.
- **No Remote or Programmatic Unlock**: Neither CLI, URL schemes (`lockit://`), MCP, Remote Web, nor Telegram can bypass Touch ID / Apple Watch / Mac password authentication.
- **No Silent Blur Downgrade**: While locked in Privacy Blur, external commands cannot downgrade to Transparent Watch without authenticating first.
- **Hardened File Permissions**: Support directory (`~/Library/Application Support/LockIt/`) uses `0700`; Unix socket, lock file, tamper log, session history, and optional local intruder snapshots use `0600`.
- **Single-Instance `flock` Lock**: Prevents duplicate app launches from clobbering `lockit.sock` and instead cleanly reveals the active instance.

---

## Project Structure

```text
LockIt/
├── Package.swift                  # Swift 6.0 SPM manifest (LockItCore, LockItApp, lockit, LockItCoreTests)
├── Sources/
│   ├── LockItCore/                # Pure Swift models, EventDecisionEngine, WatchdogEngine, SessionSummary, IPC
│   ├── LockItApp/
│   │   ├── Engines/               # InputLockEngine, HardwareTamperMonitor, WindowPiPCapture, RemoteServer, TelegramBot, SpaceAndFocusGuard
│   │   ├── Telemetry/             # AgentMonitorEngine, SystemVitalsCollector, AlertDispatcher, KeychainHelper
│   │   └── UI/                    # ShieldOverlayController, MenuBarController, Preferences, Onboarding, SessionSummaryHUD
│   └── lockit/                    # Companion CLI + stdio MCP server
├── Tests/LockItCoreTests/         # 36 unit tests (event gating, watchdog, notch metrics, IPC, settings, tamper)
├── Scripts/                       # build-app.sh, setup-dev-cert.sh, generate-icon.swift
└── Resources/                     # Info.plist, LockIt.entitlements, AppIcon.icns, AppBrandIcon.png
```

---

## Contributing

Contributions, bug reports, and feature ideas are very welcome!

1. Fork the repository and create a feature branch (`git checkout -b feat/my-feature`).
2. Keep the project **pure native Swift / Apple frameworks** with zero third-party dependencies.
3. Run `swift test` and `./Scripts/build-app.sh` to verify zero warnings and clean builds.
4. Open a Pull Request describing your changes.

---

## License

Released under the [MIT License](LICENSE).
