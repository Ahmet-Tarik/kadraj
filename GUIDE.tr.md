# Kadraj

macOS menü çubuğunda çalışan ekran görüntüsü uygulaması (macOS 14+).

## Derleme

```bash
./build.sh
open build/Kadraj.app
```

Gereksinimler: macOS 14+, Translation çerçevesini içeren macOS SDK’sı (Xcode 16+) ve Python 3.

Uygulamalar klasörüne kurmak için:

```bash
./build.sh --install
```

İlk açılışta (ya da ekran kaydı izni yoksa) **Kurulum** penceresi izinlerin durumunu gösterir;
menüden "Kurulum ve İzinler…" ile her zaman açılabilir. Uygulama simgesi
`scripts/make-icon.swift` ile çizilir (`swift scripts/make-icon.swift`).

## Dil

Ayarlar › **Dil**: Türkçe, English, 中文, हिन्दी, Español, Français, العربية, বাংলা, Português,
Русский, 日本語 ya da sistem dili. Seçince Kadraj yeni dilde yeniden açılır; Arapçada arayüz
sağdan sola döner. Kaynak metinler Türkçedir; çeviriler `scripts/translations/` tablolarındadır ve
`scripts/build-translations.py` derlemede hepsini denetler (eksik çeviri, `{0}` yer tutucusu,
kısayol işaretleri). Yeni metin eklerken kodda `L("Türkçe metin")` kullanın ve tabloya satır ekleyin.

## Kullanım

Kısayollar **menü › Ayarlar… (⌘,)** bölümünden değiştirilebilir: kutuya tıklayıp yeni
tuş birleşimine basın. Varsayılanlar:

| Kısayol | İş |
|---|---|
| ⌘⇧2 | Bölge seç (ekran dondurulur, sürükleyerek seçin, Esc iptal) |
| ⌘⇧1 | Tam ekran (imlecin olduğu ekran) |
| ⌥⇧⌘2 | Kaydırmalı yakalama: bölge ya da pencere seçin; Kadraj sayfanın sonuna kadar kendisi kaydırır (Erişilebilirlik izni gerekir). **Esc** ya da Bitti: o ana kadar yakalananla durdurur |
| ⌃⌥⌘O | Yazı / QR tanı: seçilen bölgedeki yazı ya da QR içeriği panoya kopyalanır |

Bölge seçerken sürüklemeden bir pencereye tıklarsanız o pencere yakalanır.

**Renk Seç ve Ölç** (menüden; kısayolu Ayarlar'dan verilebilir): ekran donar, imlecin yanında
piksel büyüteci ve renk kodu görünür; imleçten dört yöndeki en yakın kenara kadar ölçü (pt)
çizilir. Tıklama renk kodunu, ⌘C ölçüyü kopyalar; ok tuşları imleci 1 pt (Shift ile 10) kaydırır.

**Ekrana sabitleme** (düzenleyicide 📌 ya da ⌘P, menüde "Son Görüntüyü Sabitle"): görüntü her
zaman üstte duran küçük bir pencere olur. Sürükleyerek taşıyın, kaydırarak ya da iki parmakla
boyutlandırın; sağ tık: kopyala, kaydet, düzenle, saydamlık, gerçek boyut, kapat. Esc kapatır.

Yakalanan görüntü panoya kopyalanır, `~/Pictures/Kadraj` klasörüne kaydedilir ve
sağ altta küçük bir önizleme çıkar. Düzenleyici yalnızca **önizlemeye tıklanınca** ya da
menüden **Son Görüntüyü Düzenle** seçilince açılır.

Menüdeki **Diğer** altında: aktif pencereyi / herhangi bir pencereyi yakalama, son bölgeyi tekrar yakalama, 3 sn gecikmeli ekran görüntüsü,
dosyadan ve panodan açma. **Başlangıçta Aç** ile bilgisayar açılınca Kadraj da açılır.

### Hızlı erişim kartı ve geçmiş

Her yakalamadan sonra sağ altta bir **kart** belirir (en fazla 4 üst üste):
- Küçük resmi **sürükleyip başka bir uygulamaya bırakın** (Slack, Mail, Finder…).
- Üzerine gelince: **Düzenle · Kopyala · Sabitle · Kaydet / Finder'da Göster**, sol üstte ×.
- Tıklamak düzenleyiciyi açar; fare kartın üstündeyken kapanmaz.

Menü › **Geçmiş…**: kayıt klasöründeki görüntüler (en yeni önce). Çift tıklama düzenler;
sağ tık: Kopyala, Düzenle, Sabitle, Finder'da Göster, Çöp Sepetine Taşı. Görüntüler sürüklenebilir.

Ayarlar › **Genel** › Kaydetme: PNG/JPEG, Retina'yı 1x kaydet, otomatik kaydet/kopyala, klasör.

### Ekran kaydı

**Ekranı Kaydet** (varsayılan ⌥⇧⌘R): bir bölge sürükleyin ya da bir pencereye tıklayın, kayıt hemen
başlar. **Diğer › Tam Ekranı Kaydet** imlecin bulunduğu ekranın tamamını kaydeder.

- Alanın altındaki hap süreyi gösterir; **Esc** ya da kısayola yeniden basmak kaydı bitirir.
  Kayıt sürerken menü çubuğu simgesi kırmızı durdur simgesine döner.
- Kadraj'ın çerçevesi ve durum etiketi videoya girmez; imleç ve tıklama halkaları girer
  (Ayarlar › Genel › "Ekran kaydında tıklamaları göster"). Sağ tık turuncu halkadır.
- Video, kayıt klasörüne Retina çözünürlüğünde, 60 kare/sn'ye kadar H.264 MP4 olarak kaydedilir.
- Sağ altta beliren kart: tıklayınca oynatılır, sürüklenip Slack/Mail'e bırakılabilir.
  Düğmeler: **GIF olarak kaydet** (en fazla 960 piksel, 15 kare/sn; uzun videolarda daha az;
  GIF dosyası panoya da kopyalanır), **Kopyala** (dosya olarak), **Finder'da Göster**.
- Ses kaydedilmez.

### Ekrandaki yazıyı çevirme

**Ekrandaki Yazıyı Çevir** (varsayılan ⌃⌥⌘T): bir bölge seçin; yazı cihaz üzerinde okunur
(Vision), dili kendiliğinden algılanır ve Apple'ın çeviri motoruyla çevrilir. İnternete bir şey gitmez.

- Çeviri, özgün yazının **tam üstüne** sabitlenir: aynı zemin rengi, aynı yazı rengi, sığacak boyutta.
  Paragraflar paragraf olarak, menü öğeleri ve düğmeler tek satır olarak çevrilir.
  Sabitlenen görüntü Esc ya da × ile kapanır; sağ tıkla kopyalanıp kaydedilebilir.
- Çevrilen metnin tamamı panoya da kopyalanır.
- Hedef dil Ayarlar › Genel › **Çeviri dili** (varsayılan: uygulama dili).
- macOS bir dili Kadraj'da ilk kez kullanırken onay ya da dil paketi indirmesi isteyebilir; bunun için
  küçük bir "Çeviri dili hazırlanıyor…" penceresi açılır.
- Bengalce Apple'ın çeviri motorunda desteklenmiyor; macOS 15 ve sonrası gerekir.

### Düzenleyici

Araçlar başlık çubuğundadır; sağda imlecin altındaki rengin kodu, görüntü boyutu ve
yakınlaştırma görünür.

| Tuş | İş |
|---|---|
| V | Seç / Taşı: çizilmiş nesneye tıklayıp sürükleyin (her araçta ⌘ + tıklama da seçer); seçili nesnenin köşe/uç tutamaçlarını sürükleyerek boyutlandırın |
| C | Kırp: sürükleyip bırakınca kırpılır (⌘Z geri alır; çizimler kaybolmaz) |
| A / R / O / H | Ok / Kutu / Elips / Fosforlu kalem |
| T / N / B | Yazı / Numara / Gizle (pikselleştir) |
| S | Spot ışığı: seçilen alanlar dışında görüntüyü karartır (birden çok alan olabilir) |
| M | Büyüteç: sürüklediğiniz noktayı 2× büyüten daire |
| Shift + sürükle | Ok ve fosforlu kalemi 45°'ye, kutu ve elipsi kareye/daireye kilitle |
| Sil (⌫) | Seçili nesneyi sil (seçim yoksa son çizimi geri al) |
| Ok tuşları | Seçili nesneyi 1 pt (Shift ile 10 pt) kaydır |
| Tab | İmlecin altındaki rengin kodunu (#RRGGBB) kopyala |
| ⌘+ / ⌘− / ⌘0 / ⌘1 | Yakınlaştır / uzaklaştır / sığdır / %100 (trackpad'de iki parmakla da) |
| ⌘Z / ⇧⌘Z | Geri al / Yinele (taşıma, silme, renk değişikliği dahil) |
| ⌘C | Çizimli hâlini panoya kopyala ve kapat |
| ⌘S | Kaydet (son görüntüyse aynı dosyanın üzerine), panoya kopyala ve kapat |
| Esc | Seçimi bırak; seçim yoksa kapat |

Bir nesne seçiliyken renk ya da kalınlık değiştirmek o nesneye uygulanır.

**Arka plan** düğmesi görüntüyü paylaşıma hazır hâle getirir: gradyan zemin, kenar boşluğu,
yuvarlak köşeler ve gölge. Önizlemede görünen, kaydedilen ve kopyalanan görüntünün aynısıdır.
Aynı menüdeki **Oran** bölümü çıktıyı 1:1, 4:3, 16:9 ya da 9:16'ya getirir (boşluk zeminle dolar).

**Hassas bilgileri gizle** düğmesi e-posta, telefon, kart numarası, IBAN ve IP adreslerini
cihaz üzerinde bulup düz koyu kutularla kapatır. Kart numarası Luhn, IBAN mod-97 ile doğrulanır;
sıradan sayılara dokunulmaz. Kutular pikselleştirme değil düz renktir, çünkü pikselleştirilmiş
yazı bazen geri çözülebilir. Tek ⌘Z hepsini geri alır.

İlk kullanımda **Sistem Ayarları › Gizlilik ve Güvenlik › Ekran ve Sistem Sesi Kaydı**
bölümünden Kadraj'a izin verin ve uygulamayı yeniden açın. Bu izin bir kez verilir:
`build.sh`, `setup-signing.sh` ile oluşturulan kalıcı bir sertifikayla imzaladığı için
yeni derlemeler macOS'a aynı uygulama olarak görünür. Sertifika `.signing/` klasöründeki
ayrı bir anahtarlıkta durur; bu klasörü silerseniz izni bir kez daha vermeniz gerekir.

## Dosyalar

- `AppDelegate.swift` — menü çubuğu, kısayollar, yakalama akışı
- `HotKeys.swift` — sistem genelinde kısayollar (Carbon)
- `ScreenCapture.swift` — ScreenCaptureKit ile ekran yakalama
- `SelectionOverlay.swift` — dondurulmuş ekranda bölge seçimi
- `Output.swift` — panoya kopyalama, kaydetme, bildirim
- `Annotations.swift` — çizim nesneleri ve çizici (ekran ve dışa aktarma aynı kodu kullanır)
- `CanvasView.swift` — düzenleyici tuvali: fare, yazı girişi, geri alma
- `EditorWindow.swift` — düzenleyici penceresi ve araç çubuğu
- `ScrollStitcher.swift` — kaydırılan karelerin satır imzalarıyla birleştirilmesi
- `ScrollCapture.swift` — kaydırmalı yakalama oturumu (çerçeve, Bitti/İptal)
- `TextRecognizer.swift` — Vision ile yazı (Türkçe/İngilizce) ve QR tanıma
- `Log.swift` — tanı günlüğü (`~/Library/Logs/Kadraj.log`)
- `InspectOverlay.swift` — renk seçici (büyüteç) ve cetvel
- `PinWindow.swift` — ekrana sabitlenmiş görüntü penceresi
- `Motion.swift` — ortak hareket dili (eğri, süreler, "hareketi azalt")
- `Windows.swift` — pencere listesi ve aktif pencere yakalama
- `Shortcuts.swift` — kısayol modeli, tuş adları, kayıt (UserDefaults)
- `SettingsWindow.swift` — Ayarlar penceresi ve kısayol kaydedici
- `SensitiveDetector.swift` — hassas bilgi bulucu (Vision + doğrulamalı desenler)
- `ScreenRecorder.swift` — ekran kaydı (SCStream → AVAssetWriter), tıklama halkaları, GIF dönüştürme
- `CaptureCards.swift` — hızlı erişim kartı (görüntü ve video)
- `ScreenTranslator.swift` — ekran çevirisi (Vision + NaturalLanguage + Translation), çeviriyi yerine çizme

## Yol haritası

1. ~~Temel yakalama~~
2. ~~Düzenleyici: ok, yazı, dikdörtgen, numara, gizleme, geri alma~~
3. ~~Kaydırmalı yakalama, yazı/QR tanıma, pencere yakalama~~
4. ~~Renk seçici, cetvel, arka plan, ekrana sabitleme~~
5. ~~A: hızlı erişim kartı, geçmiş, kaydetme ayarları~~
6. ~~B: hassas bilgi gizleme, spot ışığı, büyüteç, sosyal medya oranları~~
7. ~~C: ekran kaydı (MP4/GIF), tıklama halkaları~~
8. ~~D: cihaz üzerinde çeviri~~

Tasarım kuralları: [DESIGN.md](DESIGN.md)
