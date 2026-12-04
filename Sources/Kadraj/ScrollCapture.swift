import AppKit
import ApplicationServices
import Carbon
import ScreenCaptureKit

/// Kaydırmalı yakalama oturumu: seçilen alanın etrafına çerçeve çizer, alanı sürekli
/// yakalar ve kareleri `ScrollStitcher` ile birleştirir.
///
/// Otomatik modda (Erişilebilirlik izni varsa) Kadraj alanı kendisi aşağı kaydırır ve
/// sayfanın sonuna gelince durur. İzin yoksa kullanıcı elle kaydırır.
/// Bitti'ye (ya da kısayola yeniden) basınca uzun görüntüyü döndürür.
final class ScrollCaptureSession {
    private let screen: NSScreen
    private let autoScroll: Bool
    /// Ekranın sol-alt köşesine göre, nokta cinsinden alan.
    private let rect: CGRect
    private let completion: (CGImage?) -> Void

    private var border: NSPanel?
    private var controls: NSPanel?
    private var statusLabel: NSTextField?
    private var task: Task<Void, Never>?
    private var commit = false
    private var ended = false
    private var escapeHotKey: UInt32?

    /// Çok uzun görüntülerde belleği korumak için üst sınır (piksel).
    private static let maxHeight = 40_000

    /// - Parameter autoScroll: nil ise Erişilebilirlik iznine göre seçilir.
    init(screen: NSScreen, rect: CGRect, autoScroll: Bool? = nil, completion: @escaping (CGImage?) -> Void) {
        self.screen = screen
        self.rect = rect
        self.autoScroll = autoScroll ?? Self.canAutoScroll(prompt: true)
        self.completion = completion
    }

    /// Kaydırma olayı gönderebilmek için Erişilebilirlik izni gerekir.
    static func canAutoScroll(prompt: Bool) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    func start() {
        Log.write("kaydırmalı başladı: mod=\(autoScroll ? "otomatik" : "elle"), alan=\(rect), ekran=\(screen.frame), ölçek=\(screen.backingScaleFactor)")
        showBorder()
        showControls()
        // Odak başka uygulamada olduğu için Esc'i oturum boyunca geçici kısayol olarak yakala.
        escapeHotKey = HotKeyCenter.shared.registerTemporary(keyCode: kVK_Escape, modifiers: 0) { [weak self] in
            Log.write("Esc: kullanıcı durdurdu")
            self?.finish()
        }
        Task { @MainActor in
            do {
                try await self.beginCapturing()
            } catch {
                Toast.show(title: L("Kaydırmalı yakalama başlatılamadı"), subtitle: error.localizedDescription)
                self.end(nil)
            }
        }
    }

    /// Birleştirilmiş görüntüyle bitirir.
    func finish() { stop(commit: true) }

    /// Görüntü üretmeden iptal eder.
    func cancel() { stop(commit: false) }

    private func stop(commit: Bool) {
        self.commit = commit
        if let task {
            task.cancel()
        } else {
            end(nil)
        }
    }

    // MARK: Yakalama döngüsü

    private func beginCapturing() async throws {
        guard !ended else { return }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let id = ScreenCapture.displayID(of: screen),
              let display = content.displays.first(where: { $0.displayID == id }) else {
            throw CaptureError.displayNotFound
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let filter = SCContentFilter(
            display: display,
            excludingWindows: content.windows.filter { $0.owningApplication?.processID == ownPID }
        )
        let scale = screen.backingScaleFactor
        let config = SCStreamConfiguration()
        // sourceRect ekranın sol-üst köşesinden ölçülür.
        config.sourceRect = CGRect(x: rect.minX, y: screen.frame.height - rect.maxY,
                                   width: rect.width, height: rect.height)
        config.width = Int((rect.width * scale).rounded())
        config.height = Int((rect.height * scale).rounded())
        config.showsCursor = false
        config.captureResolution = .best

        guard !ended else { return }

        let ignoreColumns = Int(20 * scale)
        let auto = autoScroll
        let areaHeight = rect.height
        let scroller = auto ? AutoScroller(center: scrollPoint) : nil
        let onUpdate: @MainActor @Sendable (Int, Bool) -> Void = { [weak self] height, lost in
            self?.updateStatus(height: height, scale: scale, lost: lost)
        }
        // finishedByItself: otomatik kaydırma sayfa sonuna ulaştı ya da sınır aşıldı.
        let onEnd: @MainActor (CGImage?, Bool) -> Void = { [weak self] result, finishedByItself in
            scroller?.restoreCursor()
            guard let self else { return }
            self.end(self.commit || finishedByItself ? result : nil)
        }
        task = Task.detached(priority: .userInitiated) {
            let stitcher = ScrollStitcher(ignoreRightColumns: ignoreColumns)
            let capture = { try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) }
            var finishedByItself = false

            if let scroller {
                finishedByItself = await Self.runAutomatic(stitcher: stitcher, scroller: scroller,
                                                           areaHeight: areaHeight, scale: scale,
                                                           capture: capture, onUpdate: onUpdate)
            } else {
                // Elle kaydırma: sürekli yakala, kullanıcı Bitti'ye basana kadar.
                var lostWarning = false
                while !Task.isCancelled {
                    if let frame = await capture() {
                        switch stitcher.add(frame) {
                        case .lost: lostWarning = true
                        case .appended: lostWarning = false
                        default: break
                        }
                        await onUpdate(stitcher.stitchedHeight, lostWarning)
                        if stitcher.stitchedHeight >= Self.maxHeight { finishedByItself = true; break }
                    }
                    try? await Task.sleep(nanoseconds: 120_000_000)
                }
            }
            let final = stitcher.result()
            Log.write("bitti: kendiliğinden=\(finishedByItself), sonuç \(final.map { "\($0.width)x\($0.height)" } ?? "yok")")
            await onEnd(final, finishedByItself)
        }
    }

    /// Otomatik kaydırma döngüsü. Sayfa sonuna ulaşınca (ya da sınırda) true döner;
    /// kullanıcı Bitti/İptal'e basarsa (görev iptali) false döner.
    private static func runAutomatic(
        stitcher: ScrollStitcher,
        scroller: AutoScroller,
        areaHeight: CGFloat,
        scale: CGFloat,
        capture: @escaping () async -> CGImage?,
        onUpdate: @escaping @MainActor (Int, Bool) -> Void
    ) async -> Bool {
        // Alanın yaklaşık üçte biri kadar kaydır: kareler arasında bol örtüşme kalsın.
        let target = max(30, areaHeight * 0.35)
        var step = target
        var unchangedInARow = 0
        var lostInARow = 0

        lastEndNote = nil
        await scroller.prepare()
        if startFromTop {
            // Geliştirici testi: önce en başa çık.
            for _ in 0..<40 { scroller.scroll(by: -3000); try? await Task.sleep(nanoseconds: 30_000_000) }
            try? await Task.sleep(nanoseconds: 800_000_000)
        }
        try? await Task.sleep(nanoseconds: 150_000_000)
        guard let first = await settledFrame(capture: capture) else {
            Log.write("ilk kare alınamadı")
            return false
        }
        dumpFrame(first)
        _ = stitcher.add(first)
        Log.write("ilk kare \(first.width)x\(first.height), adım \(Int(step)) pt")
        await onUpdate(stitcher.stitchedHeight, false)

        while !Task.isCancelled {
            scroller.scroll(by: step)
            // Geç yüklenen içerik (yorumlar, görseller) yer tutucudan gerçek hâline geçsin diye
            // durulma kontrolüne başlamadan önce kısa bir süre bekle.
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard let frame = await settledFrame(capture: capture) else { continue }
            if Task.isCancelled { break }

            dumpFrame(frame)
            let result = stitcher.add(frame)
            Log.write("kaydır \(Int(step)) pt → \(stitcher.lastNote) · toplam \(stitcher.stitchedHeight) px")
            switch result {
            case .appended(let pixels):
                unchangedInARow = 0
                lostInARow = 0
                // Uygulama istenenden fazla kaydırıyorsa adımı ona göre ayarla.
                let moved = CGFloat(pixels) / scale
                if moved > 1 {
                    step = min(max(20, step * target / moved), target * 1.2)
                }
            case .unchanged, .first:
                // Kaydırma bir şey değiştirmedi: büyük olasılıkla sayfanın sonu.
                unchangedInARow += 1
                // Sayfa kaydırınca yeni içerik yüklüyor olabilir (yorumlar vb.): biraz bekle.
                try? await Task.sleep(nanoseconds: 700_000_000)
                if unchangedInARow >= 3 {
                    Log.write("sayfa sonu: kaydırma artık bir şey değiştirmiyor")
                    return true
                }
            case .lost:
                // Örtüşme kalmayacak kadar fazla kaydı: aynı miktar geri dön, adımı yarıla.
                unchangedInARow = 0
                lostInARow += 1
                // İki kez üst üste eşleşmediyse (ör. alanın tamamı oynayan video) daha fazla
                // aşağı-yukarı yapmadan elde olanla bitir.
                if lostInARow >= 2 {
                    Log.write("eşleştirilemedi, elde olanla bitiriliyor")
                    lastEndNote = L("Kaydırılan alan eşleştirilemedi")
                    return true
                }
                scroller.scroll(by: -step)
                _ = await settledFrame(capture: capture)
                step = max(15, step * 0.5)
            }
            await onUpdate(stitcher.stitchedHeight, false)
            if stitcher.stitchedHeight >= Self.maxHeight { return true }
        }
        return false
    }

    /// Geliştirici tanısı: KADRAJ_DUMP_DIR ortam değişkeni ya da --dump argümanı verilirse kareleri kaydeder.
    nonisolated(unsafe) static var dumpDirectory: URL?
    nonisolated(unsafe) static var startFromTop = false
    /// Son oturum sorunla bittiyse kullanıcıya gösterilecek not.
    nonisolated(unsafe) static var lastEndNote: String?
    private static var dumpCounter = 0
    private static func dumpFrame(_ image: CGImage) {
        guard let dir = dumpDirectory else { return }
        dumpCounter += 1
        Output.save(image, to: dir.appendingPathComponent(String(format: "kare-%02d.png", dumpCounter)))
    }

    /// Kaydırma animasyonu bitene kadar yakalar: iki ardışık kare aynıysa (ya da ~1,5 sn
    /// geçtiyse) son kareyi döndürür.
    private static func settledFrame(capture: () async -> CGImage?) async -> CGImage? {
        var previous: [UInt8]?
        var frame: CGImage?
        for _ in 0..<12 {
            try? await Task.sleep(nanoseconds: 90_000_000)
            guard let next = await capture() else { continue }
            let thumb = thumbnail(next)
            // Neredeyse aynıysa (oynayan video gibi küçük değişimler hariç) durulmuş say.
            if let previous, let thumb, meanDifference(previous, thumb) < 1.5 { return next }
            previous = thumb
            frame = next
        }
        return frame
    }

    /// Karşılaştırma için 64×64 gri küçük resim.
    private static func thumbnail(_ image: CGImage) -> [UInt8]? {
        var data = [UInt8](repeating: 0, count: 64 * 64)
        let ok = data.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: 64, height: 64, bitsPerComponent: 8,
                                      bytesPerRow: 64, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 64))
            return true
        }
        return ok ? data : nil
    }

    private static func meanDifference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        var total = 0
        for i in 0..<min(a.count, b.count) { total += abs(Int(a[i]) - Int(b[i])) }
        return Double(total) / Double(max(1, a.count))
    }

    /// Kaydırma olaylarının gideceği nokta: alanın ortası (CG global, sol-üst başlangıçlı).
    private var scrollPoint: CGPoint {
        let g = globalRect
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGPoint(x: g.midX, y: primaryHeight - g.midY)
    }

    private func updateStatus(height: Int, scale: CGFloat, lost: Bool) {
        let points = Int(CGFloat(height) / scale)
        let size = Self.numberFormatter.string(from: NSNumber(value: points)) ?? "\(points)"
        if lost && !autoScroll {
            statusLabel?.stringValue = L("Biraz geri kaydırın")
            statusLabel?.textColor = .systemOrange
        } else {
            statusLabel?.stringValue = "\(autoScroll ? L("Kaydırılıyor") : L("Aşağı kaydırın")) · \(size) pt"
            statusLabel?.textColor = .labelColor
        }
    }

    private static let numberFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "tr_TR")
        return f
    }()

    private func end(_ image: CGImage?) {
        guard !ended else { return }
        ended = true
        if let escapeHotKey { HotKeyCenter.shared.unregister(escapeHotKey) }
        escapeHotKey = nil
        if let border { Motion.dismiss(border, to: .zero) }
        if let controls { Motion.dismiss(controls, to: CGVector(dx: 0, dy: -8)) }
        completion(image)
    }

    // MARK: Pencereler
    //
    // Fare otomatik kaydırma sırasında alanın ortasında tutulduğu için hiçbir düğme yok:
    // tek denetim Esc. Çerçeve ve durum etiketi tıklamaları geçirir (kaydırma alttaki
    // uygulamaya gider) ve Kadraj'ın kendi pencereleri yakalamaya girmez.

    private var globalRect: CGRect {
        rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
    }

    /// Ekranı kaplayan katman: alanın dışı hafifçe kararır, alan bölge seçimindeki
    /// gibi iki tonlu kenar ve köşe işaretleriyle çevrilir.
    private func showBorder() {
        let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = AreaFrameView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.area = rect
        panel.contentView = view
        border = panel
        Motion.present(panel, from: .zero)
    }

    /// Durum etiketi: dönen gösterge, ilerleme ve "esc bitir" ipucu. Tıklanamaz.
    private func showControls() {
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isIndeterminate = true
        spinner.startAnimation(nil)
        spinner.isHidden = !autoScroll

        let label = NSTextField(labelWithString: autoScroll ? L("Kaydırılıyor") : L("Aşağı kaydırın"))
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        label.textColor = .labelColor

        let key = KeyCapView(text: "esc")
        let hint = NSTextField(labelWithString: L("bitir"))
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [spinner, label, key, hint])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.setCustomSpacing(14, after: label)
        stack.setCustomSpacing(5, after: key)
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)

        let height: CGFloat = 34
        let width = max(250, stack.fittingSize.width + 70)
        let area = globalRect
        let visible = screen.visibleFrame
        var origin = NSPoint(x: area.midX - width / 2, y: area.minY - height - 12)
        if origin.y < visible.minY + 6 { origin.y = area.maxY + 12 }                  // altta yer yoksa üstte
        if origin.y + height > visible.maxY - 6 { origin.y = area.minY + 12 }         // o da yoksa alanın içinde
        origin.x = min(max(origin.x, visible.minX + 6), visible.maxX - width - 6)

        let panel = NSPanel(contentRect: NSRect(origin: origin, size: NSSize(width: width, height: height)),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.appearance = NSAppearance(named: .vibrantDark)

        let box = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        box.material = .hudWindow
        box.state = .active
        box.wantsLayer = true
        box.layer?.cornerRadius = height / 2
        box.layer?.cornerCurve = .continuous
        box.layer?.borderWidth = 0.5
        box.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        stack.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: box.centerYAnchor),
        ])
        panel.contentView = box
        panel.setAccessibilityLabel(L("Kaydırmalı yakalama sürüyor. Bitirmek için Esc."))

        controls = panel
        statusLabel = label
        // Etiket alanın altından, aşağıdan yukarı kayarak gelir.
        Motion.present(panel, from: CGVector(dx: 0, dy: -8))
    }
}

/// Seçilen alanın ortasına sentetik kaydırma olayları gönderir.
/// Olaylar imlecin altındaki pencereye gittiği için imleç alanın ortasına taşınır
/// ve oturum bitince eski yerine döndürülür.
private final class AutoScroller: @unchecked Sendable {
    private let center: CGPoint
    private var savedCursor: CGPoint?

    init(center: CGPoint) {
        self.center = center
    }

    @MainActor func prepare() {
        savedCursor = CGEvent(source: nil)?.location
        CGWarpMouseCursorPosition(center)
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    /// Pozitif değer içeriği aşağı kaydırır (nokta cinsinden).
    func scroll(by points: CGFloat) {
        // Trackpad gibi "sürekli" olay: tarayıcılar (Chrome/Electron) bunu animasyonsuz ve
        // tam istenen miktarda kaydırır. Fare tekerleği olayı ise ivmeli ve animasyonlu olur.
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                  wheel1: Int32(-points.rounded()), wheel2: 0, wheel3: 0) else { return }
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.location = center
        event.post(tap: .cghidEventTap)
    }

    @MainActor func restoreCursor() {
        if let savedCursor { CGWarpMouseCursorPosition(savedCursor) }
        savedCursor = nil
    }
}

/// Kaydırmalı yakalama ve ekran kaydı alanının çerçevesi (bölge seçimiyle aynı dil).
final class AreaFrameView: NSView {
    var area: NSRect = .zero
    /// Alanın dışının ne kadar karartılacağı (0–1).
    var dimOutside: CGFloat = 0.28

    override func draw(_ dirtyRect: NSRect) {
        // Alanın dışı hafifçe karartılır: odak kaydırılan içerikte kalır.
        let dim = NSBezierPath(rect: bounds)
        dim.append(NSBezierPath(rect: area))
        dim.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(dimOutside).setFill()
        dim.fill()

        let outer = NSBezierPath(rect: area.insetBy(dx: -1.5, dy: -1.5))
        outer.lineWidth = 1
        NSColor.black.withAlphaComponent(0.35).setStroke()
        outer.stroke()
        let inner = NSBezierPath(rect: area.insetBy(dx: -0.5, dy: -0.5))
        inner.lineWidth = 1
        NSColor.white.withAlphaComponent(0.85).setStroke()
        inner.stroke()

        let len = min(14, area.width / 2, area.height / 2)
        guard len >= 4 else { return }
        let r = area.insetBy(dx: -2, dy: -2)
        let marks = NSBezierPath()
        let corners: [(NSPoint, CGFloat, CGFloat)] = [
            (NSPoint(x: r.minX, y: r.minY), 1, 1), (NSPoint(x: r.maxX, y: r.minY), -1, 1),
            (NSPoint(x: r.minX, y: r.maxY), 1, -1), (NSPoint(x: r.maxX, y: r.maxY), -1, -1),
        ]
        for (c, dx, dy) in corners {
            marks.move(to: NSPoint(x: c.x + dx * len, y: c.y))
            marks.line(to: c)
            marks.line(to: NSPoint(x: c.x, y: c.y + dy * len))
        }
        marks.lineCapStyle = .round
        marks.lineJoinStyle = .round
        marks.lineWidth = 5
        NSColor.black.withAlphaComponent(0.35).setStroke()
        marks.stroke()
        marks.lineWidth = 3
        NSColor.white.setStroke()
        marks.stroke()
    }
}

/// Klavye tuşu görünümünde küçük etiket ("esc").
final class KeyCapView: NSView {
    private let label: NSTextField

    init(text: String) {
        label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 10, weight: .semibold)
        label.textColor = .labelColor
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.1).cgColor
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) kullanılmıyor") }
}
