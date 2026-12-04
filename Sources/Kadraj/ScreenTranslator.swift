import AppKit
import NaturalLanguage
import SwiftUI
import Translation
import Vision

/// Ekrandaki yazıyı cihaz üzerinde çevirir (Vision ile okur, Apple Translation ile çevirir).
///
/// Sonuç, çevrilen yazının özgün yerine — aynı zemin ve yazı rengiyle — yazıldığı bir görüntüdür;
/// metnin tamamı ayrıca döner (panoya kopyalanmak için). İnternete hiçbir şey gönderilmez.
enum ScreenTranslator {
    struct Outcome {
        var image: CGImage
        var text: String
        var source: Locale.Language
        var target: Locale.Language
    }

    enum Failure: LocalizedError {
        case noText
        case sameLanguage(String)
        case unsupported(String, String)
        case needsNewerMacOS

        var errorDescription: String? {
            switch self {
            case .noText: return L("Çevrilecek yazı bulunamadı")
            case .sameLanguage(let name): return L("Yazı zaten {0}", name)
            case .unsupported(let a, let b): return L("{0} → {1} çevirisi desteklenmiyor", a, b)
            case .needsNewerMacOS: return L("Çeviri için macOS 15 ya da daha yenisi gerekir")
            }
        }
    }

    /// Bir paragraf ya da tek satırlık etiket. Görüntü pikseli, sol-üst başlangıçlı.
    struct Block {
        var rect: CGRect
        var lineHeight: CGFloat
        var text: String
        /// Özgün satır sayısı (paragrafın satır aralığını korumak için).
        var lineCount: Int = 1
    }

    /// Çeviri dili: Ayarlar'da seçilen, yoksa uygulama dili.
    static var target: Language { Preferences.translationTarget ?? Localization.current }

    static func languageName(_ language: Locale.Language) -> String {
        let code = language.minimalIdentifier
        return Locale(identifier: Localization.current.rawValue).localizedString(forIdentifier: code) ?? code
    }

    static func translate(_ image: CGImage) async throws -> Outcome {
        let blocks = await recognizeBlocks(image)
        guard !blocks.isEmpty else { throw Failure.noText }

        let target = Locale.Language(identifier: Self.target.rawValue)
        let source = detectLanguage(blocks.map(\.text).joined(separator: "\n"))
        Log.write("çeviri: \(blocks.count) blok, kaynak=\(source.minimalIdentifier), hedef=\(target.minimalIdentifier)")
        if source.languageCode == target.languageCode {
            throw Failure.sameLanguage(languageName(target))
        }
        guard #available(macOS 15, *) else { throw Failure.needsNewerMacOS }
        let translated = try await TranslationEngine.translate(blocks.map(\.text), from: source, to: target)
        let rendered = render(image, blocks: blocks, texts: translated, rightToLeft: Self.target.isRightToLeft)
        return Outcome(image: rendered, text: translated.joined(separator: "\n"), source: source, target: target)
    }

    // MARK: Okuma

    static func detectLanguage(_ text: String) -> Locale.Language {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return Locale.Language(identifier: recognizer.dominantLanguage?.rawValue ?? "en")
    }

    /// Yazıyı satır satır okur, aynı paragrafın satırlarını birleştirir.
    static func recognizeBlocks(_ image: CGImage) async -> [Block] {
        await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])

            let w = CGFloat(image.width), h = CGFloat(image.height)
            let lines: [(CGRect, String)] = (request.results ?? []).compactMap { obs in
                guard let s = obs.topCandidates(1).first?.string,
                      s.contains(where: \.isLetter) else { return nil }
                let b = obs.boundingBox
                return (CGRect(x: b.minX * w, y: (1 - b.maxY) * h, width: b.width * w, height: b.height * h), s)
            }.sorted { $0.0.minY < $1.0.minY }
            return group(lines)
        }.value
    }

    /// Paragraf birleştirme. Yalnızca gerçekten "satır kaydırması" gibi görünenler birleşir:
    /// benzer yükseklik, küçük satır aralığı, aynı sol kenar ve önceki satır neredeyse dolu.
    /// Kısa etiketler (menü öğeleri, düğmeler) ayrı kalır: birleşirlerse anlamları bozulur.
    static func group(_ lines: [(CGRect, String)]) -> [Block] {
        struct Building { var rect: CGRect; var last: CGRect; var lineHeight: CGFloat; var parts: [String] }
        var blocks: [Building] = []
        for (rect, text) in lines {
            let lh = rect.height
            // Madde işaretiyle başlayan satır yeni bir öğedir, öncekinin devamı değil.
            let startsItem = text.range(of: #"^\s*([•·▪◦‣\-–—*]|\d{1,3}[.)])\s"#, options: .regularExpression) != nil
            if !startsItem, let i = blocks.lastIndex(where: { b in
                let ratio = lh / b.lineHeight
                let gap = rect.minY - b.last.maxY
                let maxWidth = max(b.rect.width, rect.width)
                return (0.75...1.33).contains(ratio)
                    && gap > -0.3 * lh && gap < 0.9 * lh
                    && abs(rect.minX - b.rect.minX) < 1.2 * lh
                    && b.last.width >= 0.72 * maxWidth
                    && maxWidth >= 20 * lh   // yalnızca gerçekten uzun satırlar paragraf sayılır
            }) {
                blocks[i].rect = blocks[i].rect.union(rect)
                blocks[i].last = rect
                blocks[i].parts.append(text)
            } else {
                blocks.append(Building(rect: rect, last: rect, lineHeight: lh, parts: [text]))
            }
        }
        return blocks.map { b in
            var text = ""
            for part in b.parts {
                if text.hasSuffix("-") {
                    text.removeLast()
                } else if !text.isEmpty, let last = text.last, let first = part.first,
                          !(isCJK(last) && isCJK(first)) {
                    text += " "
                }
                text += part
            }
            return Block(rect: b.rect, lineHeight: b.lineHeight, text: text, lineCount: b.parts.count)
        }
    }

    private static func isCJK(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x3040...0x30FF).contains(v) || (0x4E00...0x9FFF).contains(v) || (0xAC00...0xD7AF).contains(v)
    }

    // MARK: Çizim

    /// Her bloğun üstünü kendi zemin rengiyle kapatıp çeviriyi aynı yere, sığacak boyutta yazar.
    static func render(_ image: CGImage, blocks: [Block], texts: [String], rightToLeft: Bool) -> CGImage {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return image }
        // Renk örnekleri yazı çizilmeden önceki görüntüden alınır.
        let pixels = Data(bytes: data, count: w * h * 4)

        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        defer { NSGraphicsContext.restoreGraphicsState() }

        // Her blok için zemin, yazı rengi ve kalınlık; kalınlık görüntünün geneline göre değerlendirilir.
        let palette = blocks.map { colors(around: $0.rect, in: pixels, width: w, height: h) }
        let strokes = zip(blocks, palette).map { block, colors in
            strokeRatio(block.rect, lineHeight: block.lineHeight, background: colors.0, in: pixels, width: w, height: h)
        }
        let medianStroke = strokes.filter { $0 > 0 }.sorted().dropFirst(0).middle ?? 0
        let boldLimit = blocks.count >= 3 ? max(0.15, medianStroke * 1.15) : 0.16
        // Satır yükseklikleri benzer (±%15) bloklar aynı yazı boyutunu kullanır: Vision'ın ölçümündeki
        // küçük farklar aynı listede farklı boyutlar doğurmasın.
        let heights = blocks.map(\.lineHeight)
        let sharedHeight = heights.map { h0 in
            heights.filter { abs($0 - h0) <= h0 * 0.15 }.sorted().middle ?? h0
        }

        for (index, (block, text)) in zip(blocks, texts).enumerated() {
            let (background, foreground) = palette[index]
            // Kalınlık yalnızca tek satırlık bloklarda (başlık, düğme, etiket) aranır: koyu zeminde açık
            // renkli düz paragraf yazısı da kalın görünebiliyor, paragraflar ise nadiren kalındır.
            let bold = block.lineCount == 1 && strokes[index] >= boldLimit
            // Paragrafta özgün satır aralığı (bir satırın tepesinden sonrakinin tepesine).
            let pitch: CGFloat? = block.lineCount > 1
                ? (block.rect.height - block.lineHeight) / CGFloat(block.lineCount - 1) : nil
            let lineHeight = sharedHeight[index]
            let baseSize = lineHeight * 0.92
            let font = { (size: CGFloat) in NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular) }
            let pad = max(2, block.lineHeight * 0.12)
            var box = block.rect.insetBy(dx: -pad, dy: -pad * 0.6)
            let singleLine = block.rect.height < block.lineHeight * 1.5
            if singleLine {
                // Tek satırlık etiket (menü öğesi, düğme) tek satırda kalır: çeviri uzunsa kutu yazı
                // yönünde, yanı boş (aynı zemin) olduğu sürece uzar; yetmezse yazı küçülür.
                let natural = NSAttributedString(string: text, attributes: [.font: font(baseSize)]).size().width + pad * 2
                let free = freeSpace(beside: box, toLeft: rightToLeft, background: background,
                                     in: pixels, width: w, height: h, limit: max(0, natural - box.width))
                let grow = min(max(0, natural - box.width), free)
                if rightToLeft {
                    box.origin.x = max(0, box.minX - grow)
                    box.size.width = block.rect.maxX + pad - box.minX
                } else {
                    box.size.width = min(box.width + grow, CGFloat(w) - box.minX)
                }
            }
            background.setFill()
            NSBezierPath(roundedRect: box, xRadius: pad, yRadius: pad).fill()

            let style = NSMutableParagraphStyle()
            style.alignment = rightToLeft ? .right : .natural
            style.baseWritingDirection = rightToLeft ? .rightToLeft : .natural
            style.lineBreakMode = singleLine ? .byTruncatingTail : .byWordWrapping
            var size = baseSize
            var attributed = NSAttributedString()
            var bounds = CGRect.zero
            // Yazı tipi kutuya sığana kadar küçülür (özgün boyutun %45'ine kadar).
            while true {
                if let pitch {
                    // Yazı küçülürse satır aralığı da aynı oranda küçülür.
                    let scaled = max(size * 1.1, pitch * size / baseSize)
                    style.minimumLineHeight = scaled
                    style.maximumLineHeight = scaled
                }
                attributed = NSAttributedString(string: text, attributes: [
                    .font: font(size),
                    .foregroundColor: foreground,
                    .paragraphStyle: style,
                ])
                if singleLine {
                    let one = attributed.size()
                    bounds = CGRect(origin: .zero, size: CGSize(width: min(one.width, box.width), height: one.height))
                    if one.width <= box.width - pad || size <= block.lineHeight * 0.55 { break }
                } else {
                    bounds = attributed.boundingRect(with: CGSize(width: box.width, height: .greatestFiniteMagnitude),
                                                     options: [.usesLineFragmentOrigin, .usesFontLeading])
                    if bounds.height <= box.height + 1 || size <= block.lineHeight * 0.45 { break }
                }
                size *= 0.92
            }
            let drawHeight = min(bounds.height, box.height + block.lineHeight)
            let inset = singleLine ? pad : 0
            let origin = CGPoint(x: box.minX + inset, y: box.midY - drawHeight / 2)
            attributed.draw(with: CGRect(origin: origin, size: CGSize(width: box.width - inset * 2, height: drawHeight)),
                            options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
        }
        return ctx.makeImage() ?? image
    }

    /// Bloğun zemini (çevresindeki piksellerin ortancası) ve yazı rengi (zeminden en
    /// belirgin şekilde ayrılan iç piksellerin ortalaması).
    /// Kutunun yanında (yazı yönünde) zeminle aynı renkte kalan boş genişlik: başka bir yazıya ya da
    /// renk sınırına (kenar çubuğu, düğme kenarı) gelince durur. Kutunun üst, orta ve alt hizası taranır.
    static func freeSpace(beside box: CGRect, toLeft: Bool, background bg: NSColor, in pixels: Data,
                          width: Int, height: Int, limit: CGFloat) -> CGFloat {
        guard limit > 0, let c = bg.usingColorSpace(.sRGB) else { return 0 }
        let br = Double(c.redComponent * 255), bgc = Double(c.greenComponent * 255), bb = Double(c.blueComponent * 255)
        let rows = [box.minY + 1, box.midY, box.maxY - 1].map { min(max(0, Int($0)), height - 1) }
        let start = toLeft ? Int(box.minX) - 1 : Int(box.maxX) + 1
        let step = toLeft ? -1 : 1
        var free = 0
        while CGFloat(free) < limit {
            let x = start + step * free
            guard x >= 0, x < width else { break }
            let clear = rows.allSatisfy { y in
                let i = (y * width + x) * 4
                return abs(Double(pixels[i]) - br) + abs(Double(pixels[i + 1]) - bgc) + abs(Double(pixels[i + 2]) - bb) < 60
            }
            guard clear else { break }
            free += 1
        }
        // Yandaki içeriğe yapışmasın diye küçük bir boşluk bırakılır.
        return CGFloat(max(0, free - 6))
    }

    /// Yazının kalınlığı: yatay tarama çizgilerindeki mürekkep koşularının ortanca uzunluğu / satır
    /// yüksekliği. Düz yazıda ~0,07–0,08, yarı kalın ve kalında ~0,10 ve üstü.
    static func strokeRatio(_ rect: CGRect, lineHeight: CGFloat, background bg: NSColor,
                            in pixels: Data, width: Int, height: Int) -> CGFloat {
        guard let c = bg.usingColorSpace(.sRGB) else { return 0 }
        let br = Double(c.redComponent * 255), bgc = Double(c.greenComponent * 255), bb = Double(c.blueComponent * 255)
        var runs: [Int] = []
        let r = rect.integral
        // Yalnızca ilk satırın orta bandı (x yüksekliği içinde) taranır.
        let top = Int(r.minY + lineHeight * 0.4), bottom = Int(r.minY + lineHeight * 0.65)
        for y in stride(from: max(0, top), to: min(height, bottom), by: 2) {
            var run = 0
            for x in max(0, Int(r.minX))..<min(width, Int(r.maxX)) {
                let i = (y * width + x) * 4
                let d = abs(Double(pixels[i]) - br) + abs(Double(pixels[i + 1]) - bgc) + abs(Double(pixels[i + 2]) - bb)
                if d > 200 { run += 1 } else { if run > 0 { runs.append(run) }; run = 0 }
            }
        }
        guard runs.count >= 6 else { return 0 }
        return CGFloat(runs.sorted()[runs.count / 2]) / lineHeight
    }

    private static func colors(around rect: CGRect, in pixels: Data, width: Int, height: Int) -> (NSColor, NSColor) {
        func pixel(_ x: Int, _ y: Int) -> (Double, Double, Double)? {
            guard x >= 0, y >= 0, x < width, y < height else { return nil }
            let i = (y * width + x) * 4
            return (Double(pixels[i]), Double(pixels[i + 1]), Double(pixels[i + 2]))
        }
        let ring = rect.insetBy(dx: -3, dy: -3).integral
        var border: [(Double, Double, Double)] = []
        let stepX = max(1, Int(ring.width) / 60), stepY = max(1, Int(ring.height) / 20)
        for x in stride(from: Int(ring.minX), through: Int(ring.maxX), by: stepX) {
            if let p = pixel(x, Int(ring.minY)) { border.append(p) }
            if let p = pixel(x, Int(ring.maxY)) { border.append(p) }
        }
        for y in stride(from: Int(ring.minY), through: Int(ring.maxY), by: stepY) {
            if let p = pixel(Int(ring.minX), y) { border.append(p) }
            if let p = pixel(Int(ring.maxX), y) { border.append(p) }
        }
        func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
        let bg = border.isEmpty ? (255.0, 255.0, 255.0)
            : (median(border.map(\.0)), median(border.map(\.1)), median(border.map(\.2)))

        var ink: [(Double, Double, Double, Double)] = []
        let inner = rect.integral
        let sx = max(1, Int(inner.width) / 120), sy = max(1, Int(inner.height) / 24)
        for y in stride(from: Int(inner.minY), to: Int(inner.maxY), by: sy) {
            for x in stride(from: Int(inner.minX), to: Int(inner.maxX), by: sx) {
                guard let p = pixel(x, y) else { continue }
                let d = abs(p.0 - bg.0) + abs(p.1 - bg.1) + abs(p.2 - bg.2)
                if d > 90 { ink.append((p.0, p.1, p.2, d)) }
            }
        }
        let background = NSColor(srgbRed: bg.0 / 255, green: bg.1 / 255, blue: bg.2 / 255, alpha: 1)
        let foreground: NSColor
        if ink.count >= 4 {
            // En belirgin yarısı: kenar yumuşatma pikselleri rengi soldurmasın.
            let strong = ink.sorted { $0.3 > $1.3 }.prefix(max(2, ink.count / 2))
            let n = Double(strong.count)
            foreground = NSColor(srgbRed: strong.map(\.0).reduce(0, +) / n / 255,
                                 green: strong.map(\.1).reduce(0, +) / n / 255,
                                 blue: strong.map(\.2).reduce(0, +) / n / 255, alpha: 1)
        } else {
            let luminance = 0.2126 * bg.0 + 0.7152 * bg.1 + 0.0722 * bg.2
            foreground = luminance > 140 ? .black : .white
        }
        return (background, foreground)
    }
}

// MARK: - Çeviri motoru

/// Ana iş parçacığında çalışır: arka plandan çağrıldığında çeviri servisi yüklü dil paketini
/// görmeyip "yüklü değil" diyebiliyor.
@available(macOS 15, *)
@MainActor
private enum TranslationEngine {
    static func translate(_ texts: [String], from source: Locale.Language, to target: Locale.Language) async throws -> [String] {
        let status = await LanguageAvailability().status(from: source, to: target)
        Log.write("çeviri dili durumu: \(status)")
        if status == .unsupported {
            throw ScreenTranslator.Failure.unsupported(ScreenTranslator.languageName(source),
                                                       ScreenTranslator.languageName(target))
        }
        if #available(macOS 26, *) {
            // Önce pencere açmadan, yüklü dil paketiyle dene. (Durum bazen paket yüklüyken de
            // "supported" döner; asıl sınama çevirinin kendisidir.)
            do {
                let session = TranslationSession(installedSource: source, target: target)
                return try await run(session, texts)
            } catch {
                Log.write("yüklü paketle çevrilemedi (\(error)); indirme penceresi açılıyor")
            }
        }
        // Dil paketi indirilmeli: sistemin indirme penceresi bir pencereye bağlı gösterilir.
        if ProcessInfo.processInfo.arguments.contains("--no-download") { throw CancellationError() }
        return try await DownloadWindow.translate(texts, from: source, to: target)
    }

    static func run(_ session: TranslationSession, _ texts: [String]) async throws -> [String] {
        let requests = texts.enumerated().map { TranslationSession.Request(sourceText: $1, clientIdentifier: "\($0)") }
        let responses = try await session.translations(from: requests)
        var out = texts
        for response in responses {
            if let id = response.clientIdentifier.flatMap(Int.init), out.indices.contains(id) {
                out[id] = response.targetText
            }
        }
        return out
    }
}

/// Dil paketi gerektiğinde açılan küçük pencere. SwiftUI'nin `translationTask`'ı sistemin
/// indirme onayını bu pencerede gösterir; indirme bitince çeviri yapılır ve pencere kapanır.
@available(macOS 15, *)
private enum DownloadWindow {
    private static var window: NSWindow?

    @MainActor
    static func translate(_ texts: [String], from source: Locale.Language, to target: Locale.Language) async throws -> [String] {
        try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            let finish: (Result<[String], Error>) -> Void = { result in
                DispatchQueue.main.async {
                    guard !resumed else { return }
                    resumed = true
                    window?.close()
                    window = nil
                    NSApp.setActivationPolicy(.accessory)
                    continuation.resume(with: result)
                }
            }
            let view = DownloadView(configuration: .init(source: source, target: target), texts: texts, finish: finish)
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 120),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = L("Çeviri")
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: view)
            w.center()
            w.level = .floating
            window = w
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
                finish(.failure(CancellationError()))
            }
            // Menü çubuğu uygulaması sistem onay penceresini öne getiremeyebilir: pencere açıkken
            // Kadraj geçici olarak normal uygulama olur.
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
            w.makeKeyAndOrderFront(nil)
        }
    }

    private struct DownloadView: View {
        let configuration: TranslationSession.Configuration
        let texts: [String]
        let finish: (Result<[String], Error>) -> Void

        var body: some View {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(L("Çeviri dili hazırlanıyor…")).font(.headline)
                }
                Text(L("macOS bu dili ilk kez kullanırken onay ya da indirme isteyebilir."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .translationTask(configuration) { session in
                do {
                    try await session.prepareTranslation()
                    finish(.success(try await TranslationEngine.run(session, texts)))
                } catch {
                    finish(.failure(error))
                }
            }
        }
    }
}

private extension Array where Element == CGFloat {
    /// Sıralı dizinin ortadaki öğesi (ortanca).
    var middle: CGFloat? { isEmpty ? nil : self[count / 2] }
}
private extension ArraySlice where Element == CGFloat {
    var middle: CGFloat? { isEmpty ? nil : self[startIndex + count / 2] }
}
