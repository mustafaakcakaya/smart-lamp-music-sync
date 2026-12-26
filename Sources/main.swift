import AppKit
import AVFoundation
import SwiftUI

/// Measurements are logged only with `--verbose`, so the log file stays small.
let verbose = CommandLine.arguments.contains("--verbose")
func recordDetail(_ s: @autoclosure () -> String) { if verbose { record(s()) } }

/// Appends one status line to ~/Library/Logs/SmartLampMusicSync.log.
func record(_ s: String) {
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/SmartLampMusicSync.log")
    let line = Data("\(Date()) \(s)\n".utf8)
    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line); try? h.close() } else { try? line.write(to: url) }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let lamp = LampLink()
    private let model = AppModel()
    private let meter = Meter()
    private let detector = BeatDetector()
    private let notes = NoteTracker()
    /// Sound is heard this long after capture; colors need all of it, beats are found faster and wait.
    private static let soundDelay = 0.24
    private static let beatHold = 0.135
    private var audio = SystemAudio()
    private var listening = false
    private var latestNote = 0
    private var volume: Float = -1
    private var volumeRead = 0.0
    private var meterDrawn = 0.0
    private var restartPending = false
    private var block: [Float] = []
    private var beats = 0
    private var lastNote = 0
    private var noteChanges = [Int](repeating: 0, count: 12)
    private var window: NSWindow!
    private var pulse: Float = 0
    private var slowTimer: Timer?

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.mainMenu = menu()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 420), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Smart Lamp Music Sync"
        window.delegate = self
        window.contentView = NSHostingView(rootView: RootView(model: model, meter: meter))
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] n in
            // The output device changed (headphones, speaker): rebuild for its timing.
            guard let self, (n.object as? AVAudioEngine) === self.audio.playbackEngine, !self.restartPending else { return }
            self.restartPending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.restartPending = false; self.restartAudio() }
        }
        model.begin = { [weak self] in
            UserDefaults.standard.set(true, forKey: "welcomed")
            self?.model.welcomed = true
            self?.lamp.start()
        }
        model.choose = { [weak self] in self?.lamp.choose($0) }
        model.chooseAnother = { [weak self] in self?.lamp.chooseAnother() }
        model.pair = { [weak self] in self?.lamp.pair() }
        model.setSync = { [weak self] on in
            UserDefaults.standard.set(on, forKey: "sync")
            self?.model.sync = on
            self?.restartAudio()
        }
        lamp.onChange = { [weak self] in self?.lampChanged() }
        window.center(); window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if model.welcomed { lamp.start() }
    }

    private func menu() -> NSMenu {
        let bar = NSMenu(), item = NSMenuItem(), app = NSMenu()
        app.addItem(withTitle: tr("Smart Lamp Music Sync Hakkında", "About Smart Lamp Music Sync"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: tr("Çık", "Quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = app
        bar.addItem(item)
        return bar
    }

    private func lampChanged() {
        model.lamps = lamp.lamps
        model.lampName = lamp.name
        model.showsColor = lamp.showsColor
        guard model.state != lamp.state else { return }
        model.state = lamp.state
        model.slow = false
        slowTimer?.invalidate()
        slowTimer = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { [weak self] _ in self?.model.slow = true }
        // Sound is only touched once a lamp is there to follow it.
        if lamp.state == .ready, !listening { listening = true; listen() }
    }

    private func restartAudio() {
        guard listening else { return }
        audio.stop()
        audio = SystemAudio()
        listen()
    }

    private func listen() {
        let synced = model.sync
        let audio = self.audio
        block = []
        model.audioError = nil
        do {
            try audio.start(delay: synced ? Self.soundDelay : nil) { [weak self] samples, rate, captured in
                guard let self else { return }
                // The detector is tuned for blocks of about 1024 samples.
                self.block += samples
                // A slow output such as a Bluetooth speaker can exceed the target; the light then waits for it.
                let extra = synced ? max(0, audio.outputLatency + 0.04 - Self.soundDelay) : 0
                while self.block.count >= 1024 {
                    let beat = self.block.withUnsafeBufferPointer {
                        let part = UnsafeBufferPointer(rebasing: $0[0..<1024])
                        self.notes.process(part, sampleRate: rate)
                        return self.detector.process(part, sampleRate: rate)
                    }
                    self.block.removeFirst(1024)
                    let level = self.detector.level, note = self.notes.note
                    DispatchQueue.main.asyncAfter(deadline: .now() + extra) { self.latestNote = note }
                    DispatchQueue.main.asyncAfter(deadline: .now() + extra + (synced ? Self.beatHold : 0)) {
                        self.update(level: level, beat: beat, captured: captured)
                    }
                }
            }
            record("system audio running, sync \(synced), output latency \(Int(audio.outputLatency * 1000)) ms")
        } catch {
            audio.stop()
            record("system audio failed, sync \(synced): \(error.localizedDescription)")
            if synced {
                model.sync = false
                self.audio = SystemAudio()
                listen()
            } else { model.audioError = error.localizedDescription }
        }
    }

    private func update(level: Float, beat: Bool, captured: Double) {
        let note = latestNote
        if hostMs() - meterDrawn > 60 {
            meterDrawn = hostMs()
            if meter.level != Double(level) { meter.level = Double(level) }
            if meter.note != note { meter.note = note }
        }
        if level > 0, !model.heard { model.heard = true; record("first sound heard") }
        if beat { beats += 1; if beats % 10 == 0 { recordDetail("beats \(beats) color changes \(noteChanges)" + (audio.line.map { String(format: " buffered %.0f ms, gaps %d", $0.fill / 48, $0.gaps) } ?? "")) } }
        pulse *= 0.9 // Slow enough that the bulb, updated about 8 times a second, still shows the peak.
        if beat { pulse = 1 }
        if note != lastNote { lastNote = note; noteChanges[note] += 1 }
        if hostMs() - volumeRead > 100 {
            volumeRead = hostMs()
            let v = systemVolume()
            if v != volume { volume = v; recordDetail(String(format: "volume %.2f, brightness %.0f-%.0f%%", v, lightBrightness(volume: v, level: 0, pulse: 0) * 100, lightBrightness(volume: v, level: 1, pulse: 1) * 100)) }
        }
        lamp.set(brightness: lightBrightness(volume: volume, level: level, pulse: pulse), color: note, whiten: Double(pulse) * 0.5, captured: beat ? captured : nil)
    }

    func windowWillClose(_ n: Notification) { NSApp.terminate(nil) }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        audio.stop(); lamp.restore()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

if CommandLine.arguments.contains("--selftest") { exit(selfTest() ? 0 : 1) }
let app = NSApplication.shared
app.setActivationPolicy(.regular)
#if SNAPSHOTS
snapshots(to: CommandLine.arguments[1])
exit(0)
#else
let delegate = AppDelegate()
app.delegate = delegate
app.run()
#endif
