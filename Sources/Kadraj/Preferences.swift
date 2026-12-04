import AppKit

/// Genel tercihler (Ayarlar › Genel). Değerler UserDefaults'ta tutulur.
enum Preferences {
    enum ImageFormat: String, CaseIterable {
        case png, jpeg

        var title: String { self == .png ? "PNG" : "JPEG" }
        var fileExtension: String { self == .png ? "png" : "jpg" }
    }

    private static let d = UserDefaults.standard

    /// Kayıt biçimi. PNG kayıpsızdır; JPEG daha küçük dosya verir.
    static var format: ImageFormat {
        get { d.string(forKey: "pref.format").flatMap(ImageFormat.init(rawValue:)) ?? .png }
        set { d.set(newValue.rawValue, forKey: "pref.format") }
    }

    /// Retina ekranda alınan görüntüyü 1x (nokta) boyutunda kaydet ve kopyala.
    static var saveAtOneX: Bool {
        get { d.bool(forKey: "pref.oneX") }
        set { d.set(newValue, forKey: "pref.oneX") }
    }

    /// Her yakalamayı klasöre kaydet (kapalıysa yalnızca panoya kopyalanır).
    static var autoSave: Bool {
        get { d.object(forKey: "pref.autoSave") as? Bool ?? true }
        set { d.set(newValue, forKey: "pref.autoSave") }
    }

    /// Her yakalamayı panoya kopyala.
    static var autoCopy: Bool {
        get { d.object(forKey: "pref.autoCopy") as? Bool ?? true }
        set { d.set(newValue, forKey: "pref.autoCopy") }
    }

    /// Kayıt klasörü (varsayılan: Resimler › Kadraj).
    static var saveFolder: URL {
        get {
            if let path = d.string(forKey: "pref.folder") { return URL(fileURLWithPath: path, isDirectory: true) }
            let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
            return pictures.appendingPathComponent("Kadraj", isDirectory: true)
        }
        set { d.set(newValue.path, forKey: "pref.folder") }
    }

    /// Ekran kaydında tıklamaları halkayla göster.
    static var showClicks: Bool {
        get { d.object(forKey: "pref.showClicks") as? Bool ?? true }
        set { d.set(newValue, forKey: "pref.showClicks") }
    }

    /// Ekran çevirisinin hedef dili; nil ise uygulama dili.
    static var translationTarget: Language? {
        get { d.string(forKey: "pref.translateTo").flatMap(Language.init(rawValue:)) }
        set { d.set(newValue?.rawValue, forKey: "pref.translateTo") }
    }

    static func resetSaveFolder() { d.removeObject(forKey: "pref.folder") }
}

extension Notification.Name {
    /// Yeni bir görüntü kaydedildi ya da silindi (geçmiş penceresi yenilensin).
    static let kadrajLibraryChanged = Notification.Name("kadraj.libraryChanged")
}
