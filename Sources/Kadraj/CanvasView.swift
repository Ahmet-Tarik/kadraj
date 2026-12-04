import AppKit

/// Düzenleyici tuvali: görüntüyü gösterir, çizim yapılır, nesneler seçilip taşınır,
/// yakınlaştırılır ve imlecin altındaki rengin kodu okunur.
final class CanvasView: NSView, NSTextFieldDelegate {
    let renderer: AnnotationRenderer
    /// Yakalama sırasındaki ekranın piksel/nokta oranı (Retina'da 2).
    let pixelScale: CGFloat

    private(set) var annotations: [Annotation] = []
    /// Yıkıcı olmayan kırpma (görüntü pikseli); nil: görüntünün tamamı.
    private(set) var crop: CGRect?

    /// Geri alınabilir durum: çizimler + kırpma.
    private struct State {
        var annotations: [Annotation]
        var crop: CGRect?
    }
    private var undoStack: [State] = []
    private var redoStack: [State] = []
    /// Sürüklenen boyutlandırma tutamacı.
    private var activeHandle: Int?
    private var draft: Annotation?
    private var textField: NSTextField?
    private var textOrigin: CGPoint = .zero

    /// Seçili nesnenin dizideki yeri.
    private(set) var selectedIndex: Int? {
        didSet { needsDisplay = true; onSelectionChange?() }
    }
    private var dragLast: CGPoint?
    private var dragMoved = false

    var tool: Tool = .arrow {
        didSet {
            commitText()
            if tool != .select { selectedIndex = nil }
            onToolChange?(tool)
            window?.invalidateCursorRects(for: self)
        }
    }
    var color: NSColor = .systemRed
    /// Paylaşım arka planı (nil: yok). Önizlemede ve dışa aktarmada kullanılır.
    var backdrop: Backdrop? {
        didSet { needsDisplay = true; reportInfo(); window?.invalidateCursorRects(for: self) }
    }

    /// Görünen (kırpılmış) bölge, görüntü pikseli.
    var croppedRegion: CGRect { crop ?? CGRect(origin: .zero, size: renderer.size) }

    /// Arka plan boşluğu (görüntü pikseli).
    /// Arka plan oranı (genişlik/yükseklik); nil: otomatik.
    var backdropAspect: CGFloat? {
        didSet { needsDisplay = true; reportInfo() }
    }

    /// Arka plan boşlukları (görüntü pikseli, yatay/dikey).
    private var backdropInsets: CGSize {
        backdrop == nil ? .zero : Backdrop.insets(for: croppedRegion.size, scale: pixelScale, aspect: backdropAspect)
    }
    /// 0.6 ince, 1 orta, 1.7 kalın
    var sizeLevel: CGFloat = 1

    /// nil: pencereye sığdır. Değilse: görüntü pikseli başına nokta.
    private var zoom: CGFloat?
    /// Yakınlaştırılmışken görüntünün sol üst köşesinin görünümdeki yeri.
    private var zoomOrigin: CGPoint = .zero
    private var mouseImagePoint: CGPoint?

    var onToolChange: ((Tool) -> Void)?
    var onHistoryChange: (() -> Void)?
    var onSelectionChange: (() -> Void)?
    var onCancel: (() -> Void)?
    /// Bilgi alanı: imlecin altındaki renk ve yakınlaştırma yüzdesi.
    var onInfoChange: ((String?, Int) -> Void)?
    /// Çıktı boyutu değişti (kırpma); görüntü pikseli.
    var onSizeChange: ((CGSize) -> Void)?

    init(renderer: AnnotationRenderer, pixelScale: CGFloat) {
        self.renderer = renderer
        self.pixelScale = pixelScale
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(L("Ekran görüntüsü düzenleme alanı"))
        setAccessibilityHelp(L("V seç, C kırp, A ok, R kutu, O elips, H fosforlu kalem, T yazı, N numara, B gizle, S spot, M büyüteç. Tab imlecin altındaki rengi kopyalar."))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) kullanılmıyor") }

    override var isFlipped: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    private var isDark: Bool {
        effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var isEditingText: Bool { textField != nil }
    var selectedAnnotation: Annotation? { selectedIndex.map { annotations[$0] } }

    private var lineWidth: CGFloat { 4 * pixelScale * sizeLevel }
    private var fontSize: CGFloat { 20 * pixelScale * sizeLevel }

    // MARK: Yerleşim ve yakınlaştırma

    private let pad: CGFloat = 16

    private var fitScale: CGFloat {
        let size = croppedRegion.size
        guard size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return 1 }
        let avail = bounds.insetBy(dx: pad, dy: pad)
        let content = CGSize(width: size.width + backdropInsets.width * 2, height: size.height + backdropInsets.height * 2)
        return max(0.01, min(avail.width / content.width, avail.height / content.height, 1 / pixelScale))
    }

    /// Görüntü pikseli başına görünüm noktası.
    var viewScale: CGFloat { zoom ?? fitScale }

    /// %100 = görüntünün ekrandaki gerçek boyutu.
    var zoomPercent: Int { Int((viewScale * pixelScale * 100).rounded()) }

    /// Görünen bölgenin görünümdeki yeri.
    private var imageRect: CGRect {
        let s = viewScale
        let w = croppedRegion.width * s, h = croppedRegion.height * s
        let px = backdropInsets.width * s, py = backdropInsets.height * s
        var origin = CGPoint(x: bounds.midX - w / 2, y: bounds.midY - h / 2)
        if zoom != nil {
            if w + px * 2 > bounds.width - pad * 2 { origin.x = zoomOrigin.x }
            if h + py * 2 > bounds.height - pad * 2 { origin.y = zoomOrigin.y }
        }
        return CGRect(x: origin.x, y: origin.y, width: w, height: h)
    }

    /// Yakınlaştırılmış görüntünün görünümden taşmaması için konumu sınırla.
    private func clampZoomOrigin() {
        let s = viewScale
        let w = croppedRegion.width * s, h = croppedRegion.height * s
        let px = backdropInsets.width * s, py = backdropInsets.height * s
        zoomOrigin.x = min(pad + px, max(bounds.width - pad - px - w, zoomOrigin.x))
        zoomOrigin.y = min(pad + py, max(bounds.height - pad - py - h, zoomOrigin.y))
    }

    /// Yakınlaştırmayı değiştir; `anchor` (görünüm noktası) altındaki görüntü noktası yerinde kalır.
    func setZoom(_ newScale: CGFloat?, anchor: CGPoint? = nil) {
        commitText()
        guard let newScale else {
            zoom = nil
            needsDisplay = true
            reportInfo()
            return
        }
        let minScale = min(fitScale, 0.1 / pixelScale)
        let maxScale = 16 / pixelScale
        let s = min(max(newScale, minScale), maxScale)
        let anchorView = anchor ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let before = imageRect
        let imgPoint = CGPoint(x: (anchorView.x - before.minX) / viewScale, y: (anchorView.y - before.minY) / viewScale)
        zoom = s
        zoomOrigin = CGPoint(x: anchorView.x - imgPoint.x * s, y: anchorView.y - imgPoint.y * s)
        clampZoomOrigin()
        needsDisplay = true
        reportInfo()
    }

    func zoomIn() { setZoom(viewScale * 1.25) }
    func zoomOut() { setZoom(viewScale / 1.25) }
    func zoomToFit() { setZoom(nil) }
    func zoomToActualSize() { setZoom(1 / pixelScale) }

    override func magnify(with event: NSEvent) {
        setZoom(viewScale * (1 + event.magnification), anchor: convert(event.locationInWindow, from: nil))
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            let factor: CGFloat = event.scrollingDeltaY > 0 ? 1.1 : 1 / 1.1
            setZoom(viewScale * factor, anchor: convert(event.locationInWindow, from: nil))
            return
        }
        guard zoom != nil else { return }
        let r = imageRect
        zoomOrigin = r.origin
        zoomOrigin.x += event.scrollingDeltaX
        zoomOrigin.y += event.scrollingDeltaY
        clampZoomOrigin()
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if zoom != nil { clampZoomOrigin() }
        reportInfo()
    }

    private func imagePoint(fromView p: CGPoint, clamped: Bool = true) -> CGPoint {
        let r = imageRect, s = viewScale, v = croppedRegion
        var q = CGPoint(x: v.minX + (p.x - r.minX) / s, y: v.minY + (p.y - r.minY) / s)
        if clamped {
            q.x = min(max(q.x, v.minX), v.maxX)
            q.y = min(max(q.y, v.minY), v.maxY)
        }
        return q
    }

    private func viewPoint(fromImage p: CGPoint) -> CGPoint {
        let r = imageRect, s = viewScale, v = croppedRegion
        return CGPoint(x: r.minX + (p.x - v.minX) * s, y: r.minY + (p.y - v.minY) * s)
    }

    private func imagePoint(_ event: NSEvent) -> CGPoint {
        imagePoint(fromView: convert(event.locationInWindow, from: nil))
    }

    override func resetCursorRects() {
        let cursor: NSCursor
        switch tool {
        case .text: cursor = .iBeam
        case .select: cursor = .arrow
        case .crop: cursor = .crosshair
        default: cursor = .crosshair
        }
        addCursorRect(imageRect.intersection(bounds), cursor: cursor)
    }

    // MARK: Çizim

    override func draw(_ dirtyRect: NSRect) {
        // Açık/koyu görünüme uyan "sayfa altı" zemini; görüntü onun üstünde bir kâğıt gibi durur.
        NSColor.underPageBackgroundColor.setFill()
        bounds.fill()
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = imageRect
        let s = viewScale

        var imageClip: CGPath?
        if let backdrop {
            // Arka plan önizlemesi: dışa aktarılacak görüntünün aynısı, ekran ölçeğinde.
            let px = backdropInsets.width * s, py = backdropInsets.height * s
            let radius = Backdrop.cornerRadius(for: croppedRegion.size, scale: pixelScale) * s
            backdrop.drawBackground(in: ctx, outer: r.insetBy(dx: -px, dy: -py), inner: r, radius: radius,
                                    unit: s * pixelScale)
            imageClip = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
        } else {
        // Gölge ve saydam alanlar için dama deseni
        ctx.saveGState()
        // Gölgenin aşağı doğru küçük bir kayması var: ışık yukarıdan gelir, derinlik okunur.
        ctx.setShadow(offset: CGSize(width: 0, height: -3), blur: 16,
                      color: NSColor.black.withAlphaComponent(isDark ? 0.5 : 0.18).cgColor)
        ctx.setFillColor(NSColor(white: isDark ? 0.22 : 0.97, alpha: 1).cgColor)
        ctx.fill(r)
        ctx.restoreGState()
        drawCheckerboard(in: r.intersection(bounds), ctx: ctx)
        }

        ctx.saveGState()
        if let imageClip { ctx.addPath(imageClip); ctx.clip() } else { ctx.clip(to: r) }
        ctx.translateBy(x: r.minX, y: r.minY)
        ctx.scaleBy(x: s, y: s)
        ctx.translateBy(x: -croppedRegion.minX, y: -croppedRegion.minY)
        // Yakınlaştırınca pikseller keskin görünsün
        ctx.interpolationQuality = s * pixelScale > 2 ? .none : .high
        renderer.drawBase(in: ctx)
        // Spot taslağı da önizlemede görünsün
        let spotSource = draft.map { $0.kind == .spotlight ? annotations + [$0] : annotations } ?? annotations
        renderer.drawSpotlights(spotSource, in: ctx, area: croppedRegion)
        for a in annotations { renderer.draw(a, in: ctx) }
        if let draft, draft.kind == .crop {
            drawCropDraft(draft.rect, ctx: ctx, scale: s)
        } else if let draft {
            renderer.draw(draft, in: ctx)
            if draft.kind == .blur {
                ctx.setStrokeColor(NSColor.white.cgColor)
                ctx.setLineWidth(1 / s)
                ctx.setLineDash(phase: 0, lengths: [4 / s, 4 / s])
                ctx.stroke(draft.rect)
            }
        }
        ctx.restoreGState()

        if let selected = selectedAnnotation {
            drawSelection(selected)
        }
        if let draft, draft.kind == .crop { drawCropLabel(draft.rect) }
    }

    /// Kırpma taslağı: dışı karartılır, kenar ve üçte bir çizgileri çizilir.
    private func drawCropDraft(_ rect: CGRect, ctx: CGContext, scale s: CGFloat) {
        ctx.saveGState()
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
        ctx.addRect(croppedRegion)
        ctx.addRect(rect)
        ctx.fillPath(using: .evenOdd)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.5).cgColor)
        ctx.setLineWidth(1 / s)
        for i in 1...2 {
            let x = rect.minX + rect.width * CGFloat(i) / 3, y = rect.minY + rect.height * CGFloat(i) / 3
            ctx.move(to: CGPoint(x: x, y: rect.minY)); ctx.addLine(to: CGPoint(x: x, y: rect.maxY))
            ctx.move(to: CGPoint(x: rect.minX, y: y)); ctx.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        ctx.strokePath()
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.5 / s)
        ctx.stroke(rect)
        ctx.restoreGState()
    }

    private func drawCropLabel(_ rect: CGRect) {
        let text = "\(Int((rect.width / pixelScale).rounded())) × \(Int((rect.height / pixelScale).rounded())) pt" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.white,
        ]
        let size = text.size(withAttributes: attrs)
        let anchor = viewPoint(fromImage: CGPoint(x: rect.minX, y: rect.maxY))
        let box = CGRect(x: anchor.x, y: anchor.y + 6, width: size.width + 12, height: size.height + 6)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
        text.draw(at: CGPoint(x: box.minX + 6, y: box.minY + 3), withAttributes: attrs)
    }

    private func drawCheckerboard(in rect: CGRect, ctx: CGContext) {
        guard !rect.isEmpty else { return }
        let cell: CGFloat = 8
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.setFillColor(NSColor(white: isDark ? 0.30 : 0.88, alpha: 1).cgColor)
        var y = rect.minY
        var row = 0
        while y < rect.maxY {
            var x = rect.minX + (row % 2 == 0 ? 0 : cell)
            while x < rect.maxX {
                ctx.fill(CGRect(x: x, y: y, width: cell, height: cell))
                x += cell * 2
            }
            y += cell
            row += 1
        }
        ctx.restoreGState()
    }

    private func drawSelection(_ annotation: Annotation) {
        let imageBounds = annotation.bounds
        let a = viewPoint(fromImage: imageBounds.origin)
        let b = viewPoint(fromImage: CGPoint(x: imageBounds.maxX, y: imageBounds.maxY))
        let rect = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y).insetBy(dx: -4, dy: -4)
        let path = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
        path.lineWidth = 1
        NSColor.white.withAlphaComponent(0.8).setStroke()
        path.stroke()
        path.setLineDash([4, 3], count: 2, phase: 0)
        NSColor.controlAccentColor.setStroke()
        path.stroke()
        // Boyutlandırma tutamaçları: tutulabilir görünsün diye beyaz dolgu, vurgu rengi kenar
        for handle in annotation.handles.map(viewPoint(fromImage:)) {
            let dot = NSBezierPath(ovalIn: CGRect(x: handle.x - 4.5, y: handle.y - 4.5, width: 9, height: 9))
            NSColor.white.setFill()
            dot.fill()
            NSColor.controlAccentColor.setStroke()
            dot.lineWidth = 1.5
            dot.stroke()
        }
    }

    /// Görünüm noktasına 8 pt yakın tutamaç.
    private func handleIndex(at viewP: CGPoint, of annotation: Annotation) -> Int? {
        annotation.handles.map(viewPoint(fromImage:)).firstIndex { hypot($0.x - viewP.x, $0.y - viewP.y) <= 8 }
    }

    // MARK: Fare

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        mouseImagePoint = imageRect.contains(p) ? imagePoint(fromView: p, clamped: false) : nil
        reportInfo()
    }

    override func mouseExited(with event: NSEvent) {
        mouseImagePoint = nil
        reportInfo()
    }

    private func reportInfo() {
        let hex = mouseImagePoint.flatMap { renderer.hexColor(atPixel: $0) }
        onInfoChange?(hex, zoomPercent)
    }

    /// Nokta üzerindeki en üstteki nesne.
    private func annotationIndex(at p: CGPoint) -> Int? {
        let slop = 6 / viewScale
        return annotations.indices.reversed().first { annotations[$0].hitTest(p, slop: slop) }
    }

    override func mouseDown(with event: NSEvent) {
        commitText()
        window?.makeFirstResponder(self)
        let p = imagePoint(event)

        // Seçili nesnenin tutamacı tutulduysa boyutlandır.
        let viewP = convert(event.locationInWindow, from: nil)
        if let index = selectedIndex, let h = handleIndex(at: viewP, of: annotations[index]) {
            activeHandle = h
            dragMoved = false
            return
        }

        // Seç aracında (ya da ⌘ basılıyken her araçta) nesneyi tut.
        if tool == .select || event.modifierFlags.contains(.command) {
            selectedIndex = annotationIndex(at: imagePoint(fromView: convert(event.locationInWindow, from: nil), clamped: false))
            if selectedIndex != nil {
                dragLast = p
                dragMoved = false
            }
            return
        }

        switch tool {
        case .text:
            if event.clickCount == 2 { return }
            beginText(at: p)
        case .counter:
            let next = (annotations.filter { $0.kind == .counter }.map(\.number).max() ?? 0) + 1
            add(Annotation(kind: .counter, start: p, end: p, color: color,
                           lineWidth: lineWidth, fontSize: fontSize, number: next))
        default:
            draft = Annotation(kind: tool, start: p, end: p, color: color,
                               lineWidth: lineWidth, fontSize: fontSize)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = imagePoint(event)
        if let index = selectedIndex, let h = activeHandle {
            if !dragMoved {
                pushUndo()
                dragMoved = true
            }
            annotations[index].moveHandle(h, to: p)
            needsDisplay = true
            return
        }
        if let index = selectedIndex, let last = dragLast {
            if !dragMoved {
                pushUndo()
                dragMoved = true
            }
            annotations[index].move(by: CGVector(dx: p.x - last.x, dy: p.y - last.y))
            dragLast = p
            needsDisplay = true
            return
        }
        guard let d = draft else { return }
        draft?.end = event.modifierFlags.contains(.shift) ? constrained(from: d.start, to: p, kind: d.kind) : p
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if activeHandle != nil {
            activeHandle = nil
            if dragMoved { onHistoryChange?() }
            return
        }
        if dragLast != nil {
            dragLast = nil
            if dragMoved { onHistoryChange?() }
            return
        }
        guard let d = draft else { return }
        draft = nil
        let minSize = 3 * pixelScale
        if d.kind == .crop {
            applyCrop(d.rect)
            return
        }
        let big = d.kind == .arrow || d.kind == .highlight || d.kind == .magnifier
            ? hypot(d.end.x - d.start.x, d.end.y - d.start.y) >= minSize
            : (d.rect.width >= minSize && d.rect.height >= minSize)
        if big { add(d) } else { needsDisplay = true }
    }

    /// Shift basılıyken: ok 45°'lik açılara, kutu kareye kilitlenir.
    private func constrained(from a: CGPoint, to b: CGPoint, kind: Tool) -> CGPoint {
        let dx = b.x - a.x, dy = b.y - a.y
        if kind == .arrow || kind == .highlight {
            let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
            let len = hypot(dx, dy)
            return CGPoint(x: a.x + cos(angle) * len, y: a.y + sin(angle) * len)
        }
        let side = max(abs(dx), abs(dy))
        return CGPoint(x: a.x + (dx < 0 ? -side : side), y: a.y + (dy < 0 ? -side : side))
    }

    // MARK: Klavye

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 48, flags.isEmpty { // Tab: imlecin altındaki rengi kopyala
            copyColorUnderCursor()
            return
        }
        if flags.isEmpty, let ch = event.charactersIgnoringModifiers?.lowercased().first,
           let t = Tool.allCases.first(where: { $0.shortcut == ch }) {
            tool = t
            return
        }
        if event.keyCode == 51 || event.keyCode == 117 { // Sil
            if selectedIndex != nil { deleteSelected() } else { undo() }
            return
        }
        // Ok tuşları: seçili nesneyi 1 nokta (Shift ile 10) kaydır
        let arrows: [UInt16: CGVector] = [123: CGVector(dx: -1, dy: 0), 124: CGVector(dx: 1, dy: 0),
                                          125: CGVector(dx: 0, dy: 1), 126: CGVector(dx: 0, dy: -1)]
        if let index = selectedIndex, let dir = arrows[event.keyCode] {
            let step = (flags.contains(.shift) ? 10 : 1) * pixelScale
            pushUndo()
            annotations[index].move(by: CGVector(dx: dir.dx * step, dy: dir.dy * step))
            needsDisplay = true
            onHistoryChange?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        if draft != nil {
            draft = nil
            needsDisplay = true
        } else if selectedIndex != nil {
            selectedIndex = nil
        } else {
            onCancel?()
        }
    }

    private func copyColorUnderCursor() {
        guard let p = mouseImagePoint, let hex = renderer.hexColor(atPixel: p) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(hex, forType: .string)
        Toast.show(title: L("{0} kopyalandı", hex), subtitle: L("Renk kodu panoda"))
    }

    // MARK: Seçili nesne

    func deleteSelected() {
        guard let index = selectedIndex else { return }
        pushUndo()
        annotations.remove(at: index)
        selectedIndex = nil
        onHistoryChange?()
    }

    /// Seçili nesnenin rengini değiştirir (seçim yoksa yalnızca sonraki çizimler etkilenir).
    func applyColor(_ newColor: NSColor) {
        color = newColor
        guard let index = selectedIndex else { return }
        pushUndo()
        annotations[index].color = newColor
        needsDisplay = true
        onHistoryChange?()
    }

    func applySize(_ level: CGFloat) {
        sizeLevel = level
        guard let index = selectedIndex else { return }
        pushUndo()
        annotations[index].lineWidth = lineWidth
        annotations[index].fontSize = fontSize
        needsDisplay = true
        onHistoryChange?()
    }

    /// Geliştirici testi: hazır çizimler, kırpma ve seçim yükler.
    func debugLoad(_ items: [Annotation], crop: CGRect?, select: Int?) {
        annotations = items
        self.crop = crop
        afterCropChange()
        selectedIndex = select
        tool = .select
    }

    /// Verilen alanları pikselleştirir; hepsi tek bir geri alma adımıdır.
    func addRedactions(_ rects: [CGRect]) {
        guard !rects.isEmpty else { return }
        pushUndo()
        for r in rects {
            annotations.append(Annotation(kind: .blur, start: r.origin, end: CGPoint(x: r.maxX, y: r.maxY),
                                          color: color, lineWidth: lineWidth, fontSize: fontSize, number: 1))
        }
        needsDisplay = true
        onHistoryChange?()
    }

    // MARK: Kırpma

    private func applyCrop(_ rect: CGRect) {
        let r = rect.integral.intersection(croppedRegion)
        guard r.width >= 8 * pixelScale, r.height >= 8 * pixelScale else { needsDisplay = true; return }
        pushUndo()
        crop = r
        afterCropChange()
        tool = .select
    }

    /// Kırpmayı kaldırır (geri alınabilir).
    func resetCrop() {
        guard crop != nil else { return }
        pushUndo()
        crop = nil
        afterCropChange()
    }

    private func afterCropChange() {
        selectedIndex = nil
        zoom = nil
        needsDisplay = true
        onSizeChange?(croppedRegion.size)
        onHistoryChange?()
        reportInfo()
        window?.invalidateCursorRects(for: self)
    }

    // MARK: Geçmiş (her değişiklikten önce tam kopya saklanır)

    private var currentState: State { State(annotations: annotations, crop: crop) }

    private func restore(_ state: State) {
        let cropChanged = state.crop != crop
        annotations = state.annotations
        crop = state.crop
        if cropChanged { zoom = nil; onSizeChange?(croppedRegion.size); reportInfo() }
    }

    private func pushUndo() {
        undoStack.append(currentState)
        if undoStack.count > 200 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    private func add(_ a: Annotation) {
        pushUndo()
        annotations.append(a)
        needsDisplay = true
        onHistoryChange?()
    }

    func undo() {
        commitText()
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(currentState)
        restore(previous)
        selectedIndex = nil
        needsDisplay = true
        onHistoryChange?()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(currentState)
        restore(next)
        selectedIndex = nil
        needsDisplay = true
        onHistoryChange?()
    }

    func renderedImage() -> CGImage? {
        commitText()
        return renderer.render(annotations, backdrop: backdrop, pixelScale: pixelScale, crop: crop, aspect: backdropAspect)
    }

    // MARK: Yazı

    private func beginText(at p: CGPoint) {
        textOrigin = p
        let s = viewScale
        let attrs = AnnotationRenderer.textAttributes(fontSize: fontSize * s, color: color)
        let font = attrs[.font] as! NSFont
        let height = ceil(font.ascender - font.descender + font.leading) + 4
        let origin = viewPoint(fromImage: p)

        let field = NSTextField(frame: NSRect(x: origin.x - 2, y: origin.y - 2, width: 40, height: height))
        field.font = font
        field.textColor = color
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.placeholderString = L("Yazın…")
        field.delegate = self
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        addSubview(field)
        textField = field
        resizeTextField()
        window?.makeFirstResponder(field)
    }

    private func resizeTextField() {
        guard let field = textField else { return }
        let text = field.stringValue.isEmpty ? (field.placeholderString ?? "") : field.stringValue
        let width = (text as NSString).size(withAttributes: [.font: field.font!]).width + 16
        field.setFrameSize(NSSize(width: min(max(width, 40), bounds.width - field.frame.minX), height: field.frame.height))
    }

    func controlTextDidChange(_ obj: Notification) {
        resizeTextField()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) {
            commitText()
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            cancelText()
            return true
        }
        return false
    }

    func commitText() {
        guard let field = textField else { return }
        textField = nil
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        field.removeFromSuperview()
        window?.makeFirstResponder(self)
        if !text.isEmpty {
            add(Annotation(kind: .text, start: textOrigin, end: textOrigin, color: color,
                           lineWidth: lineWidth, fontSize: fontSize, text: text))
        }
    }

    private func cancelText() {
        textField?.removeFromSuperview()
        textField = nil
        window?.makeFirstResponder(self)
    }
}
