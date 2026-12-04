import AppKit

/// Ekrana sabitlenmiş görüntü: her zaman üstte duran küçük pencere.
///
/// Sürükleyerek taşınır; kaydırma ya da iki parmakla sıkıştırma boyutunu değiştirir
/// (en-boy oranı korunur). Üzerine gelince kapatma düğmesi belirir. Sağ tık: kopyala,
/// kaydet, düzenle, saydamlık, kapat. Pencere seçiliyken Esc ya da ⌘W kapatır.
/// (Çift tıklama bilerek kapatmaz: sık tıklanan bir şeyi kazara kapatmak kolay olurdu.)
final class PinWindowController: NSObject, NSWindowDelegate {
    private static var pins: [PinWindowController] = []

    private let image: CGImage
    private let pixelScale: CGFloat
    private let panel: PinPanel
    private let aspect: CGFloat

    /// `frame` verilirse pencere tam o alana (global, nokta) yerleşir — ör. çeviri özgün yazının üstüne.
    /// Geliştirici testi: son sabitlenen pencerenin çerçevesi.
    static var lastFrame: NSRect? { pins.last?.panel.frame }

    static func pin(_ image: CGImage, pixelScale: CGFloat, near screen: NSScreen, frame: NSRect? = nil) {
        let controller = PinWindowController(image: image, pixelScale: pixelScale, screen: screen, frame: frame)
        pins.append(controller)
        controller.show()
    }

    private init(image: CGImage, pixelScale: CGFloat, screen: NSScreen, frame: NSRect? = nil) {
        self.image = image
        self.pixelScale = pixelScale
        aspect = CGFloat(image.width) / CGFloat(max(1, image.height))

        // Başlangıç boyutu: gerçek boyut, ama ekranın yarısını geçmesin.
        let natural = NSSize(width: CGFloat(image.width) / pixelScale, height: CGFloat(image.height) / pixelScale)
        let visible = screen.visibleFrame
        let fit = min(1, visible.width * 0.5 / natural.width, visible.height * 0.5 / natural.height)
        let size = NSSize(width: natural.width * fit, height: natural.height * fit)
        // İmlecin bulunduğu yerin biraz sağ altında açılır.
        let mouse = NSEvent.mouseLocation
        var origin = NSPoint(x: mouse.x - size.width / 2, y: mouse.y - size.height / 2)
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)

        panel = PinPanel(contentRect: frame ?? NSRect(origin: origin, size: size),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.delegate = self

        let view = PinView(frame: NSRect(origin: .zero, size: frame?.size ?? size), image: image)
        view.autoresizingMask = [.width, .height]
        view.onResize = { [weak self] factor, anchor in self?.resize(by: factor, around: anchor) }
        view.menuProvider = { [weak self] in self?.makeMenu() }
        view.onClose = { [weak self] in self?.close() }
        panel.contentView = view
        panel.keyHandler = { [weak self] event in self?.handleKey(event) ?? false }
    }

    private func show() {
        // Sabitleme kullanıcının bir eylemine yanıt: hafifçe belirir.
        Motion.present(panel, from: .zero)
        ScreenCapture.setVisibleInCaptures(panel, true)
        panel.makeKey()
    }

    /// Boyutu, `anchor` noktası (pencere içi) yerinde kalacak şekilde değiştirir.
    private func resize(by factor: CGFloat, around anchor: NSPoint) {
        let frame = panel.frame
        let minW: CGFloat = 60, maxW = (panel.screen?.visibleFrame.width ?? 2000)
        let newW = min(max(frame.width * factor, minW), maxW)
        let newH = newW / aspect
        let fx = anchor.x / frame.width, fy = anchor.y / frame.height
        let newOrigin = NSPoint(x: frame.minX + anchor.x - fx * newW, y: frame.minY + anchor.y - fy * newH)
        panel.setFrame(NSRect(origin: newOrigin, size: NSSize(width: newW, height: newH)), display: true)
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ key: String = "") {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            menu.addItem(item)
        }
        add(L("Kopyala"), #selector(copyImage), "c")
        add(L("Kaydet"), #selector(saveImage), "s")
        add(L("Düzenleyicide Aç"), #selector(openInEditor))
        menu.addItem(.separator())
        let opacity = NSMenuItem(title: "Saydamlık", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for value in [100, 75, 50, 25] {
            let item = NSMenuItem(title: "%\(value)", action: #selector(setOpacity(_:)), keyEquivalent: "")
            item.target = self
            item.tag = value
            item.state = Int((panel.alphaValue * 100).rounded()) == value ? .on : .off
            sub.addItem(item)
        }
        opacity.submenu = sub
        menu.addItem(opacity)
        add(L("Gerçek Boyut"), #selector(actualSize), "0")
        menu.addItem(.separator())
        add(L("Kapat"), #selector(closeFromMenu), "w")
        return menu
    }

    @objc private func copyImage() {
        Output.copyToPasteboard(image, scale: pixelScale)
        Toast.show(title: L("Panoya kopyalandı"), subtitle: nil)
    }

    @objc private func saveImage() {
        let url = Output.save(image, scale: pixelScale)
        Toast.show(title: url != nil ? L("Kaydedildi") : L("Kaydedilemedi"),
                   subtitle: url != nil ? L("Resimler › Kadraj klasöründe") : L("Klasöre yazma iznini kontrol edin"))
    }

    @objc private func openInEditor() {
        EditorWindowController.open(image: image, pixelScale: pixelScale,
                                    on: panel.screen ?? ScreenCapture.screenUnderMouse())
        close()
    }

    @objc private func setOpacity(_ sender: NSMenuItem) {
        panel.alphaValue = CGFloat(sender.tag) / 100
    }

    @objc private func actualSize() {
        let center = NSPoint(x: panel.frame.width / 2, y: panel.frame.height / 2)
        resize(by: CGFloat(image.width) / pixelScale / panel.frame.width, around: center)
    }

    @objc private func closeFromMenu() { close() }

    private func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 53 { close(); return true }
        guard flags.contains(.command), let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        switch key {
        case "w": close()
        case "c": copyImage()
        case "s": saveImage()
        case "0": actualSize()
        default: return false
        }
        return true
    }

    private func close() {
        ScreenCapture.setVisibleInCaptures(panel, false)
        Motion.dismiss(panel, to: .zero) { [weak self] in
            guard let self else { return }
            Self.pins.removeAll { $0 === self }
        }
    }
}

/// Klavyeyi alabilen kenarlıksız panel.
private final class PinPanel: NSPanel {
    var keyHandler: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) {
        if keyHandler?(event) != true { super.keyDown(with: event) }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        keyHandler?(event) == true || super.performKeyEquivalent(with: event)
    }
}

private final class PinView: NSView {
    var onResize: ((CGFloat, NSPoint) -> Void)?
    var onClose: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?

    private let image: CGImage
    private let closeButton: NSButton
    private var hovering = false {
        didSet {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.15
                closeButton.animator().alphaValue = hovering ? 1 : 0
            }
        }
    }

    init(frame: NSRect, image: CGImage) {
        self.image = image
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .bold)
        closeButton = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Kapat")!
            .withSymbolConfiguration(config)!, target: nil, action: nil)
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.black.withAlphaComponent(0.25).cgColor

        closeButton.isBordered = false
        closeButton.contentTintColor = .white
        closeButton.alphaValue = 0
        closeButton.toolTip = L("Kapat (Esc)")
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        closeButton.frame = NSRect(x: 6, y: frame.height - 26, width: 20, height: 20)
        closeButton.autoresizingMask = [.maxXMargin, .minYMargin]
        closeButton.wantsLayer = true
        closeButton.shadow = {
            let s = NSShadow(); s.shadowColor = NSColor.black.withAlphaComponent(0.6); s.shadowBlurRadius = 3; return s
        }()
        addSubview(closeButton)

        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(L("Sabitlenmiş ekran görüntüsü"))
        setAccessibilityHelp(L("Sürükleyerek taşıyın, kaydırarak boyutlandırın. Sağ tık seçenekleri açar."))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) kullanılmıyor") }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: bounds)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        super.mouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.004 : event.scrollingDeltaY * 0.05
        onResize?(1 + delta, convert(event.locationInWindow, from: nil))
    }

    override func magnify(with event: NSEvent) {
        onResize?(1 + event.magnification, convert(event.locationInWindow, from: nil))
    }

    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }

    @objc private func closeClicked() { onClose?() }
}
