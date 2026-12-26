import AudioToolbox
import AVFoundation
import CoreAudio
import Accelerate
import Foundation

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
