import CoreBluetooth
import RideCore
import UIKit

/// A read-only link to the bike's workout-state characteristic. Its power stream
/// doesn't belong on the phone's wake-up path. The Tonal has no such link: see `TonalEar`.
@MainActor
final class WorkoutStateLink: NSObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    private let service = CBUUID(string: BikePackets.serviceUUID)
    private let characteristic = CBUUID(string: BikePackets.rideStateUUID)
    private let receive: (Data?) -> Void
    private let status: (String) -> Void
    private let rememberedKey: String
    private let restorationID: String
    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var restored: CBPeripheral?
    private var subscribed: CBPeripheral?
    private var link = EquipmentPhoneLink()
    private var searchedAt = Date.distantPast
    private var retryID = UUID()
    private var discoveryID = UUID()

    init(directory: HouseholdDirectory,
         status: @escaping (String) -> Void, receive: @escaping (Data?) -> Void) {
        self.receive = receive
        self.status = status
        let suffix = directory.isOwn ? "" : "." + directory.scope
        rememberedKey = "bike.phone.remembered" + suffix
        restorationID = "homegym.bike.phone" + suffix
    }

    func start() {
        guard central == nil else { awake(); return }
        #if !PREVIEW && !targetEnvironment(simulator)
        central = CBCentralManager(delegate: self, queue: nil, options: [
            CBCentralManagerOptionRestoreIdentifierKey: restorationID,
            CBCentralManagerOptionShowPowerAlertKey: false
        ])
        #endif
    }

    func stop() {
        retryID = UUID()
        discoveryID = UUID()
        central?.delegate = nil
        if central?.state == .poweredOn {
            central?.stopScan()
            for peripheral in peripherals.values {
                peripheral.delegate = nil
                central?.cancelPeripheralConnection(peripheral)
            }
        }
        central = nil
        link.off()
        restored = nil
        subscribed = nil
        peripherals.removeAll()
    }

    func awake() {
        if Date().timeIntervalSince(searchedAt) >= 30 { run(link.awake()) }
    }

    private func run(_ actions: [EquipmentPhoneLink.Action]) {
        guard let central, central.state == .poweredOn else { return }
        for action in actions {
            switch action {
            case .search:
                retryID = UUID()
                status("Looking for equipment")
                searchedAt = Date()
                central.stopScan()
                central.scanForPeripherals(withServices: [service])
            case .stopSearch:
                central.stopScan()
            case .connect(let id):
                guard let peripheral = peripherals[id] else { continue }
                peripheral.delegate = self
                central.connect(peripheral)
            case .cancel(let id):
                if let peripheral = peripherals[id] { central.cancelPeripheralConnection(peripheral) }
            case .readState(let id):
                guard let peripheral = peripherals[id] else { continue }
                for (other, old) in peripherals where other != id {
                    old.delegate = nil
                    if old.state != .disconnected { central.cancelPeripheralConnection(old) }
                }
                peripherals = [id: peripheral]
                peripheral.delegate = self
                subscribed = peripheral
                discover(peripheral)
            case .searchLater(let wait):
                let token = UUID()
                retryID = token
                central.stopScan()
                BackgroundWindow.after(wait, early: true) { [weak self] in
                    guard let self, retryID == token else { return }
                    run(link.awake())
                }
            }
        }
    }

    /// A peripheral which connected but never delivered a usable characteristic
    /// must not block searches forever.
    private func discover(_ peripheral: CBPeripheral) {
        let token = UUID()
        discoveryID = token
        peripheral.discoverServices([service])
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self, weak peripheral] in
            guard let self, let peripheral, subscribed === peripheral, token == discoveryID else { return }
            reject(peripheral)
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard self.central === central else { return }
        guard central.state == .poweredOn else {
            status(central.state == .poweredOff ? "Bluetooth off" :
                    central.state == .unauthorized ? "Allow Bluetooth in Settings" : "Bluetooth unavailable")
            link.off()
            dropped()
            peripherals.removeAll()
            restored = nil
            return
        }
        let id = UserDefaults.standard.string(forKey: rememberedKey).flatMap(UUID.init(uuidString:))
        let known = id.flatMap { central.retrievePeripherals(withIdentifiers: [$0]).first }
        if let known { peripherals[known.identifier] = known }
        let kept = restored.map { (id: $0.identifier, linked: $0.state == .connected) }
        restored = nil
        run(link.ready(known: known?.identifier, restored: kept, now: Date()))
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        let kept = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
        for peripheral in kept {
            peripheral.delegate = self
            peripherals[peripheral.identifier] = peripheral
        }
        restored = kept.first { $0.state == .connected } ?? kept.first
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard self.central === central, !link.linked else { return }
        peripherals[peripheral.identifier] = peripheral
        run(link.found(peripheral.identifier, now: Date()))
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard self.central === central else { return }
        peripherals[peripheral.identifier] = peripheral
        run(link.connected(peripheral.identifier, now: Date()))
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        lost(central, peripheral)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        lost(central, peripheral)
    }

    private func lost(_ central: CBCentralManager, _ peripheral: CBPeripheral) {
        guard self.central === central, peripheral.state == .disconnected else { return }
        peripherals[peripheral.identifier] = nil
        let actions = link.ended(peripheral.identifier, now: Date())
        guard !actions.isEmpty else { return }
        dropped()
        status("Reconnecting")
        run(actions)
    }

    private func dropped() {
        discoveryID = UUID()
        subscribed = nil
        receive(nil)
    }

    private func reject(_ peripheral: CBPeripheral) {
        guard subscribed === peripheral else { return }
        UserDefaults.standard.removeObject(forKey: rememberedKey)
        dropped()
        central?.cancelPeripheralConnection(peripheral)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard subscribed === peripheral else { return }
        guard error == nil, let found = peripheral.services?.first(where: { $0.uuid == service }) else {
            reject(peripheral)
            return
        }
        peripheral.discoverCharacteristics([characteristic], for: found)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor found: CBService, error: Error?) {
        guard subscribed === peripheral, found.uuid == service else { return }
        guard error == nil, let c = found.characteristics?.first(where: { $0.uuid == characteristic }),
              c.properties.contains(.notify), c.properties.contains(.read) else {
            reject(peripheral)
            return
        }
        peripheral.setNotifyValue(true, for: c)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard subscribed === peripheral, c.uuid == characteristic else { return }
        guard error == nil, c.isNotifying else { reject(peripheral); return }
        peripheral.readValue(for: c)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard subscribed === peripheral, c.uuid == characteristic else { return }
        guard error == nil, let data = c.value else { reject(peripheral); return }
        if UserDefaults.standard.string(forKey: rememberedKey) != peripheral.identifier.uuidString {
            UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: rememberedKey)
        }
        discoveryID = UUID()
        status("Connected")
        receive(data)
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        if subscribed === peripheral, invalidatedServices.contains(where: { $0.uuid == service }) {
            receive(nil)
            discover(peripheral)
        }
    }
}

/// Hears that the Tonal calls this wearer's Watch to a workout, so that Pelotonal opens on it by itself. It only listens: it
/// never links to the Tonal, whose three places are for the Watches (`TonalPhoneLinkEnd`). The Tonal is on the
/// air during a workout while somebody's Watch is missing, and says whom it calls (`TonalLinkProtocol.callsToLift`). iOS keeps
/// listening for the app while it's suspended and starts it again after iOS closed it, not after somebody swiped it away.
@MainActor
final class TonalEar: NSObject, @preconcurrency CBCentralManagerDelegate {
    /// iOS reports a radio once for each search, so the search starts over: a call may change, and a silence is news too.
    private static let again: TimeInterval = 20
    private static let names = [CBUUID(string: TonalLinkProtocol.watchesOnly), CBUUID(string: TonalLinkProtocol.service)]
    private let slot: UInt8
    private let status: (String) -> Void
    private let called: () -> Void
    private let restorationID: String
    private var central: CBCentralManager?
    private var waiting = false

    init(slot: UInt8, directory: HouseholdDirectory, status: @escaping (String) -> Void, called: @escaping () -> Void) {
        self.slot = slot
        self.status = status
        self.called = called
        restorationID = "homegym.tonal.ear" + (directory.isOwn ? "" : "." + directory.scope)
    }

    func start() {
        guard central == nil else { return }
        #if !PREVIEW && !targetEnvironment(simulator)
        central = CBCentralManager(delegate: self, queue: nil, options: [
            CBCentralManagerOptionRestoreIdentifierKey: restorationID,
            CBCentralManagerOptionShowPowerAlertKey: false
        ])
        #endif
    }

    func stop() {
        central?.delegate = nil
        if central?.state == .poweredOn { central?.stopScan() }
        central = nil
    }

    private func listen() {
        guard let central, central.state == .poweredOn else { return }
        central.stopScan()
        central.scanForPeripherals(withServices: Self.names)
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {}   // it listens afresh once Bluetooth is on

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard self.central === central else { return }
        switch central.state {
        case .poweredOn: status(WatchWorkoutStarter.listening); listen()
        case .poweredOff: status("Bluetooth off")
        case .unauthorized: status("Allow Bluetooth in Settings")
        default: status("Bluetooth unavailable")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover tonal: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard self.central === central else { return }
        if TonalLinkProtocol.callsToLift(advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data, slot: slot) { called() }
        guard !waiting else { return }
        waiting = true
        // Early, if iOS wants to suspend the app: the search has to run by then, or nothing wakes it.
        BackgroundWindow.after(Self.again, early: true) { [weak self] in
            guard let self else { return }
            waiting = false
            listen()
        }
    }
}

/// The iPhone doesn't link to the Tonal. Older builds did, to wake the Watch, and the Tonal bears three links: two iPhones
/// and a partner's Watch kept the lifter's own Watch out for a whole workout. iOS keeps a link, or the wish for one, on an
/// app's behalf even across an update, so what an older build left is taken back.
@MainActor
final class TonalPhoneLinkEnd: NSObject, @preconcurrency CBCentralManagerDelegate {
    private static var running: TonalPhoneLinkEnd?
    private let rememberedKey: String
    private let doneKey: String
    private var central: CBCentralManager?
    private var kept: [CBPeripheral] = []

    /// Once for each gym, and only where Bluetooth is allowed already: it never asks for it.
    static func run(directory: HouseholdDirectory) {
        #if !PREVIEW && !targetEnvironment(simulator)
        let suffix = directory.isOwn ? "" : "." + directory.scope
        guard running == nil, CBCentralManager.authorization == .allowedAlways,
              !UserDefaults.standard.bool(forKey: "tonal.phone.ended" + suffix) else { return }
        running = TonalPhoneLinkEnd(suffix: suffix)
        #endif
    }

    private init(suffix: String) {
        rememberedKey = "tonal.phone.remembered" + suffix
        doneKey = "tonal.phone.ended" + suffix
        super.init()
        central = CBCentralManager(delegate: self, queue: nil, options: [
            CBCentralManagerOptionRestoreIdentifierKey: "homegym.tonal.phone" + suffix,
            CBCentralManagerOptionShowPowerAlertKey: false
        ])
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        kept = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central.state == .poweredOn else { return }   // tried again at the next start of the app
        central.stopScan()
        let id = UserDefaults.standard.string(forKey: rememberedKey).flatMap(UUID.init(uuidString:))
        let known = id.map { central.retrievePeripherals(withIdentifiers: [$0]) } ?? []
        kept += known + central.retrieveConnectedPeripherals(withServices: [CBUUID(string: TonalLinkProtocol.service)])
        for peripheral in kept { central.cancelPeripheralConnection(peripheral) }
        UserDefaults.standard.removeObject(forKey: rememberedKey)
        UserDefaults.standard.set(true, forKey: doneKey)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { Self.running = nil }
    }
}

/// iOS may suspend the process immediately after a Bluetooth event.
@MainActor
enum BackgroundWindow {
    static func after(_ wait: TimeInterval, early: Bool = false, _ work: @escaping () -> Void) {
        var waiting = true
        let once = { if waiting { waiting = false; work() } }
        let release = hold(expiring: early ? once : {})
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            once()
            release()
        }
    }

    static func hold(expiring: @escaping () -> Void = {}) -> () -> Void {
        var task = UIBackgroundTaskIdentifier.invalid
        let release = {
            guard task != .invalid else { return }
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        task = UIApplication.shared.beginBackgroundTask(withName: "Workout state") { expiring(); release() }
        if task == .invalid { expiring() }
        return release
    }
}
