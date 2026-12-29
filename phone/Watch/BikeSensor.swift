import Foundation
import Combine
import CoreBluetooth
import RideCore

struct DiscoveredBike: Identifiable {
    let id: UUID
    let name: String
}

/// The watch's Bluetooth link to the bike: standard power, cadence and FTMS metrics from any broadcaster, plus Ride
/// Together's private service (docs/WATCH-LINK.md). v1 takes the watch's heart rate (C0DE0002); v2 adds the
/// bike's ride state (C0DE0003) and now playing (C0DE0004), and ride and music commands (C0DE0005). A bike without the
/// v2 characteristics (an older Ride Together, or Grupetto) works as before: metrics in, heart out, manual workouts.
///
/// The bike is remembered once connected. Opening the app, the Ride complication, or the iPhone starting a workout
/// reconnects to it, falling back to discovery if its saved Bluetooth address is stale. A dropped link keeps
/// reconnecting until the rider disconnects on purpose.
final class BikeSensor: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var reading = BikeReading()
    @Published var devices: [DiscoveredBike] = []
    @Published var status = "Connect to the bike’s Bluetooth broadcast"
    @Published var connected = false
    @Published var scanning = false
    @Published var grupettoLevels = true
    @Published var bikeTakesHeart = false
    /// The bike's ride (v2), while connected; nil before the first state arrives and after the link drops.
    @Published private(set) var rideState: BikeRideState?
    /// The bike's music player (v2); nil when nothing is loaded.
    @Published private(set) var nowPlaying: BikeNowPlaying?
    /// The bike publishes its ride state (v2): the watch follows its rider and its ride.
    @Published private(set) var followsBike = false
    /// The bike takes ride and music commands (v2).
    @Published private(set) var takesCommands = false
    /// Reconnecting to the remembered bike (a link that dropped, or the app opening).
    @Published private(set) var reconnecting = false

    private var central: CBCentralManager?
    private var candidates: [UUID: CBPeripheral] = [:]
    private var peripheral: CBPeripheral?
    private var tracker = CadenceTracker()
    private let services = [CBUUID(string: "1818"), CBUUID(string: "1816"), CBUUID(string: "1826")]
    private let measurements = [CBUUID(string: "2A63"), CBUUID(string: "2A5B"), CBUUID(string: "2AD2")]
    /// Ride Together's private service and its characteristics ("ridetogether" in the UUID tail).
    private let linkService = CBUUID(string: BikePackets.serviceUUID)
    private let heartIn = CBUUID(string: "C0DE0002-7269-6465-746F-676574686572")
    private let rideStateOut = CBUUID(string: BikePackets.rideStateUUID)
    private let nowPlayingOut = CBUUID(string: "C0DE0004-7269-6465-746F-676574686572")
    private let commandIn = CBUUID(string: "C0DE0005-7269-6465-746F-676574686572")
    /// The wearer's max heart rate for the bike's zones (bike 0.36.11 on; an older bike hasn't got it, so nothing is sent).
    private let profileIn = CBUUID(string: "C0DE0006-7269-6465-746F-676574686572")
    private var profileCharacteristic: CBCharacteristic?
    /// What this connection has had: sent once, and again only when it changes.
    private var profileSent: Data?
    private var heartCharacteristic: CBCharacteristic?
    private var rideStateCharacteristic: CBCharacteristic?
    private var nowPlayingCharacteristic: CBCharacteristic?
    private var commandCharacteristic: CBCharacteristic?
    /// Keep the remembered bike connected: set by connecting or reopening the app, cleared by Disconnect.
    private var roster = EquipmentRoster.empty

    private var scopeSuffix = ""
    private var automatic = false
    private var wantsBike = false
    private var pausedKey: String { "bike.autoPaused" + scopeSuffix }

    /// Same equipment assignments, new display details. Publishing the last packet again could start a workout.
    func restyle(_ table: EquipmentRoster) { roster = table }

    /// Refresh the wearer lookup atomically with a server or assignment
    /// change. A radio remembered for another server must not be reused.
    func configure(profile: WatchProfile?) {
        detach()
        roster = EquipmentRoster(profile?.directory.riders ?? [])
        scopeSuffix = profile?.directory.isOwn == true ? "" : "." + (profile?.directory.scope ?? "none")
        automatic = profile?.owner?.bikeSlot != nil
        wantsBike = !UserDefaults.standard.bool(forKey: pausedKey)
    }

    private var attemptTimeout: DispatchWorkItem?
    private var selectedName: String?
    /// While scanning, connect to the first Ride Together bike found (the complication's quick start with no bike yet).
    private var autoPick = false
    private var rememberedKey: String { "bike.remembered" + scopeSuffix }
    private var rememberedNameKey: String { "bike.rememberedName" + scopeSuffix }
    #if DEBUG
    /// The demo bike (`-bikeDemo`), which stands in for Bluetooth in the simulator.
    var demo: BikeDemo?
    #endif

    private var remembered: UUID? { UserDefaults.standard.string(forKey: rememberedKey).flatMap(UUID.init(uuidString:)) }
    /// The bike this watch connects to by itself, by name.
    var rememberedName: String? { remembered == nil ? nil : UserDefaults.standard.string(forKey: rememberedNameKey) }

    /// Sends the wearer's heart rate to the bike, labelled with the wearer.
    func sendHeart(_ bpm: Double, rider: Rider) {
        #if DEBUG
        if demo != nil { return }
        #endif
        guard let peripheral, connected, let data = BikePackets.watchHeart(bpm: bpm, rider: rider) else { return }
        // No heart characteristic (or one whose service went away) on a Ride Together bike: find it again.
        guard let c = heartCharacteristic, c.service != nil else { rediscoverLink(peripheral); return }
        // With a response: the bike says whether it took the reading, and a failed write finds the characteristic again.
        // (Without one, a write to a stale characteristic, or one CoreBluetooth had no room for, vanished silently.)
        peripheral.writeValue(data, for: c, type: c.properties.contains(.write) ? .withResponse : .withoutResponse)
    }
    /// Tells the bike the wearer's max heart rate from Apple Health, so its heart-rate zones match the watch's. Only where
    /// the bike has the profile characteristic; once per connection, and again if it changes.
    func sendProfile(maxHeart: Int?, rider: Rider) {
        #if DEBUG
        if demo != nil { return }
        #endif
        guard let peripheral, connected, let c = profileCharacteristic, c.service != nil, let maxHeart,
              let data = BikePackets.watchProfile(maxHeart: maxHeart, rider: rider), data != profileSent else { return }
        profileSent = data
        peripheral.writeValue(data, for: c, type: c.properties.contains(.write) ? .withResponse : .withoutResponse)
    }
    private var lastRediscovery = Date.distantPast
    private var heartWriteFailed = false
    /// Discovers the bike's services again, at most every 15 s, and only on a Ride Together bike (others have no link service).
    private func rediscoverLink(_ peripheral: CBPeripheral) {
        guard self.peripheral === peripheral, peripheral.state == .connected,
              Self.isRideTogether(selectedName ?? "") || Self.isRideTogether(rememberedName ?? "") || Self.isRideTogether(peripheral.name ?? ""),
              Date().timeIntervalSince(lastRediscovery) >= 15 else { return }
        lastRediscovery = Date()
        peripheral.discoverServices(services + [linkService])
    }

    /// Asks the bike to pause, resume or end the ride, or to drive its music, as the wearer's watch (the bike ignores
    /// another rider's). A request: the bike's next state says whether it happened. False when the bike can't take commands.
    @discardableResult
    func send(_ command: BikeCommand, wearer: Rider) -> Bool {
        #if DEBUG
        if let demo { demo.received(command); return true }
        #endif
        let data = BikePackets.command(command, wearer: wearer)
        guard !data.isEmpty, let peripheral, let c = commandCharacteristic else { return false }
        peripheral.writeValue(data, for: c, type: c.properties.contains(.write) ? .withResponse : .withoutResponse)
        return true
    }

    // MARK: Connecting

    /// A lift needs only the Tonal. Detach the bike manager as well as the
    /// peripheral so a late discovery or disconnect cannot start another scan.
    /// This is temporary and must never change the user's bike pairing choice.
    private var lifting = false

    func setLifting(_ active: Bool) {
        guard lifting != active else { return }
        lifting = active
        #if DEBUG
        if demo != nil { return }
        #endif
        guard lifting else {
            if automatic && wantsBike { resume() }
            return
        }
        detach()
        status = wantsBike ? "Bike paused during lift" : "Bike disconnected"
    }

    private func detach() {
        attemptTimeout?.cancel()
        attemptTimeout = nil
        central?.delegate = nil
        peripheral?.delegate = nil
        if let central, central.state == .poweredOn {
            central.stopScan()
            if let peripheral { central.cancelPeripheralConnection(peripheral) }
        }
        central = nil
        peripheral = nil
        scanning = false
        autoPick = false
        candidates.removeAll()
        devices = []
        reconnecting = false
        connected = false
        clearLink()
        status = "Bike disconnected"
    }

    /// Reconnects to the remembered bike (app launch, the Ride complication, a workout from the iPhone). Without a
    /// remembered bike it scans and connects to the first Ride Together bike, unless `findIfNeeded` is false.
    func resume(findIfNeeded: Bool = true) {
        #if DEBUG
        if demo != nil { return }
        #endif
        #if targetEnvironment(simulator)
        return
        #else
        guard !lifting, wantsBike, !connected, !scanning else { return }
        if remembered != nil {
            wantsBike = true
            if central == nil { central = CBCentralManager(delegate: self, queue: nil) } else { reconnect() }
        } else if findIfNeeded {
            scan(autoPick: true)
        }
        #endif
    }

    func scan(autoPick: Bool = false) {
        guard !lifting, !connected else { return }
        wantsBike = true
        UserDefaults.standard.removeObject(forKey: pausedKey)
        self.autoPick = autoPick
        scanning = true; devices = []; candidates = [:]
        if central == nil { central = CBCentralManager(delegate: self, queue: nil) }
        else { beginScan() }
    }
    private func beginScan() {
        guard let central, central.state == .poweredOn, scanning else { return }
        central.scanForPeripherals(withServices: services + [linkService], options: nil)
        status = "Looking for the bike…"
    }
    func stopScan() { scanning = false; autoPick = false; central?.stopScan() }
    func connect(_ id: UUID) {
        guard !lifting, let bike = candidates[id], central?.state == .poweredOn else { return }
        let name = devices.first(where: { $0.id == id })?.name ?? bike.name ?? "Bike"
        grupettoLevels = !Self.isRideTogether(name)
        if let pending = peripheral, pending.identifier != id { central?.cancelPeripheralConnection(pending) }
        stopScan(); open(bike, name: name)
    }
    /// Disconnects and stops reconnecting until the rider connects again.
    func disconnect() {
        stopScan()
        wantsBike = false
        UserDefaults.standard.set(true, forKey: pausedKey)
        attemptTimeout?.cancel(); attemptTimeout = nil
        reconnecting = false
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        clearLink()
        connected = false; status = "Bike disconnected"
    }

    /// Disconnects and forgets the bike: the watch stops connecting by itself until a bike is chosen again.
    func forget() {
        disconnect()
        UserDefaults.standard.removeObject(forKey: rememberedKey)
        UserDefaults.standard.removeObject(forKey: rememberedNameKey)
        status = "Bike forgotten. Find it again to reconnect."
    }

    private func open(_ bike: CBPeripheral, name: String) {
        attemptTimeout?.cancel()
        peripheral = bike; bike.delegate = self
        selectedName = name
        reading = BikeReading(); tracker = CadenceTracker()
        wantsBike = true
        status = "Connecting to \(name)…"
        central?.connect(bike, options: nil)
        // A remembered peripheral can have a retired Bluetooth address after the tablet restarts.
        // Don't wait on it forever: rediscover the current RideTogether advertisement.
        let timeout = DispatchWorkItem { [weak self, weak bike] in
            guard let self, let bike, !self.lifting, self.wantsBike, self.peripheral === bike, !self.connected else { return }
            self.peripheral = nil
            self.central?.cancelPeripheralConnection(bike)
            self.reconnecting = true
            self.scan(autoPick: true)
        }
        attemptTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: timeout)
    }

    /// A pending connection to the remembered bike: CoreBluetooth completes it whenever the bike is in range.
    private func reconnect() {
        guard !lifting, let central, central.state == .poweredOn, wantsBike, !connected, let id = remembered else { return }
        if let peripheral, peripheral.identifier == id, peripheral.state == .connecting { return }
        if let known = central.retrievePeripherals(withIdentifiers: [id]).first {
            reconnecting = true
            let name = rememberedName ?? known.name ?? "your bike"
            grupettoLevels = !Self.isRideTogether(name)
            open(known, name: name)
            status = "Reconnecting to \(rememberedName ?? "your bike")…"
        } else {
            scan(autoPick: true)
        }
    }

    private static func isRideTogether(_ name: String) -> Bool {
        name.lowercased().replacingOccurrences(of: " ", with: "") == "ridetogether"
    }

    private func clearLink() {
        reading = BikeReading(); tracker = CadenceTracker()
        heartCharacteristic = nil; rideStateCharacteristic = nil; nowPlayingCharacteristic = nil; commandCharacteristic = nil
        profileCharacteristic = nil; profileSent = nil
        bikeTakesHeart = false; followsBike = false; takesCommands = false; heartWriteFailed = false
        rideState = nil; nowPlaying = nil
    }

    // MARK: CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === self.central, !lifting else { return }
        switch central.state {
        case .poweredOn: status = "Bluetooth ready"; beginScan(); reconnect()
        case .unauthorized: status = "Allow Bluetooth access in watch Settings"
        case .poweredOff: status = "Turn on Bluetooth on your watch"
        case .unsupported: status = "Bluetooth cycling sensors are unavailable"
        default: status = "Waiting for Bluetooth"
        }
        if central.state != .poweredOn { connected = false; clearLink() }
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard central === self.central, !lifting else { return }
        guard scanning, wantsBike else { return }
        candidates[peripheral.identifier] = peripheral
        let advertisedServices = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let rideTogether = advertisedServices.contains(linkService)
        let name = rideTogether ? "RideTogether" : advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? "Cycling sensor"
        if !devices.contains(where: { $0.id == peripheral.identifier }) {
            devices.append(DiscoveredBike(id: peripheral.identifier, name: name))
        }
        if autoPick, rideTogether || Self.isRideTogether(name) || peripheral.identifier == remembered { connect(peripheral.identifier) }
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === self.central, !lifting else { return }
        guard self.peripheral === peripheral, wantsBike else { central.cancelPeripheralConnection(peripheral); return }
        attemptTimeout?.cancel(); attemptTimeout = nil
        connected = true; reconnecting = false
        let name = selectedName ?? peripheral.name ?? rememberedName ?? "bike"
        status = "Connected to \(name)"
        UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: rememberedKey)
        UserDefaults.standard.set(name, forKey: rememberedNameKey)
        peripheral.discoverServices(services + [linkService])
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard central === self.central, !lifting else { return }
        guard self.peripheral === peripheral else { return }
        attemptTimeout?.cancel(); attemptTimeout = nil
        connected = false; clearLink(); reconnecting = false
        status = error?.localizedDescription ?? "Couldn’t connect. Scan again."
        self.peripheral = nil
        if wantsBike { scan(autoPick: true) }
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard central === self.central, !lifting else { return }
        guard self.peripheral === peripheral, peripheral.state == .disconnected else { return }
        attemptTimeout?.cancel(); attemptTimeout = nil
        connected = false; clearLink()
        guard wantsBike, peripheral.identifier == remembered else {
            self.peripheral = nil; status = "Connection lost. Reconnect to the bike."; return
        }
        // Keep a connection pending: the link comes back by itself when the bike is in range again. The workout keeps
        // recording meanwhile, and the bike's session id stops a reconnect from starting a second one.
        reconnecting = true
        status = "Connection lost. Reconnecting…"
        open(peripheral, name: rememberedName ?? peripheral.name ?? "your bike")
    }

    // MARK: CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard self.peripheral === peripheral, connected else { return }
        if let error { status = error.localizedDescription; return }
        if (peripheral.services ?? []).contains(where: { $0.uuid == linkService }) {
            grupettoLevels = false
            UserDefaults.standard.set("RideTogether", forKey: rememberedNameKey)
        }
        for service in peripheral.services ?? [] {
            peripheral.discoverCharacteristics(service.uuid == linkService ? [heartIn, rideStateOut, nowPlayingOut, commandIn, profileIn] : measurements,
                                               for: service)
        }
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard self.peripheral === peripheral, connected else { return }
        if let error { status = error.localizedDescription; return }
        for characteristic in service.characteristics ?? [] {
            switch characteristic.uuid {
            case heartIn:
                heartCharacteristic = characteristic; bikeTakesHeart = true
            case rideStateOut:
                rideStateCharacteristic = characteristic; followsBike = true
                subscribe(characteristic, on: peripheral)
            case nowPlayingOut:
                nowPlayingCharacteristic = characteristic
                subscribe(characteristic, on: peripheral)
            case commandIn:
                commandCharacteristic = characteristic; takesCommands = true
            case profileIn:
                profileCharacteristic = characteristic; profileSent = nil
            default:
                if measurements.contains(characteristic.uuid) { subscribe(characteristic, on: peripheral) }
            }
        }
    }
    /// Notifications, plus a read for the current value (the state and the song don't wait for the next change).
    private func subscribe(_ characteristic: CBCharacteristic, on peripheral: CBPeripheral, read: Bool = true) {
        if characteristic.properties.contains(.notify) || characteristic.properties.contains(.indicate) {
            peripheral.setNotifyValue(true, for: characteristic)
        }
        if read, characteristic.properties.contains(.read) { peripheral.readValue(for: characteristic) }
    }
    /// The bike's services changed under the link (its app restarted its broadcast, or its Bluetooth rebuilt the table): the old
    /// characteristics are gone, so find them again. Before this, heart rate kept going to a characteristic that no longer existed.
    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard self.peripheral === peripheral, connected else { return }
        if invalidatedServices.contains(where: { $0.uuid == linkService }) {
            heartCharacteristic = nil; rideStateCharacteristic = nil; nowPlayingCharacteristic = nil; commandCharacteristic = nil
            profileCharacteristic = nil; profileSent = nil
            bikeTakesHeart = false; followsBike = false; takesCommands = false
        }
        lastRediscovery = Date()
        peripheral.discoverServices(services + [linkService])
    }
    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral, connected else { return }
        if characteristic.uuid == profileIn, error != nil { profileSent = nil; return } // try again with the next reading
        guard characteristic.uuid == heartIn else { return }
        if let error {
            if !heartWriteFailed { status = "Heart rate didn’t reach the bike: \(error.localizedDescription)" }
            heartWriteFailed = true
            rediscoverLink(peripheral)
        } else if heartWriteFailed {
            heartWriteFailed = false
            status = "Connected to \(peripheral.name ?? rememberedName ?? "bike")"
        }
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral, connected else { return }
        if let error { status = error.localizedDescription }
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral, connected else { return }
        guard error == nil, let data = characteristic.value else { return }
        switch characteristic.uuid {
        case rideStateOut:
            receiveRideState(data)
            // The bike only notifies values that fit the link's packet size; with a small one, read the song instead.
            if let c = nowPlayingCharacteristic, peripheral.maximumWriteValueLength(for: .withoutResponse) < BikePackets.nowPlayingLimit {
                peripheral.readValue(for: c)
            }
            return
        case nowPlayingOut:
            receiveNowPlaying(data)
            return
        default: break
        }
        let now = Date()
        var next = reading
        do {
            switch characteristic.uuid.uuidString {
            case "2A63":
                let packet = try BikePackets.cyclingPower(data)
                next.watts = TimedMetric(packet.watts, at: now)
                if let crank = packet.crank, let rpm = tracker.update(crank, at: now) {
                    next.cadence = TimedMetric(rpm, at: now)
                }
            case "2A5B":
                if let crank = try BikePackets.cyclingCadence(data), let rpm = tracker.update(crank, at: now) {
                    next.cadence = TimedMetric(rpm, at: now)
                }
            case "2AD2":
                let packet = try BikePackets.indoorBike(data, grupettoLevels: grupettoLevels)
                if let watts = packet.watts { next.watts = TimedMetric(watts, at: now) }
                if let cadence = packet.cadence { next.cadence = TimedMetric(cadence, at: now) }
                if let resistance = packet.resistance { next.resistance = TimedMetric(resistance, at: now) }
            default: return
            }
            reading = next
        } catch {
            status = "Ignored an incomplete sensor packet"
        }
    }

    /// A C0DE0003 value, from Bluetooth or the demo bike. Packets this app can't read are ignored.
    func receiveRideState(_ data: Data) {
        guard let state = try? BikePackets.rideState(data, roster: roster) else {
            if rideState != nil { rideState = nil }
            return
        }
        if state != rideState { rideState = state }
    }
    /// A C0DE0004 value, from Bluetooth or the demo bike.
    func receiveNowPlaying(_ data: Data) {
        let next = BikePackets.nowPlaying(data)
        if next != nowPlaying { nowPlaying = next }
    }

    #if DEBUG
    /// The demo bike's link: connected, v2, under a Ride Together name. Nothing touches Bluetooth.
    func demoLink(connected: Bool) {
        self.connected = connected
        followsBike = connected; takesCommands = connected; bikeTakesHeart = connected; grupettoLevels = false
        status = connected ? "Connected to RideTogether (demo bike)" : "Not connected"
        if !connected { clearLink() }
    }
    func demoReading(_ reading: BikeReading) { self.reading = reading }
    #endif
}
