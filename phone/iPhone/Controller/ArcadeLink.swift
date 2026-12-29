import Foundation
import RideCore
import os

let arcadeLog = Logger(subsystem: AppBuild.id, category: "RideArcade")

/// The WebSocket to the game (`URLSessionWebSocketTask`). Everything here runs on one private serial queue, so the
/// main thread never waits on the network: a button hands its action over with `send(_:touchUptime:)` and returns.
/// `hello` → `welcome`, then `input` frames with a sequence number and the phone time of the touch, and a `ping`
/// every 2 s for the latency readout. Drops reconnect with backoff when `retry` is on.
final class ArcadeLink: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    struct Target: Equatable, Sendable {
        var host: String
        var port: Int
    }

    enum Credential: Equatable, Sendable {
        case token(String)
        case code(String)
    }

    enum Event: Sendable {
        /// Opening a socket; `attempt` counts from 0 since the last welcome.
        case connecting(attempt: Int)
        case welcome(ArcadeWelcome)
        /// The code was right; the bike is asking for Pair on its screen and waits about this many more seconds.
        case awaitingApproval(seconds: Double)
        case message(ArcadeMessage)
        /// Smoothed round-trip time in milliseconds.
        case latency(Double)
        /// The game turned the code or token down (an `error` before `welcome`, or a 4xxx close).
        case rejected(code: String, text: String, credential: Credential)
        /// The socket is down. `retryIn` is set when another attempt is scheduled.
        case closed(reason: String, retryIn: Double?)
    }

    /// Delivered on the main actor, in order.
    var onEvent: (@MainActor (Event) -> Void)?
    private let queue = DispatchQueue(label: AppBuild.id + ".arcade.link", qos: .userInteractive)
    private var session: URLSession!
    private var task: URLSessionWebSocketTask?
    /// Bumped for every socket, so late callbacks from an old one are ignored.
    private var generation = 0
    private var target: Target?
    private var credential: Credential?
    private var device = ""
    private var name = ""
    private var deviceName = ""
    private var owner = ""
    private var retry = false
    private var attempt = 0
    private var welcomed = false
    private var seq = 0
    private var pingTimer: DispatchSourceTimer?
    private var controlsTimer: DispatchSourceTimer?
    private var heldControlsSupported = false
    private var peerHeldControlsSupported = false
    private var controlsRequested = false
    private var controlsMenu = true
    private var heldButtons: Set<ArcadeHeldButton> = []
    private var controlSteer = 0.0
    private var controlSession: String?
    private var controlScopeSupported = false
    private var welcomeTimeout: DispatchWorkItem?
    private var retryWork: DispatchWorkItem?
    private var lastHeard: TimeInterval = 0
    private var pingsOut: [Int64: TimeInterval] = [:]
    private var smoothedRTT: Double?
    private var rejectedHere = false

    override init() {
        super.init()
        let delegateQueue = OperationQueue()
        delegateQueue.underlyingQueue = queue
        delegateQueue.maxConcurrentOperationCount = 1
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        config.waitsForConnectivity = false
        config.networkServiceType = .responsiveData
        session = URLSession(configuration: config, delegate: self, delegateQueue: delegateQueue)
    }

    /// Opens (or reopens) the socket to `target`. Any existing socket is closed first.
    func connect(to target: Target, credential: Credential, device: String, name: String, deviceName: String = "", owner: String,
                 retry: Bool) {
        queue.async { [self] in
            self.target = target
            self.credential = credential
            self.device = device
            self.name = name
            self.deviceName = deviceName
            self.owner = owner
            self.retry = retry
            attempt = 0
            open()
        }
    }

    /// Closes cleanly (1001 going away) and stops retrying.
    func disconnect(reason: String = "closed") {
        queue.async { [self] in
            retry = false
            target = nil
            teardown(code: .goingAway)
            emit(.closed(reason: reason, retryIn: nil))
        }
    }

    /// Changes whether a dropped socket is retried, without touching a live one.
    func setRetry(_ on: Bool) {
        queue.async { [self] in
            retry = on
            if !on { retryWork?.cancel(); retryWork = nil }
        }
    }

    /// If a retry is waiting, tries now (e.g. Bonjour just saw the game).
    func retryNow() {
        queue.async { [self] in
            guard target != nil, task == nil || !welcomed, retryWork != nil else { return }
            retryWork?.cancel(); retryWork = nil
            open()
        }
    }

    func steer(_ value: Double, session: String?) {
        queue.async { [self] in
            guard welcomed, heldControlsSupported, controlsRequested, !controlsMenu, session == controlSession else { return }
            controlSteer = value.isFinite ? min(max(value, -1), 1) : 0
            sendControlsNow()
        }
    }

    /// Typing on the bike (`text_v1`), in order; shares the input sequence numbers.
    func sendText(_ edits: [TextSync.Edit]) {
        queue.async { [self] in
            guard let task, welcomed else { return }
            for edit in edits {
                seq += 1
                guard let frame = ArcadeOutgoing.text(edit, seq: seq) else { continue }
                task.send(.string(frame)) { _ in }
            }
        }
    }

    /// A key on the bike (`text_v1`); shares the input sequence numbers.
    func sendKey(_ key: ArcadeTextKey) {
        queue.async { [self] in
            guard let task, welcomed else { return }
            seq += 1
            task.send(.string(ArcadeOutgoing.textKey(key, seq: seq))) { _ in }
        }
    }

    /// The bike's music (`music_v1`); shares the input sequence numbers.
    func sendMusic(_ command: ArcadeMusicCommand) {
        queue.async { [self] in
            guard let task, welcomed else { return }
            seq += 1
            task.send(.string(ArcadeOutgoing.music(command, seq: seq))) { _ in }
        }
    }

    /// A steady wheel and held buttons are refreshed even when no touch or tilt changed.
    func setControlsActive(_ active: Bool) {
        queue.async { [self] in
            guard controlsRequested != active else { return }
            controlsRequested = active
            if active { startControls() }
            else {
                releaseControlsNow()
                controlsTimer?.cancel()
                controlsTimer = nil
            }
        }
    }

    func setControlMode(menu: Bool, session: String? = nil) {
        queue.async { [self] in
            guard session == controlSession, controlsMenu != menu else { return }
            controlsMenu = menu
            heldButtons.removeAll()
            controlSteer = 0
            if controlsRequested { sendControlsNow() }
        }
    }

    func setHeld(_ button: ArcadeHeldButton, pressed: Bool, session: String? = nil) {
        queue.async { [self] in
            guard controlsRequested, heldControlsSupported, welcomed, session == controlSession else { return }
            if pressed { heldButtons.insert(button) } else { heldButtons.remove(button) }
            sendControlsNow()
        }
    }

    private func sendControlsNow() {
        guard heldControlsSupported, welcomed, controlScopeSupported, let task else { return }
        seq += 1
        let frame = ArcadeOutgoing.controls(steer: controlSteer, held: heldButtons, menu: controlsMenu, seq: seq)
        task.send(.string(frame)) { _ in }
    }

    private func releaseControlsNow() {
        heldButtons.removeAll()
        controlSteer = 0
        controlsMenu = true
        sendControlsNow()
    }

    private func updateControlScope(supported: Bool, session: String?) {
        if supported != controlScopeSupported || session != controlSession {
            heldButtons.removeAll()
            controlSteer = 0
            controlsMenu = true
        }
        controlSession = session
        controlScopeSupported = supported
    }

    private func startControls() {
        controlsTimer?.cancel()
        guard heldControlsSupported, controlsRequested else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(100), leeway: .milliseconds(10))
        let gen = generation
        timer.setEventHandler { [weak self] in
            guard let self, self.generation == gen, self.controlsRequested else { return }
            self.sendControlsNow()
        }
        controlsTimer = timer
        timer.resume()
    }

    /// Sends one input. Safe from any thread; never blocks the caller. `touchUptime` is the touch event's timestamp
    /// (`UITouch.timestamp`, system uptime), which becomes the frame's phone time and the latency log. `confirmed` adds
    /// `"confirmed": true` (`end_run` after the rider confirms).
    func send(_ action: ArcadeAction, touchUptime: TimeInterval, confirmed: Bool = false, session: String? = nil) {
        // When the touch handler ran: everything before this is the OS delivering the touch.
        let handled = ProcessInfo.processInfo.systemUptime
        queue.async { [self] in
            guard let task, welcomed else {
                arcadeLog.debug("input \(action.rawValue, privacy: .public) dropped: not connected")
                return
            }
            seq += 1
            let n = seq
            let queued = ProcessInfo.processInfo.systemUptime
            let at = ArcadeProtocol.nowMs() - Int64(((queued - touchUptime) * 1000).rounded())
            // A queued command must never cross a controller session boundary.
            guard heldControlsSupported, controlScopeSupported, session == controlSession else { return }
            task.send(.string(ArcadeOutgoing.input(action, seq: n, at: at, confirmed: confirmed))) { error in
                let sent = ProcessInfo.processInfo.systemUptime
                if let error {
                    arcadeLog.error("input \(action.rawValue, privacy: .public) #\(n) failed: \(error.localizedDescription, privacy: .public)")
                } else {
                    arcadeLog.debug("input \(action.rawValue, privacy: .public) #\(n): touch event→handler \(String(format: "%.2f", (handled - touchUptime) * 1000), privacy: .public) ms (OS), handler→socket \(String(format: "%.2f", (sent - handled) * 1000), privacy: .public) ms")
                }
            }
        }
    }

    // MARK: - Socket lifecycle (on `queue`)

    private func open() {
        teardown(code: .goingAway)
        guard let target, let url = ArcadeProtocol.socketURL(host: target.host, port: target.port) else { return }
        generation += 1
        welcomed = false
        rejectedHere = false
        var request = URLRequest(url: url)
        request.timeoutInterval = 4
        // Core's server refuses a handshake that doesn't offer the subprotocol.
        request.setValue(ArcadeProtocol.subprotocol, forHTTPHeaderField: "Sec-WebSocket-Protocol")
        let task = session.webSocketTask(with: request)
        task.maximumMessageSize = 1 << 20
        self.task = task
        emit(.connecting(attempt: attempt))
        arcadeLog.info("connecting to \(url.absoluteString, privacy: .public) (attempt \(self.attempt))")
        task.resume()
        receive(on: task, generation: generation)
        // No welcome within 5 s of starting: give up on this socket and retry.
        let gen = generation
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.generation == gen, !self.welcomed else { return }
            self.fail("No answer from the game")
        }
        welcomeTimeout = timeout
        queue.asyncAfter(deadline: .now() + 5, execute: timeout)
    }

    private func teardown(code: URLSessionWebSocketTask.CloseCode) {
        releaseControlsNow()
        controlsTimer?.cancel(); controlsTimer = nil
        heldControlsSupported = false
        peerHeldControlsSupported = false
        controlSession = nil
        controlScopeSupported = false
        pingTimer?.cancel(); pingTimer = nil
        welcomeTimeout?.cancel(); welcomeTimeout = nil
        retryWork?.cancel(); retryWork = nil
        if let task { task.cancel(with: code, reason: nil) }
        task = nil
        welcomed = false
        pingsOut.removeAll()
        generation += 1
    }

    private func receive(on task: URLSessionWebSocketTask, generation gen: Int) {
        task.receive { [weak self] result in
            guard let self else { return }
            // The delegate queue is `queue`, so this already runs there.
            guard gen == self.generation else { return }
            switch result {
            case .success(let message):
                self.lastHeard = ProcessInfo.processInfo.systemUptime
                switch message {
                case .string(let text): self.handle(text)
                case .data(let data): if let text = String(data: data, encoding: .utf8) { self.handle(text) }
                @unknown default: break
                }
                if gen == self.generation, self.task === task { self.receive(on: task, generation: gen) }
            case .failure(let error):
                if !self.rejectedHere { self.fail(Self.describe(error)) }
            }
        }
    }

    private func handle(_ text: String) {
        guard let message = ArcadeMessage.decode(text) else {
            arcadeLog.debug("Ignored malformed controller frame")
            return
        }
        switch message {
        case .welcome(let welcome):
            welcomed = true
            attempt = 0
            welcomeTimeout?.cancel(); welcomeTimeout = nil
            if !welcome.token.isEmpty { credential = .token(welcome.token) }
            peerHeldControlsSupported = welcome.controlsOnly || welcome.capabilities.contains("held_controls")
            heldControlsSupported = welcome.role == .runner && peerHeldControlsSupported
            controlsMenu = true
            heldButtons.removeAll()
            controlSteer = 0
            updateControlScope(supported: welcome.supported, session: welcome.controllerSession)
            arcadeLog.info("welcome: role \(welcome.role.rawValue, privacy: .public), rider \(welcome.rider, privacy: .public), game \(welcome.game, privacy: .public)")
            startPings()
            startControls()
            emit(.welcome(welcome))
        case .pong(let at):
            let now = ProcessInfo.processInfo.systemUptime
            let rtt: Double
            if let sent = pingsOut.removeValue(forKey: at) { rtt = (now - sent) * 1000 } else { rtt = Double(ArcadeProtocol.nowMs() - at) }
            guard rtt >= 0, rtt < 10_000 else { return }
            smoothedRTT = smoothedRTT.map { $0 * 0.6 + rtt * 0.4 } ?? rtt
            emit(.latency(smoothedRTT ?? rtt))
        case .ping(let at):
            // Echo at once: the game times this round trip for its own latency figure.
            task?.send(.string(ArcadeOutgoing.pong(at: at))) { _ in }
        case .role(let role):
            if role == .copilot {
                releaseControlsNow()
                heldControlsSupported = false
                controlsTimer?.cancel(); controlsTimer = nil
            } else if peerHeldControlsSupported {
                heldControlsSupported = true
                startControls()
            }
            arcadeLog.info("role is now \(role.rawValue, privacy: .public)")
            emit(.message(message))
        case .error(let code, let text):
            arcadeLog.error("game error \(code, privacy: .public): \(text, privacy: .public)")
            if code == "menu_required" { releaseControlsNow() }
            if !welcomed, Self.refusals.contains(code), let credential {
                rejectedHere = true
                retry = false
                teardown(code: .normalClosure)
                emit(.rejected(code: code, text: text, credential: credential))
            } else {
                emit(.message(message))
            }
        case .pairing(_, let timeoutMs):
            // The bike is asking for approval: wait for its answer instead of the usual 5 s welcome. It repeats this every
            // couple of seconds with the time left; the wait ends a little after the bike's own deadline.
            guard !welcomed, case .code? = credential else { return }
            let seconds = Double(min(max(timeoutMs, 0), 180_000)) / 1000
            welcomeTimeout?.cancel()
            let gen = generation
            let timeout = DispatchWorkItem { [weak self] in
                guard let self, self.generation == gen, !self.welcomed, let credential = self.credential else { return }
                self.rejectedHere = true
                self.retry = false
                self.teardown(code: .normalClosure)
                self.emit(.rejected(code: "pair_timeout", text: "", credential: credential))
            }
            welcomeTimeout = timeout
            queue.asyncAfter(deadline: .now() + seconds + 5, execute: timeout)
            emit(.awaitingApproval(seconds: seconds))
        case .state(let state):
            updateControlScope(supported: state.supported, session: state.controllerSession)
            if state.phase == .paused && controlsRequested { releaseControlsNow() }
            emit(.message(message))
        default:
            emit(.message(message))
        }
    }

    /// Errors before `welcome` that mean the game turned this phone's code or token down.
    private static let refusals: Set<String> = ["pair_required", "bad_code", "locked", "unknown_token", "bad_version", "bad_token",
                                                "pair_declined", "pair_timeout", "pair_busy"]

    private func startPings() {
        pingTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.2, repeating: 2.0, leeway: .milliseconds(50))
        let gen = generation
        timer.setEventHandler { [weak self] in
            guard let self, gen == self.generation, let task = self.task else { return }
            let now = ProcessInfo.processInfo.systemUptime
            // Nothing heard for 6.5 s (pongs, state frames): the link is dead even if TCP hasn't noticed.
            if now - self.lastHeard > 6.5 {
                self.fail("The bike stopped answering")
                return
            }
            let at = ArcadeProtocol.nowMs()
            self.pingsOut[at] = now
            if self.pingsOut.count > 8, let oldest = self.pingsOut.keys.min() { self.pingsOut.removeValue(forKey: oldest) }
            task.send(.string(ArcadeOutgoing.ping(at: at, rtt: self.smoothedRTT))) { _ in }
        }
        lastHeard = ProcessInfo.processInfo.systemUptime
        pingTimer = timer
        timer.resume()
    }

    private func fail(_ reason: String) {
        teardown(code: .goingAway)
        guard target != nil else { return }
        if retry {
            let delay = min(8, 0.5 * pow(2, Double(min(attempt, 5)))) + Double.random(in: 0...0.25)
            attempt += 1
            arcadeLog.info("link down (\(reason, privacy: .public)); retry in \(String(format: "%.1f", delay), privacy: .public) s")
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.retryWork != nil else { return }
                self.retryWork = nil
                self.open()
            }
            retryWork = work
            queue.asyncAfter(deadline: .now() + delay, execute: work)
            emit(.closed(reason: reason, retryIn: delay))
        } else {
            arcadeLog.info("link down (\(reason, privacy: .public)), not retrying")
            emit(.closed(reason: reason, retryIn: nil))
        }
    }

    private func emit(_ event: Event) {
        guard let handler = onEvent else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { handler(event) } }
    }

    private static func describe(_ error: Error) -> String {
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain {
            switch ns.code {
            case Int(ENOTCONN), Int(ECONNRESET), Int(EPIPE): return "The game closed the link"
            case Int(ECONNREFUSED): return "The game isn’t answering at that address"
            case Int(EHOSTUNREACH), Int(ENETUNREACH), Int(ENETDOWN): return "Can’t reach the bike on this Wi-Fi"
            default: return "Lost the link to the bike"
            }
        }
        switch ns.code {
        case NSURLErrorCannotConnectToHost: return "The game isn’t answering at that address"
        case NSURLErrorTimedOut: return "The bike took too long to answer"
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost: return "Wi-Fi connection lost"
        case NSURLErrorCannotFindHost: return "Couldn’t find that address"
        case NSURLErrorBadServerResponse: return "That address answered, but not as Ride Arcade"
        default: return "Lost the link to the bike"
        }
    }

    // MARK: - URLSessionWebSocketDelegate (on `queue`)

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        guard webSocketTask === task, let credential else { return }
        lastHeard = ProcessInfo.processInfo.systemUptime
        let hello: String
        switch credential {
        case .token(let token): hello = ArcadeOutgoing.hello(device: device, name: name, deviceName: deviceName, owner: owner, token: token, code: nil)
        case .code(let code): hello = ArcadeOutgoing.hello(device: device, name: name, deviceName: deviceName, owner: owner, token: nil, code: code)
        }
        arcadeLog.info("socket open; hello as \(self.owner, privacy: .public)’s phone with \(credential.isToken ? "token" : "code", privacy: .public)")
        webSocketTask.send(.string(hello)) { _ in }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        guard webSocketTask === task else { return }
        let text = reason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        arcadeLog.info("closed by game: \(closeCode.rawValue) \(text, privacy: .public)")
        // 4001 (pairing failed, token unknown) and 4002 (version) before a welcome mean the game turned this phone away;
        // 4004 (path) and 4008 (busy, handshake timeout) are worth another try.
        if !welcomed, [4001, 4002].contains(closeCode.rawValue), let credential {
            rejectedHere = true
            retry = false
            teardown(code: .normalClosure)
            emit(.rejected(code: "closed_\(closeCode.rawValue)", text: text, credential: credential))
            return
        }
        fail(text.isEmpty ? "The game closed the link" : text)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard task === self.task, let error, !rejectedHere else { return }
        fail(Self.describe(error))
    }
}

private extension ArcadeLink.Credential {
    var isToken: Bool { if case .token = self { return true } else { return false } }
}
