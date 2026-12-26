# Smart Lamp Music Sync

Bluetooth'lu bir Philips Hue ampulü Mac'te çalan müziğe bağlayan küçük bir Mac uygulaması. Hue Bridge gerekmiyor.

Uygulama o an en güçlü duyulan notayı bulup ampulü o notanın rengine çeviriyor, vuruşlarda parlatıyor. Parlaklık Mac'in ses seviyesini takip ediyor. Işık müzikle aynı anda gelsin diye ses 0,24 saniye geciktiriliyor.

Mac'in çaldığı ses dinleniyor. Mikrofon açılmıyor, ses kaydedilmiyor ve internete bir şey gönderilmiyor.

Işık hızla parlayıp renk değiştiriyor. Parlama saniyede en fazla üç ile sınırlı fakat ışığa duyarlı epilepsisi olanların kullanmamasını öneririm.

In English: this Mac app makes a Bluetooth Philips Hue bulb follow the music playing on your Mac, without a Hue Bridge. You can [download the beta](https://github.com/mustafaakcakaya/smart-lamp-music-sync/releases/download/v0.9.0/SmartLampMusicSync-0.9.0.dmg) for macOS 14.4 or later. It guides you through pairing in English. The light flashes quickly, so please do not use it around anyone with photosensitive epilepsy.

![Uygulama penceresi](docs/playing-tr.png)

## Gerekenler

- macOS 14.4 veya üstü (Apple Silicon ya da Intel)
- Bluetooth'lu bir Philips Hue ampul. Renkli LCA006 ile denedik. Beyaz ışık veren modellerde sadece parlaklığın değişmesi gerekiyor (bu modelleri denemedik).
- Ampulün kurulu olduğu telefondaki Hue uygulaması (ilk eşleştirme için)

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

## Notalar ve renkler

Oktav farkına bakılmıyor, ince Do ile kalın Do aynı rengi veriyor.

| Nota | Renk |
| --- | --- |
| Do | Kırmızı |
| Do# | Kızıl |
| Re | Turuncu |
| Re# | Kehribar |
| Mi | Sarı |
| Fa | Fıstık yeşili |
| Fa# | Yeşil |
| Sol | Turkuaz |
| Sol# | Gök mavisi |
| La | Mavi |
| La# | Mor |
| Si | Macenta |

## Sorun giderme

| Belirti | Çözüm |
| --- | --- |
| Lamba bulunamıyor | Elektriğini kontrol et, telefondaki Hue uygulamasını kapat |
| Eşleştirme olmuyor | Telefonda "Keşfedilebilir yap" seçeneğine yeniden bas, onaylanınca Hue uygulamasını kapat ve hemen "Eşleştir" düğmesine bas |
| Telefon ampulü bulamıyor | Mac'teki Smart Lamp Music Sync penceresini kapat |
| Işık tepki vermiyor | Müziğin Mac'ten çaldığını ve sistem sesi iznini kontrol et |
| Videoda ses geç geliyor | "Sesi ışıkla eşitle" işaretini kaldır |

Durum kaydı `~/Library/Logs/SmartLampMusicSync.log` dosyasında. Gecikme ve parlaklık ölçümlerini de görmek için uygulamayı şöyle açabilirsin.

```bash
open SmartLampMusicSync.app --args --verbose
```

## Sınırlar

- Aynı anda tek lamba kullanılıyor.
- Kulaklık, Bluetooth hoparlör, başka Hue modelleri ve Intel işlemcili Mac'lerde nasıl çalıştığını bilmiyoruz.
- 200 Hz civarının altındaki notalar rengi etkilemiyor.

## Test

Vuruş, nota ve ses bekletme testleri ampul olmadan, yapay sesle çalışıyor.

```bash
SmartLampMusicSync.app/Contents/MacOS/SmartLampMusicSync --selftest
```

Arayüzün bütün ekranlarını resim olarak çıkarmak için `tools/snapshots.sh <klasör>` komutunu kullanabilirsin.

## DMG hazırlama

```bash
./package.sh
```

DMG `dist/` klasörüne çıkıyor. Başka Mac'lerde uyarısız açılması için Developer ID sertifikası ve Apple onayı gerekiyor. Ayrıntılar `package.sh` dosyasının başında yazıyor.

## Lisans

MIT. Bu proje Philips Hue ya da Signify ile bağlantılı değildir.
