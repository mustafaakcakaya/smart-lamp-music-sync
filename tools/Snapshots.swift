import SwiftUI

/// Draws every screen to PNG files. Built only by tools/snapshots.sh, never part of the app.
func snapshots(to folder: String) {
    let lamps = [Lamp(id: UUID(), name: "Hue color lamp"), Lamp(id: UUID(), name: "Hue white lamp")]
    let screens: [(String, (AppModel) -> Void)] = [
        ("welcome", { $0.welcomed = false }),
        ("bluetooth-off", { $0.state = .bluetoothOff }), ("bluetooth-denied", { $0.state = .bluetoothDenied }),
        ("searching", { $0.state = .searching; $0.slow = true }), ("choosing", { $0.state = .choosing }),
        ("connecting", { $0.state = .connecting; $0.slow = true }),
        ("pairing", { $0.state = .pairing(failed: false) }), ("pairing-failed", { $0.state = .pairing(failed: true) }),
        ("unsupported", { $0.state = .unsupported }),
        ("ready", { $0.state = .ready; $0.slow = true; $0.showsColor = false }), ("playing", { $0.state = .ready; $0.heard = true }),
    ]
    for turkish in [true, false] {
        isTurkish = turkish
        for (name, prepare) in screens {
            let model = AppModel(), meter = Meter()
            model.welcomed = true; model.lamps = lamps; model.lampName = lamps[0].name
            prepare(model)
            if model.heard { meter.level = 0.7; meter.note = 9 }
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: turkish ? .darkAqua : .aqua)
            let view = NSHostingView(rootView: RootView(model: model, meter: meter).background(Color(nsColor: .windowBackgroundColor)))
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: image)
            try! image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(folder)/\(name)-\(turkish ? "tr" : "en").png"))
        }
    }
}
