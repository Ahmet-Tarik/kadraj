// Kadraj uygulama simgesini çizer ve Resources/AppIcon.icns üretir.
// Kullanım: swift scripts/make-icon.swift   (proje kökünden)
import AppKit

let sizes: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]

/// 1024 tabanlı çizim; küçük boyutlarda çizgiler okunur kalsın diye kalınlaşır.
func drawIcon(size: Int) -> CGImage {
    let s = CGFloat(size)
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let u = s / 1024

    // macOS simge ızgarası: 824 pt'lik gövde, 100 pt kenar boşluğu, sürekli köşe
    let body = CGRect(x: 100 * u, y: 100 * u, width: 824 * u, height: 824 * u)
    let radius = 185 * u
    let shape = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Gölge
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * u), blur: 24 * u,
                  color: NSColor.black.withAlphaComponent(0.3).cgColor)
    ctx.addPath(shape)
    ctx.setFillColor(NSColor.black.cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Gövde: koyu laciverten maviye
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: cs, colors: [
        NSColor(srgbRed: 0.10, green: 0.13, blue: 0.30, alpha: 1).cgColor,
        NSColor(srgbRed: 0.16, green: 0.36, blue: 0.86, alpha: 1).cgColor,
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: body.minX, y: body.minY),
                           end: CGPoint(x: body.maxX, y: body.maxY), options: [])
    // Üstten gelen hafif ışık
    let shine = CGGradient(colorsSpace: cs, colors: [
        NSColor.white.withAlphaComponent(0.18).cgColor, NSColor.white.withAlphaComponent(0).cgColor,
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(shine, start: CGPoint(x: body.midX, y: body.maxY),
                           end: CGPoint(x: body.midX, y: body.midY), options: [])
    ctx.restoreGState()

    // Vizör köşeleri (beyaz "L"ler)
    let inset = 230 * u
    let frame = body.insetBy(dx: inset - 100 * u, dy: inset - 100 * u)
    let len = 150 * u
    let width = max(1.5, 52 * u * (size <= 32 ? 1.5 : 1))
    ctx.setStrokeColor(NSColor.white.cgColor)
    ctx.setLineWidth(width)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    let corners: [(CGPoint, CGFloat, CGFloat)] = [
        (CGPoint(x: frame.minX, y: frame.minY), 1, 1), (CGPoint(x: frame.maxX, y: frame.minY), -1, 1),
        (CGPoint(x: frame.minX, y: frame.maxY), 1, -1), (CGPoint(x: frame.maxX, y: frame.maxY), -1, -1),
    ]
    for (c, dx, dy) in corners {
        ctx.move(to: CGPoint(x: c.x + dx * len, y: c.y))
        ctx.addLine(to: c)
        ctx.addLine(to: CGPoint(x: c.x, y: c.y + dy * len))
    }
    ctx.strokePath()

    // Ortada küçük deklanşör noktası (sıcak vurgu)
    let dot = 64 * u * (size <= 32 ? 1.4 : 1)
    ctx.setFillColor(NSColor(srgbRed: 1.0, green: 0.62, blue: 0.25, alpha: 1).cgColor)
    ctx.fillEllipse(in: CGRect(x: body.midX - dot, y: body.midY - dot, width: dot * 2, height: dot * 2))

    return ctx.makeImage()!
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconset = root.appendingPathComponent("build/AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for (name, px) in sizes {
    let url = iconset.appendingPathComponent("\(name).png")
    let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, drawIcon(size: px), nil)
    CGImageDestinationFinalize(dest)
}
let out = root.appendingPathComponent("Resources/AppIcon.icns")
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", out.path]
try p.run()
p.waitUntilExit()
print(p.terminationStatus == 0 ? "Hazır: \(out.path)" : "iconutil başarısız")
