import CoreBluetooth
import Foundation

struct Lamp: Identifiable, Equatable {
    let id: UUID
    let name: String
}

enum LampState: Equatable {
    case starting
    case bluetoothOff
    case bluetoothDenied
    case searching
    case choosing
    case connecting
    /// The lamp refuses this Mac until it is made discoverable. `failed` is true after an attempt by the user.
    case pairing(failed: Bool)
    case unsupported
    case ready
}

/// Finds Hue lamps over Bluetooth, pairs with one and sends it light states.
final class LampLink: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private let advertised = CBUUID(string: "FE0F")
    private let lightService = CBUUID(string: "932C32BD-0000-47A2-835A-A8D455B859DD")
    private let colorOnly = CBUUID(string: "932C32BD-0005-47A2-835A-A8D455B859DD")
    private let combined = CBUUID(string: "932C32BD-0007-47A2-835A-A8D455B859DD")
    private var central: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var current: CBPeripheral?
    private var control: CBCharacteristic?
    private var hasColor = true
    private var original: Data?
    private var restored = false
    private var pending: Data?
    private var inFlight = false
    private var lastWrite = Date.distantPast
    private var searchID = 0
    private var attemptsLeft = 0
    private var askedByUser = false
    // Latency samples in ms, logged every 15 beats.
    private var pendingCapture: Double?
    private var sentCapture: Double?
    private var sentAt = 0.0
    private var sentBrightness: [Double] = []
    private var writes: [Double] = []
    private var totals: [Double] = []

    private(set) var lamps: [Lamp] = []
    private(set) var state = LampState.starting {
        didSet { if state != oldValue { record("lamp: \(state)") }; onChange() }
    }
    var onChange: () -> Void = {}
    var name: String { current.flatMap { p in lamps.first { $0.id == p.identifier }?.name ?? p.name } ?? "Hue" }
    var showsColor: Bool { hasColor }

    private var savedID: UUID? {
        get { UserDefaults.standard.string(forKey: "lamp").flatMap(UUID.init) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: "lamp") }
    }

    func start() { central = CBCentralManager(delegate: self, queue: .main) }

    // MARK: Finding a lamp

    /// With `automatic`, a single lamp is used without asking.
    private func search(automatic: Bool) {
        searchID += 1
        lamps = []; peripherals = [:]
        state = .searching
        for p in central.retrieveConnectedPeripherals(withServices: [lightService]) { add(p, name: p.name) }
        central.scanForPeripherals(withServices: [advertised])
        decide(searchID, automatic: automatic, after: 4)
    }

    private func decide(_ id: Int, automatic: Bool, after delay: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [self] in
            guard id == searchID, state == .searching else { return }
            if lamps.isEmpty { decide(id, automatic: automatic, after: 2) }
            else if automatic, lamps.count == 1 { choose(lamps[0]) }
            else { state = .choosing }
        }
    }

    private func add(_ p: CBPeripheral, name: String?) {
        guard peripherals[p.identifier] == nil else { return }
        peripherals[p.identifier] = p
        lamps.append(Lamp(id: p.identifier, name: name ?? "Hue"))
        onChange()
    }

    func choose(_ lamp: Lamp) {
        guard let p = peripherals[lamp.id] else { return }
        connect(p)
    }

    /// Gives the current lamp its old light back, then lists the lamps nearby.
    func chooseAnother() {
        let old = current
        restore()
        current = nil; control = nil; savedID = nil
        searchID += 1
        let id = searchID
        state = .searching
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [self] in
            if let old { central.cancelPeripheralConnection(old) }
            guard id == searchID, central.state == .poweredOn else { return }
            search(automatic: false)
        }
    }

    // MARK: Connecting and pairing

    private func connect(_ p: CBPeripheral) {
        searchID += 1
        central.stopScan()
        if p !== current { original = nil; attemptsLeft = 0; askedByUser = false }
        peripherals[p.identifier] = p
        current = p; p.delegate = self
        control = nil; inFlight = false; pending = nil; restored = false
        state = .connecting
        central.connect(p)
    }

    /// Called once the user has made the lamp discoverable. A lamp only accepts a new device on a fresh connection.
    func pair() {
        guard let p = current, central.state == .poweredOn else { return }
        askedByUser = true; attemptsLeft = 2
        connect(p)
    }

    private func pairingRefused() {
        if attemptsLeft > 0 {
            attemptsLeft -= 1
        } else {
            // Stay disconnected here: the phone needs the lamp to make it discoverable.
            state = .pairing(failed: askedByUser)
        }
        if let p = current { central.cancelPeripheralConnection(p) }
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn:
            if let p = current { connect(p) }
            else if let id = savedID, let p = c.retrievePeripherals(withIdentifiers: [id]).first { connect(p) }
            else { search(automatic: true) }
        case .unauthorized: control = nil; state = .bluetoothDenied
        case .poweredOff, .unsupported: control = nil; state = .bluetoothOff
        default: break
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        add(p, name: advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? p.name)
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) { p.discoverServices([lightService]) }
    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) { lost(p, error) }
    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) { lost(p, error) }

    private func lost(_ p: CBPeripheral, _ error: Error?) {
        guard p === current else { return }
        if let error { record("connection lost: \(error.localizedDescription)") }
        control = nil; inFlight = false; pending = nil
        if (error as? CBError)?.code == .peerRemovedPairingInformation { state = .pairing(failed: true); return }
        guard state == .connecting || state == .ready else { return }
        state = .connecting
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in
            if p === current, state == .connecting { central.connect(p) }
        }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil, p === current else { return }
        guard let light = p.services?.first(where: { $0.uuid == lightService }) else { return refuse(p) }
        p.discoverCharacteristics([combined, colorOnly], for: light)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        guard error == nil, p === current else { return }
        guard let c = s.characteristics?.first(where: { $0.uuid == combined }) else { return refuse(p) }
        hasColor = s.characteristics?.contains { $0.uuid == colorOnly } ?? false
        control = c
        p.readValue(for: c) // An unpaired read makes macOS start pairing.
    }

    private func refuse(_ p: CBPeripheral) {
        state = .unsupported
        central.cancelPeripheralConnection(p)
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard p === current else { return }
        if let error {
            record("lamp refused the read: \(error.localizedDescription)")
            pairingRefused()
            return
        }
        if original == nil {
            original = c.value
            record("start state " + (c.value ?? Data()).map { String(format: "%02x", $0) }.joined() + ", color \(hasColor)")
        }
        savedID = p.identifier
        attemptsLeft = 0
        state = .ready
    }

    // MARK: Light

    /// Keeps only the newest state, so a slow link never builds up lag.
    func set(brightness: Float, color: Int, whiten: Double, captured: Double?) {
        guard state == .ready, !restored else { return }
        if pendingCapture == nil { pendingCapture = captured }
        let (cx, cy) = LampLink.palette[color % LampLink.palette.count]
        // Beats lean toward white: the bulb gives far more light there than in deep colors.
        let x = cx + (0.3227 - cx) * whiten, y = cy + (0.3290 - cy) * whiten
        let b = UInt8(max(1, min(254, brightness * 254)))
        let ux = UInt16(x * 65535), uy = UInt16(y * 65535)
        var data = Data([1, 1, 1, 2, 1, b])
        if hasColor { data += [4, 4, UInt8(ux & 255), UInt8(ux >> 8), UInt8(uy & 255), UInt8(uy >> 8)] }
        pending = data
        flush()
    }

    func restore() {
        guard state == .ready, let p = current, let c = control, let o = original else { return }
        pending = nil; restored = true // Light changes still on their way must not overwrite this.
        p.writeValue(o, for: c, type: .withResponse)
    }

    private func flush() {
        guard !inFlight, let data = pending, let p = current, let c = control,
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

    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        guard p === current else { return }
        inFlight = false
        writes.append(hostMs() - sentAt)
        if let sentCapture { totals.append(hostMs() - sentCapture) }
        if totals.count >= 15 {
            recordDetail("latency ms: bluetooth write [\(summary(writes))] beat to bulb confirmation [\(summary(totals))]")
            writes = []; totals = []
        }
        if let error { recordDetail("write failed: \(error.localizedDescription)") }
    }
}
