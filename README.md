# Smart Lamp Music Sync

Bluetooth'lu bir Philips Hue ampulü Mac'te çalan müziğe bağlar. Hue Bridge gerekmez.

- **Renk:** 12 notanın her birinin bir rengi var; ampul o an en güçlü duyulan notayı izler.
- **Vuruş:** Her vuruşta ışık parlar ve kısa süreliğine beyaza yaklaşır.
- **Parlaklık:** Mac'in ses seviyesini takip eder.
- **Eşitleme:** Ses 0,24 saniye bekletilir, ışık ve müzik neredeyse aynı anda gelir.

Uygulama yalnızca Mac'in çaldığı sesi dinler. Mikrofonu açmaz, sesi kaydetmez, internete bir şey göndermez.

> **Uyarı:** Işık müzikle birlikte hızla parlar ve renk değiştirir. Parlamalar saniyede üçü geçmeyecek şekilde sınırlı, yine de ışığa duyarlı epilepsisi olanlar kullanmamalı.

## Gerekenler

- macOS 14.4 veya üstü
- Xcode Command Line Tools (`xcode-select --install`)
- Bluetooth'lu, renkli bir Hue ampul (LCA006 ile denendi)
- Ampulün kurulu olduğu telefondaki Hue uygulaması

## Kurulum

```bash
./build.sh
open SmartLampMusicSync.app
```

Bluetooth ve sistem sesi izinlerini ver, sonra ampulü bir kez eşleştir:

1. Ampulün elektriği açık olsun, Mac'i yakınına getir.
2. Telefonda Hue uygulamasında **Ayarlar → Sesli asistanlar → Google Home** (ya da Alexa) bölümünden **Keşfedilebilir yap**'a bas. Sesli asistanın olması gerekmez; menü adları sürüme göre değişebilir.
3. Telefondaki Hue uygulamasını kapat, Smart Lamp Music Sync'i kapatıp aç.
4. Pencerede "Bağlandı, müziği aç" yazınca Mac'ten bir şarkı çal.

Pencereyi kapatınca ampul eski haline döner. Yeniden derlersen macOS izinleri tekrar sorabilir.

## Sorun giderme

| Belirti | Çözüm |
| --- | --- |
| Eşleşme beklemede kalıyor | Ampulü yeniden keşfedilebilir yap, uygulamayı kapatıp aç |
| Telefon ampulü bulamıyor | Mac'teki Smart Lamp Music Sync penceresini kapat |
| Işık tepki vermiyor | Müziğin Mac'ten çaldığını ve sistem sesi iznini kontrol et |
| Videoda ses geç geliyor | "Sesi ışıkla eşitle" işaretini kaldır |

Durum kaydı `~/Library/Logs/SmartLampMusicSync.log` dosyasındadır. Gecikme ve parlaklık ölçümlerini de görmek için:

```bash
open SmartLampMusicSync.app --args --verbose
```

## Sınırlar

- Bulduğu ilk Hue ampule bağlanır; birden fazla ampul arasında seçim yoktur.
- Kulaklık, Bluetooth hoparlör ve başka Hue modelleri denenmedi.
- Yaklaşık 200 Hz altındaki kalın notalar rengi seçmez, yalnızca vuruşu tetikler.

## Test

Vuruş, nota ve ses bekletme testleri ampul olmadan, yapay sesle çalışır:

```bash
SmartLampMusicSync.app/Contents/MacOS/SmartLampMusicSync --selftest
```

## Lisans

MIT. Bu proje Philips Hue ya da Signify ile bağlantılı değildir.
