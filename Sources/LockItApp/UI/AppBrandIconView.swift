import Cocoa
import SwiftUI

/// Displays the bundled LockIt custom brand mark (`AppBrandIcon.png`) with crisp retina scaling
/// and a sleek obsidian fallback when running outside an `.app` bundle.
struct AppBrandIconView: View {
    var size: CGFloat = 42
    var cornerRadius: CGFloat? = nil
    var showLockedAccent: Bool = false

    private static let cachedImage: NSImage? = {
        if let url = Bundle.main.url(forResource: "AppBrandIcon", withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        // Fallback for running swift build binary directly from repo root
        let devURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/AppBrandIcon.png")
        if FileManager.default.fileExists(atPath: devURL.path),
           let img = NSImage(contentsOf: devURL) {
            return img
        }
        return nil
    }()

    private var resolvedRadius: CGFloat {
        cornerRadius ?? (size * 0.225)
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let img = Self.cachedImage {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: resolvedRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: resolvedRadius, style: .continuous)
                            .strokeBorder(
                                showLockedAccent ? Color.cyan.opacity(0.65) : Color.white.opacity(0.18),
                                lineWidth: showLockedAccent ? 1.5 : 0.75
                            )
                    )
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: resolvedRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.06, green: 0.08, blue: 0.14), Color(red: 0.10, green: 0.16, blue: 0.28)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: "lock.fill")
                        .font(.system(size: size * 0.44, weight: .semibold))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [.cyan, .indigo],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                }
                .frame(width: size, height: size)
                .overlay(
                    RoundedRectangle(cornerRadius: resolvedRadius, style: .continuous)
                        .strokeBorder(Color.cyan.opacity(0.35), lineWidth: 1)
                )
            }

            if showLockedAccent {
                Circle()
                    .fill(Color.cyan)
                    .frame(width: max(8, size * 0.26), height: max(8, size * 0.26))
                    .overlay(
                        Circle()
                            .strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5)
                    )
                    .offset(x: 2, y: 2)
            }
        }
    }
}

/// Reliably brings a window of an `LSUIElement` / `.accessory` app above Finder, Spotlight,
/// and other active apps on macOS 14–27, then restores normal window level cleanly.
@MainActor
func presentAccessoryWindowFrontmost(_ window: NSWindow) {
    NSApp.activate()
    window.collectionBehavior.insert(.moveToActiveSpace)
    window.level = .floating
    window.orderFrontRegardless()
    window.makeKeyAndOrderFront(nil)

    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak window] in
        guard let window, window.isVisible else { return }
        NSApp.activate()
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
    }

    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak window] in
        guard let window else { return }
        window.level = .normal
    }
}
