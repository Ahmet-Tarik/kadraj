import AppKit

/// Dondurulmuş ekran görüntüsünü tam ekran gösterir ve kullanıcının bir bölge seçmesini sağlar.
/// Esc ile iptal edilir; seçim bitince kırpılmış görüntü ve seçilen alan
/// (ekranın sol-alt köşesine göre, nokta cinsinden) `onFinish` ile döner.
final class SelectionOverlay {
    private let window: OverlayWindow
    private let onFinish: (CGImage?, CGRect?) -> Void

    init(screen: NSScreen, image: CGImage, onFinish: @escaping (CGImage?, CGRect?) -> Void) {
        self.onFinish = onFinish
        window = OverlayWindow(screen: screen)
        window.level = .screenSaver
        window.isOpaque = true
        window.hasShadow = false
        window.acceptsMouseMovedEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.setFrame(screen.frame, display: false)

        let view = SelectionView(frame: NSRect(origin: .zero, size: screen.frame.size), image: image)
        // Pencereler: ekrana göre yerel koordinatlara çevrilir (önden arkaya).
        view.windowRects = WindowList.onScreen().compactMap { info in
            let local = info.frame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
            let clipped = local.intersection(NSRect(origin: .zero, size: screen.frame.size))
            return clipped.isNull || clipped.width < 20 || clipped.height < 20 ? nil : clipped
        }
        view.onFinish = { [weak self] image, rect in self?.finish(image, rect) }
        // Artı işareti ve büyüteç ilk fare hareketini beklemeden hemen görünsün
        // (seçim kipinin açıldığı anında anlaşılsın).
        let mouse = NSEvent.mouseLocation
        view.debugState(mouse: NSPoint(x: mouse.x - screen.frame.minX, y: mouse.y - screen.frame.minY), drag: nil)
        window.contentView = view
    }

    func show() {
        // Panel odak almadan da girdi alır; yine de öne gelmeyi isteriz (izin verilirse).
        NSApp.activate()
        window.orderFrontRegardless()
        window.makeKey()
        Log.write("seçim katmanı: anahtar pencere=\(window.isKeyWindow), görünür=\(window.isVisible)")
        window.makeFirstResponder(window.contentView)
    }

    /// Geliştirici testi: katmanı ekrana koymadan verilen durumda çizip PNG'ye yazar.
    static func renderPreview(image: CGImage, mouse: NSPoint?, drag: (NSPoint, NSPoint)?, windows: [NSRect], to url: URL) {
        let view = SelectionView(frame: NSRect(x: 0, y: 0, width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2),
                                 image: image)
        view.windowRects = windows
        view.debugState(mouse: mouse, drag: drag)
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    private func finish(_ image: CGImage?, _ rect: CGRect?) {
        Log.write(image == nil ? "seçim katmanı kapandı (vazgeçildi)" : "seçim tamamlandı")
        window.orderOut(nil)
        onFinish(image, rect)
    }
}

/// Tam ekran katman penceresi.
///
/// Etkinleştirmeyen panel (`nonactivatingPanel`): yeni macOS sürümlerinde bir uygulama odağı
/// istediği an alamaz (ör. menü çubuğu menüsü kapanınca odak önceki uygulamaya döner). Bu tür
/// panel, Kadraj öne gelmeden klavye ve fare olaylarını alabilir; Spotlight benzeri araçlar da
/// böyle çalışır.
final class OverlayWindow: NSPanel {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class SelectionView: NSView {
    var onFinish: ((CGImage?, CGRect?) -> Void)?

    private let image: CGImage
    private var dragStart: NSPoint?
    private var dragCurrent: NSPoint?
    private var mouse: NSPoint?
    private var finished = false
    /// Ekrandaki pencerelerin alanları (önden arkaya). Sürüklemeden tıklanınca imlecin altındaki seçilir.
    var windowRects: [NSRect] = []
    private var hoveredWindow: NSRect? {
        guard selection == nil, let mouse else { return nil }
        return windowRects.first { $0.contains(mouse) }
    }

    init(frame: NSRect, image: CGImage) {
        self.image = image
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L("Bölge seçimi"))
        setAccessibilityHelp(L("Sürükleyerek bir alan seçin ya da bir pencereye tıklayın. Vazgeçmek için Esc."))
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) kullanılmıyor") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    /// Görüntü pikseli / ekran noktası oranı (Retina'da 2).
    private var pixelScale: CGFloat {
        CGFloat(image.width) / bounds.width
    }

    func debugState(mouse: NSPoint?, drag: (NSPoint, NSPoint)?) {
        self.mouse = mouse
        dragStart = drag?.0
        dragCurrent = drag?.1
    }

    private var selection: NSRect? {
        guard let a = dragStart, let b = dragCurrent else { return nil }
        return NSRect(
            x: min(a.x, b.x), y: min(a.y, b.y),
            width: abs(a.x - b.x), height: abs(a.y - b.y)
        )
    }

    // MARK: Çizim
    //
    // Tasarım: sürüklemeye başlamadan ekran temiz kalır (yalnızca ince artı işareti ve büyüteç).
    // Sürüklerken yalnızca seçimin dışı kararır. Çizgiler açık + koyu iki katman: her zeminde
    // görünür ama sert değil. Klavyeyle sık açıldığı için hiçbir şey canlandırılmaz.

    private let loupeSize: CGFloat = 104
    private let loupePixels = 13

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.interpolationQuality = .none
        ctx.draw(image, in: bounds)

        if let sel = selection {
            dimOutside(NSBezierPath(rect: sel), alpha: 0.45)
            drawSelectionFrame(sel)
            drawSizeLabel(for: sel)
            if let corner = dragCurrent { drawLoupe(at: corner, ctx: ctx) }
        } else if let mouse {
            if let win = hoveredWindow {
                let shape = NSBezierPath(roundedRect: win, xRadius: 10, yRadius: 10)
                dimOutside(shape, alpha: 0.3)
                let border = NSBezierPath(roundedRect: win.insetBy(dx: 1, dy: 1), xRadius: 9, yRadius: 9)
                border.lineWidth = 2
                NSColor.controlAccentColor.setStroke()
                border.stroke()
            }
            drawCrosshair(at: mouse)
            drawLoupe(at: mouse, ctx: ctx)
        }
    }

    private func dimOutside(_ hole: NSBezierPath, alpha: CGFloat) {
        let dim = NSBezierPath(rect: bounds)
        dim.append(hole)
        dim.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(alpha).setFill()
        dim.fill()
    }

    /// İki tonlu ince kenar + köşe işaretleri.
    private func drawSelectionFrame(_ rect: NSRect) {
        let outer = NSBezierPath(rect: rect.insetBy(dx: -1, dy: -1))
        outer.lineWidth = 1
        NSColor.black.withAlphaComponent(0.35).setStroke()
        outer.stroke()
        let inner = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
        inner.lineWidth = 1
        NSColor.white.withAlphaComponent(0.9).setStroke()
        inner.stroke()

        // Köşe işaretleri: seçimin sınırlarını büyük alanlarda bile net gösterir.
        let len = min(12, rect.width / 2, rect.height / 2)
        guard len >= 4 else { return }
        let marks = NSBezierPath()
        let corners: [(NSPoint, CGFloat, CGFloat)] = [
            (NSPoint(x: rect.minX, y: rect.minY), 1, 1), (NSPoint(x: rect.maxX, y: rect.minY), -1, 1),
            (NSPoint(x: rect.minX, y: rect.maxY), 1, -1), (NSPoint(x: rect.maxX, y: rect.maxY), -1, -1),
        ]
        for (c, dx, dy) in corners {
            marks.move(to: NSPoint(x: c.x + dx * len, y: c.y))
            marks.line(to: c)
            marks.line(to: NSPoint(x: c.x, y: c.y + dy * len))
        }
        marks.lineWidth = 3
        marks.lineCapStyle = .round
        marks.lineJoinStyle = .round
        NSColor.black.withAlphaComponent(0.35).setStroke()
        marks.lineWidth = 5
        marks.stroke()
        NSColor.white.setStroke()
        marks.lineWidth = 3
        marks.stroke()
    }

    /// İnce, iki katmanlı artı işareti (açık zeminde koyu, koyu zeminde açık okunur).
    private func drawCrosshair(at point: NSPoint) {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: 0, y: point.y + 0.5))
        path.line(to: NSPoint(x: bounds.width, y: point.y + 0.5))
        path.move(to: NSPoint(x: point.x + 0.5, y: 0))
        path.line(to: NSPoint(x: point.x + 0.5, y: bounds.height))
        path.lineWidth = 3
        NSColor.black.withAlphaComponent(0.22).setStroke()
        path.stroke()
        path.lineWidth = 1
        NSColor.white.withAlphaComponent(0.55).setStroke()
        path.stroke()
    }

    /// Küçük piksel büyüteci: imlecin sağ altında (kenara gelince öbür yana geçer).
    private func drawLoupe(at point: NSPoint, ctx: CGContext) {
        let size = loupeSize
        var origin = NSPoint(x: point.x + 20, y: point.y - 20 - size)
        if origin.x + size > bounds.maxX - 6 { origin.x = point.x - 20 - size }
        if origin.y < 6 { origin.y = point.y + 20 }
        let rect = NSRect(origin: origin, size: NSSize(width: size, height: size))
        let cell = size / CGFloat(loupePixels)
        let s = pixelScale
        let half = loupePixels / 2
        // Görüntü pikselleri sol üstten başlar; görünüm sol alttan.
        let px = Int(point.x * s), py = Int((bounds.height - point.y) * s)
        let source = CGRect(x: px - half, y: py - half, width: loupePixels, height: loupePixels)
        let shape = CGPath(roundedRect: rect, cornerWidth: 12, cornerHeight: 12, transform: nil)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -3), blur: 12, color: NSColor.black.withAlphaComponent(0.4).cgColor)
        ctx.addPath(shape)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(shape)
        ctx.clip()
        let bounded = source.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        if !bounded.isNull, let crop = image.cropping(to: bounded) {
            let dx = (bounded.minX - source.minX) * cell
            let dyTop = (bounded.minY - source.minY) * cell
            let w = CGFloat(crop.width) * cell, h = CGFloat(crop.height) * cell
            ctx.interpolationQuality = .none
            ctx.draw(crop, in: CGRect(x: rect.minX + dx, y: rect.maxY - dyTop - h, width: w, height: h))
        }
        // Ortadaki piksel
        let center = CGRect(x: rect.minX + CGFloat(half) * cell, y: rect.maxY - CGFloat(half + 1) * cell,
                            width: cell, height: cell)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(center.insetBy(dx: -0.75, dy: -0.75))
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.6).cgColor)
        ctx.setLineWidth(0.75)
        ctx.stroke(center.insetBy(dx: -1.9, dy: -1.9))
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(shape)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.8).cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Boyut etiketi: seçimin sağ alt köşesinin altında, ekrandan taşmaz.
    private func drawSizeLabel(for rect: NSRect) {
        let w = Int(rect.width.rounded())
        let h = Int(rect.height.rounded())
        let text = "\(w) × \(h) pt" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let size = text.size(withAttributes: attrs)
        let padX: CGFloat = 8, padY: CGFloat = 4
        let boxSize = NSSize(width: size.width + padX * 2, height: size.height + padY * 2)
        var origin = NSPoint(x: rect.maxX - boxSize.width, y: rect.minY - boxSize.height - 8)
        if origin.y < 6 { origin.y = rect.minY + 8 }
        origin.x = min(max(origin.x, 6), bounds.width - boxSize.width - 6)
        let box = NSRect(origin: origin, size: boxSize)
        let pill = NSBezierPath(roundedRect: box, xRadius: boxSize.height / 2, yRadius: boxSize.height / 2)
        NSColor.black.withAlphaComponent(0.78).setFill()
        pill.fill()
        NSColor.white.withAlphaComponent(0.14).setStroke()
        pill.lineWidth = 0.5
        pill.stroke()
        text.draw(at: NSPoint(x: box.minX + padX, y: box.minY + padY), withAttributes: attrs)
    }

    // MARK: Fare ve klavye

    override func mouseMoved(with event: NSEvent) {
        mouse = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let p = clamp(convert(event.locationInWindow, from: nil))
        dragStart = p
        dragCurrent = p
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        dragCurrent = clamp(convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        dragCurrent = clamp(convert(event.locationInWindow, from: nil))
        guard let sel = selection, sel.width >= 3, sel.height >= 3 else {
            // Tıklama (sürükleme yok): imlecin altındaki pencereyi seç.
            dragStart = nil
            dragCurrent = nil
            if let win = hoveredWindow {
                finish(ScreenCapture.crop(image, to: win, viewSize: bounds.size), win)
                return
            }
            needsDisplay = true
            return
        }
        finish(ScreenCapture.crop(image, to: sel, viewSize: bounds.size), sel)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            finish(nil, nil)
        } else {
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        finish(nil, nil)
    }

    private func finish(_ image: CGImage?, _ rect: CGRect?) {
        guard !finished else { return }
        finished = true
        onFinish?(image, rect)
    }

    private func clamp(_ p: NSPoint) -> NSPoint {
        NSPoint(x: min(max(p.x, 0), bounds.width), y: min(max(p.y, 0), bounds.height))
    }
}
