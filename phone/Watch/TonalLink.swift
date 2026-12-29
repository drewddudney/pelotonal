import Foundation
import Combine
import CoreBluetooth
import WatchKit
import RideCore

/// The watch's own Bluetooth link to the Tonal (HOMEGYM), with no iPhone in between (TonalLinkProtocol).
///
/// The gym's Tonal app advertises the HOMEGYM link service. Opening this app connects to it: the Tonal it found
/// before, else the first one it finds (there's one in the house). While a "Lift on the Tonal" workout runs, the
/// watch writes its wearer's heart rate to it about once a second; the Tonal shows and records it as it would a
/// paired strap's. A Tonal that publishes its workout state also starts and ends that workout (WorkoutManager).
///
/// A newer Tonal app also takes the original Tonal watch's controls (docs/WATCH-CONTROLS.md): it publishes the
/// live weight and workout state, the movement and the track, and the end-of-set countdown; the watch sends weight,
/// weight on/off, pause/resume, back/skip and music commands, each answered (or refused with a reason).
///
/// watchOS keeps Bluetooth going while the app is open or a workout runs; the link reconnects whenever the app opens.
///
/// Partner watches: each watch is its own link and says whose it is (hello, `C0DE1008`) as soon as the link is up and
/// whenever its wearer changes, so the Tonal's Bluetooth panel names it. A Tonal without the hello characteristic just
/// doesn't get one.
final class TonalLink: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    enum Status: Equatable {
        case idle, searching, connecting, connected, bluetoothOff, unauthorized
    }
    @Published private(set) var status: Status = .idle
    /// What the Tonal says it's doing; nil until it says (or if this Tonal doesn't publish it).
    @Published private(set) var state: TonalLinkState?
    /// The Tonal took the last heart reading.
    @Published private(set) var heartTaken = false
    /// The weight, workout and music right now; nil from an older Tonal app.
    @Published private(set) var live: TonalLive?
    /// The movement and the track that go with `live`.
    @Published private(set) var words: TonalWords?
    /// A timed rest between sets on the Tonal, on this watch's clock (RestCountdown). Kept through a short link drop
    /// while it runs; the Tonal's next live packet re-times it or ends it.
    @Published private(set) var rest: RestCountdown?
    /// When the link went while a rest was kept (nil while the Tonal is heard).
    private var restDroppedAt: Date?
    /// The end-of-set countdown, as the Tonal beeps (2, 1, 0 left).
    let cues = PassthroughSubject<TonalCue, Never>()
    /// When the Tonal's own player was last heard playing.
    private(set) var tonalMusicPlayedAt: Date?
    /// The Tonal's own player is the music to control: playing now, or within the last 5 minutes (paused from the
    /// watch, say). A track merely loaded doesn't count: then the music is the iPhone's (AirPlay to the Tonal included).
    var tonalMusicActive: Bool {
        if live?.musicPlaying == true { return true }
        return tonalMusicPlayedAt.map { Date().timeIntervalSince($0) < 300 } ?? false
    }
    var connected: Bool { status == .connected }
    /// How the link stands, for a lift's pages while there's no Tonal to control (LiftLinkNotice).
    var notice: LiftLinkNotice {
        switch status {
        case .idle: return .make(.notConnected)
        case .searching: return .make(.looking)
        case .connecting: return .make(.connecting)
        case .connected: return .make(.withoutControls)
        case .bluetoothOff: return .make(.bluetoothOff)
        case .unauthorized: return .make(.bluetoothNotAllowed)
        }
    }
    /// This Tonal takes the watch's controls.
    var takesControls: Bool {
        #if DEBUG
        if previewing { return true }
        #endif
        return connected && commandCharacteristic != nil && live != nil
    }

    private let service = CBUUID(string: TonalLinkProtocol.service)
    private let watchesOnly = CBUUID(string: TonalLinkProtocol.watchesOnly)
    private let heartIn = CBUUID(string: TonalLinkProtocol.heartIn)
    private let stateOut = CBUUID(string: TonalLinkProtocol.stateOut)
    private let liveOut = CBUUID(string: TonalLinkProtocol.liveOut)
    private let commandIn = CBUUID(string: TonalLinkProtocol.commandIn)
    private let wordsOut = CBUUID(string: TonalLinkProtocol.wordsOut)
    private let cueOut = CBUUID(string: TonalLinkProtocol.cueOut)
    private let helloIn = CBUUID(string: TonalLinkProtocol.helloIn)
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var heartCharacteristic: CBCharacteristic?
    private var commandCharacteristic: CBCharacteristic?
    private var wordsCharacteristic: CBCharacteristic?
    private var helloCharacteristic: CBCharacteristic?
    // Keep a slow connection from accumulating stale telemetry and long reads.
    // Only the next fresh reading matters. Commands are never retried here.
    private var heartPending: CBCharacteristic?
    private var wordsPending: CBCharacteristic?
    /// Whose watch this is right now (WorkoutManager: the workout's wearer while one runs, else the owner).
    var wearer: () -> Rider = { .unassigned }
    /// What the Tonal was last told (wearer and name), so the hello goes again only when it changes or the link is new.
    private var helloSent: Data?
    private var onGate = TonalOnGate()
    private var offer: Data?
    private var liveCharacteristic: CBCharacteristic?
    /// Commands written and not yet answered, oldest first (writes with response are answered in order).
    private var answers: [(TonalCommand, (Result<Void, TonalRefusal>) -> Void)] = []
    private var confirmOn: ((Result<Void, TonalRefusal>) -> Void)?
    private var lastCue: UInt8?
    private var wanted = false
    private var attemptTimeout: DispatchWorkItem?
    private var search = TonalSearch()
    private var fallbackRadio: CBPeripheral?
    private var selectionTimer: DispatchWorkItem?
    /// The Tonal is on the air for somebody else (TonalLinkProtocol.calls): noted once, and looked at again every 15 s.
    private var othersHeard = false
    private var lookAgain: DispatchWorkItem?
    /// A restart or timeout is draining the old connection before the next scan.
    private var restarting = false
    private var restartFallback: DispatchWorkItem?
    /// Links that were up and dropped since the app launched, and the last one (for the diagnostics the iPhone keeps).
    private(set) var drops = 0
    private(set) var lastDrop: (at: Date, why: String)?
    private var lastRediscovery = Date.distantPast
    private var roster = EquipmentRoster.empty

    private var rememberedKey = "tonal.remembered"

    /// Same equipment assignments, new display details. Publishing the last packet again could start a workout.
    func restyle(_ table: EquipmentRoster) { roster = table }

    func configure(profile: WatchProfile?) {
        letGo()
        roster = EquipmentRoster(profile?.directory.riders ?? [])
        rememberedKey = "tonal.remembered" + (profile?.directory.isOwn == true ? "" : "." + (profile?.directory.scope ?? "none"))
    }
    /// A ride and a lift are two separate things: while this watch records a ride it neither holds nor looks for the
    /// Tonal, which has only three places and needs them for whoever lifts. The other half is `BikeSensor.setLifting`.
    private var riding = false

    func setRiding(_ active: Bool) {
        guard riding != active else { return }
        riding = active
        #if !targetEnvironment(simulator)
        guard riding, central != nil else { return }
        note(.lift, "a ride runs: let go of the Tonal")
        letGo()
        #endif
    }

    /// Ends the link, the search and everything waiting, and makes no new attempt until `resume`.
    private func letGo() {
        wanted = false
        attemptTimeout?.cancel()
        clearSelection()
        restartFallback?.cancel()
        restarting = false
        central?.delegate = nil
        peripheral?.delegate = nil
        if let central, central.state == .poweredOn {
            central.stopScan()
            if let peripheral { central.cancelPeripheralConnection(peripheral) }
        }
        central = nil
        peripheral = nil
        clearLink()
        status = .idle
    }
    /// How long a connected radio may take to discover the Tonal service.
    private static let serviceWait: TimeInterval = 8
    /// The link's diary (LinkJournal): kept across launches here, and handed to the iPhone by WorkoutManager.
    private(set) var journal = LinkJournal(text: UserDefaults.standard.string(forKey: TonalLink.journalKey) ?? "")
    private var journalDirty = false
    private var lastJournalSave = Date.distantPast
    private static let journalKey = "tonal.linkJournal"
    /// What to do about a link that stays down (LinkRescue), and how many steps it has taken since the app launched.
    private var rescue = LinkRescue()
    private(set) var rescues = 0
    /// The link's signal strength, read every 10 s while it's up, and the weakest since it came up.
    private(set) var rssi: Int?
    private var rssiLow: Int?
    private var lastRSSIRead = Date.distantPast
    /// When the link last became usable and when it last went down, for the journal's "up" and "after".
    private var readyAt: Date?
    private var downAt: Date?
    private var controlsNoted = false
    private var screen = "unknown"
    private var remembered: UUID? { UserDefaults.standard.string(forKey: rememberedKey).flatMap(UUID.init(uuidString:)) }

    /// Connects (the app opened or came back): scans for the Tonal advertising the link service.
    func resume() {
        #if targetEnvironment(simulator)
        return   // no Bluetooth in the simulator
        #else
        guard !riding, wearer().tonalSlot != nil else { return }
        wanted = true
        if central == nil { central = CBCentralManager(delegate: self, queue: nil) } else { connectOrScan() }
        #endif
    }

    /// Reconnect to Tonal (the wearer's button on the lift pages): lets go of whatever link or attempt there is and
    /// looks again from the start, so a link that came up without its controls, or an attempt that's stuck, isn't
    /// waited on. It scans, which finds the remembered Tonal and one whose address changed alike.
    func reconnect(by who: String = "button") {
        #if targetEnvironment(simulator)
        return   // no Bluetooth in the simulator
        #else
        guard !riding, wearer().tonalSlot != nil else { return }
        wanted = true
        guard let central else { central = CBCentralManager(delegate: self, queue: nil); return }
        guard central.state == .poweredOn, !restarting else { return }
        note(.restart, who)
        if let peripheral {
            search.missed(peripheral.identifier, connectedFor: readyAt.map { Date().timeIntervalSince($0) } ?? 0)
        }
        cancelAndScan(central)
        #endif
    }

    private func cancelAndScan(_ central: CBCentralManager) {
        clearSelection()
        if status == .connected { downAt = Date() }
        attemptTimeout?.cancel(); restartFallback?.cancel()
        central.stopScan()
        guard let old = peripheral else {
            peripheral = nil; clearLink(); scan()
            return
        }
        // The old link's disconnect arrives first (`lost`), then the scan starts: the Tonal isn't opened twice.
        restarting = true
        status = .searching
        old.delegate = nil
        clearLink()
        central.cancelPeripheralConnection(old)
        let fallback = DispatchWorkItem { [weak self] in
            guard let self, self.restarting else { return }
            self.rebuild(by: "cancel did not finish")
        }
        restartFallback = fallback
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: fallback)
    }

    /// Once a second, from the workout's timer: rescues a link that has stayed down (LinkRescue), reads the signal
    /// strength of one that's up, and saves the journal.
    func tend(now: Date) {
        #if !targetEnvironment(simulator)
        if let step = rescue.step(linked: connected, able: wanted && central?.state == .poweredOn, now: now) {
            rescues += 1
            let who = "auto after \(Int(rescue.down(at: now))) s"
            switch step {
            case .restartSearch: reconnect(by: who)
            case .rebuildBluetooth: rebuild(by: who)
            }
        }
        if connected, let peripheral, now.timeIntervalSince(lastRSSIRead) >= 10 { lastRSSIRead = now; peripheral.readRSSI() }
        #endif
        if journalDirty, now.timeIntervalSince(lastJournalSave) >= 10 { saveJournal() }
        tendRest(now: now)
    }

    /// Lets go of a rest that has run out, or one kept through a link drop for too long (RestCountdown.kept).
    private func tendRest(now: Date) {
        guard let current = rest else { restDroppedAt = nil; return }
        let next: RestCountdown?
        if let droppedAt = restDroppedAt {
            next = RestCountdown.kept(current, droppedAt: droppedAt, now: now)
        } else {
            next = current.showing(at: now) ? current : nil
        }
        if next != current { rest = next }
        if next == nil { restDroppedAt = nil }
    }

    /// Throws away the app's Bluetooth session and makes a new one: the nearest an app gets to turning Bluetooth off
    /// and on, which brings back a link that ordinary retries don't. The journal shows whether it did.
    private func rebuild(by who: String) {
        clearSelection()
        note(.rebuild, who)
        attemptTimeout?.cancel(); restartFallback?.cancel(); restarting = false
        if let central {
            if central.state == .poweredOn {
                central.stopScan()
                if let peripheral { central.cancelPeripheralConnection(peripheral) }
            }
            central.delegate = nil
        }
        peripheral?.delegate = nil
        peripheral = nil
        clearLink()
        status = .idle
        central = CBCentralManager(delegate: self, queue: nil)   // its first state report connects
    }

    /// One line in the link's diary.
    func note(_ kind: LinkEvent.Kind, _ detail: String = "") {
        if kind == .screen { screen = detail }
        journal.add(kind, detail, at: Date())
        journalDirty = true
    }

    func saveJournal() {
        guard journalDirty else { return }
        UserDefaults.standard.set(journal.text, forKey: Self.journalKey)
        journalDirty = false; lastJournalSave = Date()
    }

    /// The wearer's heart rate to the Tonal. With a response, so a stale characteristic is noticed and found again.
    func sendHeart(_ bpm: Double, wearer: Rider) {
        guard let peripheral, connected, let data = TonalLinkProtocol.heart(bpm: bpm, wearer: wearer) else { return }
        guard let c = heartCharacteristic, c.service != nil else { rediscover(peripheral); return }
        guard heartPending == nil else { return }
        heartPending = c
        peripheral.writeValue(data, for: c, type: .withResponse)
    }

    /// One of the original Tonal watch's controls. `done` runs on the main queue with the Tonal's answer.
    func send(_ command: TonalCommand, wearer: Rider, shown: TonalLive? = nil, done: @escaping (Result<Void, TonalRefusal>) -> Void = { _ in }) {
        guard let peripheral, connected, let c = commandCharacteristic, c.service != nil else {
            done(.failure(.failed)); return
        }
        guard let data = onGate.packet(command, wearer: wearer, shown: shown) else {
            done(.failure(.notNow)); return
        }
        // Keep a timed-out write's FIFO slot so a late answer cannot complete another tap.
        if command == .weight(on: true) {
            guard confirmOn == nil else { done(.failure(.notNow)); return }
            var waiting = true
            let finish: (Result<Void, TonalRefusal>) -> Void = { [weak self] result in
                guard waiting else { return }
                waiting = false
                self?.confirmOn = nil
                done(result)
            }
            // ATT success only acknowledges the request. Wait for the live weight flag too.
            var accepted = false
            confirmOn = { result in
                if case .success = result, !accepted { return }
                finish(result)
            }
            answers.append((command, { [weak self] result in
                if case .failure = result { finish(result); return }
                accepted = true
                if self?.live?.weightOn == true { finish(.success(())) }
            }))
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { finish(.failure(.notNow)) }
        } else {
            answers.append((command, done))
        }
        peripheral.writeValue(data, for: c, type: .withResponse)
        if command == .weight(on: false) || command == .pause { confirmOn?(.failure(.notNow)) }
    }

    #if DEBUG
    /// Exercise the same decoders as the radio, entirely in memory. The
    /// simulated peripheral has no command characteristic.
    /// `moment`: what is going on, for screenshots ("on", "paused", "rest", "music", "partner", "partnerOff", "lost").
    func simulateLift(slot: UInt8, open: Bool = true, moment: String = "") {
        let people: UInt8 = open ? (moment.hasPrefix("partner") ? 3 : 1 << slot) : 0
        let turn = moment.hasPrefix("partner") ? people & ~(1 << slot) : people
        let flags: UInt8 = ["on": 109, "paused": 115, "partner": 109][moment] ?? 113
        let music: UInt8 = moment == "music" ? 3 : 0
        let packet = Data([3, flags, music, people, 100, 0, 10, 0, 144, 1, 1, 0, 0, turn, people, moment == "rest" ? 1 : 0, 0xA4, 1, 1])
        status = .connected
        commandCharacteristic = nil
        words = TonalLinkProtocol.words(Data([6, 1, 0]) + Data(((moment == "long" ? "Alternating Overhead Triceps Extension" : "Bench Press")
                                                                          + "\nMade-up Song\nThe Example Band").utf8))
        live = open && moment != "lost" ? TonalLinkProtocol.live(packet, roster: roster) : nil
        rest = live?.rest.map { RestCountdown($0, at: Date()) }
        previewing = live != nil
        state = TonalLinkProtocol.state(Data([2, open ? 1 : 2, people]), roster: roster)
    }
    private var previewing = false
    #endif

    var statusLine: String {
        switch status {
        case .idle: return "Tonal · not connected"
        case .searching: return "Tonal · looking"
        case .connecting: return "Tonal · connecting"
        case .connected: return "Tonal · connected"
        case .bluetoothOff: return "Tonal · Bluetooth off"
        case .unauthorized: return "Tonal · allow Bluetooth"
        }
    }

    // MARK: Connecting

    /// Looks for the Tonal by scanning, straight away. The Tonal advertises through a fresh instance, with a fresh
    /// address, after every connection: a remembered address never answers, and a scan finds the Tonal whatever its
    /// address.
    private func connectOrScan() {
        guard let central, central.state == .poweredOn, wanted else { return }
        guard peripheral == nil, !restarting, !central.isScanning else { return }
        scan()
    }

    private func clearSelection() {
        selectionTimer?.cancel()
        selectionTimer = nil
        fallbackRadio = nil
    }

    private func scan() {
        guard let central, central.state == .poweredOn else { return }
        clearSelection()
        status = .searching
        note(.scan)
        central.scanForPeripherals(withServices: [service, watchesOnly], options: nil)
    }

    private func lookAgainLater() {
        guard lookAgain == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lookAgain = nil
            guard self.wanted, self.status == .searching, !self.restarting, self.peripheral == nil, let central = self.central,
                  central.state == .poweredOn else { return }
            central.stopScan()
            self.clearSelection()
            central.scanForPeripherals(withServices: [self.service, self.watchesOnly], options: nil)
        }
        lookAgain = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: work)
    }

    private func open(_ tonal: CBPeripheral, how: String) {
        clearSelection()
        central?.stopScan()
        attemptTimeout?.cancel()
        peripheral = tonal
        tonal.delegate = self
        status = .connecting
        note(.connect, how)
        central?.connect(tonal, options: nil)
        let wait = search.connectWait(tonal.identifier)
        let timeout = DispatchWorkItem { [weak self, weak tonal] in
            guard let self, let tonal, self.peripheral === tonal, self.status == .connecting,
                  let central = self.central else { return }
            self.note(.timeout, "no connection in \(Int(wait)) s")
            self.search.missed(tonal.identifier)
            self.cancelAndScan(central)
        }
        attemptTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: timeout)
    }

    private func lost(_ tonal: CBPeripheral, error: Error? = nil) {
        guard peripheral === tonal else { return }
        attemptTimeout?.cancel()
        let why = (error as NSError?).map { "\($0.domain) \($0.code): \($0.localizedDescription)" } ?? "no error given"
        if status == .connected, !restarting {
            let now = Date()
            drops += 1
            lastDrop = (now, why)
            downAt = now
            let up = Int(readyAt.map { now.timeIntervalSince($0) } ?? 0)
            note(.drop, "\(why) screen=\(screen) up=\(up)s rssi=\(rssi.map(String.init) ?? "?") low=\(rssiLow.map(String.init) ?? "?")")
        } else if !restarting {
            note(.fail, "while \(status): \(why)")
        }
        if !restarting {
            search.missed(tonal.identifier, connectedFor: readyAt.map { Date().timeIntervalSince($0) } ?? 0)
        }
        tonal.delegate = nil
        peripheral = nil
        clearLink()
        status = .idle
        guard wanted else { return }
        if restarting {
            restarting = false; restartFallback?.cancel()
            scan()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.connectOrScan() }
    }

    /// Forgets everything the link gave: its characteristics, the Tonal's state, and commands still waiting. A running
    /// rest is kept for a short while (`tendRest`): the rest goes on on the Tonal, and the link is usually back in 1–3 s.
    private func clearLink() {
        heartPending = nil; wordsPending = nil
        heartCharacteristic = nil; state = nil; heartTaken = false
        commandCharacteristic = nil; wordsCharacteristic = nil; live = nil; words = nil; lastCue = nil
        helloCharacteristic = nil; helloSent = nil; liveCharacteristic = nil; onGate = TonalOnGate(); offer = nil
        rssi = nil; rssiLow = nil; readyAt = nil; controlsNoted = false
        if rest != nil, restDroppedAt == nil { restDroppedAt = Date() }
        failAnswers()
    }

    /// Finds the link service again, at most every 15 s.
    private func rediscover(_ tonal: CBPeripheral) {
        guard tonal.state == .connected, Date().timeIntervalSince(lastRediscovery) >= 15 else { return }
        lastRediscovery = Date()
        tonal.discoverServices([service])
    }

    // MARK: CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === self.central else { return }   // a session thrown away by `rebuild`
        switch central.state {
        case .poweredOn:
            note(.bluetooth, "on")
            connectOrScan()
        case .poweredOff, .resetting:
            // Every peripheral this session handed out is void now: forget the link, and look again when it's back on.
            note(.bluetooth, central.state == .poweredOff ? "off" : "resetting")
            clearSelection()
            if status == .connected { downAt = Date() }
            attemptTimeout?.cancel(); restartFallback?.cancel(); restarting = false
            peripheral = nil
            clearLink()
            status = central.state == .poweredOff ? .bluetoothOff : .idle
        case .unauthorized:
            note(.bluetooth, "not allowed")
            status = .unauthorized
        default:
            break
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover tonal: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard central === self.central, status == .searching, !restarting, peripheral == nil,
              (advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue != false else { return }
        if let slot = wearer().tonalSlot,
           TonalLinkProtocol.calls(advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data, slot: slot) == false {
            // It calls the Watch of somebody else. A scan reports it only once, so look afresh in a while.
            if !othersHeard { othersHeard = true; note(.found, "calls somebody else") }
            lookAgainLater()
            return
        }
        othersHeard = false
        let rank = search.priority(tonal.identifier)
        note(.found, "rssi=\(RSSI.intValue) rank=\(rank)")
        if rank == 0 { open(tonal, how: "fresh"); return }
        if let fallbackRadio, search.priority(fallbackRadio.identifier) <= rank { return }
        fallbackRadio = tonal
        guard selectionTimer == nil else { return }
        let timer = DispatchWorkItem { [weak self] in
            guard let self, self.status == .searching, !self.restarting, let radio = self.fallbackRadio else { return }
            self.open(radio, how: "retry rank=\(self.search.priority(radio.identifier))")
        }
        selectionTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + TonalSearch.alternativeWait, execute: timer)
    }

    func centralManager(_ central: CBCentralManager, didConnect tonal: CBPeripheral) {
        guard central === self.central, peripheral === tonal, status == .connecting, !restarting else { return }
        attemptTimeout?.cancel()
        note(.linked)
        UserDefaults.standard.set(tonal.identifier.uuidString, forKey: rememberedKey)
        tonal.discoverServices([service])
        // A link that never gets as far as the service is let go and tried again, instead of waiting out the 20 s rescue.
        let discovery = DispatchWorkItem { [weak self, weak tonal] in
            guard let self, let tonal, self.peripheral === tonal, self.status == .connecting else { return }
            self.note(.timeout, "no service in \(Int(Self.serviceWait)) s")
            if let central = self.central {
                self.search.missed(tonal.identifier)
                self.cancelAndScan(central)
            }
        }
        attemptTimeout = discovery
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.serviceWait, execute: discovery)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect tonal: CBPeripheral, error: Error?) {
        if central === self.central { lost(tonal, error: error) }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral tonal: CBPeripheral, error: Error?) {
        if central === self.central { lost(tonal, error: error) }
    }

    // MARK: CBPeripheralDelegate

    func peripheral(_ tonal: CBPeripheral, didDiscoverServices error: Error?) {
        guard tonal === peripheral, !restarting else { return }
        guard let link = tonal.services?.first(where: { $0.uuid == service }) else {
            // Not (or no longer) the HOMEGYM Tonal: drop it and look for the one that is.
            note(.service, "link service missing\(error.map { ": \($0.localizedDescription)" } ?? "")")
            central?.cancelPeripheralConnection(tonal)
            UserDefaults.standard.removeObject(forKey: rememberedKey)
            return
        }
        tonal.discoverCharacteristics([heartIn, stateOut, liveOut, commandIn, wordsOut, cueOut, helloIn], for: link)
    }

    func peripheral(_ tonal: CBPeripheral, didDiscoverCharacteristicsFor link: CBService, error: Error?) {
        guard tonal === peripheral, !restarting else { return }
        heartPending = nil; wordsPending = nil
        heartCharacteristic = link.characteristics?.first { $0.uuid == heartIn }
        commandCharacteristic = link.characteristics?.first { $0.uuid == commandIn }
        wordsCharacteristic = link.characteristics?.first { $0.uuid == wordsOut }
        helloCharacteristic = link.characteristics?.first { $0.uuid == helloIn }
        helloSent = nil
        liveCharacteristic = link.characteristics?.first { $0.uuid == liveOut }
        for uuid in [stateOut, liveOut] {
            if let c = link.characteristics?.first(where: { $0.uuid == uuid }) {
                tonal.setNotifyValue(true, for: c)
                tonal.readValue(for: c)
            }
        }
        if let c = link.characteristics?.first(where: { $0.uuid == cueOut }) { tonal.setNotifyValue(true, for: c) }
        guard heartCharacteristic != nil else {
            note(.service, "no heart characteristic\(error.map { ": \($0.localizedDescription)" } ?? "")")
            status = .connecting
            return
        }
        if status != .connected {
            let now = Date()
            note(.ready, downAt.map { String(format: "after=%.1fs", now.timeIntervalSince($0)) } ?? "")
            readyAt = now; downAt = nil
            lastRSSIRead = now; tonal.readRSSI()
        }
        attemptTimeout?.cancel()
        status = .connected
        sayHello()
    }

    /// Tells the Tonal whose watch this is (partner watches), once per link and again when the wearer changes.
    func sayHello() {
        guard let peripheral, connected, let c = helloCharacteristic, c.service != nil else { return }
        let hello = TonalLinkProtocol.hello(wearer: wearer(), name: WKInterfaceDevice.current().name)
        guard !hello.isEmpty, hello != helloSent else { return }
        onGate = TonalOnGate()
        helloSent = hello
        peripheral.writeValue(hello, for: c, type: .withResponse)
        if let offer, let opt = onGate.optIn(offer, wearer: wearer()) {
            peripheral.writeValue(opt, for: c, type: .withResponse)
        }
        send(.seeks, wearer: wearer())
    }

    func peripheral(_ tonal: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard error == nil, tonal === peripheral else { return }
        rssi = RSSI.intValue
        rssiLow = min(rssiLow ?? RSSI.intValue, RSSI.intValue)
    }

    func peripheral(_ tonal: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard tonal === peripheral, !restarting else { return }
        if characteristic === wordsPending { wordsPending = nil }
        guard error == nil, let data = characteristic.value else { return }
        switch characteristic.uuid {
        case stateOut:
            state = TonalLinkProtocol.state(data, roster: roster)
        case liveOut:
            guard characteristic === liveCharacteristic else { return }
            if helloSent != nil, let c = helloCharacteristic, let opt = onGate.optIn(data, wearer: wearer()) {
                offer = data
                tonal.writeValue(opt, for: c, type: .withResponse)
            }
            guard let next = onGate.receive(data, roster: roster) else { return }
            let stale = words.map { $0.wordsVersion != next.wordsVersion || $0.musicVersion != next.musicVersion } ?? true
            // The rest's time left is the Tonal's as it sent this packet: on this watch's clock from now.
            let heardRest = RestCountdown.heard(next.rest, at: Date(), previous: rest)
            restDroppedAt = nil
            if heardRest != rest { rest = heardRest }
            if next.musicPlaying { tonalMusicPlayedAt = Date() }
            if live != next { live = next }
            if next.weightOn { confirmOn?(.success(())) }
            if !controlsNoted { controlsNoted = true; note(.controls) }
            if stale, wordsPending == nil, let c = wordsCharacteristic {
                wordsPending = c
                tonal.readValue(for: c)
            }
        case wordsOut:
            if let next = TonalLinkProtocol.words(data), next != words { words = next }
        case cueOut:
            // A reconnect replays nothing: only a new sequence number is a new beep.
            guard let cue = TonalLinkProtocol.cue(data, roster: roster), cue.sequence != lastCue else { return }
            lastCue = cue.sequence
            cues.send(cue)
        default:
            break
        }
    }

    func peripheral(_ tonal: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard tonal === peripheral, !restarting else { return }
        if characteristic.uuid == helloIn {
            if error != nil { helloSent = nil; onGate = TonalOnGate() }   // said again on the next change or link
            return
        }
        if characteristic.uuid == commandIn {
            guard !answers.isEmpty else { return }
            let (_, done) = answers.removeFirst()
            if let error = error as? CBATTError {
                done(.failure(TonalLinkProtocol.refusal(code: error.code.rawValue)))
            } else if let error = error as NSError? {
                done(.failure(TonalLinkProtocol.refusal(code: error.code)))
            } else {
                done(.success(()))
            }
            return
        }
        guard characteristic.uuid == heartIn, characteristic === heartPending else { return }
        heartPending = nil
        heartTaken = error == nil
        if error != nil { rediscover(tonal) }
    }

    func peripheral(_ tonal: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard tonal === peripheral, !restarting else { return }
        if invalidatedServices.contains(where: { $0.uuid == service }) {
            note(.service, "the Tonal changed its services")
            heartPending = nil; wordsPending = nil
            heartCharacteristic = nil; commandCharacteristic = nil; wordsCharacteristic = nil; live = nil
            helloCharacteristic = nil; helloSent = nil; liveCharacteristic = nil; onGate = TonalOnGate(); offer = nil
            controlsNoted = false
            failAnswers()
            rediscover(tonal)
        }
    }

    private func failAnswers() {
        confirmOn?(.failure(.failed))
        let waiting = answers; answers = []
        for (_, done) in waiting { done(.failure(.failed)) }
    }
}
