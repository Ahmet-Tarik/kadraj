import AppKit
import UniformTypeIdentifiers

/// Yakalamadan sonra sağ altta beliren hızlı erişim kartı.
///
/// - Küçük resim sürüklenip başka bir uygulamaya (Slack, Mail, Finder…) bırakılabilir.
/// - Üzerine gelince düğmeler: Düzenle, Kopyala, Sabitle, Kaydet / Finder'da göster; sol üstte ×.
/// - Tıklamak düzenleyiciyi açar. Birden çok yakalama üst üste dizilir (en fazla 4).
/// - Fare herhangi bir kartın üstündeyken hiçbiri kapanmaz.
final class CaptureCard: NSObject {
    struct Actions {
        var edit: (CaptureCard) -> Void
        var pin: (CaptureCard) -> Void
    }

    private static var cards: [CaptureCard] = []
    private static let maxCards = 4
    private static let gap: CGFloat = 10
    private static let lifetime: TimeInterval = 8

    let image: CGImage
    let scale: CGFloat
    private(set) var fileURL: URL?
    /// Ekran kaydı kartıysa video dosyası (küçük resim ilk karedir).
    let videoURL: URL?
    private let actions: Actions
    let panel: NSPanel
    private let view: CaptureCardView
    private var hideWork: DispatchWorkItem?

    static func show(image: CGImage, scale: CGFloat, fileURL: URL?, actions: Actions) {
        present(CaptureCard(image: image, scale: scale, fileURL: fileURL, actions: actions, video: nil, duration: 0))
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: fileURL == nil ? L("Panoya kopyalandı") : L("Kopyalandı ve kaydedildi"),
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    /// Ekran kaydı kartı: tıklayınca oynatılır; düğmeler GIF, Kopyala, Finder'da Göster.
    static func showVideo(url: URL, poster: CGImage, duration: Double) {
        let none = Actions(edit: { _ in }, pin: { _ in })
        present(CaptureCard(image: poster, scale: 1, fileURL: url, actions: none, video: url, duration: duration))
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: L("Kayıt kaydedildi"),
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    private static func present(_ card: CaptureCard) {
        cards.append(card)
        while cards.count > maxCards { cards.first?.close(animated: false) }
        layout(animated: true, appearing: card)
        card.scheduleHide()
    }

    private init(image: CGImage, scale: CGFloat, fileURL: URL?, actions: Actions, video: URL?, duration: Double) {
        self.image = image
        self.scale = scale
        self.fileURL = fileURL
        self.actions = actions
        self.videoURL = video

        let width: CGFloat = 240
        let aspect = CGFloat(image.height) / CGFloat(max(1, image.width))
        let thumbH = min(160, max(70, (width - 16) * aspect))
        let size = NSSize(width: width, height: thumbH + 16)
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.appearance = NSAppearance(named: .vibrantDark)
        view = CaptureCardView(frame: NSRect(origin: .zero, size: size), image: image,
                               videoDuration: video == nil ? nil : duration)
        super.init()
        view.card = self
        panel.contentView = view
        view.refreshButtons(saved: fileURL != nil)
    }

    // MARK: Yerleşim

    private static func layout(animated: Bool, appearing: CaptureCard? = nil) {
        let visible = ScreenCapture.screenUnderMouse().visibleFrame
        var y = visible.minY + 16
        // En yeni en altta; eskiler yukarı kayar.
        for card in cards.reversed() {
            let size = card.panel.frame.size
            let frame = NSRect(x: visible.maxX - size.width - 16, y: y, width: size.width, height: size.height)
            if card === appearing {
                card.panel.setFrame(frame, display: false)
                Motion.present(card.panel, from: CGVector(dx: 24, dy: 0))
            } else if animated && !Motion.reduceMotion {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = Motion.enterDuration
                    ctx.timingFunction = Motion.easeOut
                    card.panel.animator().setFrame(frame, display: true)
                }
            } else {
                card.panel.setFrame(frame, display: true)
            }
            y += size.height + gap
        }
    }

    /// Geliştirici testi: en yeni kartı fare üstündeymiş gibi göster.
    static func debugHoverNewest() { cards.last?.view.debugHover() }

    // MARK: Süre

    private func scheduleHide() {
        hideWork?.cancel()
        guard !makingGIF else { return }
        let work = DispatchWorkItem { [weak self] in self?.close(animated: true) }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.lifetime, execute: work)
    }

    /// Fare bir kartın üstündeyken hiçbir kart kapanmaz (okurken/sürüklerken kaybolmasın).
    static func hoverChanged(_ inside: Bool) {
        for card in cards {
            if inside { card.hideWork?.cancel() } else { card.scheduleHide() }
        }
    }

    func close(animated: Bool) {
        hideWork?.cancel()
        Self.cards.removeAll { $0 === self }
        if animated {
            Motion.dismiss(panel, to: CGVector(dx: 24, dy: 0))
        } else {
            panel.orderOut(nil)
        }
        Self.layout(animated: true)
    }

    // MARK: Eylemler

    /// Görüntüde düzenleyiciyi açar; videoda varsayılan oynatıcıda oynatır.
    func edit() {
        if let videoURL { NSWorkspace.shared.open(videoURL) } else { actions.edit(self) }
        close(animated: true)
    }
    func pin() { actions.pin(self); close(animated: true) }

    func copy() {
        if let videoURL {
            // Dosya olarak kopyalanır: Slack, Mail, Finder'a yapıştırınca video eklenir.
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([videoURL as NSURL])
        } else {
            Output.copyToPasteboard(image, scale: scale)
        }
        view.flash(L("Panoya kopyalandı"))
    }

    private var makingGIF = false

    /// Videoyu GIF'e çevirir, GIF dosyasını panoya koyar.
    func makeGIF() {
        guard let videoURL, !makingGIF else { return }
        makingGIF = true
        hideWork?.cancel()
        view.flash(L("GIF hazırlanıyor…"), hold: true)
        Task { @MainActor in
            defer { self.makingGIF = false; self.scheduleHide() }
            do {
                let gif = try await VideoTools.makeGIF(from: videoURL)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([gif as NSURL])
                self.view.flash(L("GIF kaydedildi ve kopyalandı"))
                Log.write("GIF yazıldı: \(gif.lastPathComponent)")
            } catch {
                self.view.flash(L("GIF oluşturulamadı"))
            }
        }
    }

    /// Kaydedilmemişse kaydeder, kaydedilmişse Finder'da gösterir.
    func saveOrReveal() {
        if let fileURL {
            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
            close(animated: true)
        } else if let url = Output.save(image, scale: scale) {
            fileURL = url
            view.refreshButtons(saved: true)
            view.flash(L("Kaydedildi"))
        } else {
            view.flash(L("Kaydedilemedi"))
        }
    }

    /// Sürükleme için dosya: kaydedilmişse kendisi, değilse geçici bir kopya.
    func fileForDragging() -> URL? {
        if let fileURL { return fileURL }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Kadraj", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("Kadraj \(Int(Date().timeIntervalSince1970)).\(Preferences.format.fileExtension)")
        return Output.save(image, to: url, scale: scale)
    }
}

/// Kartın görünümü: küçük resim, üzerine gelince düğme şeridi, sürükle-bırak.
private final class CaptureCardView: NSVisualEffectView, NSDraggingSource {
    weak var card: CaptureCard?

    private let thumbnail = NSImageView()
    private let shade = NSView()
    private let buttons = NSStackView()
    private let closeButton: NSButton
    private let flashLabel = NSTextField(labelWithString: "")
    private var saveButton: NSButton!
    private var videoBadge: NSView?
    private var mouseDownPoint: NSPoint?
    private var dragStarted = false

    init(frame: NSRect, image: CGImage, videoDuration: Double? = nil) {
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            .applying(.init(paletteColors: [.white, NSColor(white: 0.2, alpha: 0.95)]))
        closeButton = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: L("Kapat"))!
            .withSymbolConfiguration(config)!, target: nil, action: nil)
        super.init(frame: frame)
        material = .hudWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor

        thumbnail.image = NSImage(cgImage: image, size: .zero)
        thumbnail.imageScaling = .scaleProportionallyUpOrDown
        thumbnail.wantsLayer = true
        thumbnail.layer?.cornerRadius = 7
        thumbnail.layer?.cornerCurve = .continuous
        thumbnail.layer?.masksToBounds = true
        thumbnail.frame = bounds.insetBy(dx: 8, dy: 8)
        thumbnail.autoresizingMask = [.width, .height]
        thumbnail.unregisterDraggedTypes()
        addSubview(thumbnail)

        // Üzerine gelince küçük resmin üstünü karartan katman ve düğmeler
        shade.wantsLayer = true
        shade.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.45).cgColor
        shade.layer?.cornerRadius = 7
        shade.frame = thumbnail.frame
        shade.autoresizingMask = [.width, .height]
        shade.alphaValue = 0
        addSubview(shade)

        buttons.orientation = .horizontal
        buttons.spacing = 6
        buttons.alphaValue = 0
        let copy = actionButton("doc.on.doc", L("Kopyala"), #selector(copyClicked))
        saveButton = actionButton("square.and.arrow.down", L("Kaydet"), #selector(saveClicked))
        if videoDuration != nil {
            let gif = actionButton("photo.stack", L("GIF olarak kaydet"), #selector(gifClicked))
            [gif, copy, saveButton!].forEach(buttons.addArrangedSubview)
        } else {
            let edit = actionButton("pencil.tip.crop.circle", L("Düzenle"), #selector(editClicked))
            let pin = actionButton("pin", L("Sabitle"), #selector(pinClicked))
            [edit, copy, pin, saveButton!].forEach(buttons.addArrangedSubview)
        }
        buttons.translatesAutoresizingMaskIntoConstraints = false
        addSubview(buttons)
        NSLayoutConstraint.activate([
            buttons.centerXAnchor.constraint(equalTo: centerXAnchor),
            buttons.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        closeButton.isBordered = false
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        closeButton.toolTip = L("Kapat")
        closeButton.frame = NSRect(x: 2, y: bounds.height - 24, width: 22, height: 22)
        closeButton.autoresizingMask = [.maxXMargin, .minYMargin]
        closeButton.alphaValue = 0
        addSubview(closeButton)

        flashLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        flashLabel.textColor = .white
        flashLabel.alignment = .center
        flashLabel.wantsLayer = true
        flashLabel.alphaValue = 0
        flashLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(flashLabel)
        NSLayoutConstraint.activate([
            flashLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            flashLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
        ])

        if let videoDuration { addVideoBadge(duration: videoDuration) }

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        if videoDuration != nil {
            setAccessibilityLabel(L("Son ekran kaydı"))
            setAccessibilityHelp(L("Başka bir uygulamaya sürükleyin ya da oynatmak için tıklayın."))
        } else {
            setAccessibilityLabel(L("Son ekran görüntüsü"))
            setAccessibilityHelp(L("Başka bir uygulamaya sürükleyin ya da düzenlemek için tıklayın."))
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) kullanılmıyor") }

    /// Videoda sol altta oynat simgesi ve süre ("0:12").
    private func addVideoBadge(duration: Double) {
        let seconds = Int(duration.rounded())
        let icon = NSImageView(image: NSImage(systemSymbolName: "play.fill", accessibilityDescription: nil)!
            .withSymbolConfiguration(.init(pointSize: 9, weight: .bold))!)
        icon.contentTintColor = .white
        let time = NSTextField(labelWithString: String(format: "%d:%02d", seconds / 60, seconds % 60))
        time.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        time.textColor = .white
        let row = NSStackView(views: [icon, time])
        row.spacing = 4
        row.translatesAutoresizingMaskIntoConstraints = false
        let badge = NSView()
        badge.wantsLayer = true
        badge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
        badge.layer?.cornerRadius = 9
        badge.layer?.cornerCurve = .continuous
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: badge.leadingAnchor, constant: 7),
            row.trailingAnchor.constraint(equalTo: badge.trailingAnchor, constant: -8),
            row.topAnchor.constraint(equalTo: badge.topAnchor, constant: 3),
            row.bottomAnchor.constraint(equalTo: badge.bottomAnchor, constant: -3),
        ])
        addSubview(badge, positioned: .below, relativeTo: shade)
        videoBadge = badge
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            badge.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
        ])
    }

    private func actionButton(_ symbol: String, _ tip: String, _ action: Selector) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)!
            .withSymbolConfiguration(.init(pointSize: 14, weight: .semibold))!
        let b = NSButton(image: image, target: self, action: action)
        b.isBordered = false
        b.contentTintColor = .white
        b.toolTip = tip
        b.wantsLayer = true
        b.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.18).cgColor
        b.layer?.cornerRadius = 15
        b.widthAnchor.constraint(equalToConstant: 30).isActive = true
        b.heightAnchor.constraint(equalToConstant: 30).isActive = true
        return b
    }

    func refreshButtons(saved: Bool) {
        let symbol = saved ? "folder" : "square.and.arrow.down"
        let tip = saved ? L("Finder'da Göster") : L("Kaydet")
        saveButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .semibold))
        saveButton.toolTip = tip
    }

    /// Kısa onay yazısı ("Panoya kopyalandı" gibi).
    /// `hold` ise yazı bir sonraki flash'a kadar kalır ("GIF hazırlanıyor…").
    private var flashID = 0
    func flash(_ text: String, hold: Bool = false) {
        flashLabel.stringValue = text
        flashID += 1
        let id = flashID
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            flashLabel.animator().alphaValue = 1
        }, completionHandler: {
            guard !hold else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
                guard id == self.flashID else { return }
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.2
                    self.flashLabel.animator().alphaValue = 0
                }
            }
        })
    }

    // MARK: Üzerine gelme

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { setHover(true) }
    override func mouseExited(with event: NSEvent) { setHover(false) }

    func debugHover() { setHover(true) }

    private func setHover(_ inside: Bool) {
        CaptureCard.hoverChanged(inside)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.reduceMotion ? 0 : 0.15
            shade.animator().alphaValue = inside ? 1 : 0
            buttons.animator().alphaValue = inside ? 1 : 0
            closeButton.animator().alphaValue = inside ? 1 : 0
            videoBadge?.animator().alphaValue = inside ? 0 : 1
        }
    }

    // MARK: Tıklama ve sürükleme

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = event.locationInWindow
        dragStarted = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragStarted, let start = mouseDownPoint, let card else { return }
        let p = event.locationInWindow
        // Küçük titremeler tıklama sayılsın: 4 pt'den fazla hareket sürüklemedir.
        guard hypot(p.x - start.x, p.y - start.y) > 4, let url = card.fileForDragging() else { return }
        dragStarted = true
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(thumbnail.frame, contents: thumbnail.image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        defer { mouseDownPoint = nil }
        guard !dragStarted, mouseDownPoint != nil else { return }
        card?.edit()
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy] : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        // Başka bir uygulamaya bırakıldıysa kart işini bitirmiştir.
        if operation != [] { card?.close(animated: true) }
    }

    @objc private func editClicked() { card?.edit() }
    @objc private func copyClicked() { card?.copy() }
    @objc private func pinClicked() { card?.pin() }
    @objc private func gifClicked() { card?.makeGIF() }
    @objc private func saveClicked() { card?.saveOrReveal() }
    @objc private func closeClicked() { card?.close(animated: true) }
}
