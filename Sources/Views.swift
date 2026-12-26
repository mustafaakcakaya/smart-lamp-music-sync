import SwiftUI

/// Turkish on a Turkish Mac, English everywhere else.
var isTurkish = Bundle.main.preferredLocalizations.first?.hasPrefix("tr") ?? false
func tr(_ turkish: String, _ english: String) -> String { isTurkish ? turkish : english }

final class AppModel: ObservableObject {
    @Published var welcomed = UserDefaults.standard.bool(forKey: "welcomed")
    @Published var state = LampState.starting
    @Published var lamps: [Lamp] = []
    @Published var lampName = ""
    @Published var showsColor = true
    /// The current step takes longer than usual.
    @Published var slow = false
    @Published var heard = false
    @Published var audioError: String?
    @Published var sync = UserDefaults.standard.object(forKey: "sync") as? Bool ?? true

    var begin: () -> Void = {}
    var choose: (Lamp) -> Void = { _ in }
    var chooseAnother: () -> Void = {}
    var pair: () -> Void = {}
    var setSync: (Bool) -> Void = { _ in }
}

/// Separate from the model because it changes many times a second.
final class Meter: ObservableObject {
    @Published var level = 0.0
    @Published var note = 0
}

private let noteColors: [Color] = [
    (1.00, 0.18, 0.16), (1.00, 0.36, 0.14), (1.00, 0.55, 0.12), (1.00, 0.70, 0.15),
    (1.00, 0.88, 0.20), (0.70, 0.92, 0.22), (0.20, 0.85, 0.35), (0.15, 0.85, 0.78),
    (0.22, 0.66, 1.00), (0.22, 0.36, 1.00), (0.55, 0.32, 1.00), (0.95, 0.28, 0.85),
].map { Color(red: $0.0, green: $0.1, blue: $0.2) }

private func openSettings(_ pane: String) {
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
}

struct RootView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var meter: Meter

    var body: some View {
        content
            .padding(28)
            .frame(width: 440, height: 420, alignment: .topLeading)
    }

    @ViewBuilder private var content: some View {
        if !model.welcomed { welcome } else {
            switch model.state {
            case .starting, .searching: searching
            case .bluetoothOff:
                Message(title: tr("Bluetooth kapalı", "Bluetooth is off"),
                        text: tr("Lambaya Bluetooth ile bağlanıyoruz. Bluetooth'u açınca kaldığı yerden devam eder.",
                                 "The app reaches your lamp over Bluetooth. It continues as soon as you turn Bluetooth on."))
            case .bluetoothDenied:
                Message(title: tr("Bluetooth izni gerekli", "Bluetooth permission needed"),
                        text: tr("Sistem Ayarları'nda Smart Lamp Music Sync için Bluetooth'u aç, sonra uygulamayı yeniden başlat.",
                                 "Turn on Bluetooth for Smart Lamp Music Sync in System Settings, then reopen the app.")) {
                    Button(tr("Ayarları aç", "Open Settings")) { openSettings("Privacy_Bluetooth") }.buttonStyle(.borderedProminent)
                }
            case .choosing: choosing
            case .connecting: connecting
            case .pairing(let failed): pairing(failed: failed)
            case .unsupported:
                Message(title: tr("Bu lamba desteklenmiyor", "This lamp is not supported"),
                        text: tr("Lamba Bluetooth ile ışık komutu kabul etmiyor. Bluetooth'lu bir Philips Hue ampul gerekiyor.",
                                 "It does not accept light commands over Bluetooth. You need a Philips Hue bulb with Bluetooth.")) { anotherLamp }
            case .ready: ready
            }
        }
    }

    private var anotherLamp: some View {
        Button(tr("Başka lamba seç", "Choose another lamp")) { model.chooseAnother() }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72)
            Text("Smart Lamp Music Sync").font(.title.bold())
            Text(tr("Bluetooth'lu Philips Hue lamban, Mac'te çalan müziğe göre renk değiştirir ve vuruşlarda parlar.",
                    "Your Bluetooth Philips Hue lamp changes color with the music on your Mac and flashes on the beat."))
            Label {
                Text(tr("Işık hızla parlar. Işığa duyarlı epilepsisi olanlar kullanmamalı.",
                        "The light flashes quickly. Do not use it if anyone nearby has photosensitive epilepsy."))
            } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            Text(tr("macOS birazdan Bluetooth ve sistem sesi için izin soracak. Mikrofon kullanılmaz, ses kaydedilmez.",
                    "macOS will ask for Bluetooth and system audio access. The microphone is not used and nothing is recorded."))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            HStack { Spacer(); Button(tr("Başla", "Start")) { model.begin() }.buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction) }
        }
    }

    private var searching: some View {
        Message(title: tr("Lamba aranıyor", "Looking for your lamp"),
                text: tr("Lambanın elektriği açık olsun ve Mac'e yakın dursun.", "Keep the lamp switched on and close to your Mac."), busy: true) {
            if model.slow {
                Text(tr("Hâlâ bulunamadı. Telefondaki Hue uygulamasını tamamen kapat; lamba telefona bağlıyken burada görünmeyebilir. Bluetooth'u olmayan eski Hue lambalar da görünmez.",
                        "Nothing yet. Quit the Hue app on your phone; a lamp connected to the phone may not show up here. Older Hue lamps without Bluetooth do not show up either."))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var choosing: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Lambanı seç", "Choose your lamp")).font(.title2.bold())
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(model.lamps) { lamp in
                        Button { model.choose(lamp) } label: {
                            HStack { Image(systemName: "lightbulb"); Text(lamp.name); Spacer(); Image(systemName: "chevron.right").foregroundStyle(.secondary) }
                                .padding(12)
                                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Text(tr("Lamban listede yoksa elektriğini kontrol et ve telefondaki Hue uygulamasını kapat.",
                    "If your lamp is missing, check its power and quit the Hue app on your phone."))
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var connecting: some View {
        Message(title: tr("Bağlanıyor", "Connecting"), text: model.lampName, busy: true) {
            if model.slow {
                Text(tr("Lambaya ulaşılamıyor. Elektriğini kontrol et, Mac'e yaklaştır ve telefondaki Hue uygulamasını kapat.",
                        "The lamp cannot be reached. Check its power, move it closer and quit the Hue app on your phone."))
                    .foregroundStyle(.secondary)
                anotherLamp
            }
        }
    }

    private func pairing(failed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Lambayı bir kez eşleştir", "Pair the lamp once")).font(.title2.bold())
            if failed {
                Label(tr("Lamba bu Mac'i henüz kabul etmedi. Adımları baştan dene.", "The lamp has not accepted this Mac yet. Try the steps again."),
                      systemImage: "exclamationmark.circle.fill").foregroundStyle(.orange)
            }
            Step(1, tr("Telefonda Hue uygulamasını aç.", "Open the Hue app on your phone."))
            Step(2, tr("Ayarlar → Sesli asistanlar → Google Home ya da Alexa bölümüne gir ve Keşfedilebilir yap'a bas. Sesli asistanın olması gerekmez.",
                       "Go to Settings → Voice assistants → Google Home or Alexa and tap Make discoverable. You do not need a voice assistant."))
            Step(3, tr("Telefon onaylayınca Hue uygulamasını tamamen kapat ve hemen Eşleştir'e bas. Lamba kısa süre eşleşmeye açık kalır.",
                       "Once the phone confirms, quit the Hue app and click Pair right away. The lamp accepts new devices only briefly."))
            Text(failed ? tr("Yine olmazsa Sistem Ayarları → Bluetooth listesinde lamba varsa kaldır.",
                             "If it still fails, remove the lamp from System Settings → Bluetooth if it is listed there.")
                        : tr("Menü adları Hue uygulamasının sürümüne göre değişebilir.", "Menu names can differ between versions of the Hue app."))
                .font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            HStack { anotherLamp; Spacer(); Button(tr("Eşleştir", "Pair")) { model.pair() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
        }
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Circle().fill(.green).frame(width: 9, height: 9)
                Text(model.lampName).font(.headline).lineLimit(1)
                Spacer()
                anotherLamp.controlSize(.small)
            }
            NoteStrip(meter: meter)
            if let error = model.audioError {
                Text(tr("Mac'in sesi dinlenemedi: ", "Could not listen to the Mac's sound: ") + error).foregroundStyle(.orange)
                audioSettings
            } else if model.heard {
                Text(tr("Müzik duyuluyor. Parlaklık Mac'in ses seviyesini takip eder.", "Music is playing. Brightness follows your Mac's volume."))
                    .foregroundStyle(.secondary)
            } else {
                Text(tr("Mac'te bir şarkı çal.", "Play a song on your Mac.")).font(.title3)
                if model.slow {
                    Text(tr("Müzik çalıyor ama ışık değişmiyorsa sistem sesi izni kapalı olabilir.",
                            "If music is playing but the light does not change, system audio access may be off."))
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    audioSettings
                }
            }
            if !model.showsColor {
                Text(tr("Bu lamba renk değiştirmiyor, yalnızca parlaklığı müziği takip eder.", "This lamp has no color, so only its brightness follows the music."))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Toggle(isOn: Binding(get: { model.sync }, set: { model.setSync($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Sesi ışıkla eşitle", "Keep sound and light together"))
                    Text(tr("Ses 0,24 saniye gecikir. Video izlerken kapat.", "Delays the sound by 0.24 seconds. Turn it off for videos."))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Text(tr("Pencereyi kapatınca lamba eski haline döner.", "Closing this window returns the lamp to how it was."))
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var audioSettings: some View {
        Button(tr("Ses iznini kontrol et", "Check audio access")) { openSettings("Privacy_AudioCapture") }
    }
}

private struct Message<Extra: View>: View {
    let title: String, text: String
    var busy = false
    @ViewBuilder var extra: Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                if busy { ProgressView().controlSize(.small) }
                Text(title).font(.title2.bold())
            }
            Text(text)
            extra
        }
    }
}

private extension Message where Extra == EmptyView {
    init(title: String, text: String, busy: Bool = false) { self.init(title: title, text: text, busy: busy) { EmptyView() } }
}

private struct Step: View {
    let number: Int, text: String
    init(_ number: Int, _ text: String) { self.number = number; self.text = text }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)").font(.callout.bold().monospacedDigit()).foregroundStyle(.white)
                .frame(width: 22, height: 22).background(Circle().fill(Color.accentColor))
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The twelve note colors; the one the lamp shows now is raised, and the bar below is the loudness.
private struct NoteStrip: View {
    @ObservedObject var meter: Meter

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 5) {
                ForEach(0..<12, id: \.self) { i in
                    let on = i == meter.note && meter.level > 0
                    RoundedRectangle(cornerRadius: 5).fill(noteColors[i]).opacity(on ? 1 : 0.28)
                        .frame(height: on ? 52 : 40)
                }
            }
            .frame(height: 52)
            GeometryReader { g in
                Capsule().fill(.quaternary)
                Capsule().fill(noteColors[meter.note]).frame(width: max(6, g.size.width * meter.level))
            }
            .frame(height: 6)
        }
        .accessibilityElement()
        .accessibilityLabel(tr("Çalan notanın rengi", "Color of the current note"))
    }
}
