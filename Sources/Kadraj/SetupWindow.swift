import AppKit
import ApplicationServices
import ServiceManagement

/// Kurulum ve izinler penceresi: ilk açılışta (ya da gerekli izin yoksa) görünür, menüden
/// her zaman açılabilir. İzinlerin durumu canlı güncellenir; her satırın tek düğmesi doğru
/// Sistem Ayarları sayfasını açar.
final class SetupWindowController: NSWindowController, NSWindowDelegate {
    private static var shared: SetupWindowController?
    private static let shownKey = "setup.shown"

    private var timer: Timer?
    private var screenRow: PermissionRow!
    private var accessibilityRow: PermissionRow!
    private var restartNote: NSStackView!
    private var loginCheckbox: NSButton!

    /// İlk açılışta ya da ekran kaydı izni yoksa gösterir.
    static func showIfNeeded() {
        // Daha önce kısayol ayarlamış biri ilk kez açmıyordur.
        let hasHistory = UserDefaults.standard.dictionaryRepresentation().keys.contains { $0.hasPrefix("shortcut.") }
        let firstRun = !UserDefaults.standard.bool(forKey: shownKey) && !hasHistory
        if firstRun || !CGPreflightScreenCaptureAccess() { show() }
    }

    static func show() {
        UserDefaults.standard.set(true, forKey: shownKey)
        let controller = shared ?? SetupWindowController()
        shared = controller
        controller.refresh()
        controller.startTimer()
        NSApp.activate(ignoringOtherApps: true)
        controller.window?.center()
        controller.window?.makeKeyAndOrderFront(nil)
    }

    private init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 520),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = L("Kadraj Kurulumu")
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        super.init(window: window)
        window.delegate = self
        buildUI()
        // Pencere içeriğe göre boyutlanır (boşluk kalmasın).
        if let content = window.contentView {
            content.layoutSubtreeIfNeeded()
            window.setContentSize(NSSize(width: 500, height: content.fittingSize.height))
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) kullanılmıyor") }

    // MARK: Arayüz

    private func buildUI() {
        guard let content = window?.contentView else { return }

        let icon = NSImageView(image: NSApp.applicationIconImage ?? NSImage())
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant: 64).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 64).isActive = true

        let title = NSTextField(labelWithString: L("Kadraj'ı hazırlayalım"))
        title.font = .systemFont(ofSize: 22, weight: .bold)
        let subtitle = NSTextField(wrappingLabelWithString:
            L("Ekran görüntüsü alabilmek için macOS'tan izin gerekiyor. İzinler bir kez verilir; Kadraj güncellense de kalır."))
        subtitle.font = .systemFont(ofSize: 13)
        subtitle.textColor = .secondaryLabelColor

        screenRow = PermissionRow(
            symbol: "rectangle.dashed.badge.record",
            title: L("Ekran Kaydı"),
            detail: L("Ekran görüntüsü almak için gerekli."),
            required: true,
            action: { SetupWindowController.openScreenRecordingSettings() }
        )
        accessibilityRow = PermissionRow(
            symbol: "accessibility",
            title: L("Erişilebilirlik"),
            detail: L("Kaydırmalı yakalamada sayfayı otomatik kaydırmak için. Olmadan da elle kaydırabilirsiniz."),
            required: false,
            action: { SetupWindowController.openAccessibilitySettings() }
        )

        // Ekran kaydı izni verildikten sonra macOS çoğu zaman yeniden başlatma ister.
        let note = NSTextField(wrappingLabelWithString: L("İzni verdikten sonra Kadraj'ın yeniden açılması gerekebilir."))
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        let restart = NSButton(title: L("Yeniden Aç"), target: self, action: #selector(relaunch))
        restart.controlSize = .small
        restartNote = NSStackView(views: [note, restart])
        restartNote.orientation = .horizontal
        restartNote.spacing = 8

        let shortcuts = NSTextField(labelWithAttributedString: shortcutSummary())
        shortcuts.lineBreakMode = .byWordWrapping
        shortcuts.maximumNumberOfLines = 0

        loginCheckbox = NSButton(checkboxWithTitle: L("Bilgisayar açılınca Kadraj'ı da aç"), target: self,
                                 action: #selector(toggleLogin))
        let start = NSButton(title: L("Başla"), target: self, action: #selector(closeWindow))
        start.keyEquivalent = "\r"
        start.bezelColor = .controlAccentColor
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let footer = NSStackView(views: [loginCheckbox, spacer, start])
        footer.orientation = .horizontal

        let header = NSStackView(views: [icon, NSStackView.vertical([title, subtitle], spacing: 4)])
        header.orientation = .horizontal
        header.alignment = .top
        header.spacing = 14

        let separator = NSBox()
        separator.boxType = .separator

        let stack = NSStackView(views: [header, screenRow, accessibilityRow, restartNote, separator, shortcuts, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.setCustomSpacing(22, after: header)
        stack.setCustomSpacing(8, after: screenRow)
        stack.setCustomSpacing(18, after: restartNote)
        stack.setCustomSpacing(22, after: shortcuts)
        stack.edgeInsets = NSEdgeInsets(top: 40, left: 28, bottom: 24, right: 28)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        let width: CGFloat = 500 - 56
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            subtitle.widthAnchor.constraint(equalToConstant: width - 78),
            screenRow.widthAnchor.constraint(equalToConstant: width),
            accessibilityRow.widthAnchor.constraint(equalToConstant: width),
            separator.widthAnchor.constraint(equalToConstant: width),
            footer.widthAnchor.constraint(equalToConstant: width),
        ])
    }

    private func shortcutSummary() -> NSAttributedString {
        let result = NSMutableAttributedString(string: L("Kısayollar") + "\n", attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor,
        ])
        let lines: [HotKeyAction] = [.area, .fullScreen, .scrolling, .text]
        for action in lines {
            let keys = ShortcutStore.shortcut(for: action)?.display ?? "—"
            result.append(NSAttributedString(string: keys, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.labelColor,
            ]))
            result.append(NSAttributedString(string: "  \(action.title)\n", attributes: [
                .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor,
            ]))
        }
        result.append(NSAttributedString(string: L("Tümü menü › Ayarlar'dan değiştirilebilir."), attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.tertiaryLabelColor,
        ]))
        return result
    }

    // MARK: Durum

    private func startTimer() {
        timer?.invalidate()
        // İzin Sistem Ayarları'nda verilir; pencere açıkken durum her saniye yenilenir.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }

    private func refresh() {
        let screen = CGPreflightScreenCaptureAccess()
        screenRow.granted = screen
        accessibilityRow.granted = AXIsProcessTrusted()
        restartNote.isHidden = screen
        loginCheckbox.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    static func openScreenRecordingSettings() {
        CGRequestScreenCaptureAccess()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }

    static func openAccessibilitySettings() {
        _ = ScrollCaptureSession.canAutoScroll(prompt: true)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    // MARK: Eylemler

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if loginCheckbox.state == .on { try service.register() } else { try service.unregister() }
        } catch {
            Toast.show(title: L("Başlangıç ayarı değiştirilemedi"), subtitle: error.localizedDescription)
        }
        refresh()
    }

    /// Kadraj'ı kapatıp yeniden açar (ekran kaydı izninin geçerli olması için).
    @objc private func relaunch() { relaunchApp() }

    @objc private func closeWindow() { window?.close() }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
    }
}

/// Tek izin satırı: simge, başlık, açıklama, durum ve "Ayarları Aç" düğmesi.
private final class PermissionRow: NSView {
    var granted = false { didSet { update() } }

    private let required: Bool
    private let status = NSTextField(labelWithString: "")
    private let statusIcon = NSImageView()
    private let button: NSButton
    private let action: () -> Void

    init(symbol: String, title: String, detail: String, required: Bool, action: @escaping () -> Void) {
        self.required = required
        self.action = action
        button = NSButton(title: L("Ayarları Aç"), target: nil, action: nil)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.08).cgColor
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.separatorColor.cgColor

        let config = NSImage.SymbolConfiguration(pointSize: 18, weight: .regular)
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) ?? NSImage())
        icon.contentTintColor = .controlAccentColor
        icon.widthAnchor.constraint(equalToConstant: 28).isActive = true

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        let detailLabel = NSTextField(wrappingLabelWithString: detail)
        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.preferredMaxLayoutWidth = 250

        status.font = .systemFont(ofSize: 11, weight: .medium)
        let statusStack = NSStackView(views: [statusIcon, status])
        statusStack.spacing = 4

        button.target = self
        button.action = #selector(clicked)
        button.controlSize = .regular

        let text = NSStackView.vertical([titleLabel, detailLabel], spacing: 2)
        let right = NSStackView.vertical([statusStack, button], spacing: 6)
        right.alignment = .trailing
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [icon, text, spacer, right])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(title)
        update()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) kullanılmıyor") }

    private func update() {
        let symbol: String
        let color: NSColor
        if granted {
            status.stringValue = L("Açık")
            symbol = "checkmark.circle.fill"
            color = .systemGreen
        } else if required {
            status.stringValue = L("Gerekli")
            symbol = "exclamationmark.circle.fill"
            color = .systemOrange
        } else {
            status.stringValue = L("İsteğe bağlı")
            symbol = "circle.dashed"
            color = .secondaryLabelColor
        }
        statusIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: status.stringValue)
        statusIcon.contentTintColor = color
        status.textColor = color
        button.isHidden = granted
        setAccessibilityValue(status.stringValue)
    }

    @objc private func clicked() { action() }
}

private extension NSStackView {
    static func vertical(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = spacing
        return s
    }
}
