# Smart Lamp Music Sync

**English:** A Mac app that makes a Bluetooth Philips Hue bulb follow the music playing on your Mac, no Hue Bridge needed. [Download the beta](https://github.com/mustafaakcakaya/smart-lamp-music-sync/releases/download/v0.9.0/SmartLampMusicSync-0.9.0.dmg) (macOS 14.4 or later). The app is in English and guides you through pairing. The light flashes quickly; do not use it around anyone with photosensitive epilepsy.

Bluetooth'lu bir Philips Hue ampulü Mac'te çalan müziğe bağlar. Hue Bridge gerekmez.

- **Renk:** 12 notanın her birinin bir rengi var; ampul o an en güçlü duyulan notayı izler.
- **Vuruş:** Her vuruşta ışık parlar ve kısa süreliğine beyaza yaklaşır.
- **Parlaklık:** Mac'in ses seviyesini takip eder.
- **Eşitleme:** Ses 0,24 saniye bekletilir, ışık ve müzik neredeyse aynı anda gelir.

Uygulama yalnızca Mac'in çaldığı sesi dinler. Mikrofonu açmaz, sesi kaydetmez, internete bir şey göndermez.

> **Uyarı:** Işık müzikle birlikte hızla parlar ve renk değiştirir. Parlamalar saniyede üçü geçmeyecek şekilde sınırlı, yine de ışığa duyarlı epilepsisi olanlar kullanmamalı.

![Uygulama penceresi](docs/playing-tr.png)

## Gerekenler

- macOS 14.4 veya üstü (Apple Silicon ya da Intel)
- Bluetooth'lu bir Philips Hue ampul. Renkli LCA006 ile denendi. Yalnızca beyaz ışık veren modellerde renk değişmez, sadece parlaklık müziği takip eder (bu modeller denenmedi).
- Ampulün kurulu olduğu telefondaki Hue uygulaması (yalnızca ilk eşleştirme için)

## Kurulum

1. [SmartLampMusicSync-0.9.0.dmg](https://github.com/mustafaakcakaya/smart-lamp-music-sync/releases/download/v0.9.0/SmartLampMusicSync-0.9.0.dmg) dosyasını indir (beta).
2. DMG'yi aç, uygulamayı Applications klasörüne sürükle ve oradan başlat.
3. Bluetooth ve sistem sesi izinlerini ver, ekrandaki adımlarla lambayı eşleştir.
4. Mac'te bir şarkı çal.

Eşleştirme bir kez yapılır, sonraki açılışlarda aynı lambaya bağlanır. Pencereyi kapatınca lamba eski haline döner.

### Kaynak koddan derleme

Xcode Command Line Tools gerekir (`xcode-select --install`).

```bash
./build.sh
open SmartLampMusicSync.app
```

Yeniden derlersen macOS izinleri tekrar sorabilir.

## Sorun giderme

| Belirti | Çözüm |
| --- | --- |
| Lamba bulunamıyor | Elektriğini kontrol et, telefondaki Hue uygulamasını kapat |
| Eşleştirme olmuyor | Telefonda **Keşfedilebilir yap**'a yeniden bas, onaylanınca Hue uygulamasını kapat ve hemen **Eşleştir**'e bas |
| Telefon ampulü bulamıyor | Mac'teki Smart Lamp Music Sync penceresini kapat |
| Işık tepki vermiyor | Müziğin Mac'ten çaldığını ve sistem sesi iznini kontrol et |
| Videoda ses geç geliyor | "Sesi ışıkla eşitle" işaretini kaldır |

Durum kaydı `~/Library/Logs/SmartLampMusicSync.log` dosyasındadır. Gecikme ve parlaklık ölçümlerini de görmek için:

```bash
open SmartLampMusicSync.app --args --verbose
```

## Sınırlar

- Aynı anda tek lamba kullanılır.
- Kulaklık, Bluetooth hoparlör ve başka Hue modelleri denenmedi.
- Yaklaşık 200 Hz altındaki kalın notalar rengi seçmez, yalnızca vuruşu tetikler.

## Test

Vuruş, nota ve ses bekletme testleri ampul olmadan, yapay sesle çalışır:

```bash
SmartLampMusicSync.app/Contents/MacOS/SmartLampMusicSync --selftest
```

Arayüzün bütün ekranlarını resim olarak çıkarmak için: `tools/snapshots.sh <klasör>`

## DMG hazırlama

```bash
./package.sh
```

DMG `dist/` klasörüne çıkar. Başka Mac'lerde uyarısız açılması için Developer ID sertifikası ve Apple onayı gerekir, `package.sh` başındaki açıklamaya bak.

## Lisans

MIT. Bu proje Philips Hue ya da Signify ile bağlantılı değildir.
