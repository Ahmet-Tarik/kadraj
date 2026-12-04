import AppKit
import Translation
import Carbon
import ServiceManagement
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSMenuDelegate {
    /// Son alınan (ya da düzenlenen) görüntü: menüden yeniden açmak için.
    private struct LastShot {
        var image: CGImage
        var scale: CGFloat
        var url: URL?
    }

    /// Son seçilen bölge: ekranın çerçevesi ve o ekrana göre nokta cinsinden alan.
    private struct LastRegion {
        var screenFrame: CGRect
        var rect: CGRect
    }

    private var statusItem: NSStatusItem!
    private var overlay: SelectionOverlay?
    private var isCapturing = false
    private var lastShot: LastShot?
    private var lastRegion: LastRegion?
    private var countdownTimer: Timer?
    private var scrollSession: ScrollCaptureSession?
    private var recording: RecordingSession?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpMenu()
        if runScrollSelfTestIfRequested() { return }
        // Geliştirici testi: `Kadraj --open-editor görüntü.png` düzenleyiciyi doğrudan açar.
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--light") { NSApp.appearance = NSAppearance(named: .aqua) }
        if args.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
        func loadImage(_ path: String) -> CGImage? {
            CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        }
        // Geliştirici testi: `--test-record x,y,w,h saniye çıktı.mp4 [--gif] [--clicks x,y;x,y]`
        // Alan Cocoa global koordinatlarındadır ("full" tüm ekran). Kayıt bitince çıkar.
        if let i = args.firstIndex(of: "--test-record"), args.count > i + 3, let seconds = Double(args[i + 2]) {
            let out = URL(fileURLWithPath: args[i + 3])
            let parts = args[i + 1].split(separator: ",").compactMap { Double($0) }
            let screen: NSScreen
            var local: CGRect?
            if parts.count == 4 {
                let global = CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
                screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: global.midX, y: global.midY)) } ?? NSScreen.screens[0]
                local = global.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
            } else {
                screen = NSScreen.screens[0]
            }
            var clicks: [NSPoint] = []
            if let c = args.firstIndex(of: "--clicks"), args.count > c + 1 {
                clicks = args[c + 1].split(separator: ";").compactMap {
                    let v = $0.split(separator: ",").compactMap { Double($0) }
                    return v.count == 2 ? NSPoint(x: v[0], y: v[1]) : nil
                }
            }
            let wantGIF = args.contains("--gif")
            beginRecording(screen: screen, rect: local, onStarted: { [weak self] in
                for (n, p) in clicks.enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 + Double(n) * 0.6) {
                        self?.recording?.debugClick(at: p)
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { self?.recording?.finish() }
                if let e = args.firstIndex(of: "--press-esc-after"), args.count > e + 1, let delay = Double(args[e + 1]) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                        for down in [true, false] {
                            CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Escape), keyDown: down)?.post(tap: .cghidEventTap)
                        }
                    }
                }
            }, done: { url in
                Task { @MainActor in
                    if let url {
                        try? FileManager.default.removeItem(at: out)
                        try? FileManager.default.moveItem(at: url, to: out)
                        if wantGIF { _ = try? await VideoTools.makeGIF(from: out) }
                    }
                    NSApp.terminate(nil)
                }
            })
            return
        }
        if args.contains("--test-translate-plain"), #available(macOS 26, *) {
            Task { @MainActor in
                let en = Locale.Language(identifier: "en")
                let tr = Locale.Language(identifier: args.last ?? "tr")
                Log.write("plain durum: \(await LanguageAvailability().status(from: en, to: tr))")
                do {
                    let r = try await TranslationSession(installedSource: en, target: tr).translate("Your weekly report is ready.")
                    Log.write("plain çeviri: \(r.targetText)")
                } catch { Log.write("plain hata: \(error)") }
                NSApp.terminate(nil)
            }
            return
        }
        // Geliştirici testi: `--test-translate girdi.png çıktı.png [hedef-dil]` (çeviri metni günlüğe)
        if let i = args.firstIndex(of: "--test-translate"), args.count > i + 2, let image = loadImage(args[i + 1]) {
            let out = URL(fileURLWithPath: args[i + 2])
            if args.count > i + 3, let lang = Language(rawValue: args[i + 3]) { Preferences.translationTarget = lang }
            translate(image, scale: 2, screen: ScreenCapture.screenUnderMouse(), frame: nil) { outcome in
                if let outcome {
                    Output.save(outcome.image, to: out)
                    Log.write("test-translate metin:\n\(outcome.text)")
                }
                NSApp.terminate(nil)
            }
            return
        }
        if let i = args.firstIndex(of: "--demo-video-card"), args.count > i + 1 {
            let url = URL(fileURLWithPath: args[i + 1])
            Task { @MainActor in
                let (poster, duration) = await VideoTools.poster(of: url)
                if let poster { CaptureCard.showVideo(url: url, poster: poster, duration: duration) }
                if args.contains("--hover") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { CaptureCard.debugHoverNewest() }
                }
            }
            return
        }
        // Geliştirici testi: `--test-pin-capture görüntü.png çıktı.png` — sabitle, ekranı yakala,
        // sabitlenen alanı kırpıp yaz (sabitlenen görüntü yakalamaya girmeli).
        if let i = args.firstIndex(of: "--test-pin-capture"), args.count > i + 2, let image = loadImage(args[i + 1]) {
            let out = URL(fileURLWithPath: args[i + 2])
            let screen = NSScreen.screens[0]
            PinWindowController.pin(image, pixelScale: 2, near: screen,
                                    frame: NSRect(x: 300, y: 300, width: CGFloat(image.width) / 4, height: CGFloat(image.height) / 4))
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                Task { @MainActor in
                    if let shot = try? await ScreenCapture.capture(screen: screen), let frame = PinWindowController.lastFrame,
                       let crop = ScreenCapture.crop(shot, to: frame, viewSize: screen.frame.size) {
                        Output.save(crop, to: out)
                    }
                    NSApp.terminate(nil)
                }
            }
            return
        }
        if let i = args.firstIndex(of: "--pin"), args.count > i + 1, let image = loadImage(args[i + 1]) {
            PinWindowController.pin(image, pixelScale: 2, near: ScreenCapture.screenUnderMouse())
            return
        }
        // Bakım: `Kadraj --login-item on|off` başlangıçta açılma kaydını bu kopya için değiştirip çıkar.
        if args.contains("--menu-open-test") {
            // Menü açıkken ⇧⌘2: menüyü aç (performClick menü açıkken bekler), 1,5 sn sonra kısayola bas,
            // 4 sn sonra Esc ile seçimi kapat.
            // Zamanlayıcılar "common" kipte: menü açıkken de çalışır.
            func after(_ t: TimeInterval, _ block: @escaping () -> Void) {
                let timer = Timer(timeInterval: t, repeats: false) { _ in block() }
                RunLoop.main.add(timer, forMode: .common)
            }
            after(1.5) {
                Log.write("test: menü açıkken ⇧⌘2 gönderiliyor")
                for down in [true, false] {
                    let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_2), keyDown: down)
                    e?.flags = [.maskCommand, .maskShift]
                    e?.post(tap: .cghidEventTap)
                }
            }
            after(4.5) {
                for down in [true, false] {
                    CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Escape), keyDown: down)?.post(tap: .cghidEventTap)
                }
            }
            after(0.5) { [weak self] in
                Log.write("test: menü açılıyor")
                self?.statusItem.button?.performClick(nil)
                Log.write("test: menü kapandı")
            }
        }
        if args.contains("--menu-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let menu = self?.statusItem.menu,
                      let index = menu.items.firstIndex(where: { $0.action == #selector(AppDelegate.captureArea) }) else { return }
                Log.write("menü testi: '\(menu.items[index].title)' seçiliyor")
                menu.performActionForItem(at: index)
                // 2 sn sonra gerçek bir Esc tuşu: katman klavyeyi alıyor mu?
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    for down in [true, false] {
                        CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Escape), keyDown: down)?.post(tap: .cghidEventTap)
                    }
                }
            }
        }
        if let i = args.firstIndex(of: "--login-item"), args.count > i + 1 {
            let service = SMAppService.mainApp
            do {
                if args[i + 1] == "on" { try service.register() } else { try service.unregister() }
                Log.write("başlangıç kaydı \(args[i + 1]): \(Bundle.main.bundlePath) → durum \(service.status.rawValue)")
            } catch {
                Log.write("başlangıç kaydı değiştirilemedi: \(error.localizedDescription)")
            }
            NSApp.terminate(nil)
            return
        }
        if args.contains("--setup") {
            SetupWindowController.show()
            return
        }
        if let i = args.firstIndex(of: "--demo-cards"), args.count > i + 1, let image = loadImage(args[i + 1]) {
            for n in 0..<3 {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(n) * 0.4) { [weak self] in
                    self?.showCard(image: image, scale: 2, url: n == 2 ? nil : URL(fileURLWithPath: "/tmp/x.png"))
                }
            }
            if args.contains("--hover") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { CaptureCard.debugHoverNewest() }
            }
            return
        }
        if args.contains("--history") {
            showHistory()
            return
        }
        if let i = args.firstIndex(of: "--test-save"), args.count > i + 2, let image = loadImage(args[i + 1]) {
            let url = Output.save(image, to: URL(fileURLWithPath: args[i + 2]), scale: 2)
            Log.write("test-save: \(url?.path ?? "başarısız"), biçim=\(Preferences.format.rawValue), 1x=\(Preferences.saveAtOneX)")
            NSApp.terminate(nil)
            return
        }
        if args.contains("--settings") {
            openSettings()
            return
        }
        if let i = args.firstIndex(of: "--render-select"), args.count > i + 2, let image = loadImage(args[i + 1]) {
            let out = args[i + 2]
            let h = CGFloat(image.height) / 2
            SelectionOverlay.renderPreview(image: image, mouse: NSPoint(x: 260, y: h - 300), drag: nil, windows: [],
                                           to: URL(fileURLWithPath: out + "-hover.png"))
            SelectionOverlay.renderPreview(image: image, mouse: nil,
                                           drag: (NSPoint(x: 120, y: h - 120), NSPoint(x: 560, y: h - 420)), windows: [],
                                           to: URL(fileURLWithPath: out + "-drag.png"))
            SelectionOverlay.renderPreview(image: image, mouse: NSPoint(x: 300, y: h - 300), drag: nil,
                                           windows: [NSRect(x: 80, y: h - 520, width: 600, height: 420)],
                                           to: URL(fileURLWithPath: out + "-window.png"))
            NSApp.terminate(nil)
            return
        }
        if let i = args.firstIndex(of: "--render-inspect"), args.count > i + 4, let image = loadImage(args[i + 1]),
           let x = Double(args[i + 3]), let y = Double(args[i + 4]) {
            InspectOverlay.renderPreview(image: image, point: CGPoint(x: x, y: y), to: URL(fileURLWithPath: args[i + 2]))
            NSApp.terminate(nil)
            return
        }
        if let i = args.firstIndex(of: "--demo-toast"), args.count > i + 1,
           let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[i + 1]) as CFURL, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            showCard(image: image, scale: 2, url: nil)
            if args.contains("--hover") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { Toast.debugShowClose() } }
            return
        }
        if let i = args.firstIndex(of: "--open-editor"), args.count > i + 1,
           let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[i + 1]) as CFURL, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            openEditor(image, scale: 2, fileURL: nil)
            if args.contains("--demo-edit") { EditorWindowController.debugDemo() }
            if let b = args.firstIndex(of: "--backdrop"), args.count > b + 1, let n = Int(args[b + 1]) {
                EditorWindowController.debugSetBackdrop(Backdrop.presets[n])
            }
            return
        }
        SetupWindowController.showIfNeeded()
        if !registerHotKeys().isEmpty {
            Toast.show(title: L("Bazı kısayollar kullanılamıyor"), subtitle: L("Başka tuş seçmek için tıklayın"), onClick: { [weak self] in
                self?.openSettings()
            })
        }
    }

    /// Geliştirici testi (kısayol kaydetmez):
    /// `Kadraj --test-scroll x,y,w,h çıktı.png [manual] [saniye]`
    /// Alan Cocoa global koordinatlarındadır. Sonuç PNG olarak yazılır ve uygulama kapanır.
    private func runScrollSelfTestIfRequested() -> Bool {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "--test-scroll"), args.count > i + 2 else { return false }
        let parts = args[i + 1].split(separator: ",").compactMap { Double($0) }
        guard parts.count == 4 else { return false }
        let global = CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
        let out = URL(fileURLWithPath: args[i + 2])
        let manual = args.contains("manual")
        ScrollCaptureSession.startFromTop = args.contains("--from-top")
        if let d = args.firstIndex(of: "--dump"), args.count > d + 1 {
            ScrollCaptureSession.dumpDirectory = URL(fileURLWithPath: args[d + 1])
        }
        let seconds = Double(args.last ?? "") ?? 8
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: global.midX, y: global.midY)) }) else {
            return false
        }
        let local = global.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        let session = ScrollCaptureSession(screen: screen, rect: local, autoScroll: !manual) { image in
            if let image {
                Output.save(image, to: out)
            } else {
                try? Data().write(to: out)
            }
            NSApp.terminate(nil)
        }
        scrollSession = session
        session.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + (manual ? seconds : 90)) { session.finish() }
        if let e = args.firstIndex(of: "--press-esc-after"), args.count > e + 1, let delay = Double(args[e + 1]) {
            // Gerçek bir Esc tuş olayı gönder (sistem klavye yolundan geçer).
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                for down in [true, false] {
                    CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Escape), keyDown: down)?.post(tap: .cghidEventTap)
                }
            }
        }
        return true
    }

    // MARK: Kısayollar

    private var actionItems: [HotKeyAction: NSMenuItem] = [:]

    /// Kayıtlı kısayolları sisteme kaydeder; kaydedilemeyenleri döndürür.
    @discardableResult
    private func registerHotKeys() -> Set<HotKeyAction> {
        HotKeyCenter.shared.unregisterAll()
        var failed: Set<HotKeyAction> = []
        for action in HotKeyAction.allCases {
            guard let shortcut = ShortcutStore.shortcut(for: action) else { continue }
            let ok = HotKeyCenter.shared.register(keyCode: shortcut.keyCode, modifiers: shortcut.carbonModifiers) { [weak self] in
                self?.perform(action)
            }
            if !ok { failed.insert(action) }
        }
        applyMenuShortcuts()
        return failed
    }

    private func perform(_ action: HotKeyAction) {
        switch action {
        case .fullScreen: captureFullScreen()
        case .area: captureArea()
        case .scrolling: scrollingCapture()
        case .record: recordScreen()
        case .text: recognizeText()
        case .translate: translateArea()
        case .activeWindow: captureActiveWindow()
        case .repeatArea: repeatArea()
        case .delayed: delayedCapture()
        case .editLast: editLastShot()
        case .inspect: inspectScreen()
        case .pinLast: pinLastShot()
        case .history: showHistory()
        }
    }

    /// Menüde her işin yanında güncel kısayolunu gösterir.
    private func applyMenuShortcuts() {
        for (action, menuItem) in actionItems {
            let shortcut = ShortcutStore.shortcut(for: action)
            menuItem.keyEquivalent = shortcut?.menuKey ?? ""
            menuItem.keyEquivalentModifierMask = shortcut?.menuModifiers ?? []
        }
    }

    @objc private func openSetup() {
        SetupWindowController.show()
    }

    @objc private func openSettings() {
        SettingsWindowController.show { [weak self] in self?.registerHotKeys() ?? [] }
    }

    // MARK: Menü çubuğu

    private func setUpMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Kadraj")

        let more = NSMenu()
        more.addItem(actionItem(.activeWindow, action: #selector(captureActiveWindow)))
        more.addItem(item(L("Herhangi Bir Pencereyi Yakala"), action: #selector(captureArea)))
        more.addItem(actionItem(.repeatArea, action: #selector(repeatArea)))
        more.addItem(actionItem(.delayed, action: #selector(delayedCapture)))
        more.addItem(item(L("Tam Ekranı Kaydet"), action: #selector(recordFullScreen)))
        more.addItem(.separator())
        more.addItem(item(L("Dosya Aç…"), action: #selector(openFile)))
        more.addItem(item(L("Panodan Aç"), action: #selector(openFromClipboard)))
        let moreItem = NSMenuItem(title: "Diğer", action: nil, keyEquivalent: "")
        moreItem.submenu = more

        let menu = NSMenu()
        menu.addItem(actionItem(.editLast, action: #selector(editLastShot)))
        menu.addItem(actionItem(.pinLast, action: #selector(pinLastShot)))
        menu.addItem(actionItem(.history, action: #selector(showHistory)))
        menu.addItem(.separator())
        menu.addItem(actionItem(.fullScreen, action: #selector(captureFullScreen)))
        menu.addItem(actionItem(.area, action: #selector(captureArea)))
        menu.addItem(actionItem(.scrolling, action: #selector(scrollingCapture)))
        menu.addItem(actionItem(.record, action: #selector(recordScreen)))
        menu.addItem(actionItem(.text, action: #selector(recognizeText)))
        menu.addItem(actionItem(.translate, action: #selector(translateArea)))
        menu.addItem(actionItem(.inspect, action: #selector(inspectScreen)))
        menu.addItem(moreItem)
        menu.addItem(.separator())
        menu.addItem(item(L("Kayıt Klasörünü Aç"), action: #selector(openFolder)))
        menu.addItem(.separator())
        menu.addItem(item(L("Başlangıçta Aç"), action: #selector(toggleLaunchAtLogin)))
        menu.addItem(item(L("Kurulum ve İzinler…"), action: #selector(openSetup)))
        menu.addItem(item(L("Ayarlar…"), key: ",", action: #selector(openSettings)))
        menu.addItem(item(L("Kadraj'dan Çık"), key: "q", action: #selector(quit)))
        statusItem.menu = menu
        menu.delegate = self
        more.delegate = self
    }

    private func actionItem(_ action: HotKeyAction, action selector: Selector) -> NSMenuItem {
        let menuItem = item(action.title, action: selector)
        actionItems[action] = menuItem
        return menuItem
    }

    private func item(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = [.command],
                      action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = self
        return item
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(editLastShot), #selector(pinLastShot):
            return lastShot != nil
        case #selector(repeatArea):
            return lastRegion != nil
        case #selector(scrollingCapture):
            menuItem.title = scrollSession == nil ? L("Kaydırmalı Yakala") : L("Kaydırmalı Yakalamayı Bitir")
            return true
        case #selector(recordScreen):
            menuItem.title = recording == nil ? L("Ekranı Kaydet") : L("Kaydı Bitir")
            return true
        case #selector(recordFullScreen):
            return recording == nil
        case #selector(toggleLaunchAtLogin):
            menuItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
            return true
        default:
            return true
        }
    }

    @objc private func openFolder() {
        NSWorkspace.shared.open(Output.folder)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
                Toast.show(text: L("Başlangıçta açılmayacak"))
            } else {
                try service.register()
                Toast.show(text: service.status == .requiresApproval
                    ? L("Sistem Ayarları › Genel › Giriş Öğeleri'nden onaylayın")
                    : L("Bilgisayar açılınca Kadraj da açılacak"))
            }
        } catch {
            Toast.show(text: L("Değiştirilemedi: {0}", error.localizedDescription))
        }
    }

    // MARK: Yakalama

    @objc func captureFullScreen() {
        startCapture { [weak self] image, screen in
            self?.finishCapture(image, screen: screen)
        }
    }

    @objc func captureArea() {
        selectArea { [weak self] cropped, rect, screen in
            self?.lastRegion = LastRegion(screenFrame: screen.frame, rect: rect)
            self?.finishCapture(cropped, screen: screen)
        }
    }

    /// Ekranı dondurup bir bölge ya da pencere seçtirir.
    private func selectArea(_ handler: @escaping (CGImage, CGRect, NSScreen) -> Void) {
        startCapture { [weak self] image, screen in
            guard let self else { return }
            let overlay = SelectionOverlay(screen: screen, image: image) { [weak self] cropped, rect in
                self?.overlay = nil
                guard let cropped, let rect else { return }
                handler(cropped, rect, screen)
            }
            self.overlay = overlay
            overlay.show()
            Log.write("seçim katmanı gösterildi (etkin=\(NSApp.isActive))")
        }
    }

    @objc private func captureActiveWindow() {
        guard ScreenCapture.hasPermission() else {
            ScreenCapture.requestPermission()
            showPermissionAlert()
            return
        }
        Task { @MainActor in
            do {
                let (image, screen) = try await WindowList.captureFrontWindow()
                self.finishCapture(image, screen: screen)
            } catch {
                Toast.show(text: error.localizedDescription)
            }
        }
    }

    /// Kaydırmalı yakalama: bölge seçilir, kullanıcı kaydırır; kısayola yeniden basmak ya da Bitti bitirir.
    @objc func scrollingCapture() {
        if let session = scrollSession {
            session.finish()
            return
        }
        selectArea { [weak self] _, rect, screen in
            guard let self else { return }
            let session = ScrollCaptureSession(screen: screen, rect: rect) { [weak self] image in
                self?.scrollSession = nil
                if let image { self?.finishCapture(image, screen: screen) }
                if let note = ScrollCaptureSession.lastEndNote {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4.2) {
                        Toast.show(title: note, subtitle: L("Video oynuyorsa durdurup tekrar deneyin"))
                    }
                }
            }
            self.scrollSession = session
            session.start()
        }
    }

    // MARK: Ekran kaydı

    /// Bölge (ya da tıklanan pencere) seçilir ve kayıt başlar; kısayola yeniden basmak ya da Esc bitirir.
    @objc func recordScreen() {
        if let recording {
            recording.finish()
            return
        }
        selectArea { [weak self] _, rect, screen in
            // Seçim katmanının ekrandan kalkması için kısa bir bekleme.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self?.beginRecording(screen: screen, rect: rect)
            }
        }
    }

    @objc func recordFullScreen() {
        guard recording == nil else { return }
        guard ScreenCapture.hasPermission() else {
            ScreenCapture.requestPermission()
            showPermissionAlert()
            return
        }
        beginRecording(screen: ScreenCapture.screenUnderMouse(), rect: nil)
    }

    private func beginRecording(screen: NSScreen, rect: CGRect?, onStarted: (() -> Void)? = nil,
                                done: ((URL?) -> Void)? = nil) {
        let session = RecordingSession(screen: screen, rect: rect) { [weak self] url, error in
            self?.recording = nil
            self?.setRecordingIndicator(false)
            if let done { done(url); return }
            guard let url else {
                Toast.show(title: L("Kayıt yapılamadı"), subtitle: error?.localizedDescription ?? L("Kayıt çok kısa"))
                return
            }
            Task { @MainActor in
                let (poster, duration) = await VideoTools.poster(of: url)
                NotificationCenter.default.post(name: .kadrajLibraryChanged, object: nil)
                if let poster {
                    CaptureCard.showVideo(url: url, poster: poster, duration: duration)
                } else {
                    Toast.show(title: L("Kayıt kaydedildi"), subtitle: url.lastPathComponent)
                }
            }
        }
        session.onStarted = onStarted
        recording = session
        setRecordingIndicator(true)
        session.start()
    }

    /// Kayıt sürerken menü çubuğu simgesi kırmızı "durdur" simgesine döner.
    private func setRecordingIndicator(_ on: Bool) {
        let symbol = on ? "stop.circle.fill" : "camera.viewfinder"
        statusItem.button?.image = NSImage(systemSymbolName: symbol,
                                           accessibilityDescription: on ? L("Kaydı Bitir") : "Kadraj")
        statusItem.button?.contentTintColor = on ? .systemRed : nil
    }

    // MARK: Çeviri

    /// Seçilen bölgedeki yazıyı cihaz üzerinde çevirir: çeviri özgün yazının üstüne
    /// sabitlenir ve metni panoya kopyalanır.
    @objc func translateArea() {
        selectArea { [weak self] cropped, rect, screen in
            self?.translate(cropped, scale: screen.backingScaleFactor, screen: screen,
                            frame: rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY))
        }
    }

    private func translate(_ image: CGImage, scale: CGFloat, screen: NSScreen, frame: NSRect?,
                           done: ((ScreenTranslator.Outcome?) -> Void)? = nil) {
        Toast.show(title: L("Çevriliyor…"), subtitle: L("Hedef dil: {0} · cihaz üzerinde",
                                                         ScreenTranslator.target.nativeName))
        Task { @MainActor in
            do {
                let outcome = try await ScreenTranslator.translate(image)
                Toast.hide()
                if let done { done(outcome); return }
                PinWindowController.pin(outcome.image, pixelScale: scale, near: screen, frame: frame)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(outcome.text, forType: .string)
                Toast.show(title: L("Çevrildi: {0} → {1}", ScreenTranslator.languageName(outcome.source),
                                    ScreenTranslator.languageName(outcome.target)),
                           subtitle: L("Çeviri panoya kopyalandı · görüntüyü Esc kapatır"))
            } catch {
                Log.write("çeviri hatası: \(error)")
                if let done { done(nil); return }
                let message = (error as? ScreenTranslator.Failure)?.errorDescription
                    ?? (error is CancellationError ? L("Çeviri iptal edildi") : error.localizedDescription)
                var hint: String?
                if case .sameLanguage? = error as? ScreenTranslator.Failure {
                    hint = L("Ayarlar › Genel'den çeviri dilini değiştirin")
                }
                Toast.show(title: message, subtitle: hint)
            }
        }
    }

    /// Seçilen bölgedeki yazıyı ya da QR kodunu tanıyıp panoya kopyalar.
    @objc func recognizeText() {
        selectArea { cropped, _, _ in
            Task { @MainActor in
                let result = await TextRecognizer.recognize(cropped)
                if let code = result.codes.first {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(result.codes.joined(separator: "\n"), forType: .string)
                    let isLink = URL(string: code).map { $0.scheme == "http" || $0.scheme == "https" } ?? false
                    Toast.show(
                        title: isLink ? L("QR bağlantısı kopyalandı") : L("QR içeriği kopyalandı"),
                        subtitle: isLink ? L("Açmak için tıklayın · {0}", code.prefix(40)) : String(code.prefix(60)),
                        onClick: isLink ? { if let url = URL(string: code) { NSWorkspace.shared.open(url) } } : nil
                    )
                } else if !result.text.isEmpty {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(result.text, forType: .string)
                    let preview = result.text.replacingOccurrences(of: "\n", with: " ").prefix(60)
                    Toast.show(title: L("Yazı kopyalandı"), subtitle: String(preview))
                } else {
                    Toast.show(title: L("Yazı ya da QR bulunamadı"), subtitle: L("Daha büyük ya da net bir alan seçin"))
                }
            }
        }
    }

    @objc private func repeatArea() {
        guard let region = lastRegion else { return }
        let screen = NSScreen.screens.first { $0.frame == region.screenFrame } ?? ScreenCapture.screenUnderMouse()
        startCapture(on: screen) { [weak self] image, screen in
            guard let cropped = ScreenCapture.crop(image, to: region.rect, viewSize: screen.frame.size) else { return }
            self?.finishCapture(cropped, screen: screen)
        }
    }

    @objc private func delayedCapture() {
        countdownTimer?.invalidate()
        var remaining = 3
        // Geri sayım tek bildirimde güncellenir; her saniye yeniden kayarak girmez.
        Toast.show(title: "\(remaining)", subtitle: L("saniye sonra tam ekran görüntüsü alınacak"))
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            remaining -= 1
            if remaining > 0 {
                Toast.updateTitle("\(remaining)")
            } else {
                timer.invalidate()
                Toast.hide()
                // Bildirimin ekrandan kalkması için kısa bir bekleme.
                DispatchQueue.main.asyncAfter(deadline: .now() + Motion.exitDuration + 0.05) { self?.captureFullScreen() }
            }
        }
    }

    /// Yeni görüntü: panoya kopyalanır, kaydedilir ve tıklanabilir bir önizleme gösterilir.
    /// Düzenleyici yalnızca önizlemeye tıklanınca ya da menüden açılır.
    private func finishCapture(_ image: CGImage, screen: NSScreen) {
        let scale = screen.backingScaleFactor
        if Preferences.autoCopy { Output.copyToPasteboard(image, scale: scale) }
        let url = Preferences.autoSave ? Output.save(image, scale: scale) : nil
        lastShot = LastShot(image: image, scale: scale, url: url)
        showCard(image: image, scale: scale, url: url)
    }

    /// Hızlı erişim kartı: sürükle-bırak, düzenle, kopyala, sabitle, kaydet.
    private func showCard(image: CGImage, scale: CGFloat, url: URL?) {
        CaptureCard.show(image: image, scale: scale, fileURL: url, actions: .init(
            edit: { [weak self] card in self?.openEditor(card.image, scale: card.scale, fileURL: card.fileURL) },
            pin: { card in PinWindowController.pin(card.image, pixelScale: card.scale, near: ScreenCapture.screenUnderMouse()) }
        ))
    }

    /// Fare imlecinin bulunduğu (ya da verilen) ekranın görüntüsünü alır.
    /// Menü çubuğu menüsü (ya da alt menüsü) açık mı?
    private var openMenus = 0
    func menuWillOpen(_ menu: NSMenu) {
        openMenus += 1
        HotKeyCenter.shared.startMenuListener()
    }
    func menuDidClose(_ menu: NSMenu) {
        openMenus = max(0, openMenus - 1)
        if openMenus == 0 { HotKeyCenter.shared.stopMenuListener() }
    }

    private func startCapture(on screen: NSScreen? = nil, _ completion: @escaping (CGImage, NSScreen) -> Void) {
        Log.write("yakalama istendi (yakalanıyor=\(isCapturing), katman=\(overlay != nil), etkin=\(NSApp.isActive))")
        guard !isCapturing, overlay == nil else {
            Log.write("yakalama atlandı: önceki yakalama/katman sürüyor")
            return
        }
        guard ScreenCapture.hasPermission() else {
            Log.write("yakalama atlandı: ekran kaydı izni yok")
            ScreenCapture.requestPermission()
            showPermissionAlert()
            return
        }
        let screen = screen ?? ScreenCapture.screenUnderMouse()
        isCapturing = true
        let menuWasOpen = openMenus > 0
        // Menü açıkken ana kuyruk (ve ana aktör) menü kapanana dek bekler. Yakalama bu yüzden
        // arka planda yapılır; sonuç menü izleme kipinde de çalışan bir blokla ana iş parçacığına
        // döner. Böylece görüntü menü hâlâ ekrandayken alınır, sonra menü kapatılır.
        Task.detached(priority: .userInitiated) { [weak self] in
            let result: Result<CGImage, Error>
            do { result = .success(try await ScreenCapture.capture(screen: screen)) }
            catch { result = .failure(error) }
            RunLoop.main.perform(inModes: [.common, .eventTracking, .modalPanel]) {
                guard let self else { return }
                if self.openMenus > 0 { self.statusItem.menu?.cancelTrackingWithoutAnimation() }
                // Seçim katmanı fareyi alabilsin diye menü kapandıktan sonra devam et.
                DispatchQueue.main.async {
                    self.isCapturing = false
                    switch result {
                    case .success(let image):
                        Log.write("ekran yakalandı \(image.width)x\(image.height) (menü açıktı: \(menuWasOpen))")
                        if let dump = ProcessInfo.processInfo.environment["KADRAJ_DUMP_CAPTURE"] {
                            Output.save(image, to: URL(fileURLWithPath: dump))
                        }
                        completion(image, screen)
                    case .failure(let error):
                        Log.write("yakalama hatası: \(error)")
                        Toast.show(title: L("Ekran görüntüsü alınamadı"), subtitle: error.localizedDescription)
                    }
                }
            }
        }
    }

    // MARK: Renk seçici, sabitleme

    private var inspectOverlay: InspectOverlay?

    /// Ekranı dondurup büyüteçle renk seçtirir ve imleçten kenarlara ölçer.
    @objc func inspectScreen() {
        guard inspectOverlay == nil else { return }
        startCapture { [weak self] image, screen in
            guard let self else { return }
            let overlay = InspectOverlay(screen: screen, image: image) { [weak self] in self?.inspectOverlay = nil }
            self.inspectOverlay = overlay
            overlay.show()
        }
    }

    /// Yakalama geçmişi penceresi.
    @objc func showHistory() {
        HistoryWindowController.show(
            openEditor: { [weak self] url in
                guard let image = Self.loadImage(url) else { return }
                self?.openEditor(image, scale: NSScreen.main?.backingScaleFactor ?? 2, fileURL: url)
            },
            pin: { url in
                guard let image = Self.loadImage(url) else { return }
                PinWindowController.pin(image, pixelScale: NSScreen.main?.backingScaleFactor ?? 2,
                                        near: ScreenCapture.screenUnderMouse())
            }
        )
    }

    private static func loadImage(_ url: URL) -> CGImage? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    @objc private func pinLastShot() {
        guard let shot = lastShot else { return }
        PinWindowController.pin(shot.image, pixelScale: shot.scale, near: ScreenCapture.screenUnderMouse())
    }

    // MARK: Düzenleyici

    @objc private func editLastShot() {
        guard let shot = lastShot else { return }
        openEditor(shot.image, scale: shot.scale, fileURL: shot.url)
    }

    @objc private func openFile() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            Toast.show(title: L("Görüntü açılamadı"), subtitle: L("Dosya bir görüntü değil ya da okunamıyor"))
            return
        }
        // Kaydet, açılan dosyanın üzerine yazmasın diye yeni dosya oluşturur.
        openEditor(image, scale: NSScreen.main?.backingScaleFactor ?? 2, fileURL: nil)
    }

    @objc private func openFromClipboard() {
        guard let nsImage = NSImage(pasteboard: .general),
              let image = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            Toast.show(title: L("Panoda görüntü yok"), subtitle: L("Önce bir görüntü kopyalayın"))
            return
        }
        let scale = nsImage.size.width > 0 ? max(1, CGFloat(image.width) / nsImage.size.width) : 1
        openEditor(image, scale: scale, fileURL: nil)
    }

    private func openEditor(_ image: CGImage, scale: CGFloat, fileURL: URL?) {
        EditorWindowController.open(
            image: image,
            pixelScale: scale,
            on: ScreenCapture.screenUnderMouse(),
            fileURL: fileURL
        ) { [weak self] edited, url in
            self?.lastShot = LastShot(image: edited, scale: scale, url: url)
        }
    }

    /// Ekran kaydı izni yoksa: düz bir uyarı yerine durumu canlı gösteren kurulum penceresi.
    private func showPermissionAlert() {
        SetupWindowController.show()
    }
}
