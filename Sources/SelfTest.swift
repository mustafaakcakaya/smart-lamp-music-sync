import Foundation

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
