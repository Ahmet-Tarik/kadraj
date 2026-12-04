import AppKit

/// Renk seçici ve cetvel: ekranı dondurur, imlecin yanında piksel büyüteci ve renk kodu
/// gösterir; imleçten dört yöne en yakın renk kenarına kadar olan uzaklığı ölçer.
///
/// Tıklama: renk kodunu kopyalar. ⌘C: ölçüyü ("120 × 44 pt") kopyalar. Ok tuşları imleci
/// 1 pt (Shift ile 10 pt) kaydırır. Esc: kapatır. Klavyeyle açıldığı için hareket yoktur.
final class InspectOverlay {
    private let window: OverlayWindow
    private let onFinish: () -> Void

    init(screen: NSScreen, image: CGImage, onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
        window = OverlayWindow(screen: screen)
        window.level = .screenSaver
        window.isOpaque = true
        window.hasShadow = false
        window.acceptsMouseMovedEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.setFrame(screen.frame, display: false)
        let view = InspectView(frame: NSRect(origin: .zero, size: screen.frame.size), image: image)
        view.onFinish = { [weak self] in self?.finish() }
        // Büyüteç ilk fare hareketini beklemeden hemen görünsün.
        let mouse = NSEvent.mouseLocation
        view.debugPoint = CGPoint(x: mouse.x - screen.frame.minX, y: screen.frame.maxY - mouse.y)
        window.contentView = view
    }

    func show() {
        NSApp.activate()
        window.orderFrontRegardless()
        window.makeKey()
        window.makeFirstResponder(window.contentView)
        NSCursor.hide()
    }

    /// Geliştirici testi: katmanı ekrana koymadan, verilen noktada çizip PNG'ye yazar.
    static func renderPreview(image: CGImage, point: CGPoint, to url: URL) {
        let size = NSSize(width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2)
        let view = InspectView(frame: NSRect(origin: .zero, size: size), image: image)
        view.debugPoint = point
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    private func finish() {
        NSCursor.unhide()
        window.orderOut(nil)
        onFinish()
    }
}

private final class InspectView: NSView {
    var onFinish: (() -> Void)?

    private let image: CGImage
    private let pixels: [UInt32]
    private var point: CGPoint?
    private var finished = false
    var debugPoint: CGPoint? { get { point } set { point = newValue } }

    /// Büyüteçte gösterilen piksel sayısı (tek sayı: ortadaki piksel imleçtir).
    private let loupePixels = 15
    private let loupeSize: CGFloat = 150

    init(frame: NSRect, image: CGImage) {
        self.image = image
        let w = image.width, h = image.height
        var data = [UInt32](repeating: 0, count: w * h)
        data.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            ctx?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        pixels = data
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L("Renk seçici ve cetvel"))
        setAccessibilityHelp(L("Tıklayınca renk kodu kopyalanır. Command C ölçüyü kopyalar. Esc kapatır."))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) kullanılmıyor") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var scale: CGFloat { CGFloat(image.width) / bounds.width }

    // MARK: Pikseller

    private func pixel(_ x: Int, _ y: Int) -> UInt32? {
        guard x >= 0, y >= 0, x < image.width, y < image.height else { return nil }
        return pixels[y * image.width + x]
    }

    private static func hex(_ v: UInt32) -> String {
        String(format: "#%02X%02X%02X", (v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff)
    }

    /// İki renk "aynı yüzey" sayılacak kadar yakın mı? (kenar yumuşatma ve sıkıştırma payı)
    private static func similar(_ a: UInt32, _ b: UInt32) -> Bool {
        let dr = abs(Int((a >> 16) & 0xff) - Int((b >> 16) & 0xff))
        let dg = abs(Int((a >> 8) & 0xff) - Int((b >> 8) & 0xff))
        let db = abs(Int(a & 0xff) - Int(b & 0xff))
        return dr + dg + db <= 24
    }

    /// İmleçten dört yönde, rengin değiştiği ilk piksele kadar olan sınırlar (piksel).
    private func edges(at px: Int, _ py: Int) -> (left: Int, right: Int, top: Int, bottom: Int)? {
        guard let c = pixel(px, py) else { return nil }
        var l = px, r = px, t = py, b = py
        while let v = pixel(l - 1, py), Self.similar(v, c) { l -= 1 }
        while let v = pixel(r + 1, py), Self.similar(v, c) { r += 1 }
        while let v = pixel(px, t - 1), Self.similar(v, c) { t -= 1 }
        while let v = pixel(px, b + 1), Self.similar(v, c) { b += 1 }
        return (l, r, t, b)
    }

    private var currentPixel: (Int, Int)? {
        guard let point else { return nil }
        return (Int(point.x * scale), Int(point.y * scale))
    }

    // MARK: Çizim

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        drawImage(image, in: bounds, ctx: ctx, smooth: false)

        guard let point, let (px, py) = currentPixel, let color = pixel(px, py) else { return }
        let s = scale

        // Cetvel: imleçten renk kenarlarına
        if let e = edges(at: px, py) {
            let left = CGFloat(e.left) / s, right = CGFloat(e.right + 1) / s
            let top = CGFloat(e.top) / s, bottom = CGFloat(e.bottom + 1) / s
            let accent = NSColor.systemPink
            accent.setStroke()
            let h = NSBezierPath()
            h.move(to: CGPoint(x: left, y: point.y)); h.line(to: CGPoint(x: right, y: point.y))
            h.move(to: CGPoint(x: point.x, y: top)); h.line(to: CGPoint(x: point.x, y: bottom))
            for x in [left, right] { h.move(to: CGPoint(x: x, y: point.y - 4)); h.line(to: CGPoint(x: x, y: point.y + 4)) }
            for y in [top, bottom] { h.move(to: CGPoint(x: point.x - 4, y: y)); h.line(to: CGPoint(x: point.x + 4, y: y)) }
            h.lineWidth = 1
            h.stroke()
            let w = Int((right - left).rounded()), hgt = Int((bottom - top).rounded())
            pill("\(w) × \(hgt) pt", at: CGPoint(x: point.x + 12, y: point.y + 12), bold: true)
        }

        drawLoupe(around: (px, py), at: point, color: color, ctx: ctx)
    }

    /// Büyüteç: imlecin sağ üstünde (ekran kenarına gelince öbür yana geçer).
    private func drawLoupe(around p: (Int, Int), at point: CGPoint, color: UInt32, ctx: CGContext) {
        let size = loupeSize
        var origin = CGPoint(x: point.x + 24, y: point.y - size - 24)
        if origin.x + size > bounds.maxX - 8 { origin.x = point.x - size - 24 }
        if origin.y < 8 { origin.y = point.y + 40 }
        let rect = CGRect(origin: origin, size: CGSize(width: size, height: size))
        let half = loupePixels / 2
        let cell = size / CGFloat(loupePixels)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 4), blur: 14, color: NSColor.black.withAlphaComponent(0.45).cgColor)
        let shape = CGPath(roundedRect: rect, cornerWidth: 14, cornerHeight: 14, transform: nil)
        ctx.addPath(shape)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(shape)
        ctx.clip()
        let source = CGRect(x: p.0 - half, y: p.1 - half, width: loupePixels, height: loupePixels)
        if let crop = image.cropping(to: source.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))) {
            // Kırpma görüntü dışına taştıysa doğru yere oturt
            let dx = CGFloat(max(0, -source.minX)) * cell, dy = CGFloat(max(0, -source.minY)) * cell
            drawImage(crop, in: CGRect(x: rect.minX + dx, y: rect.minY + dy,
                                       width: CGFloat(crop.width) * cell, height: CGFloat(crop.height) * cell),
                      ctx: ctx, smooth: false)
        }
        // Piksel ızgarası
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.18).cgColor)
        ctx.setLineWidth(0.5)
        for i in 1..<loupePixels {
            let o = CGFloat(i) * cell
            ctx.move(to: CGPoint(x: rect.minX + o, y: rect.minY)); ctx.addLine(to: CGPoint(x: rect.minX + o, y: rect.maxY))
            ctx.move(to: CGPoint(x: rect.minX, y: rect.minY + o)); ctx.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + o))
        }
        ctx.strokePath()
        // Ortadaki piksel
        let center = CGRect(x: rect.minX + CGFloat(half) * cell, y: rect.minY + CGFloat(half) * cell, width: cell, height: cell)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(center.insetBy(dx: -0.75, dy: -0.75))
        ctx.setStrokeColor(NSColor.black.cgColor)
        ctx.setLineWidth(0.75)
        ctx.stroke(center.insetBy(dx: -1.9, dy: -1.9))
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(shape)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.85).cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokePath()
        ctx.restoreGState()

        // Renk kodu ve rengin kendisi, büyütecin altında
        let swatchColor = NSColor(srgbRed: CGFloat((color >> 16) & 0xff) / 255, green: CGFloat((color >> 8) & 0xff) / 255,
                                  blue: CGFloat(color & 0xff) / 255, alpha: 1)
        // Etiket büyütecin altında; yer yoksa yanında, imleçten uzak tarafta (üst üste binmesin).
        let labelHeight: CGFloat = 40, labelWidth: CGFloat = 130
        var labelOrigin = CGPoint(x: rect.minX, y: rect.maxY + 8)
        if labelOrigin.y + labelHeight > bounds.maxY - 4 {
            let awayFromCursor = rect.midX >= point.x
            labelOrigin = CGPoint(x: awayFromCursor ? rect.maxX + 8 : rect.minX - 8 - labelWidth, y: rect.maxY - labelHeight)
        }
        pill(Self.hex(color), at: labelOrigin, bold: true, swatch: swatchColor, caption: L("Tıkla: kopyala"))
    }

    /// Koyu, yuvarlak köşeli etiket.
    private func pill(_ text: String, at origin: CGPoint, bold: Bool, swatch: NSColor? = nil, caption: String? = nil) {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: bold ? .semibold : .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let captionAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10),
                                                            .foregroundColor: NSColor.white.withAlphaComponent(0.65)]
        let size = (text as NSString).size(withAttributes: attrs)
        let captionSize = caption.map { ($0 as NSString).size(withAttributes: captionAttrs) } ?? .zero
        let swatchW: CGFloat = swatch == nil ? 0 : 18
        let width = swatchW + max(size.width, captionSize.width) + 16
        let height = size.height + (caption == nil ? 0 : captionSize.height) + 8
        var o = origin
        o.x = min(max(o.x, 4), bounds.width - width - 4)
        o.y = min(max(o.y, 4), bounds.height - height - 4)
        let box = CGRect(origin: o, size: CGSize(width: width, height: height))
        NSColor.black.withAlphaComponent(0.8).setFill()
        NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7).fill()
        if let swatch {
            let sw = NSBezierPath(roundedRect: CGRect(x: box.minX + 8, y: box.minY + 6, width: 12, height: 12), xRadius: 3, yRadius: 3)
            swatch.setFill(); sw.fill()
            NSColor.white.withAlphaComponent(0.6).setStroke(); sw.lineWidth = 1; sw.stroke()
        }
        (text as NSString).draw(at: CGPoint(x: box.minX + 8 + swatchW, y: box.minY + 4), withAttributes: attrs)
        if let caption {
            (caption as NSString).draw(at: CGPoint(x: box.minX + 8 + swatchW, y: box.minY + 4 + size.height), withAttributes: captionAttrs)
        }
    }

    private func drawImage(_ image: CGImage, in rect: CGRect, ctx: CGContext, smooth: Bool) {
        ctx.saveGState()
        ctx.interpolationQuality = smooth ? .high : .none
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    // MARK: Girdi

    override func mouseMoved(with event: NSEvent) {
        point = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        point = convert(event.locationInWindow, from: nil)
        copyColor()
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 53 { finish(); return }
        if flags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "c" { copyMeasure(); return }
        if event.keyCode == 36 || event.keyCode == 49 { copyColor(); return } // Return / boşluk
        let step: CGFloat = (flags.contains(.shift) ? 10 : 1)
        let moves: [UInt16: CGVector] = [123: CGVector(dx: -1, dy: 0), 124: CGVector(dx: 1, dy: 0),
                                         125: CGVector(dx: 0, dy: 1), 126: CGVector(dx: 0, dy: -1)]
        if let m = moves[event.keyCode], let p = point {
            point = CGPoint(x: min(max(p.x + m.dx * step, 0), bounds.width - 1), y: min(max(p.y + m.dy * step, 0), bounds.height - 1))
            needsDisplay = true
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) { finish() }

    private func copyColor() {
        guard let (px, py) = currentPixel, let c = pixel(px, py) else { return }
        let hex = Self.hex(c)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(hex, forType: .string)
        finish()
        Toast.show(title: L("{0} kopyalandı", hex), subtitle: L("Renk kodu panoda"))
    }

    private func copyMeasure() {
        guard let (px, py) = currentPixel, let e = edges(at: px, py) else { return }
        let s = scale
        let text = "\(Int((CGFloat(e.right - e.left + 1) / s).rounded())) × \(Int((CGFloat(e.bottom - e.top + 1) / s).rounded())) pt"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        finish()
        Toast.show(title: L("{0} kopyalandı", text), subtitle: L("Ölçü panoda"))
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        onFinish?()
    }
}
