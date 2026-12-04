import AppKit
import ScreenCaptureKit

enum WindowCaptureError: LocalizedError {
    case noWindow

    var errorDescription: String? { L("Yakalanacak pencere bulunamadı") }
}

/// Ekrandaki normal uygulama pencereleri (önden arkaya sıralı).
enum WindowList {
    struct Info {
        var id: CGWindowID
        var pid: pid_t
        /// Cocoa global koordinatları (sol-alt başlangıçlı, nokta).
        var frame: CGRect
    }

    static func onScreen() -> [Info] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return [] }
        // CGWindowList koordinatları birincil ekranın sol üst köşesinden başlar.
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return list.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  let id = w[kCGWindowNumber as String] as? CGWindowID,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: dict),
                  b.width >= 40, b.height >= 40 else { return nil }
            return Info(id: id, pid: pid, frame: CGRect(x: b.minX, y: primaryHeight - b.maxY,
                                                        width: b.width, height: b.height))
        }
    }

    /// Öndeki uygulamanın en öndeki penceresini, saydam köşeleriyle birlikte yakalar.
    static func captureFrontWindow() async throws -> (CGImage, NSScreen) {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let info = onScreen().first(where: { $0.pid == app.processIdentifier }) else {
            throw WindowCaptureError.noWindow
        }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == info.id }) else {
            throw WindowCaptureError.noWindow
        }
        let screen = NSScreen.screens.max { a, b in
            area(a.frame.intersection(info.frame)) < area(b.frame.intersection(info.frame))
        } ?? ScreenCapture.screenUnderMouse()

        let config = SCStreamConfiguration()
        let scale = screen.backingScaleFactor
        config.width = Int(window.frame.width * scale)
        config.height = Int(window.frame.height * scale)
        config.showsCursor = false
        config.captureResolution = .best
        config.ignoreShadowsSingleWindow = true
        config.shouldBeOpaque = false
        let image = try await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: window),
            configuration: config
        )
        return (image, screen)
    }

    private static func area(_ r: CGRect) -> CGFloat {
        r.isNull ? 0 : r.width * r.height
    }
}
