import AppKit

/// Arayüz dili.
///
/// Kaynak dil Türkçedir: kodda yazılan Türkçe metin anahtardır, diğer diller
/// `Localization/<kod>.json` tablosundan çevirisini alır. Değişken kısımlar `{0}`, `{1}`…
/// yer tutucularıyla yazılır; böylece çeviride sözcük sırası değişebilir.
/// Çevirisi bulunmayan metin Türkçe gösterilir (hiçbir zaman boş kalmaz).
enum Language: String, CaseIterable {
    case turkish = "tr"
    case english = "en"
    case chinese = "zh-Hans"
    case hindi = "hi"
    case spanish = "es"
    case french = "fr"
    case arabic = "ar"
    case bengali = "bn"
    case portuguese = "pt"
    case russian = "ru"
    case japanese = "ja"

    /// Dilin kendi adıyla gösterilir (kullanıcı o dili bilmese de bulabilsin).
    var nativeName: String {
        switch self {
        case .turkish: return "Türkçe"
        case .english: return "English"
        case .chinese: return "中文（简体）"
        case .hindi: return "हिन्दी"
        case .spanish: return "Español"
        case .french: return "Français"
        case .arabic: return "العربية"
        case .bengali: return "বাংলা"
        case .portuguese: return "Português"
        case .russian: return "Русский"
        case .japanese: return "日本語"
        }
    }

    var isRightToLeft: Bool { self == .arabic }

    /// Vision yazı tanıma dil kodu (destekleniyorsa).
    var visionCode: String {
        switch self {
        case .turkish: return "tr-TR"
        case .english: return "en-US"
        case .chinese: return "zh-Hans"
        case .hindi: return "hi-IN"
        case .spanish: return "es-ES"
        case .french: return "fr-FR"
        case .arabic: return "ar-SA"
        case .bengali: return "bn-IN"
        case .portuguese: return "pt-BR"
        case .russian: return "ru-RU"
        case .japanese: return "ja-JP"
        }
    }
}

enum Localization {
    private static let choiceKey = "app.language"

    /// Kullanıcının seçimi: nil = sistem dili.
    static var choice: Language? {
        get { UserDefaults.standard.string(forKey: choiceKey).flatMap(Language.init(rawValue:)) }
        set {
            if let newValue {
                UserDefaults.standard.set(newValue.rawValue, forKey: choiceKey)
                // Sistem denetimlerinin (Tamam/Vazgeç, sağdan sola düzen) da aynı dilde olması için.
                UserDefaults.standard.set([newValue.rawValue], forKey: "AppleLanguages")
            } else {
                UserDefaults.standard.removeObject(forKey: choiceKey)
                UserDefaults.standard.removeObject(forKey: "AppleLanguages")
            }
        }
    }

    /// Şu an kullanılan dil: seçim, yoksa sistem dilinin desteklenen karşılığı, o da yoksa İngilizce.
    static let current: Language = {
        if let choice { return choice }
        for preferred in Locale.preferredLanguages {
            let code = preferred.lowercased()
            if code.hasPrefix("zh") { return .chinese }
            let base = String(code.prefix(while: { $0 != "-" && $0 != "_" }))
            if let match = Language(rawValue: base) { return match }
        }
        return .english
    }()

    private static let table: [String: String] = {
        guard current != .turkish,
              let url = Bundle.main.url(forResource: current.rawValue, withExtension: "json", subdirectory: "Localization"),
              let data = try? Data(contentsOf: url),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return dict
    }()

    static func translate(_ key: String) -> String {
        table[key] ?? key
    }
}

/// Uygulamayı kapatıp yeniden açar (dil değişikliği, izin sonrası).
func relaunchApp() {
    let path = Bundle.main.bundlePath
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/bin/sh")
    task.arguments = ["-c", "sleep 0.6; /usr/bin/open \"$1\"", "_", path]
    try? task.run()
    NSApp.terminate(nil)
}

/// Arayüz metni: Türkçe anahtarın geçerli dildeki karşılığı; `{0}`, `{1}`… yerine `args` konur.
func L(_ key: String, _ args: Any...) -> String {
    var text = Localization.translate(key)
    for (i, arg) in args.enumerated() {
        text = text.replacingOccurrences(of: "{\(i)}", with: "\(arg)")
    }
    return text
}
