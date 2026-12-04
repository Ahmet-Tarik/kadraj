import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// Düzenleyicideki araçlar. Her çizim nesnesi de bu türlerden biridir.
enum Tool: Int, CaseIterable {
    case select, crop, arrow, rect, ellipse, highlight, text, counter, blur, spotlight, magnifier

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .crop: return "crop"
        case .ellipse: return "circle"
        case .highlight: return "highlighter"
        case .arrow: return "arrow.up.right"
        case .rect: return "rectangle"
        case .text: return "textformat"
        case .counter: return "1.circle"
        case .blur: return "eye.slash"
        case .spotlight: return "flashlight.on.fill"
        case .magnifier: return "plus.magnifyingglass"
        }
    }

    var title: String {
        switch self {
        case .select: return L("Seç / Taşı (V)")
        case .crop: return L("Kırp (C)")
        case .ellipse: return L("Elips (O)")
        case .highlight: return L("Fosforlu kalem (H)")
        case .arrow: return L("Ok (A)")
        case .rect: return L("Kutu (R)")
        case .text: return L("Yazı (T)")
        case .counter: return L("Numara (N)")
        case .blur: return L("Gizle (B)")
        case .spotlight: return L("Spot (S)")
        case .magnifier: return L("Büyüteç (M)")
        }
    }

    var shortcut: Character {
        switch self {
        case .select: return "v"
        case .crop: return "c"
        case .ellipse: return "o"
        case .highlight: return "h"
        case .arrow: return "a"
        case .rect: return "r"
        case .text: return "t"
        case .counter: return "n"
        case .blur: return "b"
        case .spotlight: return "s"
        case .magnifier: return "m"
        }
    }
}

/// Görüntü üzerine çizilen tek bir nesne. Tüm koordinatlar görüntü pikselleri
/// cinsindendir ve başlangıç noktası sol üst köşedir.
struct Annotation {
    var kind: Tool
    var start: CGPoint
    var end: CGPoint
    var color: NSColor
    var lineWidth: CGFloat
    var fontSize: CGFloat
    var text: String = ""
    var number: Int = 0

    var rect: CGRect {
        CGRect(
            x: min(start.x, end.x), y: min(start.y, end.y),
            width: abs(end.x - start.x), height: abs(end.y - start.y)
        )
    }

    /// Nesnenin kapladığı alan (seçim çerçevesi için).
    var bounds: CGRect {
        switch kind {
        case .text:
            let size = (text as NSString).size(withAttributes: AnnotationRenderer.textAttributes(fontSize: fontSize, color: color))
            return CGRect(origin: start, size: size)
        case .counter:
            let r = fontSize * 0.75
            return CGRect(x: start.x - r, y: start.y - r, width: r * 2, height: r * 2)
        case .arrow:
            return rect.insetBy(dx: -lineWidth * 2, dy: -lineWidth * 2)
        case .highlight:
            return rect.insetBy(dx: -highlightWidth / 2, dy: -highlightWidth / 2)
        case .magnifier:
            let r = magnifierRadius + lineWidth
            return CGRect(x: start.x - r, y: start.y - r, width: r * 2, height: r * 2)
        default:
            return rect.insetBy(dx: -lineWidth / 2, dy: -lineWidth / 2)
        }
    }

    /// Nokta bu nesnenin üzerinde mi? `slop`: piksel cinsinden tolerans.
    func hitTest(_ p: CGPoint, slop: CGFloat) -> Bool {
        switch kind {
        case .arrow:
            return distance(from: p, toSegment: start, end) <= lineWidth / 2 + slop
        case .highlight:
            return distance(from: p, toSegment: start, end) <= highlightWidth / 2 + slop
        case .ellipse:
            // Elips çizgisinin üstü: normalleştirilmiş uzaklık 1'e yakın
            let r = rect
            guard r.width > 0, r.height > 0 else { return false }
            let band = lineWidth / 2 + slop
            func inside(_ dx: CGFloat) -> Bool {
                let a = r.width / 2 + dx, b = r.height / 2 + dx
                guard a > 0, b > 0 else { return false }
                let nx = (p.x - r.midX) / a, ny = (p.y - r.midY) / b
                return nx * nx + ny * ny <= 1
            }
            return inside(band) && !inside(-band)
        case .rect:
            let outer = rect.insetBy(dx: -(lineWidth / 2 + slop), dy: -(lineWidth / 2 + slop))
            let inner = rect.insetBy(dx: lineWidth / 2 + slop, dy: lineWidth / 2 + slop)
            return outer.contains(p) && (inner.isNull || inner.isEmpty || !inner.contains(p))
        case .text, .counter, .blur, .spotlight:
            return bounds.insetBy(dx: -slop, dy: -slop).contains(p)
        case .magnifier:
            return hypot(p.x - start.x, p.y - start.y) <= magnifierRadius + slop
        case .select, .crop:
            return false
        }
    }

    /// Büyüteç dairesinin yarıçapı (merkez `start`, kenar `end`).
    var magnifierRadius: CGFloat { hypot(end.x - start.x, end.y - start.y) }

    /// Büyüteç kaç kat büyütür.
    static let magnification: CGFloat = 2

    /// Fosforlu kalemin genişliği: yazının üstünü kapatacak kadar kalın.
    var highlightWidth: CGFloat { fontSize * 1.1 }

    /// Boyutlandırma tutamaçları (görüntü pikseli). Çizgi türlerinde iki uç, alan türlerinde dört köşe.
    var handles: [CGPoint] {
        switch kind {
        case .arrow, .highlight:
            return [start, end]
        case .rect, .ellipse, .blur, .spotlight:
            let r = rect
            return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                    CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
        case .magnifier:
            // Tek tutamaç: dairenin kenarı (yarıçapı değiştirir)
            return [end]
        default:
            return []
        }
    }

    /// `index` numaralı tutamacı `p`ye taşır.
    mutating func moveHandle(_ index: Int, to p: CGPoint) {
        switch kind {
        case .arrow, .highlight:
            if index == 0 { start = p } else { end = p }
        case .magnifier:
            end = p
        case .rect, .ellipse, .blur, .spotlight:
            let r = rect
            // Karşı köşe sabit kalır
            let corners = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                           CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
            start = corners[3 - index]
            end = p
        default:
            break
        }
    }

    mutating func move(by d: CGVector) {
        start.x += d.dx; start.y += d.dy
        end.x += d.dx; end.y += d.dy
    }

    private func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}

/// Paylaşım için görüntünün arkasına konan gradyanlı zemin.
struct Backdrop: Equatable {
    var name: String
    var top: NSColor
    var bottom: NSColor

    static let presets: [Backdrop] = [
        Backdrop(name: L("Okyanus"), top: NSColor(srgbRed: 0.27, green: 0.53, blue: 0.96, alpha: 1),
                 bottom: NSColor(srgbRed: 0.18, green: 0.85, blue: 0.80, alpha: 1)),
        Backdrop(name: L("Gün batımı"), top: NSColor(srgbRed: 0.98, green: 0.45, blue: 0.40, alpha: 1),
                 bottom: NSColor(srgbRed: 0.99, green: 0.76, blue: 0.38, alpha: 1)),
        Backdrop(name: L("Lavanta"), top: NSColor(srgbRed: 0.55, green: 0.45, blue: 0.95, alpha: 1),
                 bottom: NSColor(srgbRed: 0.93, green: 0.55, blue: 0.85, alpha: 1)),
        Backdrop(name: L("Orman"), top: NSColor(srgbRed: 0.16, green: 0.55, blue: 0.40, alpha: 1),
                 bottom: NSColor(srgbRed: 0.62, green: 0.85, blue: 0.45, alpha: 1)),
        Backdrop(name: L("Gece"), top: NSColor(srgbRed: 0.10, green: 0.12, blue: 0.20, alpha: 1),
                 bottom: NSColor(srgbRed: 0.25, green: 0.22, blue: 0.40, alpha: 1)),
        Backdrop(name: L("Kâğıt"), top: NSColor(srgbRed: 0.95, green: 0.94, blue: 0.92, alpha: 1),
                 bottom: NSColor(srgbRed: 0.86, green: 0.85, blue: 0.83, alpha: 1)),
    ]

    /// Görüntünün etrafındaki boşluk (piksel): kısa kenarın ~%8'i.
    static func padding(for size: CGSize, scale: CGFloat) -> CGFloat {
        (min(size.width, size.height) * 0.08).clamped(24 * scale, 96 * scale).rounded()
    }

    /// Hazır oranlar (genişlik / yükseklik). nil: otomatik (eşit boşluk).
    static let aspects: [(String, CGFloat?)] = [
        (L("Otomatik"), nil), ("1:1", 1), ("4:3", 4.0 / 3), ("16:9", 16.0 / 9), ("9:16", 9.0 / 16),
    ]

    /// Arka planlı çıktının boşlukları (görüntü pikseli): en az otomatik boşluk; oran seçiliyse
    /// kısa kalan yön, çıktı o orana gelene dek genişletilir. Görüntü ortada kalır.
    static func insets(for content: CGSize, scale: CGFloat, aspect: CGFloat?) -> CGSize {
        let pad = padding(for: content, scale: scale)
        var w = content.width + pad * 2, h = content.height + pad * 2
        if let aspect {
            if w / h < aspect { w = h * aspect } else { h = w / aspect }
        }
        return CGSize(width: ((w - content.width) / 2).rounded(), height: ((h - content.height) / 2).rounded())
    }

    static func cornerRadius(for size: CGSize, scale: CGFloat) -> CGFloat {
        (min(size.width, size.height) * 0.02).clamped(6 * scale, 14 * scale)
    }

    /// Zemini ve görüntünün gölgesini çizer. `outer`: tüm alan, `inner`: görüntünün yeri.
    /// Bağlam sol-üst başlangıçlı; `unit` 1 noktanın bu bağlamdaki karşılığı (gölge için).
    func drawBackground(in ctx: CGContext, outer: CGRect, inner: CGRect, radius: CGFloat, unit: CGFloat) {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        if let gradient = CGGradient(colorsSpace: space, colors: [top.cgColor, bottom.cgColor] as CFArray, locations: [0, 1]) {
            ctx.saveGState()
            ctx.clip(to: outer)
            ctx.drawLinearGradient(gradient, start: CGPoint(x: outer.minX, y: outer.minY),
                                   end: CGPoint(x: outer.maxX, y: outer.maxY), options: [])
            ctx.restoreGState()
        }
        // Görüntünün altında yumuşak, aşağı kaymış gölge. Gölge kayması bağlamın ters çevrilmiş
        // koordinatlarını izlemez (cihaz uzayında y yukarı), bu yüzden aşağı için eksi.
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10 * unit), blur: 30 * unit,
                      color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.addPath(CGPath(roundedRect: inner, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fillPath()
        ctx.restoreGState()
    }
}

extension CGFloat {
    func clamped(_ lo: CGFloat, _ hi: CGFloat) -> CGFloat { Swift.min(Swift.max(self, lo), hi) }
}

/// Temel görüntüyü ve çizimleri bir CGContext'e çizer. Hem ekranda gösterim hem de
/// dışa aktarma aynı kodu kullanır; böylece görünen ile kaydedilen birebir aynıdır.
/// Beklenen bağlam: sol üst başlangıçlı (flipped), birimi görüntü pikseli.
final class AnnotationRenderer {
    let base: CGImage
    private let pixelated: CGImage?

    var size: CGSize { CGSize(width: base.width, height: base.height) }

    /// Renk okuma için temel görüntünün sRGB pikselleri (ilk istekte hazırlanır).
    private lazy var pixels: [UInt32]? = {
        let w = base.width, h = base.height
        var data = [UInt32](repeating: 0, count: w * h)
        let ok = data.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            else { return false }
            ctx.draw(base, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? data : nil
    }()

    /// Görüntü pikselindeki rengin onaltılık kodu (#RRGGBB).
    func hexColor(atPixel p: CGPoint) -> String? {
        let x = Int(p.x), y = Int(p.y)
        guard x >= 0, y >= 0, x < base.width, y < base.height, let pixels else { return nil }
        let v = pixels[y * base.width + x]
        return String(format: "#%02X%02X%02X", (v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff)
    }

    init(base: CGImage, pixelScale: CGFloat) {
        self.base = base
        self.pixelated = Self.makePixelated(base, block: 12 * pixelScale)
    }

    private static func makePixelated(_ image: CGImage, block: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        let filter = CIFilter.pixellate()
        filter.inputImage = input.clampedToExtent()
        filter.scale = Float(block)
        filter.center = .zero
        guard let output = filter.outputImage?.cropped(to: input.extent) else { return nil }
        return CIContext().createCGImage(output, from: input.extent)
    }

    /// Flipped bağlamda CGImage'ı ters dönmeden çizer.
    private func drawImage(_ image: CGImage, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    func drawBase(in ctx: CGContext) {
        drawImage(base, in: CGRect(origin: .zero, size: size), ctx: ctx)
    }

    func draw(_ a: Annotation, in ctx: CGContext) {
        switch a.kind {
        case .arrow: drawArrow(a, ctx)
        case .rect: drawRect(a, ctx)
        case .text: drawText(a)
        case .counter: drawCounter(a, ctx)
        case .blur: drawBlur(a, ctx)
        case .ellipse: drawEllipse(a, ctx)
        case .highlight: drawHighlight(a, ctx)
        case .magnifier: drawMagnifier(a, ctx)
        case .spotlight, .select, .crop: break  // spot tek geçişte çizilir (drawSpotlights)
        }
    }

    // MARK: Nesneler

    private func drawArrow(_ a: Annotation, _ ctx: CGContext) {
        let dx = a.end.x - a.start.x
        let dy = a.end.y - a.start.y
        let length = hypot(dx, dy)
        guard length > 1 else { return }
        let ux = dx / length, uy = dy / length
        let head = min(length, max(a.lineWidth * 3.5, 12))
        let wing = head * 0.6
        let back = CGPoint(x: a.end.x - ux * head, y: a.end.y - uy * head)
        let left = CGPoint(x: back.x - uy * wing, y: back.y + ux * wing)
        let right = CGPoint(x: back.x + uy * wing, y: back.y - ux * wing)
        // Çizgi, ok başının içine biraz girsin ki arada boşluk kalmasın.
        let lineEnd = CGPoint(x: back.x + ux * head * 0.3, y: back.y + uy * head * 0.3)

        ctx.saveGState()
        ctx.setStrokeColor(a.color.cgColor)
        ctx.setFillColor(a.color.cgColor)
        ctx.setLineWidth(a.lineWidth)
        ctx.setLineCap(.round)
        ctx.move(to: a.start)
        ctx.addLine(to: lineEnd)
        ctx.strokePath()
        ctx.move(to: a.end)
        ctx.addLine(to: left)
        ctx.addLine(to: right)
        ctx.closePath()
        ctx.fillPath()
        ctx.restoreGState()
    }

    /// Spotlar: tüm spot alanları dışında kalan yer tek katmanda karartılır (birden çok spot
    /// birbirini karartmasın diye tek geçiş). Temel görüntüden hemen sonra çağrılır.
    func drawSpotlights(_ annotations: [Annotation], in ctx: CGContext, area: CGRect) {
        let spots = annotations.filter { $0.kind == .spotlight && $0.rect.width > 1 && $0.rect.height > 1 }
        guard !spots.isEmpty else { return }
        ctx.saveGState()
        ctx.addRect(area)
        for s in spots {
            let radius = min(s.lineWidth * 2, s.rect.width / 2, s.rect.height / 2)
            ctx.addPath(CGPath(roundedRect: s.rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        }
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
    }

    /// Büyüteç: altındaki görüntünün 2 kat büyütülmüş hâli, beyaz kenarlı ve gölgeli bir dairede.
    private func drawMagnifier(_ a: Annotation, _ ctx: CGContext) {
        let r = a.magnifierRadius
        guard r > 2 else { return }
        let circle = CGRect(x: a.start.x - r, y: a.start.y - r, width: r * 2, height: r * 2)
        let m = Annotation.magnification
        // Gölge
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -r * 0.04), blur: r * 0.15,
                      color: NSColor.black.withAlphaComponent(0.45).cgColor)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillEllipse(in: circle)
        ctx.restoreGState()
        // Büyütülmüş içerik (merkez sabit)
        ctx.saveGState()
        ctx.addEllipse(in: circle)
        ctx.clip()
        ctx.translateBy(x: a.start.x, y: a.start.y)
        ctx.scaleBy(x: m, y: m)
        ctx.translateBy(x: -a.start.x, y: -a.start.y)
        ctx.interpolationQuality = .high
        drawBase(in: ctx)
        ctx.restoreGState()
        // Kenar: seçili renk, içte ince beyaz
        ctx.saveGState()
        ctx.setStrokeColor(a.color.cgColor)
        ctx.setLineWidth(a.lineWidth)
        ctx.strokeEllipse(in: circle)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.8).cgColor)
        ctx.setLineWidth(max(1, a.lineWidth * 0.25))
        ctx.strokeEllipse(in: circle.insetBy(dx: a.lineWidth / 2, dy: a.lineWidth / 2))
        ctx.restoreGState()
    }

    private func drawEllipse(_ a: Annotation, _ ctx: CGContext) {
        let r = a.rect
        guard r.width > 0, r.height > 0 else { return }
        ctx.saveGState()
        ctx.setStrokeColor(a.color.cgColor)
        ctx.setLineWidth(a.lineWidth)
        ctx.strokeEllipse(in: r)
        ctx.restoreGState()
    }

    /// Fosforlu kalem: yarı saydam, "çarpma" karışımlı kalın çizgi; altındaki yazı okunur kalır.
    private func drawHighlight(_ a: Annotation, _ ctx: CGContext) {
        guard hypot(a.end.x - a.start.x, a.end.y - a.start.y) > 0.5 else { return }
        ctx.saveGState()
        ctx.setBlendMode(.multiply)
        ctx.setStrokeColor(a.color.withAlphaComponent(0.45).cgColor)
        ctx.setLineWidth(a.highlightWidth)
        ctx.setLineCap(.butt)
        ctx.move(to: a.start)
        ctx.addLine(to: a.end)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawRect(_ a: Annotation, _ ctx: CGContext) {
        let r = a.rect
        guard r.width > 0, r.height > 0 else { return }
        ctx.saveGState()
        ctx.setStrokeColor(a.color.cgColor)
        ctx.setLineWidth(a.lineWidth)
        ctx.setLineJoin(.round)
        let radius = min(a.lineWidth, r.width / 2, r.height / 2)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.strokePath()
        ctx.restoreGState()
    }

    static func textAttributes(fontSize: CGFloat, color: NSColor) -> [NSAttributedString.Key: Any] {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = .zero
        return [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .bold),
            .foregroundColor: color,
            .shadow: shadow,
        ]
    }

    private func drawText(_ a: Annotation) {
        guard !a.text.isEmpty else { return }
        (a.text as NSString).draw(
            at: a.start,
            withAttributes: Self.textAttributes(fontSize: a.fontSize, color: a.color)
        )
    }

    private func drawCounter(_ a: Annotation, _ ctx: CGContext) {
        let radius = a.fontSize * 0.75
        let circle = CGRect(x: a.start.x - radius, y: a.start.y - radius, width: radius * 2, height: radius * 2)
        ctx.saveGState()
        ctx.setFillColor(a.color.cgColor)
        ctx.fillEllipse(in: circle)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(radius * 0.12)
        ctx.strokeEllipse(in: circle.insetBy(dx: radius * 0.06, dy: radius * 0.06))
        ctx.restoreGState()

        let label = "\(a.number)" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: radius * 1.1, weight: .bold),
            .foregroundColor: NSColor.white,
        ]
        let size = label.size(withAttributes: attrs)
        label.draw(at: CGPoint(x: a.start.x - size.width / 2, y: a.start.y - size.height / 2), withAttributes: attrs)
    }

    /// Gizleme. `number == 1` ise düz kapak (otomatik hassas bilgi gizleme): pikselleştirilmiş
    /// yazı özel araçlarla kısmen geri çözülebildiği için hassas veriler tamamen örtülür.
    private func drawBlur(_ a: Annotation, _ ctx: CGContext) {
        if a.number == 1 {
            let r = a.rect
            guard r.width > 0, r.height > 0 else { return }
            ctx.saveGState()
            ctx.setFillColor(NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1).cgColor)
            let radius = min(r.height * 0.2, 8)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.fillPath()
            ctx.restoreGState()
            return
        }
        guard let pixelated, a.rect.width > 0, a.rect.height > 0 else { return }
        ctx.saveGState()
        ctx.clip(to: a.rect)
        drawImage(pixelated, in: CGRect(origin: .zero, size: size), ctx: ctx)
        ctx.restoreGState()
    }

    // MARK: Dışa aktarma

    /// Temel görüntü + çizimleri (ve varsa arka planı) tam çözünürlükte tek görüntüye birleştirir.
    /// - Parameter crop: Görüntü pikseli cinsinden kırpma alanı (nil: tamamı). Kırpma yıkıcı
    ///   değildir: çizimler tam görüntü koordinatlarında kalır, yalnızca çıktı sınırlanır.
    func render(_ annotations: [Annotation], backdrop: Backdrop? = nil, pixelScale: CGFloat = 2,
                crop: CGRect? = nil, aspect: CGFloat? = nil) -> CGImage? {
        let visible = (crop ?? CGRect(origin: .zero, size: size)).integral
            .intersection(CGRect(origin: .zero, size: size))
        guard visible.width >= 1, visible.height >= 1 else { return nil }
        let content = visible.size
        let insets = backdrop == nil ? .zero : Backdrop.insets(for: content, scale: pixelScale, aspect: aspect)
        let width = Int(content.width + insets.width * 2), height = Int(content.height + insets.height * 2)
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let space = base.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: bitmapInfo)
                ?? CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                             bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: bitmapInfo)
        else { return nil }

        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let inner = CGRect(x: insets.width, y: insets.height, width: content.width, height: content.height)
        if let backdrop {
            let radius = Backdrop.cornerRadius(for: content, scale: pixelScale)
            backdrop.drawBackground(in: ctx, outer: CGRect(x: 0, y: 0, width: width, height: height),
                                    inner: inner, radius: radius, unit: pixelScale)
            ctx.addPath(CGPath(roundedRect: inner, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.clip()
        } else {
            ctx.clip(to: inner)
        }
        ctx.translateBy(x: insets.width - visible.minX, y: insets.height - visible.minY)
        drawBase(in: ctx)
        drawSpotlights(annotations, in: ctx, area: visible)
        for a in annotations { draw(a, in: ctx) }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }
}
