import AppKit

// Dil seçimi gelmeden önce Kadraj'ı Türkçe kullanan biri, güncellemeden sonra da Türkçe görsün
// (sistem dili İngilizce olsa bile). Yeni kurulumlar sistem dilini izler.
if UserDefaults.standard.string(forKey: "app.language") == nil,
   !UserDefaults.standard.bool(forKey: "app.language.migrated") {
    let usedBefore = UserDefaults.standard.dictionaryRepresentation().keys
        .contains { $0.hasPrefix("shortcut.") || $0 == "setup.shown" }
    if usedBefore { Localization.choice = .turkish }
    UserDefaults.standard.set(true, forKey: "app.language.migrated")
}

// Sağdan sola diller (Arapça): AppKit'in düzeni aynalaması için, uygulama başlamadan önce.
// (Kayıt alanı varsayılanları yetmiyor; uygulamanın kendi tercihlerine yazılır, diğer dillerde silinir.)
for key in ["AppleTextDirection", "NSForceRightToLeftWritingDirection"] {
    if Localization.current.isRightToLeft {
        UserDefaults.standard.set(true, forKey: key)
    } else {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
