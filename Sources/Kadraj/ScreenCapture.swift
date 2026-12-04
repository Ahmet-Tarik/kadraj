import AppKit
import ScreenCaptureKit

enum CaptureError: LocalizedError {
    case displayNotFound

    var errorDescription: String? {
        switch self {
        case .displayNotFound: return L("Ekran bulunamadı")
        }
    }
}

enum ScreenCapture {
    /// Ekranda görünmesi istenen Kadraj pencereleri (sabitlenmiş görüntüler): yakalamaya ve
    /// kayda girer. Diğer Kadraj pencereleri (bildirim, seçim katmanı, kart) girmez.
    private static let lock = NSLock()
    private static var _visibleOwnWindows: Set<CGWindowID> = []

    static func setVisibleInCaptures(_ window: NSWindow, _ visible: Bool) {
        let id = CGWindowID(window.windowNumber)
        lock.lock(); defer { lock.unlock() }
        if visible { _visibleOwnWindows.insert(id) } else { _visibleOwnWindows.remove(id) }
    }

    static var visibleOwnWindows: Set<CGWindowID> {
        lock.lock(); defer { lock.unlock() }
        return _visibleOwnWindows
    }

    static func hasPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    static func requestPermission() {
        CGRequestScreenCaptureAccess()
    }

    static func screenUnderMouse() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens[0]
    }

    static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    /// Ekran görüntüsünden bir alanı kırpar. `rect`, ekranın sol-alt köşesine göre
    /// nokta cinsindendir; görüntü ise sol-üst başlangıçlı piksellerdir.
    static func crop(_ image: CGImage, to rect: CGRect, viewSize: CGSize) -> CGImage? {
        let s = CGFloat(image.width) / viewSize.width
        let pixelRect = CGRect(
            x: rect.minX * s,
            y: (viewSize.height - rect.maxY) * s,
            width: rect.width * s,
            height: rect.height * s
        ).integral
        return image.cropping(to: pixelRect)
    }

    /// Ekranın tamamını, Retina çözünürlüğünde ve imleç olmadan yakalar.
    /// Kadraj'ın kendi pencereleri görüntüye girmez.
    static func capture(screen: NSScreen) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let id = displayID(of: screen),
              let display = content.displays.first(where: { $0.displayID == id }) else {
            throw CaptureError.displayNotFound
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        // Kadraj'ın kendi pencereleri (bildirim, seçim katmanı…) görüntüye girmez; menüleri ve
        // sabitlenmiş görüntüleri ise girer: kullanıcı onları ekranda görmek istiyor.
        let menuLevel = Int(CGWindowLevelForKey(.popUpMenuWindow))
        let keep = visibleOwnWindows
        let ownWindows = content.windows.filter {
            $0.owningApplication?.processID == ownPID && $0.windowLayer != menuLevel && !keep.contains($0.windowID)
        }
        let filter = SCContentFilter(display: display, excludingWindows: ownWindows)

        let config = SCStreamConfiguration()
        let scale = screen.backingScaleFactor
        config.width = Int(CGFloat(display.width) * scale)
        config.height = Int(CGFloat(display.height) * scale)
        config.showsCursor = false
        config.captureResolution = .best

        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}
