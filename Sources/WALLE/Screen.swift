import AppKit
import ScreenCaptureKit

/// Looks at the window the person is using.
enum Screen {
    struct Shot {
        var app = ""
        var title = ""
        var jpeg: Data?
        var needsPermission = false
    }

    /// The frontmost normal window that is not ours: its id, owning app and title.
    private static func frontWindow() -> (id: CGWindowID, app: String, title: String)? {
        let mine = ProcessInfo.processInfo.processIdentifier
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        // The active app's windows come first, so a system dialog floating above is not picked.
        // WALLE's panel never makes him the active app, so that is still the app the person is in.
        let active = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let ordered = list.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == active } + list  // each front to back
        for info in ordered {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? Int32, pid != mine,
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
                  (bounds["Width"] ?? 0) > 120, (bounds["Height"] ?? 0) > 80,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.05 else { continue }
            return (id, info[kCGWindowOwnerName as String] as? String ?? "", info[kCGWindowName as String] as? String ?? "")
        }
        return nil
    }

    static func capture(maxEdge: CGFloat = 1568) async -> Shot {
        var shot = Shot()
        guard let front = frontWindow() else { return shot }
        shot.app = front.app
        shot.title = front.title
        guard CGPreflightScreenCaptureAccess() else {
            shot.needsPermission = true
            return shot
        }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard let window = content.windows.first(where: { $0.windowID == front.id }) else { return shot }
            if shot.title.isEmpty { shot.title = window.title ?? "" }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let scale = CGFloat(filter.pointPixelScale)
            let width = window.frame.width * scale, height = window.frame.height * scale
            let shrink = min(1, maxEdge / max(width, height))
            let cfg = SCStreamConfiguration()
            cfg.width = max(1, Int(width * shrink))
            cfg.height = max(1, Int(height * shrink))
            cfg.showsCursor = false
            cfg.ignoreShadowsSingleWindow = true  // the window fills the picture, with no shadow border
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
            shot.jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.72])
        } catch {
            log("screenshot failed: \(error.localizedDescription)")
        }
        return shot
    }

    /// Asks macOS for Screen Recording access. The prompt is shown once; after that the person
    /// has to switch it on in System Settings.
    static func requestPermission() {
        if !CGRequestScreenCaptureAccess() {
            log("screen recording access not granted yet")
        }
    }

    static func openPermissionSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}
