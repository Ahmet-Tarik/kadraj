import AVFoundation
import AppKit
import Carbon
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// Ekran kaydı oturumu: seçilen alanı (ya da tüm ekranı) ScreenCaptureKit ile yakalar ve
/// H.264 MP4 olarak yazar.
///
/// - Kadraj'ın çerçevesi ve durum etiketi kayda girmez; tıklama halkaları girer.
/// - Esc ya da kısayola yeniden basmak kaydı bitirir.
final class RecordingSession: NSObject {
    private let screen: NSScreen
    /// Ekranın sol-alt köşesine göre, nokta cinsinden alan; nil ise tüm ekran.
    private let rect: CGRect?
    private let completion: (URL?, Error?) -> Void

    private var stream: SCStream?
    private var writer: VideoWriter?
    private var border: NSPanel?
    private var controls: NSPanel?
    private var timeLabel: NSTextField?
    private var timer: Timer?
    private var clicks: ClickVisualizer?
    private var escapeHotKey: UInt32?
    private var startDate = Date()
    private var ended = false
    private let outputURL: URL

    /// Geliştirici testi için: kayıt başlayınca çağrılır.
    var onStarted: (() -> Void)?

    init(screen: NSScreen, rect: CGRect?, completion: @escaping (URL?, Error?) -> Void) {
        self.screen = screen
        self.rect = rect
        self.completion = completion
        self.outputURL = Output.newFileURL(extension: "mp4")
    }

    private var area: CGRect { rect ?? CGRect(origin: .zero, size: screen.frame.size) }
    private var globalArea: CGRect { area.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY) }

    func start() {
        Log.write("kayıt başladı: alan=\(area), ekran=\(screen.frame)")
        if rect != nil { showBorder() }
        showControls()
        if Preferences.showClicks {
            clicks = ClickVisualizer(screen: screen)
        }
        escapeHotKey = HotKeyCenter.shared.registerTemporary(keyCode: kVK_Escape, modifiers: 0) { [weak self] in
            Log.write("Esc: kayıt durduruldu")
            self?.finish()
        }
        Task { @MainActor in
            do {
                try await self.beginStream()
                self.startDate = Date()
                self.timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                    self?.updateTime()
                }
                RunLoop.main.add(self.timer!, forMode: .common)
                self.onStarted?()
            } catch {
                Log.write("kayıt başlatılamadı: \(error)")
                self.end(url: nil, error: error)
            }
        }
    }

    /// Geliştirici testi: verilen noktada (Cocoa, global) tıklama halkası göster.
    func debugClick(at point: NSPoint) { clicks?.ring(at: point) }

    /// Kaydı bitirip dosyayı döndürür.
    func finish() {
        guard !ended else { return }
        ended = true
        timer?.invalidate()
        if let escapeHotKey { HotKeyCenter.shared.unregister(escapeHotKey) }
        escapeHotKey = nil
        hideWindows()
        let stream = self.stream, writer = self.writer
        Task { @MainActor in
            try? await stream?.stopCapture()
            let ok = await writer?.finish() ?? false
            Log.write("kayıt bitti: yazıldı=\(ok), kare=\(writer?.frameCount ?? 0)")
            self.completion(ok ? self.outputURL : nil, ok ? nil : writer?.error)
        }
    }

    private func end(url: URL?, error: Error?) {
        guard !ended else { return }
        ended = true
        timer?.invalidate()
        if let escapeHotKey { HotKeyCenter.shared.unregister(escapeHotKey) }
        escapeHotKey = nil
        hideWindows()
        completion(url, error)
    }

    private func hideWindows() {
        clicks?.stop()
        clicks = nil
        if let border { Motion.dismiss(border, to: .zero) }
        if let controls { Motion.dismiss(controls, to: CGVector(dx: 0, dy: -8)) }
    }

    // MARK: Akış

    private func beginStream() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let id = ScreenCapture.displayID(of: screen),
              let display = content.displays.first(where: { $0.displayID == id }) else {
            throw CaptureError.displayNotFound
        }
        // Kadraj'ın pencereleri kayda girmez; yalnızca tıklama halkaları ve sabitlenmiş görüntüler görünür.
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let clickWindow = clicks.map { CGWindowID($0.windowNumber) }
        let keep = ScreenCapture.visibleOwnWindows
        let excluded = content.windows.filter {
            $0.owningApplication?.processID == ownPID && $0.windowID != clickWindow && !keep.contains($0.windowID)
        }
        let filter = SCContentFilter(display: display, excludingWindows: excluded)

        // H.264 en fazla 4096 piksel genişliği destekler; büyük ekranlarda ölçek düşer.
        let points = area.size
        let scale = min(screen.backingScaleFactor, 3840 / max(points.width, points.height))
        let width = Self.even(points.width * scale)
        let height = Self.even(points.height * scale)

        let config = SCStreamConfiguration()
        if rect != nil {
            // sourceRect: ekranın sol-üst köşesine göre, nokta
            config.sourceRect = CGRect(x: area.minX, y: screen.frame.height - area.maxY,
                                       width: area.width, height: area.height)
        }
        config.width = width
        config.height = height
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.showsCursor = true
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.queueDepth = 6

        let writer = try VideoWriter(url: outputURL, width: width, height: height)
        let stream = SCStream(filter: filter, configuration: config, delegate: writer)
        try stream.addStreamOutput(writer, type: .screen, sampleHandlerQueue: writer.queue)
        try await stream.startCapture()
        self.writer = writer
        self.stream = stream
    }

    private static func even(_ value: CGFloat) -> Int {
        max(2, Int(value.rounded(.down)) & ~1)
    }

    // MARK: Pencereler

    private func updateTime() {
        let seconds = Int(Date().timeIntervalSince(startDate))
        timeLabel?.stringValue = String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// Alanın çerçevesi (bölge seçimi ve kaydırmalı yakalamayla aynı dil). Kayda girmez.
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
        view.area = area
        view.dimOutside = 0.18
        panel.contentView = view
        border = panel
        Motion.present(panel, from: .zero)
    }

    /// Durum etiketi: kırmızı nokta, süre ve "esc bitir" ipucu. Tıklanamaz, kayda girmez.
    private func showControls() {
        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.systemRed.cgColor
        dot.layer?.cornerRadius = 4.5
        dot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 9),
            dot.heightAnchor.constraint(equalToConstant: 9),
        ])

        let label = NSTextField(labelWithString: "0:00")
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        label.textColor = .labelColor

        let key = KeyCapView(text: "esc")
        let hint = NSTextField(labelWithString: L("bitir"))
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [dot, label, key, hint])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.setCustomSpacing(14, after: label)
        stack.setCustomSpacing(5, after: key)

        let height: CGFloat = 34
        let width = max(150, stack.fittingSize.width + 36)
        let a = globalArea
        let visible = screen.visibleFrame
        var origin: NSPoint
        if rect == nil {
            origin = NSPoint(x: visible.midX - width / 2, y: visible.maxY - height - 10)  // tam ekranda üstte
        } else {
            origin = NSPoint(x: a.midX - width / 2, y: a.minY - height - 12)
            if origin.y < visible.minY + 6 { origin.y = a.maxY + 12 }
            if origin.y + height > visible.maxY - 6 { origin.y = a.minY + 12 }
        }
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
        panel.setAccessibilityLabel(L("Ekran kaydediliyor. Bitirmek için Esc."))
        controls = panel
        timeLabel = label
        Motion.present(panel, from: CGVector(dx: 0, dy: -8))
    }
}

// MARK: - Video yazıcı

/// SCStream karelerini AVAssetWriter ile MP4'e yazar. Kendi sıra kuyruğunda çalışır.
private final class VideoWriter: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "kadraj.recorder")
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private var started = false
    private var finished = false
    private var lastTime: CMTime = .invalid
    private var lastAppendClock: CFTimeInterval = 0
    private(set) var frameCount = 0
    private(set) var error: Error?

    init(url: URL, width: Int, height: Int) throws {
        try? FileManager.default.removeItem(at: url)
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        // Ekran içeriği için yeterli, dosyayı makul tutan bit hızı.
        let bitrate = max(2_000_000, min(Double(width * height) * 6, 24_000_000))
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: 120,
            ],
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        input.expectsMediaDataInRealTime = true
        writer.add(input)
        super.init()
        guard writer.startWriting() else { throw writer.error ?? CaptureError.displayNotFound }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, !finished, sampleBuffer.isValid else { return }
        // Yalnızca yeni içerik taşıyan tam kareler (boşta ekran kare göndermez).
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int,
              SCFrameStatus(rawValue: raw) == .complete else { return }
        let time = sampleBuffer.presentationTimeStamp
        if !started {
            writer.startSession(atSourceTime: time)
            started = true
        }
        guard input.isReadyForMoreMediaData else { return }
        if input.append(sampleBuffer) {
            frameCount += 1
            lastTime = time
            lastAppendClock = CACurrentMediaTime()
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Log.write("kayıt akışı durdu: \(error)")
        queue.async { self.error = error }
    }

    func finish() async -> Bool {
        await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            queue.async {
                self.finished = true
                guard self.started, self.frameCount > 0 else {
                    self.writer.cancelWriting()
                    cont.resume(returning: false)
                    return
                }
                // Son kare ekranda durduğu süre kadar görünsün diye oturumu şimdiye kadar uzat.
                self.input.markAsFinished()
                // (ekran değişmezse yeni kare gelmez; video yine gerçek süresi kadar sürer).
                let still = CMTime(seconds: CACurrentMediaTime() - self.lastAppendClock, preferredTimescale: 600)
                self.writer.endSession(atSourceTime: CMTimeAdd(self.lastTime, still))
                self.writer.finishWriting {
                    if self.writer.status != .completed { self.error = self.writer.error }
                    cont.resume(returning: self.writer.status == .completed)
                }
            }
        }
    }
}

// MARK: - Tıklama halkaları

/// Kayıt sırasında her tıklamada imlecin altında genişleyip sönen bir halka çizer.
/// Pencere tıklamaları geçirir ve kayda girer (diğer Kadraj pencereleri girmez).
private final class ClickVisualizer {
    private let panel: NSPanel
    private var monitors: [Any] = []

    var windowNumber: Int { panel.windowNumber }

    init(screen: NSScreen) {
        panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        panel.contentView = view
        panel.orderFrontRegardless()

        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in
            self?.ring(at: NSEvent.mouseLocation, secondary: e.type == .rightMouseDown)
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in
            self?.ring(at: NSEvent.mouseLocation, secondary: e.type == .rightMouseDown)
            return e
        }) { monitors.append(m) }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        panel.orderOut(nil)
    }

    /// Ekran koordinatındaki (Cocoa, global) noktada bir halka gösterir.
    func ring(at global: NSPoint, secondary: Bool = false) {
        guard let layer = panel.contentView?.layer, panel.frame.contains(global) else { return }
        let p = NSPoint(x: global.x - panel.frame.minX, y: global.y - panel.frame.minY)
        let size: CGFloat = 44
        let ring = CAShapeLayer()
        ring.frame = CGRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size)
        ring.path = CGPath(ellipseIn: CGRect(x: 2, y: 2, width: size - 4, height: size - 4), transform: nil)
        let color = secondary ? NSColor.systemOrange : NSColor.controlAccentColor
        ring.fillColor = color.withAlphaComponent(0.25).cgColor
        ring.strokeColor = color.withAlphaComponent(0.9).cgColor
        ring.lineWidth = 2.5
        layer.addSublayer(ring)

        let duration = 0.5
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        var animations: [CAAnimation] = [fade]
        if !Motion.reduceMotion {
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 0.45
            grow.toValue = 1
            animations.append(grow)
        }
        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = duration
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
        ring.opacity = 0
        ring.add(group, forKey: "click")
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.05) { ring.removeFromSuperlayer() }
    }
}

// MARK: - Video yardımcıları

enum VideoTools {
    /// Videonun ilk karesi (kart için küçük resim) ve süresi.
    static func poster(of url: URL) async -> (CGImage?, Double) {
        let asset = AVURLAsset(url: url)
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 800, height: 800)
        let image = try? await generator.image(at: CMTime(seconds: min(0.1, duration / 2), preferredTimescale: 600)).image
        return (image, duration)
    }

    /// Videoyu döngüsel GIF'e çevirir: en fazla 15 kare/sn ve 960 piksel genişlik.
    /// Uzun videolarda dosya şişmesin diye kare hızı düşürülür.
    static func makeGIF(from url: URL) async throws -> URL {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let fps: Double = duration <= 15 ? 15 : (duration <= 40 ? 10 : 6)
        let count = max(1, Int(duration * fps))

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 960, height: 960)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5 / fps, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5 / fps, preferredTimescale: 600)

        let out = url.deletingPathExtension().appendingPathExtension("gif")
        guard let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.gif.identifier as CFString, count, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationSetProperties(dest, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0],
        ] as CFDictionary)
        let frameProps = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: 1 / fps,
                kCGImagePropertyGIFUnclampedDelayTime: 1 / fps,
            ],
        ] as CFDictionary
        var added = 0
        for i in 0..<count {
            let t = CMTime(seconds: Double(i) / fps, preferredTimescale: 600)
            guard let image = try? await generator.image(at: t).image else { continue }
            CGImageDestinationAddImage(dest, image, frameProps)
            added += 1
        }
        guard added > 0, CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
        NotificationCenter.default.post(name: .kadrajLibraryChanged, object: nil)
        return out
    }
}
