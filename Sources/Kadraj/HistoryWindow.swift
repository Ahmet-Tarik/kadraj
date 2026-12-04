import AppKit
import ImageIO

/// Yakalama geçmişi: kayıt klasöründeki görüntüler, en yeni en başta, küçük resim ızgarası.
///
/// Çift tıklama: düzenleyicide açar (Kaydet aynı dosyanın üzerine yazar). Sağ tık: Kopyala,
/// Düzenle, Sabitle, Finder'da Göster, Çöp Sepetine Taşı. Küçük resimler başka uygulamalara
/// sürüklenebilir. Klasör değişince (yeni yakalama, silme) kendiliğinden yenilenir.
final class HistoryWindowController: NSWindowController, NSWindowDelegate, NSCollectionViewDataSource,
    NSCollectionViewDelegate {
    private static var shared: HistoryWindowController?

    private var items: [URL] = []
    private let collection = NSCollectionView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private let openEditor: (URL) -> Void
    private let pin: (URL) -> Void

    static func show(openEditor: @escaping (URL) -> Void, pin: @escaping (URL) -> Void) {
        let controller = shared ?? HistoryWindowController(openEditor: openEditor, pin: pin)
        shared = controller
        controller.reload()
        NSApp.activate()
        if controller.window?.isVisible != true { controller.window?.center() }
        controller.window?.makeKeyAndOrderFront(nil)
    }

    private init(openEditor: @escaping (URL) -> Void, pin: @escaping (URL) -> Void) {
        self.openEditor = openEditor
        self.pin = pin
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 560),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = L("Geçmiş")
        window.titlebarAppearsTransparent = false
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 480, height: 320)
        super.init(window: window)
        window.delegate = self
        buildUI()
        NotificationCenter.default.addObserver(self, selector: #selector(libraryChanged),
                                               name: .kadrajLibraryChanged, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) kullanılmıyor") }

    // MARK: Arayüz

    private func buildUI() {
        guard let window, let content = window.contentView else { return }

        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: 190, height: 150)
        layout.minimumInteritemSpacing = 14
        layout.minimumLineSpacing = 18
        layout.sectionInset = NSEdgeInsets(top: 16, left: 18, bottom: 18, right: 18)
        collection.collectionViewLayout = layout
        collection.dataSource = self
        collection.delegate = self
        collection.isSelectable = true
        collection.allowsMultipleSelection = false
        collection.backgroundColors = [.clear]
        collection.register(HistoryItem.self, forItemWithIdentifier: HistoryItem.id)
        collection.setDraggingSourceOperationMask(.copy, forLocal: false)
        collection.menu = NSMenu()
        collection.menu?.delegate = self

        let scroll = NSScrollView()
        scroll.documentView = collection
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.stringValue = L("Henüz ekran görüntüsü yok. ⇧⌘2 ile bir bölge yakalayın.")
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        countLabel.font = .systemFont(ofSize: 11)
        countLabel.textColor = .secondaryLabelColor
        let folderButton = NSButton(title: L("Klasörü Aç"), target: self, action: #selector(openFolder))
        folderButton.controlSize = .small
        let footer = NSStackView(views: [countLabel, NSView(), folderButton])
        footer.orientation = .horizontal
        footer.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 12)
        footer.translatesAutoresizingMaskIntoConstraints = false
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(scroll)
        content.addSubview(emptyLabel)
        content.addSubview(separator)
        content.addSubview(footer)
        let top = (window.contentLayoutGuide as? NSLayoutGuide)?.topAnchor ?? content.topAnchor
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: top),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: separator.topAnchor),
            separator.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: footer.topAnchor),
            footer.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: 36),
            emptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
    }

    // MARK: Veri

    /// Kayıt klasöründeki PNG/JPEG dosyaları, değiştirilme tarihine göre (en yeni önce), en fazla 500.
    private func reload() {
        let folder = Output.folder
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                  options: [.skipsHiddenFiles])) ?? []
        items = files
            .filter { ["png", "jpg", "jpeg"].contains($0.pathExtension.lowercased()) }
            .map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
            .prefix(500)
            .map(\.0)
        collection.reloadData()
        emptyLabel.isHidden = !items.isEmpty
        countLabel.stringValue = L("{0} görüntü · {1}", items.count, folder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
    }

    @objc private func libraryChanged() {
        guard window?.isVisible == true else { return }
        reload()
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { items.count }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: HistoryItem.id, for: indexPath) as! HistoryItem
        item.configure(url: items[indexPath.item])
        item.onDoubleClick = { [weak self] url in self?.openEditor(url) }
        return item
    }

    // Sürükleme: dosyanın kendisi
    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        items[indexPath.item] as NSURL
    }

    func collectionView(_ collectionView: NSCollectionView, canDragItemsAt indexPaths: Set<IndexPath>, with event: NSEvent) -> Bool { true }

    // MARK: Eylemler

    private var clickedURL: URL? {
        let point = collection.convert(collection.window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
        if let path = collection.indexPathForItem(at: point) { return items[path.item] }
        return collection.selectionIndexPaths.first.map { items[$0.item] }
    }

    @objc private func copyItem(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL, let image = NSImage(contentsOf: url) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image, url as NSURL])
        Toast.show(title: L("Panoya kopyalandı"), subtitle: nil)
    }

    @objc private func editItem(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        openEditor(url)
    }

    @objc private func pinItem(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        pin(url)
    }

    @objc private func revealItem(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Kalıcı silme değil: Çöp Sepeti'ne taşır (geri alınabilir).
    @objc private func trashItem(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.recycle([url]) { _, error in
            DispatchQueue.main.async {
                if let error {
                    Toast.show(title: L("Taşınamadı"), subtitle: error.localizedDescription)
                } else {
                    self.reload()
                }
            }
        }
    }

    @objc private func openFolder() { NSWorkspace.shared.open(Output.folder) }

    func windowWillClose(_ notification: Notification) {}
}

extension HistoryWindowController: NSMenuDelegate {
    /// Sağ tık menüsü, tıklanan görüntüye göre kurulur.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let url = clickedURL else { return }
        func add(_ title: String, _ action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = url
            menu.addItem(item)
        }
        add(L("Kopyala"), #selector(copyItem(_:)))
        add(L("Düzenle"), #selector(editItem(_:)))
        add(L("Sabitle"), #selector(pinItem(_:)))
        add(L("Finder'da Göster"), #selector(revealItem(_:)))
        menu.addItem(.separator())
        add(L("Çöp Sepetine Taşı"), #selector(trashItem(_:)))
    }
}

/// Izgara hücresi: küçük resim ve tarih.
private final class HistoryItem: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("kadraj.history.item")
    var onDoubleClick: ((URL) -> Void)?
    private var url: URL?
    private let thumb = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private static let cache = NSCache<NSURL, NSImage>()
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.locale = Locale(identifier: Localization.current.rawValue)
        return f
    }()

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.cornerRadius = 10
        root.layer?.cornerCurve = .continuous
        thumb.imageScaling = .scaleProportionallyUpOrDown
        thumb.wantsLayer = true
        thumb.layer?.cornerRadius = 6
        thumb.layer?.masksToBounds = true
        thumb.layer?.borderWidth = 0.5
        thumb.layer?.borderColor = NSColor.separatorColor.cgColor
        thumb.translatesAutoresizingMaskIntoConstraints = false
        // Büyük görüntünün doğal boyutu hücreyi zorlamasın, tarih satırı hep görünsün.
        for o in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            thumb.setContentCompressionResistancePriority(.init(1), for: o)
            thumb.setContentHuggingPriority(.init(1), for: o)
        }
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.lineBreakMode = .byTruncatingMiddle
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        root.addSubview(thumb)
        root.addSubview(label)
        NSLayoutConstraint.activate([
            thumb.topAnchor.constraint(equalTo: root.topAnchor, constant: 6),
            thumb.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 6),
            thumb.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -6),
            thumb.bottomAnchor.constraint(equalTo: label.topAnchor, constant: -6),
            label.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -4),
            label.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -4),
        ])
        view = root
    }

    override var isSelected: Bool {
        didSet {
            view.layer?.backgroundColor = isSelected ? NSColor.controlAccentColor.withAlphaComponent(0.25).cgColor : nil
        }
    }

    func configure(url: URL) {
        self.url = url
        let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        label.stringValue = date.map(Self.formatter.string(from:)) ?? url.lastPathComponent
        view.setAccessibilityLabel(label.stringValue)
        if let cached = Self.cache.object(forKey: url as NSURL) {
            thumb.image = cached
            return
        }
        thumb.image = nil
        // Küçük resim arka planda, ImageIO ile (büyük görüntüyü tamamen açmadan).
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceThumbnailMaxPixelSize: 400,
                                            kCGImageSourceCreateThumbnailWithTransform: true]
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return }
            let image = NSImage(cgImage: cg, size: .zero)
            Self.cache.setObject(image, forKey: url as NSURL)
            DispatchQueue.main.async {
                guard self?.url == url else { return }
                self?.thumb.image = image
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount == 2, let url { onDoubleClick?(url) }
    }
}
