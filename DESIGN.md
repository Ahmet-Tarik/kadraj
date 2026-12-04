# Kadraj tasarım kuralları

Kadraj bir **araç**tır (impeccable'ın "Operate" modu): kullanıcı bir işi bitirmeye çalışır.
Tanıdıklık ve hız süslemeden önce gelir; marka küçük ayrıntılarda yaşar.

## Görünüm
- **Yerel macOS denetimleri:** NSSegmentedControl, NSToolbar, SF Symbols. Standart
  davranışlar (pencere düğmeleri, imleçler, odak) yeniden icat edilmez.
- **Anlamsal renkler:** `underPageBackgroundColor`, `labelColor`, `secondaryLabelColor`,
  `controlAccentColor`. Açık ve koyu görünüm ikisi de birinci sınıf. Sabit gri yalnızca
  dama deseni gibi görünüme göre ayrıca seçilen yerlerde.
- **Hiyerarşi ağırlıkla:** başlık yarı kalın, açıklama ikincil renk ve küçük. Tek yazı
  ailesi (sistem fontu), sayılarda `monospacedDigit`.
- **Malzeme:** yüzen bildirim ve paneller `hudWindow` malzemesi, 12 pt sürekli köşe
  (`cornerCurve = .continuous`), 0,5 pt açık kenar çizgisi.

## Hareket (`Motion.swift`)
| Yüzey | Sıklık | Hareket |
|---|---|---|
| Bölge seçimi, düzenleyicinin açılması | Günde onlarca, klavyeyle | **Yok** |
| Bildirim (toast) | Ara sıra | Sağ alttan 12 pt yukarı kayarak + saydamlık, 220 ms ease-out; aynı yoldan 160 ms'de çıkar |
| Kaydırmalı yakalama | Ara sıra | Durum etiketi alanın altından 8 pt yukarı kayarak gelir; çerçeve yalnızca saydamlıkla |
| Geri sayım | Saniyede bir güncellenir | Tek bildirimde metin değişir, yeniden kaymaz |
| Renk seçici / cetvel | Klavyeyle, sık | **Yok**; büyüteç imleci anında izler |
| Ekran kaydı | Ara sıra | Durum hapı aşağıdan 8 pt kayarak gelir; kırmızı nokta sabit (yanıp sönmez); tıklama halkası 0,45→1 ölçek + sönme, 500 ms ease-out (hareketi azaltta yalnızca sönme) |
| Sabitlenmiş görüntü | Kullanıcı eylemiyle, ara sıra | Yerinde belirir/kaybolur (saydamlık); kapatma düğmesi üzerine gelince 150 ms'de belirir |

- Eğri: `cubic-bezier(0.23, 1, 0.32, 1)` (hızlı başla, yumuşak dur). `ease-in` kullanılmaz.
- Giriş ve çıkış aynı yoldan; çıkış girişten kısa.
- **Hareketi azalt** açıksa kayma yok, yalnızca saydamlık.
- Basılan öğe basıldığı **anda** tepki verir (bildirim hafifçe kararır), işlem bırakınca yapılır.
- Fare bildirimin üstündeyken süresi durur.

## Bölge seçimi
- Sürüklemeye başlamadan ekran **kararmaz**: yalnızca ince artı işareti ve imlecin sağ altında
  13×13 piksellik büyüteç.
- Sürüklerken yalnızca seçimin **dışı** %45 kararır. Kenar iki tonlu (dışta koyu, içte açık 1 pt),
  köşelerde beyaz "L" işaretleri; açık ve koyu sayfada eşit okunur.
- Boyut etiketi seçimin sağ alt köşesinin altında, hap biçiminde (nokta cinsinden), ekrandan taşmaz.
- Pencere üzerine gelince: pencere köşesine uyan yuvarlak, vurgu renkli kenar; dışı %30 kararır.

## Kaydırmalı yakalama
- Düğme yok: fare otomatik kaydırmada alanın ortasında tutulur, tek denetim **Esc** (o ana kadar
  yakalananla bitirir).
- Alan, bölge seçimiyle aynı dille çevrilir: dışı %28 kararır, iki tonlu kenar, beyaz köşe işaretleri.
- Alanın altında tıklanamayan hap biçiminde durum etiketi: dönen gösterge, "Kaydırılıyor · 1.903 pt",
  `esc` tuş rozeti ve "bitir".

## Düzenleyici çizimleri
- Spot ışığı: tüm alanlar tek katmanda %55 karartılır (alanlar üst üste binince koyulaşmaz).
- Otomatik gizleme düz, yuvarlak köşeli koyu kutu (#1C1C1E) kullanır; elle gizleme pikselleştirir.
  Güvenlik için otomatik olan geri çözülemeyen yöntemi seçer.

## Ekran kaydı
- Bölge seçimiyle aynı çerçeve dili; dışı yalnızca %18 kararır (kayıt sürerken çevre de görünür kalsın).
- Durum hapı: kırmızı nokta, süre (`0:12`), `esc` rozeti ve "bitir". Tıklanamaz, kayda girmez.
- Tıklama halkası vurgu renginde, sağ tıkta turuncu; kayda giren tek Kadraj penceresi budur.
- Video kartı görüntü kartıyla aynı; sol altta oynat simgesi ve süre rozeti (üzerine gelince gizlenir).

## Çeviri
- Çeviri ayrı bir pencerede değil, özgün yazının yerinde gösterilir: kullanıcı nereye bakacağını aramaz.
- Her blok kendi zemin rengiyle (çevresindeki piksellerin ortancası) kapatılır, yazı rengi özgün
  yazıdan alınır; böylece koyu kenar çubuğu koyu, mavi düğme mavi kalır.
- Uzun çeviri önce küçülerek sığar; tek satırlık etiket en fazla %60 uzayabilir, sonra küçülür.
- "Çevriliyor…" bildirimi hareketsiz değişir; sonuç bildirimi kaynak → hedef dili söyler.

## Metin
- Denetimler ne yaptığını söyler ("Kopyala ve kapat").
- Bildirim: **ne oldu** (başlık) + **şimdi ne yapılabilir** (alt satır).
  Hata: sorunu ve çözümü söyler ("Kaydedilemedi · klasöre yazma iznini kontrol edin").

## Erişilebilirlik
- Tüm simge düğmelerinin `accessibilityDescription`'ı ve ipucu metni var.
- Tuval, seçim katmanı ve kısayol kutusu sesli okuyucuya adlandırılmış.
- Bildirimler sesli okuyucuya duyurulur.

Kaynak: [impeccable](https://github.com/pbakaus/impeccable) (Operate modu, craft-floor),
[emilkowalski/skills](https://github.com/emilkowalski/skills) (apple-design, emil-design-eng).
