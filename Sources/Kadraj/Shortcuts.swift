import AppKit
import Carbon

/// Bir kısayol: tuş kodu + Carbon değiştirici tuşları (⌘ ⇧ ⌥ ⌃).
struct Shortcut: Codable, Equatable {
    var keyCode: Int
    var carbonModifiers: Int

    /// Ör. "⌃⌥⇧⌘2". Tuş adı geçerli klavye düzenine göre (Türkçe Q/F) gösterilir.
    var display: String {
        // Tuş birleşimi her dilde soldan sağa okunur: sağdan sola düzende (Arapça)
        // sembollerin sırası ters dönmesin diye soldan sağa yalıtılır (U+2066 … U+2069).
        "\u{2066}" + Self.modifierSymbols(carbonModifiers) + Self.keyName(keyCode) + "\u{2069}"
    }

    /// Menüde gösterilecek tuş (özel tuşlar için boş).
    var menuKey: String {
        guard Self.specialNames[keyCode] == nil else { return "" }
        let c = Self.baseCharacter(keyCode)
        return c.count == 1 ? c.lowercased() : ""
    }

    var menuModifiers: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if carbonModifiers & cmdKey != 0 { f.insert(.command) }
        if carbonModifiers & shiftKey != 0 { f.insert(.shift) }
        if carbonModifiers & optionKey != 0 { f.insert(.option) }
        if carbonModifiers & controlKey != 0 { f.insert(.control) }
        return f
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> Int {
        var m = 0
        if flags.contains(.command) { m |= cmdKey }
        if flags.contains(.shift) { m |= shiftKey }
        if flags.contains(.option) { m |= optionKey }
        if flags.contains(.control) { m |= controlKey }
        return m
    }

    static func modifierSymbols(_ m: Int) -> String {
        var s = ""
        if m & controlKey != 0 { s += "⌃" }
        if m & optionKey != 0 { s += "⌥" }
        if m & shiftKey != 0 { s += "⇧" }
        if m & cmdKey != 0 { s += "⌘" }
        return s
    }

    static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
        kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    static let specialNames: [Int: String] = functionKeys.merging([
        kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: L("Boşluk"), kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_DownArrow: "↓", kVK_UpArrow: "↑",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
    ]) { a, _ in a }

    static func keyName(_ keyCode: Int) -> String {
        if let name = specialNames[keyCode] { return name }
        // Türkçe klavyede i → İ, ı → I olmalı.
        let locale = isTurkishLayout ? Locale(identifier: "tr_TR") : Locale.current
        return baseCharacter(keyCode).uppercased(with: locale)
    }

    private static var isTurkishLayout: Bool {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return false }
        let id = Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
        return id.localizedCaseInsensitiveContains("turkish")
    }

    /// Tuşun, değiştirici olmadan geçerli klavye düzenindeki karakteri.
    static func baseCharacter(_ keyCode: Int) -> String {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "?" }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        return data.withUnsafeBytes { buffer -> String in
            guard let layout = buffer.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return "?" }
            var deadKeys: UInt32 = 0
            var length = 0
            var chars = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0,
                                        UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                        &deadKeys, chars.count, &length, &chars)
            guard status == noErr, length > 0 else { return "?" }
            return String(utf16CodeUnits: chars, count: length)
        }
    }
}

/// Kısayol atanabilen işler.
enum HotKeyAction: String, CaseIterable {
    case fullScreen, area, scrolling, record, text, translate, inspect, activeWindow, repeatArea, delayed, editLast, pinLast, history

    var title: String {
        switch self {
        case .fullScreen: return L("Tam Ekran Yakala")
        case .area: return L("Bölge Yakala")
        case .scrolling: return L("Kaydırmalı Yakala")
        case .record: return L("Ekranı Kaydet")
        case .text: return L("Yazı / QR Tanı")
        case .translate: return L("Ekrandaki Yazıyı Çevir")
        case .inspect: return L("Renk Seç ve Ölç")
        case .pinLast: return L("Son Görüntüyü Sabitle")
        case .history: return L("Geçmiş…")
        case .activeWindow: return L("Aktif Pencereyi Yakala")
        case .repeatArea: return L("Son Bölgeyi Tekrar Yakala")
        case .delayed: return L("3 sn Gecikmeli Ekran Görüntüsü")
        case .editLast: return L("Son Görüntüyü Düzenle")
        }
    }

    var defaultShortcut: Shortcut? {
        switch self {
        case .fullScreen: return Shortcut(keyCode: kVK_ANSI_1, carbonModifiers: cmdKey | shiftKey)
        case .area: return Shortcut(keyCode: kVK_ANSI_2, carbonModifiers: cmdKey | shiftKey)
        case .scrolling: return Shortcut(keyCode: kVK_ANSI_2, carbonModifiers: cmdKey | shiftKey | optionKey)
        case .record: return Shortcut(keyCode: kVK_ANSI_R, carbonModifiers: cmdKey | shiftKey | optionKey)
        case .translate: return Shortcut(keyCode: kVK_ANSI_T, carbonModifiers: cmdKey | optionKey | controlKey)
        case .text: return Shortcut(keyCode: kVK_ANSI_O, carbonModifiers: cmdKey | optionKey | controlKey)
        default: return nil
        }
    }
}

/// Kısayolları UserDefaults'ta saklar. Kayıt yoksa varsayılan kullanılır;
/// kullanıcının kaldırdığı kısayol boş veri olarak saklanır.
enum ShortcutStore {
    private static func key(_ action: HotKeyAction) -> String { "shortcut.\(action.rawValue)" }

    static func shortcut(for action: HotKeyAction) -> Shortcut? {
        guard let data = UserDefaults.standard.data(forKey: key(action)) else { return action.defaultShortcut }
        if data.isEmpty { return nil }
        return (try? JSONDecoder().decode(Shortcut.self, from: data)) ?? action.defaultShortcut
    }

    /// Aynı kısayol başka bir işe atanmışsa oradan kaldırılır.
    static func set(_ shortcut: Shortcut?, for action: HotKeyAction) {
        if let shortcut {
            for other in HotKeyAction.allCases where other != action && self.shortcut(for: other) == shortcut {
                UserDefaults.standard.set(Data(), forKey: key(other))
            }
            UserDefaults.standard.set(try? JSONEncoder().encode(shortcut), forKey: key(action))
        } else {
            UserDefaults.standard.set(Data(), forKey: key(action))
        }
    }

    static func resetAll() {
        for action in HotKeyAction.allCases { UserDefaults.standard.removeObject(forKey: key(action)) }
    }
}
