import Foundation
import Network
import SwiftUI
import UIKit
import RideCore

/// A foreground-only controller. SwiftUI observes presentation separately from
/// the 5 Hz game state. Neither discovery nor the socket runs between uses.
@MainActor
@Observable
final class ArcadeController {
    enum Screen: Equatable { case pairing, controller }

    enum LinkState: Equatable {
        case idle
        case resolving
        case connecting(attempt: Int)
        case connected
        /// Down, with another attempt in this many seconds.
        case retrying(in: Double)
        /// Down, not retrying.
        case lost(String)
    }

    // Discovery
    private(set) var found: [ArcadeDiscovery.Found] = []
    private(set) var browse: ArcadeDiscovery.Status = .idle
    // Pairing
    private(set) var bikes: [PairedBike] = []
    var pairingMessage: String?
    private(set) var pairingBusy = false
    /// The code was right and the bike is asking whoever is at it to tap Pair (it waits about a minute).
    private(set) var awaitingApproval = false
    /// Keep the address for manual entry and retries, including after an outside scan.
    var suggestedHost: String?
    /// Only the latest choice can start a connection. A Camera link may arrive before the app becomes active.
    private enum PendingPair: Equatable {
        case lookup(UUID)
        case activation(host: String, port: Int, code: String, service: String?)
    }
    private var pendingPair: PendingPair?
    // Link and game
    private(set) var link: LinkState = .idle { didSet { updateMode(); updateIdleTimer() } }
    private(set) var welcome: ArcadeWelcome? { didSet { updateMode() } }
    private(set) var game: ArcadeGameState? {
        didSet {
            if let seq = game?.keyboardSeq, let previous = oldValue?.keyboardSeq,
               seq != previous, bikeTyping, active, presented, !textTarget.isEmpty {
                keyboardOpen = true
            }
            if game?.controllerSession != oldValue?.controllerSession || game?.phase == .paused {
                menuControls = true
            }
            if modeFollowsBike, let mode = game?.controlMode, game?.phase == .run {
                let menu = mode == "menu"
                if menuControls != menu && (menu || Date() >= askedForMenuUntil) { menuControls = menu }
            }
            if game?.supported != oldValue?.supported || game?.phase != oldValue?.phase ||
                game?.controllerSession != oldValue?.controllerSession { updateMode() }
        }
    }
    private(set) var latency: Double?
    private(set) var presented = false {
        didSet {
            guard presented != oldValue else { return }
            updateMode()
            updateIdleTimer()
            if presented && active && !isSample {
                discovery.start()
                haptics.prepare()
            }
        }
    }
    var screen: Screen = .pairing { didSet { updateIdleTimer(); if screen != oldValue { updateMode() } } }
    var keyboardOpen = false
    var menuControls = true {
        didSet {
            guard menuControls != oldValue else { return }
            updateMode()
        }
    }
    var supported: Bool { game?.supported ?? welcome?.supported ?? false }
    var gameTitle: String { game?.gameTitle ?? welcome?.gameTitle ?? "the game" }
    var isMarioKartWii: Bool { (game?.gameID ?? welcome?.gameID) == "RMCE01" || gameTitle == "Mario Kart Wii" }
    private var controllerSession: String? { if let game { return game.controllerSession }; return welcome?.controllerSession }
    /// What the bike accepts from this phone (`caps`): the latest state's, else the welcome's.
    private var bikeCaps: Set<String> { game?.caps ?? welcome?.capabilities ?? [] }
    /// Pause opens Mario Kart Wii's own pause menu (`pause_menu_v1`); without it, Pause pauses the game and the workout.
    var pauseMenuSupported: Bool { isMarioKartWii && bikeCaps.contains("pause_menu_v1") }
    /// Mario Kart Wii's pause menu is up: Menu keys, with Resume for Start.
    var inGamePauseMenu: Bool { pauseMenuSupported && game?.pauseMenu == true && game?.phase == .run }
    /// The bike sets Race or Menu from the game's phase (`control_mode_auto`), so the phone has no Race/Menu switch.
    var modeFollowsBike: Bool { supported && game?.controlModeAuto == true }
    /// The bike takes music commands from the phone (`music_v1`) and has something loaded.
    var bikeMusic: ArcadeMusic? { bikeCaps.contains("music_v1") && game?.music?.available == true ? game?.music : nil }
    /// The bike takes typing from the phone (`text_v1`): into your Mac in ScreenLink, or any text box on the bike.
    var bikeTyping: Bool { screen == .controller && supported && isConnected && bikeCaps.contains("text_v1") }
    /// Where typing lands on the bike now; "" when nothing there takes text.
    var textTarget: String { game?.textTarget ?? "" }
    var textSecret: Bool { game?.textSecret ?? false }
    /// Just asked for Menu keys (Pause or Menu): a state sent before the bike heard it mustn't flip back to Race.
    private var askedForMenuUntil = Date.distantPast
    var controlsAvailable: Bool {
        supported && isConnected && welcome?.role == .runner && game?.phase == .run
    }
    private(set) var isSample = false
    var rider: Rider = .unassigned {
        didSet {
            guard rider != oldValue else { return }
            closeController()
            bikes = []
            pairingMessage = nil
            suggestedHost = nil
        }
    }

    let haptics = ArcadeHaptics()
    /// Sensor processing runs off the main thread. Only the wheel observes the display model.
    let steering = WheelSteering()
    let wheelModel = WheelModel()
    private var steeringOn = false
    #if PREVIEW
    private var syntheticSteering: String?
    #endif
    private let linkClient = ArcadeLink()
    private let discovery = ArcadeDiscovery()
    private var started = false
    private var active = true
    private var attempt: Attempt?
    private var resolved: [String: ArcadeLink.Target] = [:]
    private var discoveryID = UUID()
    private var resolving: [String: Task<ArcadeLink.Target?, Never>] = [:]
    /// What the current socket is for.
    private struct Attempt {
        var target: ArcadeLink.Target
        /// The paired bike whose token is in use; nil while pairing with a code.
        var bike: PairedBike?
        var service: String?
    }

    init() {
        linkClient.onEvent = { [weak self] event in self?.handle(event) }
        steering.send = { [weak linkClient] value, session in
            linkClient?.steer(value, session: session)
        }
        steering.onShake = { [weak self] in
            guard let self, self.controlsAvailable, !self.menuControls,
                  self.isMarioKartWii else { return }
            self.hold(.trick, pressed: true)
            let session = self.controllerSession
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let self, self.controllerSession == session else { return }
                self.hold(.trick, pressed: false)
            }
        }
        steering.onReading = { [weak wheelModel] reading in
            wheelModel?.update(reading)
        }
        discovery.onChange = { [weak self] found, status in self?.discovered(found, status) }
    }

    // MARK: - App lifecycle

    /// Called once the app's first screen is up.
    func start(rider: Rider) {
        self.rider = rider
        guard !started else { return }
        started = true
        active = UIApplication.shared.applicationState != .background
        #if PREVIEW
        if let demo = Demo.value("demoController") ?? Demo.value("demoArcade") {
            loadSample(demo)
            return
        }
        // `-arcadePair ridearcade://pair?host=…&code=…` pairs on launch, as if the QR code had been scanned.
        if let link = Demo.value("arcadePair").flatMap(URL.init(string:)) { handle(url: link) }
        // `-wheelSim sweep|<degrees>` stands in for the motion sensors (the simulator has none): level for 2 s, then a
        // smooth ±40° sweep, or a fixed tilt.
        syntheticSteering = Demo.value("wheelSim")
        #endif
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        guard started, !isSample else { return }
        active = phase == .active
        guard presented else { return }
        if active {
            discovery.start()
            haptics.prepare()
            if case let .activation(host, port, code, service) = pendingPair {
                pair(host: host, port: port, code: code, service: service)
            } else {
                reconnectLastBike()
            }
        } else {
            menuControls = true
            if phase == .background { disconnect() }
        }
        updateMode()
        updateIdleTimer()
    }

    func openController() {
        guard !pairingBusy else { return }
        pendingPair = nil
        pairingMessage = nil
        if !isSample { bikes = ArcadePairing.loadBikes() }
        presented = true
        guard let bike = bestBike else { screen = .pairing; return }
        screen = .controller
        connect(bike, retry: true)
    }

    func closeController() {
        guard presented else { return }
        presented = false
        suggestedHost = nil
        disconnect()
    }

    private func disconnect() {
        pendingPair = nil
        keyboardOpen = false
        menuControls = true
        updateMode()
        discoveryID = UUID()
        discovery.stop()
        for lookup in resolving.values { lookup.cancel() }
        resolving.removeAll()
        linkClient.disconnect()
        attempt = nil
        link = .idle
        pairingBusy = false
        awaitingApproval = false
        welcome = nil
        game = nil
        latency = nil
        found = []
        resolved.removeAll()
    }

    /// Tilt steering can work here (motion hardware, or the simulator stand-in, or labelled samples).
    var steeringAvailable: Bool {
        #if PREVIEW
        if syntheticSteering != nil || isSample { return true }
        #endif
        return WheelSteering.isAvailable
    }

    func calibrateSteering() { steering.calibrate() }

    func recenterSteering() {
        steering.resetCalibration()
        wheelModel.update(.init())
    }

    private func updateMode() {
        let controller = presented && screen == .controller
        let wheel = controller && supported && welcome?.role == .runner
        steering.setSession(controllerSession)
        linkClient.setControlsActive(controlsAvailable && controller && active)
        linkClient.setControlMode(menu: menuControls, session: controllerSession)
        ArcadeOrientation.lock(presented ? (wheel ? .landscape : .portrait) : .all)
        let steer = wheel && active && controlsAvailable && !isSample && !menuControls
        guard steer != steeringOn else { return }
        steeringOn = steer
        guard steer else { steering.stop(); return }
        #if PREVIEW
        if let sim = syntheticSteering {
            steering.startSynthetic(hold: sim == "sweep" ? nil : Double(sim))
            return
        }
        #endif
        steering.start()
    }

    /// `ridearcade://pair?host=…&port=…&code=…` from the Camera app or a QR scan.
    @discardableResult
    func handle(url: URL) -> Bool {
        guard let pairing = PairingLink(url: url) else { return false }
        arcadeLog.info("pairing link for \(pairing.host, privacy: .public):\(pairing.port)")
        bikes = ArcadePairing.loadBikes()
        presented = true
        if pendingPair != nil {
            pendingPair = nil
            pairingBusy = false
        }
        suggestedHost = pairing.address
        showPairing()
        if let code = pairing.code {
            pair(host: pairing.host, port: pairing.port, code: code, service: nil)
        }
        return true
    }

    func showPairing() {
        if link == .resolving { link = .idle }
        pairingMessage = nil
        screen = .pairing
    }

    /// Pairs with the game at `host` using the code the bike shows.
    func pair(host: String, port: Int = ArcadeProtocol.defaultPort, code: String, service: String?) {
        guard presented, !isSample, code.count == ArcadeProtocol.pairingCodeLength else { return }
        pairingMessage = nil
        pairingBusy = true
        awaitingApproval = false
        screen = .pairing
        guard active else {
            pendingPair = .activation(host: host, port: port, code: code, service: service)
            return
        }
        pendingPair = nil
        let target = ArcadeLink.Target(host: host.trimmingCharacters(in: .whitespaces), port: port)
        // From a QR code or typed address: name it after the Bonjour game at that address, if there is one.
        let service = service ?? resolved.first { $0.value == target }?.key
        attempt = Attempt(target: target, bike: nil, service: service)
        // Mark it now (the link's own event arrives a moment later), so nothing else starts a socket over this one.
        link = .connecting(attempt: 0)
        linkClient.connect(to: target, credential: .code(code), device: ArcadePairing.deviceID, name: phoneName,
                           deviceName: deviceName, owner: rider.name, retry: false)
    }

    /// Pairs with a game Bonjour found.
    func pair(_ found: ArcadeDiscovery.Found, code: String) {
        guard presented, !isSample, !pairingBusy, code.count == ArcadeProtocol.pairingCodeLength else { return }
        pairingMessage = nil
        pairingBusy = true
        let search = PendingPair.lookup(UUID())
        pendingPair = search
        Task {
            let resolved = await target(for: found)
            guard pendingPair == search, presented else { return }
            pendingPair = nil
            guard let target = resolved else {
                pairingBusy = false
                pairingMessage = "Couldn’t reach \(found.name). Check that this iPhone is on the same Wi-Fi as the bike."
                return
            }
            pair(host: target.host, port: target.port, code: code, service: found.name)
        }
    }

    /// The paired bike behind a found game, if any: by the game's `bike_id` when it publishes one, otherwise (or for a
    /// bike paired before the game sent ids) by Bonjour name, then by address.
    func bike(for found: ArcadeDiscovery.Found) -> PairedBike? {
        let id = found.bikeID
        if let id, let bike = bikes.first(where: { $0.bikeID == id }) { return bike }
        // A bike with a different id at this name or address is a different bike.
        let candidates = bikes.filter { id == nil || $0.bikeID == nil }
        return candidates.first { $0.service == found.name }
            ?? resolved[found.name].flatMap { target in candidates.first { $0.host == target.host && $0.port == target.port } }
    }

    /// Connects to a found game with its stored token.
    func connect(_ found: ArcadeDiscovery.Found) {
        guard !pairingBusy, let bike = bike(for: found) else { return }
        let search = PendingPair.lookup(UUID())
        pendingPair = search
        Task {
            var updated = bike
            let target = await target(for: found)
            guard pendingPair == search else { return }
            pendingPair = nil
            guard presented, active, bikes.contains(where: { $0.id == bike.id }) else { return }
            if let target { updated.host = target.host; updated.port = target.port }
            updated.service = found.name
            store(updated)
            screen = .controller
            connect(updated, retry: shouldRetry)
        }
    }

    /// Where the Wi-Fi shows a paired bike, if it does.
    func seen(_ bike: PairedBike) -> ArcadeDiscovery.Found? { found.first { self.bike(for: $0)?.id == bike.id } }

    /// Connects to a paired bike, at its last address when the Wi-Fi doesn't show it.
    func connect(_ bike: PairedBike) {
        guard !pairingBusy else { return }
        pendingPair = nil
        if let game = seen(bike) { return connect(game) }
        screen = .controller
        connect(bike, retry: shouldRetry)
    }

    func forget(_ bike: PairedBike) {
        ArcadePairing.removeToken(for: bike.tokenAccount)
        bikes.removeAll { $0.id == bike.id }
        ArcadePairing.saveBikes(bikes)
        if attempt?.bike?.id == bike.id {
            linkClient.disconnect(reason: "Forgot this bike")
            attempt = nil
            welcome = nil
            game = nil
            link = .idle
        }
        screen = .pairing
    }

    func send(_ action: ArcadeAction, touchUptime: TimeInterval = ProcessInfo.processInfo.systemUptime, confirmed: Bool = false) {
        guard supported, presented, active, isConnected, welcome?.role == .runner else { return }
        if action == .pause || action == .endRun || action == .menu {
            menuControls = true
            if action != .endRun { askedForMenuUntil = Date().addingTimeInterval(0.8) }
        }
        if !isSample { linkClient.send(action, touchUptime: touchUptime, confirmed: confirmed, session: controllerSession) }
        haptics.play(action == .shift || action == .shiftDown ? .swipe : .press)
    }

    func type(_ edits: [TextSync.Edit]) {
        guard bikeTyping, !textTarget.isEmpty, !edits.isEmpty, !isSample else { return }
        linkClient.sendText(edits)
    }

    /// Return, Tab, Escape or an arrow on the bike.
    func typeKey(_ key: ArcadeTextKey) {
        guard bikeTyping, !textTarget.isEmpty else { return }
        haptics.play(.press)
        if !isSample { linkClient.sendKey(key) }
    }

    /// The bike's music, from any paired phone: play/pause, next, previous.
    func music(_ command: ArcadeMusicCommand) {
        guard isConnected else { return }
        haptics.play(.press)
        if isSample {
            if command == .playPause { game?.music?.playing.toggle() }
            return
        }
        linkClient.sendMusic(command)
    }

    func hold(_ button: ArcadeHeldButton, pressed: Bool) {
        guard !pressed || controlsAvailable else { return }
        if !isSample { linkClient.setHeld(button, pressed: pressed, session: controllerSession) }
        if pressed { haptics.play(.press) }
    }

    var openGame: ArcadeDiscovery.Found? { found.first { $0.txt["game_active"] != "0" } }

    var isConnected: Bool { link == .connected }

    var statusText: String {
        switch link {
        case .connected:
            return welcome?.role == .copilot ? "Connected as co-pilot" : "Connected"
        case .connecting, .resolving:
            return "Connecting…"
        default:
            if openGame != nil { return "Game available" }
            if browse == .denied { return "Local Network access is off" }
            return "Searching…"
        }
    }

    // MARK: - Connecting

    private var phoneName: String { "\(rider.name)’s iPhone" }
    /// This iPhone's name for the bike's "Pair …?" question. iOS reports just "iPhone" to most apps; the bike then uses
    /// `phoneName` instead.
    private var deviceName: String { UIDevice.current.name }

    /// Reconnect only while this phone is being used as a controller.
    private var shouldRetry: Bool { active && presented && !pairingBusy }

    private var bestBike: PairedBike? {
        if let game = openGame, let bike = bike(for: game) { return bike }
        return bikes.max { $0.pairedAt < $1.pairedAt }
    }

    private func connect(_ bike: PairedBike, retry: Bool) {
        guard !isSample, let token = ArcadePairing.token(for: bike.tokenAccount) else { return }
        attempt = Attempt(target: bike.target, bike: bike, service: bike.service)
        link = .connecting(attempt: 0)
        linkClient.connect(to: bike.target, credential: .token(token), device: ArcadePairing.deviceID, name: phoneName,
                           deviceName: deviceName, owner: rider.name, retry: retry)
    }

    private func reconnectLastBike() {
        guard active, presented, screen == .controller, !pairingBusy, link != .connected, let bike = bestBike else { return }
        if case .connecting = link { return }
        connect(bike, retry: shouldRetry)
    }

    private func discovered(_ list: [ArcadeDiscovery.Found], _ status: ArcadeDiscovery.Status) {
        guard presented, active, !isSample else { return }
        let appeared = list.contains { item in !found.contains { $0.name == item.name } }
        found = list
        browse = status
        resolved = resolved.filter { name, _ in list.contains { $0.name == name } }
        linkClient.setRetry(shouldRetry)
        if !bikes.isEmpty {
            for item in list where resolved[item.name] == nil && resolving[item.name] == nil {
                Task { _ = await target(for: item) }
            }
        }
        guard appeared, active, !pairingBusy else { return }
        switch link {
        case .connected, .connecting, .resolving: return
        case .retrying: linkClient.retryNow(); return
        default: break
        }
        Task { await autoConnect() }
    }

    private func autoConnect() async {
        guard screen == .controller, !pairingBusy, let game = openGame, !bikes.isEmpty else { return }
        link = .resolving
        let search = discoveryID
        let target = await target(for: game)
        guard search == discoveryID, presented, active, screen == .controller, link == .resolving, !pairingBusy else { return }
        if let bike = bike(for: game) {
            var updated = bike
            if let target { updated.host = target.host; updated.port = target.port }
            updated.service = game.name
            store(updated)
            connect(updated, retry: shouldRetry)
        } else {
            link = .idle
        }
    }

    private func target(for found: ArcadeDiscovery.Found) async -> ArcadeLink.Target? {
        if let known = resolved[found.name] { return known }
        // Discovery and an immediate tap can ask for the same address.
        // Share the pending resolution without waking up to poll it.
        let search = discoveryID
        if let pending = resolving[found.name] {
            let target = await pending.value
            return search == discoveryID && presented ? target : nil
        }
        let lookup = Task { await ArcadeDiscovery.resolve(found) }
        resolving[found.name] = lookup
        let target = await lookup.value
        guard search == discoveryID, presented else { return nil }
        resolving[found.name] = nil
        if let target {
            resolved[found.name] = target
            arcadeLog.info("bonjour: \(found.name, privacy: .public) is at \(target.host, privacy: .public):\(target.port)")
            // A bike paired by QR code or address learns its Bonjour name once one turns up at its address.
            if var bike = bikes.first(where: { $0.service == nil && $0.target == target }) {
                bike.service = found.name
                bike.name = found.name
                store(bike)
            }
        }
        return target
    }

    private func store(_ bike: PairedBike) {
        if let index = bikes.firstIndex(where: { $0.id == bike.id }) { bikes[index] = bike } else { bikes.append(bike) }
        ArcadePairing.saveBikes(bikes)
    }

    // MARK: - Link events

    private func handle(_ event: ArcadeLink.Event) {
        guard presented || isSample else { return }
        switch event {
        case .connecting(let n):
            menuControls = true
            link = .connecting(attempt: n)
        case .welcome(let welcome):
            welcomed(welcome)
        case .awaitingApproval:
            guard pairingBusy, attempt?.bike == nil else { return }
            if !awaitingApproval { haptics.play(.press) }
            awaitingApproval = true
        case .latency(let ms):
            latency = ms
        case .message(let message):
            receive(message)
        case .rejected(let code, let text, let credential):
            rejected(code: code, text: text, credential: credential)
        case .closed(let reason, let retryIn):
            menuControls = true
            game = nil
            welcome = nil
            if let retryIn {
                link = .retrying(in: retryIn)
            } else {
                link = active ? .lost(reason) : .idle
                if attempt?.bike == nil, pairingBusy {
                    pairingMessage = awaitingApproval
                        ? "\(reason) before anyone tapped Pair on the bike. Try again with the code it shows now."
                        : "\(reason). Check the address and that the game is open on the bike."
                }
                pairingBusy = false
                awaitingApproval = false
            }
            latency = nil
        }
    }

    private func welcomed(_ welcome: ArcadeWelcome) {
        // A state left over from before this welcome mustn't pick the layout over the game that just answered.
        if game?.game != welcome.game || game?.controllerSession != welcome.controllerSession { game = nil }
        self.welcome = welcome
        link = .connected
        // A pairing attempt doesn't retry (a wrong code shouldn't loop); once paired, a drop should reconnect.
        pairingBusy = false
        linkClient.setRetry(shouldRetry)
        awaitingApproval = false
        pairingMessage = nil
        suggestedHost = nil
        if let attempt {
            var bike: PairedBike
            if let known = attempt.bike {
                bike = known
            } else {
                // A new pairing replaces any earlier one for the same bike: the same bike_id, or without ids the same
                // address or Bonjour name.
                let same = bikes.filter { old in
                    if let id = welcome.bikeID, let oldID = old.bikeID { return id == oldID }
                    return old.host == attempt.target.host || (old.service != nil && old.service == attempt.service)
                }
                for old in same { ArcadePairing.removeToken(for: old.tokenAccount) }
                bikes.removeAll { old in same.contains { $0.id == old.id } }
                bike = PairedBike(id: UUID(), name: attempt.service ?? "Bike+", host: attempt.target.host, port: attempt.target.port,
                                  service: attempt.service, pairedAt: Date())
                arcadeLog.info("paired with \(bike.name, privacy: .public) at \(bike.host, privacy: .public)")
            }
            bike.host = attempt.target.host
            bike.port = attempt.target.port
            if let service = attempt.service { bike.service = service }
            // Key the token by the game's bike_id when it sends one, moving a key stored before the game had ids.
            let oldAccount = bike.tokenAccount
            if let id = welcome.bikeID { bike.bikeID = id }
            if !welcome.rider.isEmpty { bike.rider = welcome.rider }
            let token = welcome.token.isEmpty ? ArcadePairing.token(for: oldAccount) : welcome.token
            if let token, ArcadePairing.token(for: bike.tokenAccount) != token {
                ArcadePairing.setToken(token, for: bike.tokenAccount)
                arcadeLog.info("key for \(bike.name, privacy: .public) stored under \(bike.bikeID == nil ? "this phone's record" : "bike_id \(bike.bikeID ?? "")", privacy: .public)")
            }
            if oldAccount != bike.tokenAccount {
                ArcadePairing.removeToken(for: oldAccount)
                arcadeLog.info("moved \(bike.name, privacy: .public)'s key to its bike_id")
            }
            store(bike)
            self.attempt?.bike = bike
        }
        if presented {
            withAnimation(Motion.entrance) { screen = .controller }
            haptics.prepare()
        }
    }

    private func receive(_ message: ArcadeMessage) {
        switch message {
        case .state(let state):
            if state != game { game = state }
        case .role(let role):
            welcome?.role = role
        case .error(let code, _):
            if code == "menu_required" || code == "controller_update_required" { menuControls = true }
        default:
            break
        }
    }

    private func rejected(code: String, text: String, credential: ArcadeLink.Credential) {
        link = .idle
        latency = nil
        pairingBusy = false
        awaitingApproval = false
        if code == "bad_version" || code == "closed_4002" {
            pairingMessage = "This Pelotonal and the game on the bike speak different versions. Update both, then pair again."
            if presented { screen = .pairing }
            attempt = nil
            return
        }
        switch credential {
        case .code:
            switch code {
            case "bad_code", "bad_token", "closed_4001":
                pairingMessage = "That code didn’t match. Check the code on the bike and try again."
            case "locked":
                pairingMessage = text.isEmpty ? "Too many wrong codes. Wait a little, then use the new code on the bike." : text
            case "pair_declined":
                pairingMessage = "The bike didn’t pair this iPhone (someone tapped Don’t Pair). To try again, enter the new code on the bike."
            case "pair_timeout":
                pairingMessage = "Nobody tapped Pair on the bike within a minute. Enter the new code it shows to try again."
            case "pair_busy":
                pairingMessage = text.isEmpty ? "The bike is already asking about another phone. Try again in a minute." : text
            default:
                pairingMessage = text.isEmpty ? "The bike didn’t accept this phone (\(code))." : text
            }
        case .token:
            if let attempt, let bike = attempt.bike, ["unknown_token", "bad_token", "closed_4001"].contains(code) {
                // The game no longer knows this phone's key: forget it and pair again.
                ArcadePairing.removeToken(for: bike.tokenAccount)
                bikes.removeAll { $0.id == bike.id }
                ArcadePairing.saveBikes(bikes)
            }
            pairingMessage = "The bike asked to pair again. Enter the code it shows."
            welcome = nil
            game = nil
            if presented { screen = .pairing }
        }
        attempt = nil
    }

    // MARK: - Screen awake

    private func updateIdleTimer() {
        // Keep the screen on only while the controller is up and connected.
        let awake = active && presented && screen == .controller && link == .connected && !isSample
        if UIApplication.shared.isIdleTimerDisabled != awake {
            UIApplication.shared.isIdleTimerDisabled = awake
            arcadeLog.info("screen \(awake ? "kept awake (controller connected)" : "may sleep again", privacy: .public)")
        }
    }

    // MARK: - Labelled samples (PREVIEW build only)

    #if PREVIEW
    private func loadSample(_ name: String) {
        isSample = true
        func connected(role: ArcadeRole = .runner, game: String = "kart") {
            welcome = ArcadeWelcome(token: "sample", role: role, rider: rider.name, game: game, controlsOnly: true)
            link = .connected
            latency = 23
        }
        switch name {
        case "mkwii", "mkwii-menu", "mkwii-pause", "mkwii-paused", "mkwii-boost", "mkwii-boosted", "mkwii-manual", "mkds":
            // Mario Kart on the bike's emulator: controls only, no race statistics (`game: kart`, no control profile).
            // `mkwii-pause` is the game's own pause menu (opened by the phone's Pause); `mkwii-boost` a boost window open;
            // `mkwii-manual` a bike that can't tell the game's phase (the Race/Menu switch).
            connected(game: "kart")
            let ds = name == "mkds"
            var state = ArcadeGameState(phase: name == "mkwii-paused" ? .paused : .run)
            state.game = "kart"; state.gameID = ds ? "AMCE" : "RMCE01"; state.gameTitle = ds ? "Mario Kart DS" : "Mario Kart Wii"
            state.controlsOnly = true; state.controllerSession = "sample-kart-session"
            state.caps = ds ? ["held_controls", "controls_only", "music_v1", "text_v1"] : ["held_controls", "controls_only", "music_v1", "pause_menu_v1", "text_v1"]
            state.textTarget = Demo.value("demoTextTarget") ?? "Your Mac"; state.keyboardSeq = 1
            let menu = name == "mkwii-menu" || name == "mkwii-pause"
            state.controlModeAuto = name != "mkwii-paused" && name != "mkwii-manual" && !ds
            state.controlMode = menu ? "menu" : "race"
            state.pauseMenu = ds ? nil : name == "mkwii-pause"
            state.music = ArcadeMusic(available: true, playing: true, title: "Mr. Blue Sky", artist: "Electric Light Orchestra", canSkip: true)
            if name == "mkwii-boost" {
                state.boost = ArcadeBoost(status: .holding, target: 250, watts: 212, progress: 0.85, remainingMs: 2400)
            } else if name == "mkwii-boosted" {
                state.boost = ArcadeBoost(status: .boost, target: 250, watts: 262, progress: 1, remainingMs: nil)
            }
            var kart = ArcadeKart()
            kart.mode = .auto; kart.virtualGears = !ds; kart.gear = 3; kart.res = 38
            state.kart = kart
            game = state
            screen = .controller; presented = true; menuControls = menu
            if Demo.flag("-demoKeyboard") { keyboardOpen = true }
            wheelModel.update(.init(tilt: 14, steer: 0.32, calibrated: true))
        case "pairing", "pairing-found", "pairing-known":
            // Nothing found yet; a bike on the Wi-Fi that is still to be paired; one this iPhone has a key for.
            if name != "pairing" {
                found = [.init(name: "Peloton Bike+", endpoint: .hostPort(host: "10.0.0.42", port: 47810), txt: [:])]
            }
            if name == "pairing-known" {
                bikes = [PairedBike(id: UUID(), name: "Peloton Bike+", host: "10.0.0.42", port: 47810, service: "Peloton Bike+", pairedAt: Date(timeIntervalSince1970: 1_796_000_000))]
            }
            screen = .pairing
            presented = true
        case "lost", "connecting":
            screen = .controller
            presented = true
            link = name == "lost" ? .lost("Lost the link to the bike") : .connecting(attempt: 1)
        default: break
        }
    }
    #endif
}

/// Holds the app in the controller's orientation while it's up (read by the app delegate).
enum ArcadeOrientation {
    @MainActor static var mask: UIInterfaceOrientationMask = .all

    /// `.portrait` for the pad and pairing, `.landscape` for the wheel, `.all` when the controller is closed. Closing it from
    /// the wheel turns the app upright again: with Portrait Orientation Lock on, nothing else would, and the app stayed sideways.
    @MainActor static func lock(_ new: UIInterfaceOrientationMask) {
        guard new != mask else { return }
        mask = new
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
            guard scene.traitCollection.userInterfaceIdiom == .phone else { continue }
            if new != .all {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: new)) { _ in }
            } else if scene.effectiveGeometry.interfaceOrientation.isLandscape {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in }
            }
        }
    }
}
