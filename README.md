# Kadraj

A macOS menu bar toolkit for capturing, recording, and editing your screen.

![Platform macOS 14+](https://img.shields.io/badge/Platform-macOS%2014%2B-24292f) ![Language Swift](https://img.shields.io/badge/Language-Swift-F05138) ![License MIT](https://img.shields.io/badge/License-MIT-green)

## Features

- 📸 Capture a region, window, full screen, or scrolling page.
- ✏️ Annotate captures and blur sensitive information in the editor.
- 🎬 Record your screen to MP4 and export recordings as GIFs.
- 🔎 Recognize text and QR codes with Apple Vision.
- 🌐 Translate on-screen text on macOS 15 or later.
- 📌 Pin screenshots above other windows and reopen them from local history.

## How it works

```mermaid
flowchart LR
  A["Menu bar and keyboard shortcuts"] --> B["Capture or record"]
  B --> C["Preview and editor"]
  C --> D["Local files and clipboard"]
  B --> E["Vision OCR and QR recognition"]
  E --> F["On-device Apple Translation"]
```

The menu bar and shortcuts start a region, window, or screen capture. A preview opens the editor, where you can annotate the image before saving it locally or copying it. Apple Vision handles text and QR recognition, and Apple Translation processes recognized text on the device.

## Security & privacy

- Capture, editing, recording, and OCR run locally and work offline. Kadraj does not upload captures.
- Translation runs on the device. macOS may need an internet connection to download a language pack the first time you use it.
- The editor can detect and blur patterns such as email addresses, phone numbers, card numbers, IBANs, and IP addresses. Automatic detection can miss text, so review the result before sharing.
- macOS controls screen recording permission. Automatic scrolling also requires Accessibility permission.

## Getting started

Use macOS 14+, Xcode 16 or later with an SDK that includes Apple Translation, and Python 3.

```sh
./build.sh
open build/Kadraj.app
```

The first build creates a local signing identity. To install and open the app from the Applications folder, run:

```sh
./build.sh --install
```

See the [Turkish user guide](GUIDE.tr.md) for shortcuts and capture settings.

## Tech stack

| Layer | Technology |
| --- | --- |
| macOS interface and editor | Swift, AppKit |
| Screen capture and recording | ScreenCaptureKit |
| Text, QR, and translation | Apple Vision, Apple Translation |
| Build and localization | Swift Package Manager, Python |

<details>
<summary>🇹🇷 Türkçe</summary>

Kadraj, ekranı yakalamak, kaydetmek ve düzenlemek için bir macOS menü çubuğu uygulamasıdır.

### Özellikler

- 📸 Bölgeyi, pencereyi, tam ekranı veya kaydırılan bir sayfayı yakalayın.
- ✏️ Görüntüye not ekleyin ve hassas bilgileri düzenleyicide bulanıklaştırın.
- 🎬 Ekranı MP4 olarak kaydedin ve kayıtları GIF olarak dışa aktarın.
- 🔎 Apple Vision ile metin ve QR kodu tanıyın.
- 🌐 macOS 15 ve üzeri sürümlerde ekrandaki metni çevirin.
- 📌 Görüntüleri pencerelerin üstüne sabitleyin ve yerel geçmişten tekrar açın.

### Nasıl çalışır?

```mermaid
flowchart LR
  A["Menü çubuğu ve klavye kısayolları"] --> B["Yakalama veya kayıt"]
  B --> C["Önizleme ve düzenleyici"]
  C --> D["Yerel dosyalar ve pano"]
  B --> E["Vision ile metin ve QR tanıma"]
  E --> F["Cihazda Apple Translation"]
```

Menü çubuğu ve kısayollar bölge, pencere veya ekran yakalamayı başlatır. Önizlemeden açılan düzenleyicide görüntüyü yerel olarak kaydetmeden veya kopyalamadan önce not ekleyebilirsiniz. Apple Vision metin ve QR kodunu tanır. Apple Translation tanınan metni cihazda çevirir.

### Güvenlik ve gizlilik

- Yakalama, düzenleme, kayıt ve metin tanıma cihazda ve çevrimdışı çalışır. Kadraj görüntüleri bir sunucuya yüklemez.
- Çeviri cihazda yapılır. İlk kullanımda macOS dil paketi indirmek için internet bağlantısı isteyebilir.
- Düzenleyici e-posta adresi, telefon, kart numarası, IBAN ve IP adresi gibi bilgileri algılayıp bulanıklaştırabilir. Algılama bazı metinleri kaçırabileceğinden paylaşmadan önce görüntüyü inceleyin.
- Ekran kaydı iznini macOS yönetir. Otomatik kaydırma ayrıca Erişilebilirlik izni gerektirir.

### Kurulum

macOS 14+, Apple Translation içeren bir SDK ile Xcode 16 veya üzeri ve Python 3 gerekir.

```sh
./build.sh
open build/Kadraj.app
```

İlk derlemede yerel imzalama kimliği oluşturulur. Uygulamalar klasörüne kurup oradan açmak için:

```sh
./build.sh --install
```

Kısayollar ve yakalama ayarları [Türkçe kullanım kılavuzunda](GUIDE.tr.md) yer alır.

### Teknolojiler

| Katman | Teknoloji |
| --- | --- |
| macOS arayüzü ve düzenleyici | Swift, AppKit |
| Ekran yakalama ve kayıt | ScreenCaptureKit |
| Metin, QR ve çeviri | Apple Vision, Apple Translation |
| Derleme ve yerelleştirme | Swift Package Manager, Python |

</details>

---

Bu proje yapay zeka kodlama araçları (Claude Code) yardımıyla geliştirildi; kodu inceleyip test ettim.
