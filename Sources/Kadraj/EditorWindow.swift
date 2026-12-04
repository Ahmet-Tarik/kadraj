import AppKit

/// ⌘ kısayollarını (geri al, kopyala, kaydet, yakınlaştır…) ana menü olmadan yakalayan pencere.
final class EditorWindow: NSWindow {
    var keyEquivalentHandler: ((NSEvent) -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if keyEquivalentHandler?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// Ekran görüntüsünü düzenleme penceresi: araçlar başlık çubuğunda, altında tuval.
final class EditorWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    private static var openEditors: [EditorWindowController] = []

    private let canvas: CanvasView
    private let pixelScale: CGFloat
    /// Görüntü bir dosyadan geldiyse Kaydet onun üzerine yazar.
    private let fileURL: URL?
    /// Kopyalanan/kaydedilen son hâli bildirir (dosya adresiyle).
    private let onExport: ((CGImage, URL?) -> Void)?

    private var toolControl: NSSegmentedControl!
    private var colorButton: NSButton!
    private var backdropButton: NSButton!
    private var redactButton: NSButton!
    private var sizeControl: NSSegmentedControl!
    private var undoButton: NSButton!
    private var redoButton: NSButton!
    private var hexLabel: NSTextField!
    private var hexCaption: NSTextField!
    private var zoomLabel: NSTextField!
    private var sizeLabel: NSTextField!

    private static let colors: [(String, NSColor)] = [
        (L("Kırmızı"), .systemRed), (L("Turuncu"), .systemOrange), (L("Sarı"), .systemYellow),
        (L("Yeşil"), .systemGreen), (L("Mavi"), .systemBlue), (L("Mor"), .systemPurple),
        (L("Pembe"), .systemPink), (L("Siyah"), .black), (L("Beyaz"), .white),
    ]
    private static let sizes: [(String, CGFloat)] = [(L("İnce"), 0.6), (L("Orta"), 1), (L("Kalın"), 1.7)]

    private enum Item {
        static let actions = NSToolbarItem.Identifier("kadraj.actions")
        static let tools = NSToolbarItem.Identifier("kadraj.tools")
        static let style = NSToolbarItem.Identifier("kadraj.style")
        static let history = NSToolbarItem.Identifier("kadraj.history")
        static let info = NSToolbarItem.Identifier("kadraj.info")
    }

    static func open(image: CGImage, pixelScale: CGFloat, on screen: NSScreen,
                     fileURL: URL? = nil, onExport: ((CGImage, URL?) -> Void)? = nil) {
        let controller = EditorWindowController(image: image, pixelScale: pixelScale,
                                                fileURL: fileURL, onExport: onExport)
        openEditors.append(controller)
        controller.present(on: screen)
    }

    private init(image: CGImage, pixelScale: CGFloat, fileURL: URL?, onExport: ((CGImage, URL?) -> Void)?) {
        self.pixelScale = pixelScale
        self.fileURL = fileURL
        self.onExport = onExport
        canvas = CanvasView(renderer: AnnotationRenderer(base: image, pixelScale: pixelScale), pixelScale: pixelScale)
        let window = EditorWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Kadraj"
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 1240, height: 320)
        window.backgroundColor = .underPageBackgroundColor
        super.init(window: window)
        window.delegate = self
        window.keyEquivalentHandler = { [weak self] event in self?.handleKeyEquivalent(event) ?? false }
        buildControls()
        let toolbar = NSToolbar(identifier: "kadraj.editor")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        layoutCanvas()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) kullanılmıyor") }

    // MARK: Denetimler

    private func buildControls() {
        toolControl = NSSegmentedControl(
            images: Tool.allCases.map { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: $0.title)! },
            trackingMode: .selectOne, target: self, action: #selector(toolChanged)
        )
        for t in Tool.allCases {
            toolControl.setToolTip(t.title, forSegment: t.rawValue)
            toolControl.setWidth(26, forSegment: t.rawValue)
        }
        toolControl.segmentStyle = .separated
        toolControl.selectedSegment = canvas.tool.rawValue

        colorButton = NSButton(image: Self.swatch(canvas.color, size: 18), target: self, action: #selector(showColorMenu))
        colorButton.isBordered = false
        colorButton.toolTip = L("Renk")
        colorButton.setAccessibilityLabel(L("Renk: Kırmızı"))

        sizeControl = NSSegmentedControl(
            images: [1.5, 3, 5].map { Self.lineImage(width: $0) },
            trackingMode: .selectOne, target: self, action: #selector(sizeChanged)
        )
        for (i, s) in Self.sizes.enumerated() {
            sizeControl.setToolTip(L("Kalınlık: {0}", s.0), forSegment: i)
            sizeControl.image(forSegment: i)?.accessibilityDescription = L("Kalınlık: {0}", s.0)
        }
        sizeControl.selectedSegment = 1

        redactButton = iconButton("eye.slash.circle", tip: L("Hassas bilgileri gizle (e-posta, telefon, kart, IBAN, IP)"),
                                  action: #selector(redactSensitive))
        backdropButton = iconButton("rectangle.inset.filled", tip: L("Arka plan: paylaşım için zemin ve gölge"),
                                    action: #selector(showBackdropMenu))
        backdropButton.setAccessibilityLabel(L("Arka plan: {0}", L("yok")))

        undoButton = iconButton("arrow.uturn.backward", tip: L("Geri al (⌘Z)"), action: #selector(undo))
        redoButton = iconButton("arrow.uturn.forward", tip: L("Yinele (⇧⌘Z)"), action: #selector(redo))

        hexLabel = infoLabel("—", bold: true)
        hexCaption = infoLabel(L("Tab: kopyala"), bold: false)
        zoomLabel = infoLabel("", bold: true)
        hexLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 62).isActive = true
        zoomLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 38).isActive = true

        canvas.onToolChange = { [weak self] t in self?.toolControl.selectedSegment = t.rawValue }
        canvas.onHistoryChange = { [weak self] in self?.updateButtons() }
        canvas.onSelectionChange = { [weak self] in self?.syncStyleWithSelection() }
        canvas.onCancel = { [weak self] in self?.window?.close() }
        canvas.onSizeChange = { [weak self] size in
            guard let self else { return }
            self.sizeLabel?.stringValue = self.sizeText(size)
        }
        canvas.onInfoChange = { [weak self] hex, zoom in
            self?.hexLabel.stringValue = hex ?? "—"
            self?.zoomLabel.stringValue = "\(zoom)%"
        }
        updateButtons()
    }

    private func layoutCanvas() {
        guard let window, let content = window.contentView else { return }
        canvas.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(canvas)
        let top = (window.contentLayoutGuide as? NSLayoutGuide)?.topAnchor ?? content.topAnchor
        NSLayoutConstraint.activate([
            canvas.topAnchor.constraint(equalTo: top),
            canvas.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Item.actions, Item.tools, Item.style, Item.history, Item.info, .flexibleSpace, .space]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Item.actions, .space, Item.tools, Item.style, Item.history, .flexibleSpace, Item.info]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        switch id {
        case Item.actions:
            let copy = iconButton("doc.on.doc", tip: L("Kopyala ve kapat (⌘C)"), action: #selector(copyAndClose))
            let save = iconButton("square.and.arrow.down", tip: L("Kaydet ve kapat (⌘S)"), action: #selector(saveAndClose))
            let pin = iconButton("pin", tip: L("Ekrana sabitle (⌘P)"), action: #selector(pinAndClose))
            item.view = hstack([copy, save, pin], spacing: 2)
            item.label = L("Dışa aktar")
        case Item.tools:
            item.view = toolControl
            item.label = L("Araçlar")
            item.visibilityPriority = .high
        case Item.style:
            item.view = hstack([colorButton, sizeControl, redactButton, backdropButton], spacing: 8)
            item.label = L("Stil")
            item.visibilityPriority = .high
        case Item.history:
            item.view = hstack([undoButton, redoButton], spacing: 2)
            item.label = L("Geçmiş")
        case Item.info:
            sizeLabel = infoLabel(sizeText(canvas.renderer.size), bold: true)
            let colorBox = vstack([hexLabel, hexCaption])
            let sizeBox = vstack([sizeLabel, infoLabel(L("Boyut"), bold: false)])
            let zoomBox = vstack([zoomLabel, infoLabel(L("Yakınlaştırma"), bold: false)])
            item.view = hstack([colorBox, separator(), sizeBox, separator(), zoomBox], spacing: 10)
            item.label = L("Bilgi")
            item.visibilityPriority = .high
        default:
            return nil
        }
        return item
    }

    private func iconButton(_ symbol: String, tip: String, action: Selector) -> NSButton {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)!.withSymbolConfiguration(config)!
        let b = NSButton(image: image, target: self, action: action)
        b.bezelStyle = .texturedRounded
        b.isBordered = false
        b.toolTip = tip
        b.widthAnchor.constraint(equalToConstant: 30).isActive = true
        b.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return b
    }

    private func sizeText(_ size: CGSize) -> String {
        "\(Int((size.width / pixelScale).rounded()))×\(Int((size.height / pixelScale).rounded())) pt"
    }

    private func infoLabel(_ text: String, bold: Bool) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = bold ? .monospacedDigitSystemFont(ofSize: 12, weight: .semibold) : .systemFont(ofSize: 10)
        l.textColor = bold ? .labelColor : .secondaryLabelColor
        return l
    }

    private func hstack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .horizontal
        s.spacing = spacing
        s.alignment = .centerY
        return s
    }

    private func vstack(_ views: [NSView]) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = 0
        return s
    }

    private func separator() -> NSView {
        let v = NSBox()
        v.boxType = .separator
        v.heightAnchor.constraint(equalToConstant: 24).isActive = true
        return v
    }

    private static func swatch(_ color: NSColor, size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let path = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
            color.setFill()
            path.fill()
            NSColor.white.withAlphaComponent(0.7).setStroke()
            path.lineWidth = 1.5
            path.stroke()
            return true
        }
    }

    private static func lineImage(width: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 14), flipped: false) { rect in
            let path = NSBezierPath()
            path.move(to: NSPoint(x: 2, y: rect.midY))
            path.line(to: NSPoint(x: rect.maxX - 2, y: rect.midY))
            path.lineWidth = width
            path.lineCapStyle = .round
            NSColor.black.setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }

    private func present(on screen: NSScreen) {
        guard let window else { return }
        let imagePoints = NSSize(width: canvas.renderer.size.width / pixelScale,
                                 height: canvas.renderer.size.height / pixelScale)
        let toolbarHeight: CGFloat = 52
        let pad: CGFloat = 32
        let visible = screen.visibleFrame
        let maxW = visible.width * 0.9, maxH = visible.height * 0.9 - toolbarHeight
        let fit = min(1, maxW / (imagePoints.width + pad), maxH / (imagePoints.height + pad))
        let contentSize = NSSize(
            width: max(imagePoints.width * fit + pad, 1260),
            height: max(imagePoints.height * fit + pad, 240) + toolbarHeight
        )
        window.setContentSize(contentSize)
        let frame = window.frame
        window.setFrameOrigin(NSPoint(x: visible.midX - frame.width / 2, y: visible.midY - frame.height / 2))

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
        zoomLabel.stringValue = "\(canvas.zoomPercent)%"
    }

    private func updateButtons() {
        undoButton.isEnabled = canvas.canUndo
        redoButton.isEnabled = canvas.canRedo
    }

    /// Bir nesne seçilince renk ve kalınlık denetimleri onun değerlerini gösterir.
    private func syncStyleWithSelection() {
        guard let a = canvas.selectedAnnotation else {
            colorButton.image = Self.swatch(canvas.color, size: 18)
            return
        }
        colorButton.image = Self.swatch(a.color, size: 18)
        let level = a.lineWidth / (4 * pixelScale)
        let nearest = Self.sizes.indices.min { abs(Self.sizes[$0].1 - level) < abs(Self.sizes[$1].1 - level) } ?? 1
        sizeControl.selectedSegment = nearest
    }

    // MARK: Eylemler

    @objc private func toolChanged() {
        if let t = Tool(rawValue: toolControl.selectedSegment) { canvas.tool = t }
        window?.makeFirstResponder(canvas)
    }

    @objc private func showColorMenu() {
        let menu = NSMenu()
        for (i, c) in Self.colors.enumerated() {
            let item = NSMenuItem(title: c.0, action: #selector(colorPicked(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i
            item.image = Self.swatch(c.1, size: 14)
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: colorButton.bounds.height + 4), in: colorButton)
    }

    @objc private func colorPicked(_ sender: NSMenuItem) {
        let color = Self.colors[sender.tag].1
        canvas.applyColor(color)
        colorButton.image = Self.swatch(color, size: 18)
        colorButton.setAccessibilityLabel(L("Renk: {0}", Self.colors[sender.tag].0))
        window?.makeFirstResponder(canvas)
    }

    @objc private func sizeChanged() {
        canvas.applySize(Self.sizes[sizeControl.selectedSegment].1)
        window?.makeFirstResponder(canvas)
    }

    /// Geliştirici testi: örnek elips, fosforlu kalem, ok ve kırpma ile seçili bir kutu.
    static func debugDemo() {
        guard let c = openEditors.last?.canvas else { return }
        let s = c.pixelScale
        func a(_ k: Tool, _ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ color: NSColor) -> Annotation {
            Annotation(kind: k, start: CGPoint(x: x1, y: y1), end: CGPoint(x: x2, y: y2), color: color,
                       lineWidth: 4 * s, fontSize: 20 * s)
        }
        c.debugLoad([
            a(.highlight, 40, 230, 520, 230, .systemYellow),
            a(.ellipse, 560, 170, 900, 290, .systemRed),
            a(.rect, 40, 420, 700, 560, .systemBlue),
            a(.arrow, 1000, 700, 760, 520, .systemRed),
        ], crop: CGRect(x: 0, y: 120, width: 1300, height: 900), select: 2)
    }

    /// Geliştirici testi: son açılan düzenleyiciye arka plan uygular.
    static func debugSetBackdrop(_ b: Backdrop) {
        openEditors.last?.canvas.backdrop = b
    }

    @objc private func showBackdropMenu() {
        let menu = NSMenu()
        let none = NSMenuItem(title: "Yok", action: #selector(backdropPicked(_:)), keyEquivalent: "")
        none.target = self
        none.tag = -1
        none.state = canvas.backdrop == nil ? .on : .off
        menu.addItem(none)
        menu.addItem(.separator())
        for (i, b) in Backdrop.presets.enumerated() {
            let item = NSMenuItem(title: b.name, action: #selector(backdropPicked(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i
            item.image = Self.gradientSwatch(b)
            item.state = canvas.backdrop == b ? .on : .off
            menu.addItem(item)
        }
        // Oran: sosyal medya için hazır boyutlar
        menu.addItem(.separator())
        let ratioHeader = NSMenuItem(title: L("Oran"), action: nil, keyEquivalent: "")
        ratioHeader.isEnabled = false
        menu.addItem(ratioHeader)
        for (i, aspect) in Backdrop.aspects.enumerated() {
            let title = aspect.0
            let item = NSMenuItem(title: title, action: #selector(aspectPicked(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i
            item.indentationLevel = 1
            item.state = canvas.backdropAspect == aspect.1 ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: backdropButton.bounds.height + 4), in: backdropButton)
    }

    @objc private func aspectPicked(_ sender: NSMenuItem) {
        canvas.backdropAspect = Backdrop.aspects[sender.tag].1
        // Oran yalnızca arka planla anlamlı: yoksa ilkini seç.
        if canvas.backdrop == nil, canvas.backdropAspect != nil {
            canvas.backdrop = Backdrop.presets[0]
            backdropButton.contentTintColor = .controlAccentColor
        }
        window?.makeFirstResponder(canvas)
    }

    /// Hassas bilgileri bulup pikselleştirir (tek adımda geri alınabilir).
    @objc private func redactSensitive() {
        redactButton.isEnabled = false
        let image = canvas.renderer.base
        Task { @MainActor in
            let matches = await SensitiveDetector.detect(in: image)
            redactButton.isEnabled = true
            guard !matches.isEmpty else {
                Toast.show(title: L("Hassas bilgi bulunamadı"), subtitle: L("E-posta, telefon, kart numarası, IBAN ve IP adresi arandı"))
                return
            }
            canvas.addRedactions(matches.map(\.rect))
            Toast.show(title: L("{0} hassas bilgi gizlendi", matches.count), subtitle: L("Geri almak için ⌘Z"))
        }
    }

    @objc private func backdropPicked(_ sender: NSMenuItem) {
        canvas.backdrop = sender.tag < 0 ? nil : Backdrop.presets[sender.tag]
        backdropButton.contentTintColor = canvas.backdrop == nil ? nil : .controlAccentColor
        backdropButton.setAccessibilityLabel(L("Arka plan: {0}", canvas.backdrop?.name ?? L("yok")))
        window?.makeFirstResponder(canvas)
    }

    private static func gradientSwatch(_ b: Backdrop) -> NSImage {
        NSImage(size: NSSize(width: 22, height: 14), flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
            NSGradient(starting: b.top, ending: b.bottom)?.draw(in: path, angle: -45)
            NSColor.black.withAlphaComponent(0.2).setStroke()
            path.lineWidth = 0.5
            path.stroke()
            return true
        }
    }

    @objc private func pinAndClose() {
        guard let image = canvas.renderedImage() else { return }
        onExport?(image, fileURL)
        PinWindowController.pin(image, pixelScale: pixelScale, near: window?.screen ?? ScreenCapture.screenUnderMouse())
        window?.close()
    }

    @objc private func undo() { canvas.undo() }
    @objc private func redo() { canvas.redo() }

    @objc private func copyAndClose() {
        guard let image = canvas.renderedImage() else { return }
        Output.copyToPasteboard(image, scale: pixelScale)
        onExport?(image, fileURL)
        Toast.show(image: image, title: L("Panoya kopyalandı"), subtitle: nil)
        window?.close()
    }

    @objc private func saveAndClose() {
        guard let image = canvas.renderedImage() else { return }
        Output.copyToPasteboard(image, scale: pixelScale)
        let url = Output.save(image, to: fileURL, scale: pixelScale)
        onExport?(image, url ?? fileURL)
        Toast.show(image: image, title: url != nil ? L("Kaydedildi") : L("Kaydedilemedi"),
                   subtitle: url != nil ? L("Panoya da kopyalandı") : L("Görüntü panoda; klasöre yazma iznini kontrol edin"))
        window?.close()
    }

    private func handleKeyEquivalent(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command), !canvas.isEditingText,
              let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        let code = event.keyCode
        // Yakınlaştırma: farklı klavye düzenlerinde +/− tuşları değişebildiği için tuş kodlarına da bak.
        if key == "+" || key == "=" || code == 24 || code == 69 { canvas.zoomIn(); return true }
        if key == "-" || code == 27 || code == 78 || code == 44 { canvas.zoomOut(); return true }
        switch (key, flags.contains(.shift)) {
        case ("0", false): canvas.zoomToFit()
        case ("1", false): canvas.zoomToActualSize()
        case ("z", false): undo()
        case ("z", true): redo()
        case ("c", false): copyAndClose()
        case ("s", false): saveAndClose()
        case ("p", false): pinAndClose()
        case ("w", false): window?.close()
        default: return false
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        Self.openEditors.removeAll { $0 === self }
    }
}
