import AppKit
import AudioToolbox
import AVFoundation
import CoreAudio
import Accelerate
import CoreBluetooth

// MARK: - Beat detection

/// Tracks loudness and bass onsets. Beats are at least 0.35 s apart, which keeps flashes under 3 per second.
final class BeatDetector {
    private var low: Float = 0
    private var average: Float = 0
    private var peak: Float = 0.01
    private var previous: Float = 0
    private var time = 0.0
    private var lastBeat = -1.0
    private(set) var level: Float = 0

    /// Feeds one block of samples; returns true when a beat starts in it.
    func process(_ samples: UnsafeBufferPointer<Float>, sampleRate: Double) -> Bool {
        guard !samples.isEmpty else { return false }
        let alpha = Float(1 - exp(-2 * Double.pi * 150 / sampleRate))
        var bassSum: Float = 0, fullSum: Float = 0
        for s in samples {
            low += alpha * (s - low)
            bassSum += low * low
            fullSum += s * s
        }
        let duration = Double(samples.count) / sampleRate
        time += duration
        let bass = (bassSum / Float(samples.count)).squareRoot()
        let full = (fullSum / Float(samples.count)).squareRoot()
        peak = max(full, peak * Float(exp(-duration / 8)), 0.004)
        level = full < 0.002 ? 0 : min(1, full / peak)
        let isBeat = bass > 0.0015 && bass > average * 1.7 && bass > previous && time - lastBeat > 0.35
        average += Float(1 - exp(-duration / 0.8)) * (bass - average)
        previous = bass
        if isBeat { lastBeat = time }
        return isBeat
    }
}

// MARK: - Note to color

/// Finds the strongest musical note (0 = C … 11 = B), ignoring the octave.
final class NoteTracker {
    static let names = ["Do", "Do#", "Re", "Re#", "Mi", "Fa", "Fa#", "Sol", "Sol#", "La", "La#", "Si"]
    private let log2Size: vDSP_Length = 13
    private let size = 8192
    private let setup = vDSP_create_fftsetup(13, FFTRadix(kFFTRadix2))!
    private var window: [Float]
    private var history: [Float]
    private var candidate = 0
    private var candidateTime = 0.0
    private var sinceChange = 1.0
    private(set) var note = 0

    init() {
        window = [Float](repeating: 0, count: size)
        history = [Float](repeating: 0, count: size)
        vDSP_hann_window(&window, vDSP_Length(size), Int32(vDSP_HANN_NORM))
    }
    deinit { vDSP_destroy_fftsetup(setup) }

    /// Feeds one block and updates `note`. A new note must last about 60 ms, and colors stay at least 0.35 s.
    func process(_ samples: UnsafeBufferPointer<Float>, sampleRate: Double) {
        history.removeFirst(min(samples.count, history.count))
        history += samples.suffix(size)
        let duration = Double(samples.count) / sampleRate
        sinceChange += duration
        var real = vDSP.multiply(history, window)
        var imag = [Float](repeating: 0, count: size)
        var power = [Float](repeating: 0, count: size / 2)
        real.withUnsafeMutableBufferPointer { re in
            imag.withUnsafeMutableBufferPointer { im in
                var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                vDSP_fft_zip(setup, &split, 1, log2Size, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(size / 2))
            }
        }
        // Below about 200 Hz neighboring notes are closer together than the FFT can separate.
        let step = sampleRate / Double(size)
        var strength = [Float](repeating: 0, count: 12)
        for bin in Int(200 / step)..<Int(2100 / step) where power[bin] > power[bin - 1] && power[bin] >= power[bin + 1] {
            let a = log(Double(power[bin - 1]) + 1e-9), b = log(Double(power[bin]) + 1e-9), c = log(Double(power[bin + 1]) + 1e-9)
            let curve = a - 2 * b + c
            let frequency = (Double(bin) + (curve < 0 ? 0.5 * (a - c) / curve : 0)) * step
            let midi = Int((69 + 12 * log2(frequency / 440)).rounded())
            // Favor lower peaks: higher ones are often overtones of the same note.
            strength[midi % 12] += power[bin].squareRoot() * Float((200 / frequency).squareRoot())
        }
        guard let loudest = strength.max(), loudest > 1, let best = strength.firstIndex(of: loudest) else { return }
        if best == candidate { candidateTime += duration } else { candidate = best; candidateTime = 0 }
        if candidate != note, candidateTime > 0.06, sinceChange > 0.35 { note = candidate; sinceChange = 0 }
    }
}

// MARK: - Mac volume

/// Volume of the current output device, 0…1; 0 when muted, 1 for outputs without a volume control.
func systemVolume() -> Float {
    var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var device = AudioObjectID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return 1 }
    address.mScope = kAudioDevicePropertyScopeOutput
    address.mSelector = kAudioDevicePropertyMute
    var muted: UInt32 = 0
    size = 4
    if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &muted) == noErr, muted != 0 { return 0 }
    address.mSelector = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
    var volume: Float32 = 1
    size = 4
    return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &volume) == noErr ? volume : 1
}

/// The Mac's volume sets the base brightness; a beat lifts it by up to 40 % of the volume's ceiling.
func lightBrightness(volume: Float, level: Float, pulse: Float) -> Float {
    volume * (0.55 + 0.05 * level + 0.4 * pulse)
}

// MARK: - Delayed playback

/// Stereo ring buffer that is read a fixed time after it is written. Clock drift between the two sides is
/// corrected by reading up to 0.3 % faster or slower, and only when the delay is off by more than 12 ms.
final class DelayLine {
    private let capacity = 1 << 17
    private var left: [Float], right: [Float]
    private var written = 0
    private var position = 0.0
    private var primed = false
    private var correcting = false
    private var smoothedError = 0.0
    private let target: Double
    private let ratio: Double
    private let lock = NSLock()
    private(set) var gaps = 0

    /// `delay` and the ring are in input samples; `ratio` is input rate / output rate.
    init(delay: Int, ratio: Double) {
        target = Double(delay); self.ratio = ratio
        left = [Float](repeating: 0, count: capacity)
        right = left
    }

    var fill: Double { lock.lock(); defer { lock.unlock() }; return Double(written) - position }

    func write(_ frames: Int, _ sample: (Int) -> (Float, Float)) {
        lock.lock(); defer { lock.unlock() }
        for f in 0..<frames {
            let (l, r) = sample(f), i = (written + f) & (capacity - 1)
            left[i] = l; right[i] = r
        }
        written += frames
    }

    func read(_ frames: Int, _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>) {
        lock.lock(); defer { lock.unlock() }
        if !primed, Double(written) - position >= target {
            primed = true; correcting = false; smoothedError = 0
            position = Double(written) - target
        }
        if primed {
            let error = Double(written) - position - target
            smoothedError += 0.02 * (error - smoothedError)
            if abs(smoothedError) > 576 { correcting = true }
            if correcting, abs(smoothedError) < 96 { correcting = false; if ratio == 1 { position = position.rounded() } }
        }
        let speed = ratio * (correcting ? 1 + max(-0.003, min(0.003, smoothedError / 48000)) : 1)
        let mask = capacity - 1
        for f in 0..<frames {
            let i = Int(position)
            guard primed, i + 2 < written, i > 0 else {
                if primed { primed = false; gaps += 1 }
                l[f] = 0; r[f] = 0
                continue
            }
            let t = Float(position - Double(i))
            func value(_ b: [Float]) -> Float {
                let a = b[(i - 1) & mask], c = b[i & mask], d = b[(i + 1) & mask], e = b[(i + 2) & mask]
                if t == 0 { return c }
                return c + 0.5 * t * (d - a + t * (2 * a - 5 * c + 4 * d - e + t * (3 * (c - d) + e - a)))
            }
            l[f] = value(left); r[f] = value(right)
            position += speed
        }
    }
}

// MARK: - System audio

func hostMs(_ time: UInt64 = AudioGetCurrentHostTime()) -> Double { Double(AudioConvertHostTimeToNanos(time)) / 1e6 }

struct AudioError: LocalizedError {
    let step: String, code: OSStatus
    var errorDescription: String? { "\(step) (\(code))" }
}

/// Listens to what the Mac plays through a Core Audio process tap. The microphone is never opened.
final class SystemAudio {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "system-audio", qos: .userInteractive)
    private let engine = AVAudioEngine()
    private(set) var line: DelayLine?
    private(set) var outputLatency = 0.0
    var playbackEngine: AVAudioEngine { engine }

    /// This process as a Core Audio object, or nil if Core Audio does not know it yet.
    private func ownProcess() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var pid = getpid(), object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let code = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return code == noErr && object != kAudioObjectUnknown ? object : nil
    }

    /// Calls the handler with mono samples and the sample rate, on a background queue.
    /// The last argument is the host time in ms at which the newest sample was captured.
    /// With `delay` (seconds until the sound is heard), the original sound is muted and replayed late by this app.
    func start(delay: Double?, _ handler: @escaping ([Float], Double, Double) -> Void) throws {
        func check(_ code: OSStatus, _ step: String) throws { if code != noErr { throw AudioError(step: step, code: code) } }
        var excluded: [AudioObjectID] = []
        var box: DelayLine?
        let boxLock = NSLock()
        var outputRate = 0.0
        if delay != nil {
            // Playback starts first (silent) so that Core Audio knows this process and the tap can leave it out.
            outputRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
            guard outputRate > 0, let format = AVAudioFormat(standardFormatWithSampleRate: outputRate, channels: 2) else { throw AudioError(step: "output", code: -1) }
            let source = AVAudioSourceNode(format: format) { _, _, frames, output in
                let out = UnsafeMutableAudioBufferListPointer(output)
                let l = out[0].mData!.assumingMemoryBound(to: Float.self), r = out[1].mData!.assumingMemoryBound(to: Float.self)
                boxLock.lock(); let line = box; boxLock.unlock()
                if let line { line.read(Int(frames), l, r) } else { for f in 0..<Int(frames) { l[f] = 0; r[f] = 0 } }
                return noErr
            }
            engine.attach(source)
            engine.connect(source, to: engine.mainMixerNode, format: format)
            try engine.start()
            outputLatency = engine.outputNode.presentationLatency
            // Without this exclusion the app would hear itself and echo forever.
            guard let own = ownProcess() else { throw AudioError(step: "own process", code: -1) }
            excluded = [own]
        }
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: excluded)
        description.isPrivate = true
        description.muteBehavior = delay == nil ? .unmuted : .mutedWhenTapped
        try check(AudioHardwareCreateProcessTap(description, &tap), "tap")
        var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format), "format")
        // No sub-device: a headset's own microphone must not end up in the input.
        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "SmartLampMusicSync",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
        ]
        try check(AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device), "device")
        let rate = format.mSampleRate
        if let delay {
            let line = DelayLine(delay: Int(max(0.04, delay - outputLatency) * rate), ratio: rate / outputRate)
            self.line = line
            boxLock.lock(); box = line; boxLock.unlock()
        }
        let line = self.line
        try check(AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { _, input, inputTime, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let first = buffers.first, let raw = first.mData, first.mNumberChannels > 0 else { return }
            let channels = Int(first.mNumberChannels)
            let frames = Int(first.mDataByteSize) / 4 / channels
            let data = raw.assumingMemoryBound(to: Float.self)
            if let line {
                let second = buffers.count > 1 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil
                line.write(frames) { f in
                    let l = data[f * channels]
                    return (l, channels > 1 ? data[f * channels + 1] : second?[f] ?? l)
                }
            }
            handler((0..<frames).map { f in (0..<channels).reduce(Float(0)) { $0 + data[f * channels + $1] } / Float(channels) }, rate, hostMs(inputTime.pointee.mHostTime) + Double(frames) / rate * 1000)
        }, "callback")
        try check(AudioDeviceStart(device, proc), "start")
    }

    func stop() {
        if let proc { AudioDeviceStop(device, proc); AudioDeviceDestroyIOProcID(device, proc) }
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        engine.stop()
    }
}

// MARK: - Bulb

final class Bulb: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private let advertised = CBUUID(string: "FE0F")
    private let lightService = CBUUID(string: "932C32BD-0000-47A2-835A-A8D455B859DD")
    private let combined = CBUUID(string: "932C32BD-0007-47A2-835A-A8D455B859DD")
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var control: CBCharacteristic?
    private var original: Data?
    private var pending: Data?
    private var inFlight = false
    private var lastWrite = Date.distantPast
    // Latency samples in ms, logged every 60 light changes.
    private var pendingCapture: Double?
    private var sentCapture: Double?
    private var sentAt = 0.0
    private var sentBrightness: [Double] = []
    private var writes: [Double] = []
    private var totals: [Double] = []
    private(set) var ready = false
    var onStatus: (String) -> Void = { _ in }

    func start() { central = CBCentralManager(delegate: self, queue: .main) }

    /// Keeps only the newest state, so a slow link never builds up lag.
    func set(brightness: Float, color: Int, whiten: Double, captured: Double?) {
        guard ready else { return }
        if pendingCapture == nil { pendingCapture = captured }
        let (cx, cy) = Bulb.palette[color % Bulb.palette.count]
        // Beats lean toward white: the bulb gives far more light there than in deep colors.
        let x = cx + (0.3227 - cx) * whiten, y = cy + (0.3290 - cy) * whiten
        let b = UInt8(max(1, min(254, brightness * 254)))
        let ux = UInt16(x * 65535), uy = UInt16(y * 65535)
        pending = Data([1, 1, 1, 2, 1, b, 4, 4, UInt8(ux & 255), UInt8(ux >> 8), UInt8(uy & 255), UInt8(uy >> 8)])
        flush()
    }

    func restore() {
        ready = false
        if let p = peripheral, let c = control, let o = original { p.writeValue(o, for: c, type: .withResponse) }
    }

    private func flush() {
        guard !inFlight, let data = pending, let p = peripheral, let c = control,
              Date().timeIntervalSince(lastWrite) > 0.08 else { return }
        pending = nil; inFlight = true; lastWrite = Date()
        sentBrightness.append(Double(data[5]) / 2.54)
        if sentBrightness.count >= 40 { recordDetail("volume \(Int(systemVolume() * 100)) sent brightness % [\(summary(sentBrightness))] max \(Int(sentBrightness.max()!))"); sentBrightness = [] }
        sentCapture = pendingCapture; pendingCapture = nil; sentAt = hostMs()
        p.writeValue(data, for: c, type: .withResponse)
    }

    /// One color per note as CIE xy, going around the color wheel from C.
    static let palette: [(Double, Double)] = [
        (0.690, 0.308), // C  red
        (0.640, 0.340), // C# scarlet
        (0.590, 0.385), // D  orange
        (0.540, 0.420), // D# amber
        (0.470, 0.475), // E  yellow
        (0.380, 0.540), // F  lime
        (0.172, 0.695), // F# green
        (0.160, 0.350), // G  turquoise
        (0.155, 0.180), // G# sky blue
        (0.154, 0.050), // A  blue
        (0.240, 0.095), // A# purple
        (0.400, 0.170), // B  magenta
    ]

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        guard c.state == .poweredOn else { onStatus("Bluetooth kapalı ya da izin yok"); return }
        onStatus("Ampul aranıyor…")
        c.scanForPeripherals(withServices: [advertised])
    }
    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        guard peripheral == nil else { return }
        peripheral = p; p.delegate = self
        c.stopScan(); c.connect(p)
        onStatus("Ampul bulundu, bağlanılıyor…")
    }
    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) { p.discoverServices([lightService]) }
    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) { reconnect() }
    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) { reconnect() }
    private func reconnect() {
        ready = false; control = nil; inFlight = false; pending = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if let p = self.peripheral { self.central.connect(p) } }
    }
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        p.services?.forEach { p.discoverCharacteristics([combined], for: $0) }
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        guard let c = s.characteristics?.first(where: { $0.uuid == combined }) else { return }
        control = c
        p.readValue(for: c) // An unpaired read makes macOS start pairing.
    }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        if let error {
            onStatus("Eşleşme bekleniyor: Hue uygulamasında ampulü görünür yap (\(error.localizedDescription))")
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if self.control === c, !self.ready { p.readValue(for: c) } }
            return
        }
        if original == nil {
            original = c.value
            record("start state " + (c.value ?? Data()).map { String(format: "%02x", $0) }.joined())
        }
        ready = true
        onStatus("Bağlandı, müziği aç")
    }
    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        inFlight = false
        writes.append(hostMs() - sentAt)
        if let sentCapture { totals.append(hostMs() - sentCapture) }
        if totals.count >= 15 {
            recordDetail("latency ms: bluetooth write [\(summary(writes))] beat to bulb confirmation [\(summary(totals))]")
            writes = []; totals = []
        }
        if let error { onStatus("Ampul komutu reddetti: \(error.localizedDescription)") }
    }
}

// MARK: - App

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
    private let bulb = Bulb()
    private let detector = BeatDetector()
    private let notes = NoteTracker()
    /// Sound is heard this long after capture; colors need all of it, beats are found faster and wait.
    private static let soundDelay = 0.24
    private static let beatHold = 0.135
    private var audio = SystemAudio()
    private var latestNote = 0
    private var volume: Float = -1
    private var volumeRead = 0.0
    private var restartPending = false
    private let sync = NSButton(checkboxWithTitle: "Sesi ışıkla eşitle (video izlerken kapat)", target: nil, action: nil)
    private var block: [Float] = []
    private var heard = false
    private var beats = 0
    private var lastNote = 0
    private var noteChanges = [Int](repeating: 0, count: 12)
    private let status = NSTextField(wrappingLabelWithString: "Başlıyor…")
    private let meter = NSLevelIndicator()
    private var window: NSWindow!
    private var pulse: Float = 0

    func applicationDidFinishLaunching(_ n: Notification) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 160), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Smart Lamp Music Sync"
        window.delegate = self
        status.frame = NSRect(x: 20, y: 80, width: 320, height: 60)
        meter.frame = NSRect(x: 20, y: 20, width: 320, height: 18)
        meter.levelIndicatorStyle = .continuousCapacity
        meter.maxValue = 1
        window.contentView?.addSubview(status)
        window.contentView?.addSubview(meter)
        sync.frame = NSRect(x: 18, y: 48, width: 324, height: 20)
        sync.target = self; sync.action = #selector(toggleSync)
        sync.state = UserDefaults.standard.object(forKey: "sync") as? Bool ?? true ? .on : .off
        window.contentView?.addSubview(sync)
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] n in
            // The output device changed (headphones, speaker): rebuild for its timing.
            guard let self, (n.object as? AVAudioEngine) === self.audio.playbackEngine, !self.restartPending else { return }
            self.restartPending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.restartPending = false; self.restartAudio() }
        }
        window.center(); window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        bulb.onStatus = { [weak self] in self?.show($0) }
        bulb.start()
        listen()
    }

    private func show(_ s: String) { status.stringValue = s; record(s) }

    @objc private func toggleSync() {
        UserDefaults.standard.set(sync.state == .on, forKey: "sync")
        restartAudio()
    }

    private func restartAudio() {
        audio.stop()
        audio = SystemAudio()
        listen()
    }

    private func listen() {
        let synced = sync.state == .on
        let audio = self.audio
        block = []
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
            if synced {
                record("sync failed: \(error.localizedDescription)")
                sync.state = .off
                self.audio = SystemAudio()
                listen()
            } else { show("Mac'in sesi dinlenemedi: \(error.localizedDescription)") }
        }
    }

    private func update(level: Float, beat: Bool, captured: Double) {
        let note = latestNote
        meter.doubleValue = Double(level)
        if level > 0, !heard { heard = true; record("first sound heard") }
        if beat { beats += 1; if beats % 10 == 0 { recordDetail("beats \(beats) color changes \(noteChanges)" + (audio.line.map { String(format: " buffered %.0f ms, gaps %d", $0.fill / 48, $0.gaps) } ?? "")) } }
        pulse *= 0.9 // Slow enough that the bulb, updated about 8 times a second, still shows the peak.
        if beat { pulse = 1 }
        if note != lastNote { lastNote = note; noteChanges[note] += 1 }
        if hostMs() - volumeRead > 100 {
            volumeRead = hostMs()
            let v = systemVolume()
            if v != volume { volume = v; recordDetail(String(format: "volume %.2f, brightness %.0f-%.0f%%", v, lightBrightness(volume: v, level: 0, pulse: 0) * 100, lightBrightness(volume: v, level: 1, pulse: 1) * 100)) }
        }
        bulb.set(brightness: lightBrightness(volume: volume, level: level, pulse: pulse), color: note, whiten: Double(pulse) * 0.5, captured: beat ? captured : nil)
    }

    func windowWillClose(_ n: Notification) { NSApp.terminate(nil) }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        audio.stop(); bulb.restore()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

/// Median and 95th percentile.
func summary(_ values: [Double]) -> String {
    guard !values.isEmpty else { return "-" }
    let v = values.sorted()
    return String(format: "median %.0f, p95 %.0f, n %d", v[v.count / 2], v[min(v.count - 1, v.count * 95 / 100)], v.count)
}

/// Synthetic check: a 120 BPM kick over noise must give about 2 beats per second; silence and steady noise few or none.
func selfTest() -> Bool {
    var beatDelays: [Double] = []
    func count(_ make: (Double) -> Float) -> Int {
        let d = BeatDetector(); var beats = 0
        beatDelays = []
        for block in 0..<(48000 * 20 / 1024) {
            let s = (0..<1024).map { make(Double(block * 1024 + $0) / 48000) }
            if s.withUnsafeBufferPointer({ d.process($0, sampleRate: 48000) }) {
                beats += 1
                beatDelays.append((Double((block + 1) * 1024) / 48000).truncatingRemainder(dividingBy: 0.5) * 1000)
            }
        }
        return beats
    }
    let kick = count { t in
        let p = t.truncatingRemainder(dividingBy: 0.5)
        return Float(0.3 * exp(-p * 18) * sin(2 * .pi * 60 * p)) + Float.random(in: -0.02...0.02)
    }
    print("beat detection delay ms: \(summary(beatDelays))")
    let silence = count { _ in 0 }
    let noise = count { _ in Float.random(in: -0.05...0.05) }
    // Delay line: 60 s of a 1 kHz sine, written with a clock 0.02 % fast, must come out smooth and on time.
    let line = DelayLine(delay: 9600, ratio: 1)
    var phase = 0, owed = 0.0, last: Float = 0, biggestStep: Float = 0, fills: [Double] = []
    var l = [Float](repeating: 0, count: 512), r = l
    for turn in 0..<(48000 * 60 / 512) {
        owed += 512 * 1.0002
        let n = Int(owed); owed -= Double(n)
        line.write(n) { f in let v = Float(sin(2 * .pi * 1000 * Double(phase + f) / 48000)); return (v, v) }
        phase += n
        line.read(512, &l, &r)
        if turn > 40 { for v in l { biggestStep = max(biggestStep, abs(v - last)); last = v } } else { last = l[511] }
        if turn > 40 { fills.append(line.fill / 48) }
    }
    // A 1 kHz sine moves at most 0.131 per sample.
    let smooth = biggestStep < 0.14 && line.gaps == 0 && fills.max()! - fills.min()! < 30
    print("delay line: biggest step \(biggestStep), gaps \(line.gaps), buffered ms \(summary(fills)) -> \(smooth)")

    // Every note from A3 to B5, with overtones and a constant 60 Hz bass, in an order that jumps around.
    let tracker = NoteTracker()
    var correct = 0
    var noteDelays: [Double] = []
    for step in 0..<27 {
        let midi = 57 + step * 7 % 27, expected = midi % 12
        let f = 440 * pow(2, Double(midi - 69) / 12)
        for block in 0..<28 {
            let s = (0..<1024).map { n -> Float in
                let t = 2 * Double.pi * Double((step * 28 + block) * 1024 + n) / 48000
                var v: Double = 0.1 * sin(60 * t)
                v += 0.1 * sin(f * t)
                v += 0.05 * sin(2 * f * t)
                v += 0.03 * sin(3 * f * t)
                return Float(v)
            }
            let before = tracker.note
            s.withUnsafeBufferPointer { tracker.process($0, sampleRate: 48000) }
            if before != expected, tracker.note == expected { noteDelays.append(Double(block + 1) * 1024 / 48) }
        }
        if tracker.note == expected { correct += 1 } else { print("\(NoteTracker.names[expected]) (\(Int(f)) Hz) heard as \(NoteTracker.names[tracker.note])") }
    }
    print("notes: \(correct)/27, detection delay ms: \(summary(noteDelays))")
    print("20 s: kick=\(kick) (expected ~40) silence=\(silence) noise=\(noise)")
    return smooth && (37...42).contains(kick) && silence == 0 && noise <= 8 && correct == 27
}

if CommandLine.arguments.contains("--selftest") { exit(selfTest() ? 0 : 1) }
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
