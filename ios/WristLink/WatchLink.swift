import CoreBluetooth
import Foundation
import Observation

/// The Bluetooth link to the watch. Connecting here also does the pairing, which is what lets the
/// watch show this iPhone's notifications, calls and music: iOS itself shares those with a paired
/// watch, without this app. What passes through the app is the health readings.
@Observable
final class WatchLink: NSObject {
    static let shared = WatchLink()

    enum Status: Equatable {
        case notSetUp
        case bluetoothOff
        case bluetoothNotAllowed
        case searching
        case notFound
        /// Found it; iOS may be asking to pair and to share notifications.
        case pairing
        case connected
        case syncing
        /// Out of range or off. iOS reconnects by itself.
        case waiting
        case problem(String)
    }

    private(set) var status: Status = .notSetUp
    private(set) var watchName = "Galaxy Watch"
    /// Whether iOS shares this iPhone's notifications with the watch. Nil until known.
    private(set) var sharesNotifications: Bool?
    private(set) var lastSync = UserDefaults.standard.object(forKey: Keys.lastSync) as? Date
    /// Goes up whenever readings arrive, so screens know to look again.
    private(set) var dataVersion = 0
    /// What happened lately, for sorting out problems. Never holds readings or notifications.
    private(set) var log: [String] = []
    /// The checksum of the plans the watch says it keeps: 0 for none, nil while it hasn't said.
    private(set) var plansOnWatch = (UserDefaults.standard.object(forKey: Keys.plansOnWatch) as? Int).map { UInt32(truncatingIfNeeded: $0) }
    /// False once a watch app has gone through a sync without a word about plans: it is too old to
    /// take them. Nil while that isn't known.
    private(set) var watchTakesPlans = UserDefaults.standard.object(forKey: Keys.takesPlans) as? Bool
    /// The workout on the watch right now, while a screen here asks for it. Nil without one.
    private(set) var live: LiveWorkout?
    /// When the watch last said anything about that. The workout's clock is counted on from here.
    private(set) var liveAt = Date.distantPast

    var isSetUp: Bool { UserDefaults.standard.string(forKey: Keys.watch) != nil }

    private enum Keys {
        static let watch = "watchID", name = "watchName", lastSync = "lastSync"
        static let plansOnWatch = "plansOnWatch", takesPlans = "watchTakesPlans"
    }

    private let service = CBUUID(string: LinkProtocol.service)
    private let controlID = CBUUID(string: LinkProtocol.control)
    private let dataID = CBUUID(string: LinkProtocol.data)

    private var central: CBCentralManager?
    private var watch: CBPeripheral?
    private var control: CBCharacteristic?
    private var assembler = FrameAssembler()
    private var damaged = 0
    private var serviceTries = 0
    private var searchTimeout: DispatchWorkItem?
    private var connectedCheck: DispatchWorkItem?
    private var syncTimeout: DispatchWorkItem?
    /// Since the watch app was last connected to: whether it has said which plans it keeps, and the
    /// checksum of the plans sent to it.
    private var heardOfPlans = false
    private var plansSent: UInt32?
    private var planTransfer: UInt8 = 0
    private var plansLater: DispatchWorkItem?
    private var wantsLive = false
    private var liveTimer: Timer?

    /// The watch is asked for this long at a time, and again well before it is over. If this app goes
    /// away without a word, the watch stops by itself when the time is up.
    private static let liveLease = 45, liveEvery: TimeInterval = 20

    // MARK: From the app

    /// At launch, also when iOS starts the app in the background because the watch is near.
    func start() {
        guard isSetUp, central == nil else { return }
        watchName = UserDefaults.standard.string(forKey: Keys.name) ?? watchName
        status = .waiting
        makeCentral()
    }

    /// "Connect watch": look for a watch in pairing mode. The first time, iOS asks for Bluetooth here.
    func connectWatch() {
        status = .searching
        if let central {
            if central.state == .poweredOn { search() } else { centralManagerDidUpdateState(central) }
        } else {
            makeCentral()
        }
    }

    func stopSearching() {
        endSearch()
        status = isSetUp ? .waiting : .notSetUp
    }

    /// The app came to the front.
    func refresh() {
        guard let central, central.state == .poweredOn, isSetUp, let watch else { return }
        if watch.state == .connected {
            switch status {
            case .connected, .problem: pull()
            default: break
            }
        } else if status != .searching && status != .pairing {
            central.connect(watch)
        }
    }

    func forgetWatch() {
        endSearch()
        if let watch { central?.cancelPeripheralConnection(watch) }
        watch = nil
        control = nil
        sharesNotifications = nil
        // Another watch may keep other plans, or none
        plansOnWatch = nil
        watchTakesPlans = nil
        for key in [Keys.watch, Keys.plansOnWatch, Keys.takesPlans] { UserDefaults.standard.removeObject(forKey: key) }
        status = .notSetUp
    }

    /// The plans were edited. Waits a moment, so a row of taps on a stepper makes one transfer.
    func plansChanged() {
        plansLater?.cancel()
        let later = DispatchWorkItem { [weak self] in self?.sendPlans() }
        plansLater = later
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: later)
    }

    /// A screen that shows the workout as it goes is up, or gone. While one is up the watch is asked
    /// for it again and again, which also has the watch measure oftener with its screen off: that
    /// costs the watch battery, so only a screen in front of the user asks.
    func showLive(_ wanted: Bool) {
        guard wanted != wantsLive else { return }
        wantsLive = wanted
        liveTimer?.invalidate()
        liveTimer = nil
        if wanted {
            askLive()
            liveTimer = Timer.scheduledTimer(withTimeInterval: Self.liveEvery, repeats: true) { [weak self] _ in self?.askLive() }
        } else {
            sendLive(seconds: 0)
            live = nil
        }
    }

    private func askLive() {
        // Every request is answered. Nothing for this long: the watch is away, or its app is from before this
        if live != nil, liveAt.timeIntervalSinceNow < -3 * Self.liveEvery { live = nil }
        sendLive(seconds: Self.liveLease)
    }

    private func sendLive(seconds: Int) {
        guard let watch, let control, watch.state == .connected else { return }
        watch.writeValue(LinkProtocol.live(seconds: seconds), for: control, type: .withResponse)
    }

    // MARK: Finding and connecting

    private func makeCentral() {
        // The identifier lets iOS start the app again in the background for the watch
        central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionRestoreIdentifierKey: "wristlink"])
    }

    private func note(_ text: String) {
        log.append("\(Date.now.formatted(date: .omitted, time: .standard))  \(text)")
        if log.count > 100 { log.removeFirst(log.count - 100) }
    }

    private func search() {
        guard let central else { return }
        endSearch()
        status = .searching
        // Paired in Settings earlier, and connected right now
        if let p = central.retrieveConnectedPeripherals(withServices: [service]).first {
            note("The watch is already connected to this iPhone")
            return found(p)
        }
        note("Looking for the watch")
        // No filter: the watch's service sits in the second half of its advertisement
        central.scanForPeripherals(withServices: nil)
        lookAmongConnected()
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, status == .searching else { return }
            endSearch()
            note("No watch found")
            status = .notFound
        }
        searchTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: timeout)
    }

    /// A watch that is still paired in Settings connects to this iPhone by itself when it comes near,
    /// and stops advertising once it has. If that happens while the search runs, the scan never sees
    /// it, so the devices connected right now are looked at again every few seconds.
    private func lookAmongConnected() {
        let check = DispatchWorkItem { [weak self] in
            guard let self, status == .searching, let central, central.state == .poweredOn else { return }
            if let p = central.retrieveConnectedPeripherals(withServices: [service]).first {
                note("The watch connected to this iPhone by itself")
                return found(p)
            }
            lookAmongConnected()
        }
        connectedCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: check)
    }

    private func endSearch() {
        searchTimeout?.cancel()
        searchTimeout = nil
        connectedCheck?.cancel()
        connectedCheck = nil
        if central?.isScanning == true { central?.stopScan() }
    }

    private func found(_ p: CBPeripheral) {
        endSearch()
        if let watch, watch.identifier != p.identifier { central?.cancelPeripheralConnection(watch) }
        adopt(p)
        status = .pairing
        // Requiring ANCS makes iOS ask to pair, and to share notifications, right away
        central?.connect(p, options: [CBConnectPeripheralOptionRequiresANCS: true])
    }

    private func adopt(_ p: CBPeripheral) {
        watch = p
        p.delegate = self
        control = nil
        assembler.reset()
    }

    private func problem(_ text: String) {
        note(text)
        status = .problem(text)
    }

    /// A pending connect never times out: iOS connects, and wakes the app, when the watch is back.
    private func waitForWatch(_ p: CBPeripheral) {
        guard isSetUp else { return }
        status = .waiting
        central?.connect(p)
    }

    // MARK: Fetching readings

    private func pull() {
        guard let watch, let control else { return }
        assembler.reset()
        status = .syncing
        // The longest write without response is also the longest notification the link carries
        watch.writeValue(LinkProtocol.pull(maxFrame: watch.maximumWriteValueLength(for: .withoutResponse)), for: control, type: .withResponse)
        expectAnswer()
    }

    /// The watch shows today's recovery, but has no history to work it out from.
    private func sendRecovery() {
        guard let watch, let control, let score = Recovery.history(days: 1, store: .shared).last?.score else { return }
        let day = Int(((Date.now.timeIntervalSince1970 + Double(TimeZone.current.secondsFromGMT())) / 86_400).rounded(.down))
        watch.writeValue(LinkProtocol.score(percent: score, day: day), for: control, type: .withResponse)
    }

    /// Sends the plans if the watch keeps other ones. Each version of them goes once while the watch
    /// app stays connected: if it didn't keep them, sending the same again won't help, and the next
    /// connection tries anew. The watch answers by saying what it keeps, which is the only thing that
    /// makes `plansOnWatch` change.
    private func sendPlans() {
        guard let watch, let control, watch.state == .connected, watchTakesPlans == true else { return }
        let plans = PlanStore.shared.plans
        let wanted = PlanCode.crc(plans)
        guard wanted != plansOnWatch, wanted != plansSent else { return }
        plansSent = wanted
        planTransfer &+= 1
        let writes = LinkProtocol.plans(PlanCode.encode(plans), transfer: planTransfer,
                                        maxWrite: watch.maximumWriteValueLength(for: .withoutResponse))
        for write in writes { watch.writeValue(write, for: control, type: .withResponse) }
        note("Sent the plans to the watch")
    }

    /// If the watch goes quiet in the middle, start over instead of saying "syncing" forever.
    private func expectAnswer() {
        syncTimeout?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, status == .syncing, watch?.state == .connected else { return }
            note("The watch went quiet")
            damaged += 1
            if damaged <= 3 { pull() } else { status = .connected }
        }
        syncTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: timeout)
    }

    private func received(_ frame: Data) {
        let event = assembler.add(frame)
        // The workout as it goes is no part of a sync, and mustn't keep a stalled one waiting
        if case .live(let workout)? = event {
            live = wantsLive ? workout : nil
            liveAt = .now
            return
        }
        if status == .syncing { expectAnswer() }
        switch event {
        case nil, .live:
            break
        case .batch(let id, let count, let readings, let parts, let totals):
            do {
                try ReadingStore.shared.add(readings, parts: parts, totals: totals)
            } catch {
                // Not acknowledged, so the watch keeps them
                return problem("The readings couldn't be saved on this iPhone")
            }
            note("\(readings.count) readings\(parts.isEmpty ? "" : " and a workout") received")
            damaged = 0
            dataVersion += 1
            if let watch, let control {
                watch.writeValue(LinkProtocol.ack(batch: id, count: count), for: control, type: .withResponse)
            }
        case .empty:
            syncTimeout?.cancel()
            damaged = 0
            status = .connected
            lastSync = .now
            UserDefaults.standard.set(lastSync, forKey: Keys.lastSync)
            sendRecovery()
            // A watch app that takes plans says which ones it keeps before it answers the first request
            if !heardOfPlans, watchTakesPlans != false {
                watchTakesPlans = false
                UserDefaults.standard.set(false, forKey: Keys.takesPlans)
            }
            sendPlans()
            Task { await AppleHealth.shared.saveNew() }
        case .plans(let crc):
            heardOfPlans = true
            if watchTakesPlans != true {
                watchTakesPlans = true
                UserDefaults.standard.set(true, forKey: Keys.takesPlans)
            }
            if plansOnWatch != crc {
                plansOnWatch = crc
                UserDefaults.standard.set(Int(crc), forKey: Keys.plansOnWatch)
            }
            sendPlans()
        case .hint:
            if status != .syncing { pull() }
        case .damaged:
            damaged += 1
            note("A batch arrived damaged")
            if damaged <= 3 { pull() } else { status = .connected }
        }
    }
}

extension WatchLink: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if status == .searching { return search() }
            guard isSetUp else {
                status = .notSetUp
                return
            }
            if watch == nil, let id = UserDefaults.standard.string(forKey: Keys.watch).flatMap(UUID.init),
               let p = central.retrievePeripherals(withIdentifiers: [id]).first {
                adopt(p)
            }
            guard let watch else { return problem("This iPhone no longer knows the watch. Connect it again.") }
            if watch.state == .connected { centralManager(central, didConnect: watch) } else { waitForWatch(watch) }
        case .unauthorized:
            status = .bluetoothNotAllowed
        case .poweredOff:
            endSearch()
            control = nil
            status = .bluetoothOff
        case .unsupported:
            problem("Bluetooth isn't available on this device")
        default:
            break
        }
    }

    func centralManager(_ central: CBCentralManager, willRestoreState state: [String: Any]) {
        if let p = (state[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first { adopt(p) }
    }

    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        guard status == .searching else { return }
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        guard services.contains(service) || name == "WristLink" else { return }
        note("Found the watch")
        found(p)
    }

    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        note("Connected")
        if p.identifier != watch?.identifier { adopt(p) }
        sharesNotifications = p.ancsAuthorized
        serviceTries = 0
        p.discoverServices([service])
    }

    func centralManager(_ central: CBCentralManager, didUpdateANCSAuthorizationFor p: CBPeripheral) {
        sharesNotifications = p.ancsAuthorized
        note(p.ancsAuthorized ? "Notifications are shared with the watch" : "Notifications aren't shared with the watch")
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        ended(p, error)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        ended(p, error)
    }

    private func ended(_ p: CBPeripheral, _ error: Error?) {
        guard p.identifier == watch?.identifier else { return }
        note("Disconnected\(error.map { ": \($0.localizedDescription)" } ?? "")")
        control = nil
        live = nil
        assembler.reset()
        syncTimeout?.cancel()
        if let code = (error as? CBError)?.code, code == .peerRemovedPairingInformation || code == .encryptionTimedOut {
            return problem("The watch has forgotten this iPhone, so this iPhone has to forget the watch too. In Settings, Bluetooth, tap the i next to the watch (it may be listed as WristLink) and choose Forget This Device. On the watch, open WristLink, tap Pair again or Connect, then Start Pairing. Then tap Try Again here.")
        }
        if isSetUp {
            waitForWatch(p)
        } else if status == .pairing {
            problem("The watch didn't finish pairing. Tap Start Pairing on the watch, then try again.")
        }
    }
}

extension WatchLink: CBPeripheralDelegate {
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        if let found = p.services?.first(where: { $0.uuid == service }) {
            return p.discoverCharacteristics([controlID, dataID], for: found)
        }
        // iOS can hold an older list of what the watch offers for a moment
        serviceTries += 1
        guard serviceTries < 5 else {
            return problem("The watch is connected, but WristLink isn't running on it. Open WristLink on the watch.")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, p.state == .connected else { return }
            p.discoverServices([service])
        }
    }

    func peripheral(_ p: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        // WristLink on the watch restarted
        guard control == nil || invalidatedServices.contains(where: { $0.uuid == service }) else { return }
        control = nil
        serviceTries = 0
        p.discoverServices([service])
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let data = service.characteristics?.first(where: { $0.uuid == dataID }),
              let control = service.characteristics?.first(where: { $0.uuid == controlID }) else {
            return problem("The watch app and this app don't match. Install the same version on both.")
        }
        self.control = control
        // Needs the encrypted link, so iOS asks to pair here if it hasn't yet
        p.setNotifyValue(true, for: data)
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if error != nil {
            control = nil
            return problem("The watch isn't paired. Tap Start Pairing on the watch, connect again, and tap Pair when this iPhone asks.")
        }
        guard characteristic.isNotifying else { return }
        UserDefaults.standard.set(p.identifier.uuidString, forKey: Keys.watch)
        if let name = p.name {
            watchName = name
            UserDefaults.standard.set(name, forKey: Keys.name)
        }
        sharesNotifications = p.ancsAuthorized
        damaged = 0
        heardOfPlans = false
        plansSent = nil
        pull()
        if wantsLive { askLive() }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if error == nil, let value = characteristic.value { received(value) }
    }

    func peripheral(_ p: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error { note("The watch didn't take a request: \(error.localizedDescription)") }
    }
}

#if DEBUG
extension WatchLink {
    /// For screenshots in the simulator, which has no Bluetooth.
    func pretend(_ status: Status) {
        self.status = status
        watchName = "Galaxy Watch8"
        sharesNotifications = true
        lastSync = .now.addingTimeInterval(-120)
        watchTakesPlans = true
        plansOnWatch = PlanCode.crc(PlanStore.shared.plans)
        if Demo.screen?.hasPrefix("workouts-live") == true {
            // Going, strength, 146 in zone 3, 32:14, 212 kcal, effort 7.4 and 10.1 for the day, 4 sets
            live = LiveWorkout(frame: [0x15, 2, 1, 146, 3, 0x8E, 0x07, 0, 0, 212, 0, 74, 101, 4, 128, 171, 195, 13, 16])
            liveAt = .now
        }
    }
}
#endif
