import ApplicationServices
import Carbon
import Foundation

/// Sistem genelinde çalışan kısayol tuşları. Carbon'un RegisterEventHotKey
/// API'sini kullanır; bu yüzden Erişilebilirlik izni gerekmez.
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private var handlers: [UInt32: () -> Void] = [:]
    /// Her kısayolun tuş kodu ve Carbon değiştiricileri (menü açıkken dinleyici eşleştirsin diye).
    private var combos: [UInt32: (keyCode: Int, modifiers: Int)] = [:]
    private var menuTap: CFMachPort?
    private var menuTapSource: CFRunLoopSource?
    private var refs: [UInt32: EventHotKeyRef] = [:]
    /// Geçici kısayollar (ör. kaydırmalı yakalama sırasında Esc); unregisterAll bunlara dokunmaz.
    private var temporaryIDs: Set<UInt32> = []
    private var nextID: UInt32 = 1
    private var handlerInstalled = false
    private let signature: OSType = 0x4B44524A // "KDRJ"

    /// - Returns: Kısayol kaydedildiyse true (başka bir uygulama kullanıyorsa false).
    @discardableResult
    func register(keyCode: Int, modifiers: Int, handler: @escaping () -> Void) -> Bool {
        add(keyCode: keyCode, modifiers: modifiers, handler: handler) != nil
    }

    /// Geçici bir kısayol kaydeder; `unregister(_:)` ile kaldırılır.
    func registerTemporary(keyCode: Int, modifiers: Int, handler: @escaping () -> Void) -> UInt32? {
        guard let id = add(keyCode: keyCode, modifiers: modifiers, handler: handler) else { return nil }
        temporaryIDs.insert(id)
        return id
    }

    func unregister(_ id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        handlers.removeValue(forKey: id)
        combos.removeValue(forKey: id)
        temporaryIDs.remove(id)
    }

    /// Kalıcı kısayolların hepsini kaldırır (ör. ayarlarda yeni kısayol kaydedilirken).
    func unregisterAll() {
        for (id, ref) in refs where !temporaryIDs.contains(id) {
            UnregisterEventHotKey(ref)
            refs.removeValue(forKey: id)
            handlers.removeValue(forKey: id)
            combos.removeValue(forKey: id)
        }
    }

    // MARK: Menü açıkken

    /// Uygulamanın kendi menüsü açıkken macOS Carbon kısayollarını uygulamaya iletmez.
    /// Bu süre boyunca klavyeyi dinleyen bir olay musluğu (event tap) kısayolları yakalar.
    /// Erişilebilirlik izni gerekir; yoksa sessizce hiçbir şey yapmaz.
    func startMenuListener() {
        guard menuTap == nil else { return }
        guard AXIsProcessTrusted() else {
            Log.write("menü dinleyicisi başlatılmadı: Erişilebilirlik izni yok")
            return
        }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: { _, type, event, _ in
            if type == .keyDown, HotKeyCenter.shared.handleMenuKey(event) { return nil }
            return Unmanaged.passUnretained(event)
        }, userInfo: nil) else { return }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        // "common" kip, menü izleme kipini de kapsar.
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        menuTap = tap
        menuTapSource = source
        Log.write("menü açık: kısayol dinleyicisi başladı")
    }

    func stopMenuListener() {
        if let menuTap { CGEvent.tapEnable(tap: menuTap, enable: false) }
        if let menuTapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), menuTapSource, .commonModes) }
        menuTap = nil
        menuTapSource = nil
    }

    /// Basılan tuş kayıtlı bir kısayolsa işini yapar ve true döner (olay yutulur).
    private func handleMenuKey(_ event: CGEvent) -> Bool {
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        var mods = 0
        let flags = event.flags
        if flags.contains(.maskCommand) { mods |= cmdKey }
        if flags.contains(.maskShift) { mods |= shiftKey }
        if flags.contains(.maskAlternate) { mods |= optionKey }
        if flags.contains(.maskControl) { mods |= controlKey }
        guard let id = combos.first(where: { $0.value.keyCode == code && $0.value.modifiers == mods })?.key,
              let handler = handlers[id] else { return false }
        Log.write("menü açıkken kısayol yakalandı")
        handler()
        return true
    }

    private func add(keyCode: Int, modifiers: Int, handler: @escaping () -> Void) -> UInt32? {
        installHandlerIfNeeded()
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(keyCode),
            UInt32(modifiers),
            EventHotKeyID(signature: signature, id: id),
            GetApplicationEventTarget(),
            0,
            &ref
        )
        guard status == noErr, let ref else { return nil }
        refs[id] = ref
        handlers[id] = handler
        combos[id] = (keyCode, modifiers)
        return id
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            let id = hotKeyID.id
            // Menü açıkken (ör. Kadraj'ın menüsü) ana kuyruk bekler; menü izleme kipinde de çalışsın.
            RunLoop.main.perform(inModes: [.common, .eventTracking, .modalPanel]) {
                HotKeyCenter.shared.handlers[id]?()
            }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
