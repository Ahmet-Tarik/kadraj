import AppKit
import Carbon

/// Ayarlar penceresi: her iş için kısayolu kutuya tıklayıp yeni tuşlara basarak değiştirme.
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private static var shared: SettingsWindowController?

    /// Kısayolları yeniden kaydeder ve kaydedilemeyenleri döndürür.
    private let reregister: () -> Set<HotKeyAction>
    private var fields: [HotKeyAction: ShortcutField] = [:]
    private var warnings: [HotKeyAction: NSTextField] = [:]
    private let folderLabel = NSTextField(labelWithString: "")

    static func show(reregister: @escaping () -> Set<HotKeyAction>) {
        let controller = shared ?? SettingsWindowController(reregister: reregister)
        shared = controller
        controller.refresh(failed: reregister())
        NSApp.activate(ignoringOtherApps: true)
        controller.window?.center()
        controller.window?.makeKeyAndOrderFront(nil)
    }

    private init(reregister: @escaping () -> Set<HotKeyAction>) {
        self.reregister = reregister
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 590, height: 600),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = L("Kadraj Ayarları")
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        buildUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) kullanılmıyor") }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        // Dil
        let languageHeading = NSTextField(labelWithString: L("Dil"))
        languageHeading.font = .systemFont(ofSize: 15, weight: .semibold)
        let languagePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        languagePopup.addItem(withTitle: L("Sistem dili"))
        languagePopup.lastItem?.representedObject = nil
        languagePopup.menu?.addItem(.separator())
        for language in Language.allCases {
            languagePopup.addItem(withTitle: language.nativeName)
            languagePopup.lastItem?.representedObject = language.rawValue
        }
        if let choice = Localization.choice,
           let index = languagePopup.itemArray.firstIndex(where: { ($0.representedObject as? String) == choice.rawValue }) {
            languagePopup.selectItem(at: index)
        } else {
            languagePopup.selectItem(at: 0)
        }
        languagePopup.target = self
        languagePopup.action = #selector(languageChanged(_:))
        languagePopup.setAccessibilityLabel(L("Dil"))
        let languageNote = NSTextField(labelWithString: L("Değiştirince Kadraj yeni dilde yeniden açılır."))
        languageNote.font = .systemFont(ofSize: 11)
        languageNote.textColor = .secondaryLabelColor
        let languageRow = NSStackView(views: [languagePopup, languageNote])
        languageRow.orientation = .horizontal
        languageRow.spacing = 10
        let languageSeparator = NSBox()
        languageSeparator.boxType = .separator

        let heading = NSTextField(labelWithString: L("Kısayollar"))
        heading.font = .systemFont(ofSize: 15, weight: .semibold)
        let hint = NSTextField(wrappingLabelWithString:
            L("Kutuya tıklayın ve yeni tuş birleşimine basın. En az bir ⌘, ⌥ ya da ⌃ tuşu gerekir (F tuşları tek başına olabilir). Esc: vazgeç · Sil (⌫): kısayolu kaldır."))
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor

        var rows: [[NSView]] = []
        for action in HotKeyAction.allCases {
            let label = NSTextField(labelWithString: action.title)
            label.alignment = .right
            let field = ShortcutField()
            field.setAccessibilityLabel(L("{0} kısayolu", action.title))
            field.onChange = { [weak self] shortcut in
                ShortcutStore.set(shortcut, for: action)
                self?.refresh(failed: nil)
            }
            field.onRecordingChange = { [weak self] recording in
                if recording {
                    // Kayıt sırasında mevcut kısayollar tetiklenmesin.
                    HotKeyCenter.shared.unregisterAll()
                } else {
                    self?.refresh(failed: self?.reregister())
                }
            }
            let warning = NSTextField(labelWithString: "")
            warning.font = .systemFont(ofSize: 11)
            warning.textColor = .systemRed
            fields[action] = field
            warnings[action] = warning
            rows.append([label, field, warning])
        }

        let grid = NSGridView(views: rows)
        grid.rowSpacing = 10
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline

        let reset = NSButton(title: L("Varsayılanlara Dön"), target: self, action: #selector(resetDefaults))

        // --- Genel sekmesi: dil ve kaydetme
        let savingHeading = NSTextField(labelWithString: L("Kaydetme"))
        savingHeading.font = .systemFont(ofSize: 15, weight: .semibold)

        let formatPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for format in Preferences.ImageFormat.allCases {
            formatPopup.addItem(withTitle: format.title)
            formatPopup.lastItem?.representedObject = format.rawValue
        }
        formatPopup.selectItem(withTitle: Preferences.format.title)
        formatPopup.target = self
        formatPopup.action = #selector(formatChanged(_:))
        let formatNote = NSTextField(labelWithString: L("PNG kayıpsızdır; JPEG daha küçük dosya verir."))
        formatNote.font = .systemFont(ofSize: 11)
        formatNote.textColor = .secondaryLabelColor
        let formatRow = NSStackView(views: [formatPopup, formatNote])
        formatRow.spacing = 10

        let oneX = NSButton(checkboxWithTitle: L("Retina görüntüleri 1x boyutunda kaydet ve kopyala"),
                            target: self, action: #selector(oneXChanged(_:)))
        oneX.state = Preferences.saveAtOneX ? .on : .off
        let autoSave = NSButton(checkboxWithTitle: L("Her yakalamayı klasöre kaydet"), target: self,
                                action: #selector(autoSaveChanged(_:)))
        autoSave.state = Preferences.autoSave ? .on : .off
        let autoCopy = NSButton(checkboxWithTitle: L("Her yakalamayı panoya kopyala"), target: self,
                                action: #selector(autoCopyChanged(_:)))
        autoCopy.state = Preferences.autoCopy ? .on : .off
        let showClicks = NSButton(checkboxWithTitle: L("Ekran kaydında tıklamaları göster"), target: self,
                                  action: #selector(showClicksChanged(_:)))
        showClicks.state = Preferences.showClicks ? .on : .off

        folderLabel.lineBreakMode = .byTruncatingMiddle
        folderLabel.textColor = .secondaryLabelColor
        folderLabel.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        updateFolderLabel()
        let chooseFolder = NSButton(title: L("Değiştir…"), target: self, action: #selector(chooseFolder))
        let resetFolder = NSButton(title: L("Varsayılan"), target: self, action: #selector(resetFolder))
        let folderRow = NSStackView(views: [folderLabel, chooseFolder, resetFolder])
        folderRow.spacing = 8

        let translatePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        translatePopup.addItem(withTitle: L("Uygulama dili ({0})", Localization.current.nativeName))
        translatePopup.menu?.addItem(.separator())
        for language in Language.allCases {
            translatePopup.addItem(withTitle: language.nativeName)
            translatePopup.lastItem?.representedObject = language.rawValue
        }
        if let chosen = Preferences.translationTarget {
            translatePopup.selectItem(withTitle: chosen.nativeName)
        } else {
            translatePopup.selectItem(at: 0)
        }
        translatePopup.target = self
        translatePopup.action = #selector(translationTargetChanged(_:))

        let savingGrid = NSGridView(views: [
            [NSTextField(labelWithString: L("Biçim:")), formatRow],
            [NSGridCell.emptyContentView, oneX],
            [NSGridCell.emptyContentView, autoSave],
            [NSGridCell.emptyContentView, autoCopy],
            [NSGridCell.emptyContentView, showClicks],
            [NSTextField(labelWithString: L("Çeviri dili:")), translatePopup],
            [NSTextField(labelWithString: L("Klasör:")), folderRow],
        ])
        savingGrid.rowSpacing = 10
        savingGrid.columnSpacing = 10
        savingGrid.column(at: 0).xPlacement = .trailing
        savingGrid.rowAlignment = .firstBaseline

        let general = NSStackView(views: [languageHeading, languageRow, languageSeparator, savingHeading, savingGrid])
        general.orientation = .vertical
        general.alignment = .leading
        general.spacing = 14
        general.edgeInsets = NSEdgeInsets(top: 18, left: 22, bottom: 18, right: 22)
        general.setCustomSpacing(8, after: languageHeading)
        general.setCustomSpacing(18, after: languageRow)
        general.setCustomSpacing(18, after: languageSeparator)
        general.setCustomSpacing(10, after: savingHeading)

        // --- Kısayollar sekmesi
        let shortcuts = NSStackView(views: [heading, hint, grid, reset])
        shortcuts.orientation = .vertical
        shortcuts.alignment = .leading
        shortcuts.spacing = 14
        shortcuts.edgeInsets = NSEdgeInsets(top: 18, left: 22, bottom: 18, right: 22)
        shortcuts.setCustomSpacing(6, after: heading)
        shortcuts.setCustomSpacing(20, after: hint)
        shortcuts.setCustomSpacing(20, after: grid)

        let tabs = NSTabView()
        for (title, view) in [(L("Genel"), general), (L("Kısayollar"), shortcuts)] {
            let item = NSTabViewItem()
            item.label = title
            let holder = NSView()
            view.translatesAutoresizingMaskIntoConstraints = false
            holder.addSubview(view)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: holder.topAnchor),
                view.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
                view.trailingAnchor.constraint(lessThanOrEqualTo: holder.trailingAnchor),
            ])
            item.view = holder
            tabs.addTabViewItem(item)
        }
        tabs.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(tabs)
        NSLayoutConstraint.activate([
            tabs.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            tabs.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            tabs.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            tabs.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            hint.widthAnchor.constraint(equalToConstant: 500),
            languageSeparator.widthAnchor.constraint(equalToConstant: 500),
            folderLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 260),
        ])
    }

    /// Alanları kayıtlı kısayollarla günceller; `failed` verilirse uyarıları da.
    private func refresh(failed: Set<HotKeyAction>?) {
        for action in HotKeyAction.allCases {
            fields[action]?.shortcut = ShortcutStore.shortcut(for: action)
            if let failed {
                warnings[action]?.stringValue = failed.contains(action)
                    ? L("Başka bir uygulama kullanıyor") : ""
            }
        }
    }

    @objc private func formatChanged(_ sender: NSPopUpButton) {
        if let raw = sender.selectedItem?.representedObject as? String, let f = Preferences.ImageFormat(rawValue: raw) {
            Preferences.format = f
        }
    }

    @objc private func oneXChanged(_ sender: NSButton) { Preferences.saveAtOneX = sender.state == .on }
    @objc private func autoSaveChanged(_ sender: NSButton) { Preferences.autoSave = sender.state == .on }
    @objc private func autoCopyChanged(_ sender: NSButton) { Preferences.autoCopy = sender.state == .on }
    @objc private func translationTargetChanged(_ sender: NSPopUpButton) {
        Preferences.translationTarget = (sender.selectedItem?.representedObject as? String).flatMap(Language.init(rawValue:))
    }
    @objc private func showClicksChanged(_ sender: NSButton) { Preferences.showClicks = sender.state == .on }

    private func updateFolderLabel() {
        folderLabel.stringValue = Preferences.saveFolder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        folderLabel.toolTip = Preferences.saveFolder.path
    }

    @objc private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = Preferences.saveFolder
        panel.prompt = L("Seç")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Preferences.saveFolder = url
        updateFolderLabel()
        NotificationCenter.default.post(name: .kadrajLibraryChanged, object: nil)
    }

    @objc private func resetFolder() {
        Preferences.resetSaveFolder()
        updateFolderLabel()
        NotificationCenter.default.post(name: .kadrajLibraryChanged, object: nil)
    }

    @objc private func languageChanged(_ sender: NSPopUpButton) {
        let code = sender.selectedItem?.representedObject as? String
        let new = code.flatMap(Language.init(rawValue:))
        guard new != Localization.choice else { return }
        Localization.choice = new
        // Menüler ve pencereler açılışta kurulduğu için yeni dil yeniden açılınca geçerli olur.
        relaunchApp()
    }

    @objc private func resetDefaults() {
        ShortcutStore.resetAll()
        refresh(failed: reregister())
    }

    func windowWillClose(_ notification: Notification) {
        window?.makeFirstResponder(nil)
    }
}

/// Tıklanınca kayda geçen ve basılan tuş birleşimini kısayol olarak alan kutu.
final class ShortcutField: NSView {
    var shortcut: Shortcut? { didSet { needsDisplay = true } }
    var onChange: ((Shortcut?) -> Void)?
    var onRecordingChange: ((Bool) -> Void)?

    private var recording = false {
        didSet {
            guard recording != oldValue else { return }
            liveModifiers = 0
            needsDisplay = true
            onRecordingChange?(recording)
        }
    }
    private var liveModifiers = 0

    override var intrinsicContentSize: NSSize { NSSize(width: 170, height: 24) }

    // Sesli okuyucu: düğme gibi davranır, değeri güncel kısayoldur.
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityValue() -> Any? { recording ? L("Kısayola basın") : (shortcut?.display ?? L("Yok")) }
    override func accessibilityPerformPress() -> Bool {
        window?.makeFirstResponder(self)
        recording = true
        return true
    }
    override var acceptsFirstResponder: Bool { true }
    override var firstBaselineOffsetFromTop: CGFloat { 16 }

    override func mouseDown(with event: NSEvent) {
        if recording {
            window?.makeFirstResponder(nil)
        } else {
            window?.makeFirstResponder(self)
            recording = true
        }
    }

    override func resignFirstResponder() -> Bool {
        recording = false
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard recording else { return super.keyDown(with: event) }
        handle(event)
    }

    /// ⌘'li birleşimler keyDown'dan önce buraya gelir.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording, event.type == .keyDown else { return false }
        handle(event)
        return true
    }

    override func flagsChanged(with event: NSEvent) {
        guard recording else { return }
        liveModifiers = Shortcut.carbonModifiers(from: event.modifierFlags)
        needsDisplay = true
    }

    private func handle(_ event: NSEvent) {
        let code = Int(event.keyCode)
        let mods = Shortcut.carbonModifiers(from: event.modifierFlags)
        if code == kVK_Escape && mods == 0 {
            window?.makeFirstResponder(nil)
            return
        }
        if (code == kVK_Delete || code == kVK_ForwardDelete) && mods == 0 {
            shortcut = nil
            onChange?(nil)
            window?.makeFirstResponder(nil)
            return
        }
        let hasStrongModifier = mods & (cmdKey | optionKey | controlKey) != 0
        guard hasStrongModifier || Shortcut.functionKeys[code] != nil else {
            NSSound.beep()
            return
        }
        let new = Shortcut(keyCode: code, carbonModifiers: mods)
        shortcut = new
        onChange?(new)
        window?.makeFirstResponder(nil)
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        (recording ? NSColor.controlAccentColor.withAlphaComponent(0.12) : NSColor.controlBackgroundColor).setFill()
        path.fill()
        (recording ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        path.lineWidth = recording ? 2 : 1
        path.stroke()

        let text: String
        let color: NSColor
        if recording {
            text = liveModifiers != 0 ? Shortcut.modifierSymbols(liveModifiers) + "…" : L("Kısayola basın…")
            color = .controlAccentColor
        } else if let shortcut {
            text = shortcut.display
            color = .labelColor
        } else {
            text = L("Yok")
            color = .tertiaryLabelColor
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: color,
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        (text as NSString).draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2),
                                withAttributes: attrs)
    }
}
