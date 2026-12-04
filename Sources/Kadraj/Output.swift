import AppKit
import UniformTypeIdentifiers

/// Yakalanan görüntüyü panoya kopyalar, PNG olarak kaydeder ve kısa bir bildirim gösterir.
enum Output {
    static var folder: URL {
        let url = Preferences.saveFolder
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// "1x kaydet" açıksa Retina görüntüyü nokta boyutuna küçültür.
    static func prepared(_ image: CGImage, scale: CGFloat) -> CGImage {
        guard Preferences.saveAtOneX, scale > 1.01 else { return image }
        let w = Int((CGFloat(image.width) / scale).rounded()), h = Int((CGFloat(image.height) / scale).rounded())
        guard w > 0, h > 0, let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return image }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }

    static func copyToPasteboard(_ image: CGImage, scale: CGFloat) {
        let image = prepared(image, scale: scale)
        let scale = Preferences.saveAtOneX ? 1 : scale
        let pointSize = NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = pointSize
        let pb = NSPasteboard.general
        pb.clearContents()
        if let png = rep.representation(using: .png, properties: [:]) {
            pb.setData(png, forType: .png)
        }
        let nsImage = NSImage(size: pointSize)
        nsImage.addRepresentation(rep)
        pb.writeObjects([nsImage])
    }

    /// Seçili biçimde (PNG/JPEG) kaydeder. `url` verilirse o dosyanın üzerine yazar, yoksa yeni dosya
    /// oluşturur. `scale` verilirse "1x kaydet" tercihi uygulanır.
    @discardableResult
    static func save(_ image: CGImage, to existing: URL? = nil, scale: CGFloat = 1) -> URL? {
        let image = prepared(image, scale: scale)
        if let existing {
            let ok = write(image, to: existing)
            if ok { NotificationCenter.default.post(name: .kadrajLibraryChanged, object: nil) }
            return ok ? existing : nil
        }
        let url = newFileURL(extension: Preferences.format.fileExtension)
        guard write(image, to: url) else { return nil }
        NotificationCenter.default.post(name: .kadrajLibraryChanged, object: nil)
        return url
    }

    /// Kayıt klasöründe henüz olmayan, tarihli yeni bir dosya adı ("Kadraj 2026-12-03 saat 21.47.10.png").
    static func newFileURL(extension ext: String) -> URL {
        let formatter = DateFormatter()
        // Dosya adındaki "saat" sözcüğü de dile göre (tarih biçimindeki tırnaklar temizlenir).
        formatter.dateFormat = "yyyy-MM-dd '" + L("saat").replacingOccurrences(of: "'", with: "") + "' HH.mm.ss"
        let stamp = formatter.string(from: Date())
        var url = folder.appendingPathComponent("Kadraj \(stamp).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("Kadraj \(stamp) (\(n)).\(ext)")
            n += 1
        }
        return url
    }

    /// Dosya uzantısına göre PNG ya da JPEG yazar (JPEG: %90 kalite, saydamlık beyaza düşer).
    private static func write(_ image: CGImage, to url: URL) -> Bool {
        let isJPEG = ["jpg", "jpeg"].contains(url.pathExtension.lowercased())
        let type = isJPEG ? UTType.jpeg : UTType.png
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            return false
        }
        let props: [CFString: Any] = isJPEG ? [kCGImageDestinationLossyCompressionQuality: 0.9] : [:]
        CGImageDestinationAddImage(dest, isJPEG ? flattened(image) : image, props as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }

    /// JPEG saydamlık taşımaz: saydam köşeler siyah olmasın diye beyaz zemine oturt.
    private static func flattened(_ image: CGImage) -> CGImage {
        guard image.alphaInfo != .none, image.alphaInfo != .noneSkipLast, image.alphaInfo != .noneSkipFirst,
              let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        let r = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(r)
        ctx.draw(image, in: r)
        return ctx.makeImage() ?? image
    }
}

/// Ekranın sağ altında birkaç saniye görünen küçük bildirim.
///
/// Sağ alttan, aşağıdan yukarı kayarak girer ve aynı yoldan çıkar. Fare üzerindeyken
/// süresi durur (okurken kaybolmaz). Tıklanabilirse basıldığı anda tepki verir.
/// Sesli okuyucu kullananlar için başlığı duyurulur.
enum Toast {
    private static var panel: NSPanel?
    private static var hideWork: DispatchWorkItem?
    private static var remaining: TimeInterval = 0
    private static var shownAt = Date()

    private static let travel: CGFloat = 12
    private static weak var titleLabel: NSTextField?

    /// Görünen bildirimin başlığını yeniden canlandırmadan değiştirir (geri sayım gibi).
    static func updateTitle(_ title: String) {
        titleLabel?.stringValue = title
        if panel != nil { remaining = 2; scheduleHide() }
    }

    static func hide() {
        hideWork?.cancel()
        hideWork = nil
        guard let p = panel else { return }
        panel = nil
        Motion.dismiss(p, to: CGVector(dx: 0, dy: -travel))
    }

    /// Eski çağrılar için: tek satırlık bildirim.
    static func show(image: CGImage? = nil, text: String, onClick: (() -> Void)? = nil) {
        show(image: image, title: text, subtitle: nil, onClick: onClick)
    }

    /// - Parameters:
    ///   - title: Ne oldu (kalın).
    ///   - subtitle: Ne yapılabilir ya da ayrıntı (ikincil renk).
    ///   - onClick: Verilirse bildirim tıklanabilir olur ve biraz daha uzun görünür.
    static func show(image: CGImage? = nil, title: String, subtitle: String?, onClick: (() -> Void)? = nil) {
        // Yenisi gelirken eskisi anında kalkar: üst üste animasyon beklemek yavaş hissettirir.
        hideWork?.cancel()
        panel?.orderOut(nil)

        let width: CGFloat = 288
        let pad: CGFloat = 10
        var thumbHeight: CGFloat = 0
        if let image {
            let natural = (width - pad * 2) * CGFloat(image.height) / CGFloat(max(image.width, 1))
            thumbHeight = min(170, max(40, natural))
        }
        let textHeight: CGFloat = subtitle == nil ? 34 : 48
        let height = (image == nil ? 0 : thumbHeight + pad) + textHeight

        let screen = ScreenCapture.screenUnderMouse().visibleFrame
        let frame = NSRect(x: screen.maxX - width - 16, y: screen.minY + 16, width: width, height: height)
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let box = ToastView(frame: NSRect(origin: .zero, size: frame.size))
        box.material = .hudWindow
        box.state = .active
        box.wantsLayer = true
        box.layer?.cornerRadius = 12
        box.layer?.cornerCurve = .continuous
        box.layer?.borderWidth = 0.5
        box.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        box.clickable = onClick != nil
        box.onHover = { inside in inside ? pauseTimer() : resumeTimer() }
        box.onClick = onClick.map { action in
            {
                hideWork?.cancel()
                let current = panel
                panel = nil
                current?.orderOut(nil)
                action()
            }
        }

        if let image {
            // Küçük resim kendi en-boy oranında, ortada; köşeler görüntünün kendisinde yuvarlanır.
            let maxW = width - pad * 2
            let aspect = CGFloat(image.width) / CGFloat(max(image.height, 1))
            let thumbW = min(maxW, thumbHeight * aspect)
            let iv = NSImageView(frame: NSRect(x: (width - thumbW) / 2, y: textHeight, width: thumbW, height: thumbHeight))
            iv.image = NSImage(cgImage: image, size: .zero)
            iv.imageScaling = .scaleProportionallyUpOrDown
            iv.wantsLayer = true
            iv.layer?.cornerRadius = 6
            iv.layer?.cornerCurve = .continuous
            iv.layer?.masksToBounds = true
            iv.layer?.borderWidth = 0.5
            iv.layer?.borderColor = NSColor.white.withAlphaComponent(0.15).cgColor
            iv.setAccessibilityElement(false)
            box.addSubview(iv)
        }

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        let titleY: CGFloat = subtitle == nil ? 9 : 24
        titleLabel.frame = NSRect(x: pad + 2, y: titleY, width: width - pad * 2 - 4, height: 17)
        box.addSubview(titleLabel)
        Self.titleLabel = titleLabel

        if let subtitle {
            let sub = NSTextField(labelWithString: subtitle)
            sub.font = .systemFont(ofSize: 11)
            sub.textColor = .secondaryLabelColor
            sub.lineBreakMode = .byTruncatingTail
            sub.frame = NSRect(x: pad + 2, y: 8, width: width - pad * 2 - 4, height: 15)
            box.addSubview(sub)
        }

        // Kapatma düğmesi: sol üstte, fare bildirimin üstündeyken belirir.
        box.addCloseButton { hide() }

        p.contentView = box
        p.appearance = NSAppearance(named: .vibrantDark)
        panel = p
        Motion.present(p, from: CGVector(dx: 0, dy: -travel))

        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: [title, subtitle].compactMap { $0 }.joined(separator: ". "),
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])

        remaining = onClick == nil ? 2.5 : 4.5
        scheduleHide()
    }

    /// Geliştirici testi: kapatma düğmesini fare üstündeymiş gibi göster.
    static func debugShowClose() {
        (panel?.contentView as? ToastView)?.setCloseVisible(true)
        hideWork?.cancel()
    }

    private static func scheduleHide() {
        hideWork?.cancel()
        let work = DispatchWorkItem { hide() }
        hideWork = work
        shownAt = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: work)
    }

    private static func pauseTimer() {
        guard hideWork != nil else { return }
        hideWork?.cancel()
        hideWork = nil
        remaining = max(1, remaining - Date().timeIntervalSince(shownAt))
    }

    private static func resumeTimer() {
        guard panel != nil, hideWork == nil else { return }
        scheduleHide()
    }
}

/// Bildirimin arka planı: üzerine gelinmeyi ve tıklamayı izler.
private final class ToastView: NSVisualEffectView {
    var clickable = false
    var onHover: ((Bool) -> Void)?
    var onClick: (() -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        if clickable { addCursorRect(bounds, cursor: .pointingHand) }
    }

    private var closeButton: NSButton?
    private var onClose: (() -> Void)?

    /// Sol üst köşeye küçük × ekler. Tıklama bildirimi kapatır, `onClick`'i tetiklemez.
    func addCloseButton(_ action: @escaping () -> Void) {
        onClose = action
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            .applying(.init(paletteColors: [.white, NSColor(white: 0.25, alpha: 0.95)]))
        let image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Bildirimi kapat")!
            .withSymbolConfiguration(config)!
        let button = NSButton(image: image, target: self, action: #selector(closeClicked))
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.toolTip = L("Kapat")
        button.setAccessibilityLabel(L("Bildirimi kapat"))
        // 22 pt'lik tıklama alanı; simge köşeye taşmadan oturur.
        button.frame = NSRect(x: 4, y: bounds.height - 26, width: 22, height: 22)
        button.autoresizingMask = [.maxXMargin, .minYMargin]
        button.alphaValue = 0
        addSubview(button)
        closeButton = button
    }

    @objc private func closeClicked() { onClose?() }

    func setCloseVisible(_ visible: Bool) {
        guard let closeButton else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.reduceMotion ? 0 : 0.15
            closeButton.animator().alphaValue = visible ? 1 : 0
        }
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true); setCloseVisible(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false); setCloseVisible(false) }

    /// Basıldığı anda tepki: hafifçe kararır (bırakınca işlem yapılır).
    override func mouseDown(with event: NSEvent) {
        guard clickable else { return }
        alphaValue = 0.82
    }

    override func mouseUp(with event: NSEvent) {
        alphaValue = 1
        guard clickable, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick?()
    }
}
