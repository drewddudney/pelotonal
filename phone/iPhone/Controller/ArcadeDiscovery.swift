import Foundation
import Network

/// Browses Bonjour for `_ridearcade._tcp` (the game registers it through Android NSD) with `NWBrowser`, and resolves a
/// found service to an IPv4 host and port for the WebSocket. Callbacks arrive on the main queue.
final class ArcadeDiscovery: @unchecked Sendable {
    struct Found: Identifiable, Equatable, Sendable {
        /// The Bonjour service name, which is also its identity here.
        var name: String
        var endpoint: NWEndpoint
        var txt: [String: String]
        var id: String { name }
        /// The bike's stable id (TXT `bike_id`), if the game publishes one.
        var bikeID: String? { txt["bike_id"].flatMap { $0.isEmpty ? nil : $0 } }
    }

    enum Status: Equatable, Sendable {
        case idle, searching
        /// The person turned off Local Network access for the app.
        case denied
        case failed(String)
    }

    var onChange: (@MainActor ([Found], Status) -> Void)?
    private var browser: NWBrowser?
    private var retry: DispatchWorkItem?
    private var found: [Found] = []

    func start() {
        retry?.cancel()
        retry = nil
        guard browser == nil else { return }
        let parameters = NWParameters()
        parameters.includePeerToPeer = false
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: ArcadeProtocol.serviceType, domain: "local."), using: parameters)
        browser.stateUpdateHandler = { [weak self, weak browser] state in
            guard let self, let browser, self.browser === browser else { return }
            switch state {
            case .ready, .setup: self.report(.searching)
            case .waiting(let error), .failed(let error):
                if Self.isPolicyDenied(error) {
                    self.report(.denied)
                } else {
                    arcadeLog.error("bonjour: \(error.localizedDescription, privacy: .public)")
                    self.report(.failed(error.localizedDescription))
                }
                if case .failed = state { self.restartSoon() }
            case .cancelled: break
            @unknown default: break
            }
        }
        browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
            guard let self, let browser, self.browser === browser else { return }
            self.found = results.compactMap { result in
                guard case let .service(name, _, _, _) = result.endpoint else { return nil }
                var txt: [String: String] = [:]
                if case let .bonjour(record) = result.metadata { txt = record.dictionary }
                return Found(name: name, endpoint: result.endpoint, txt: txt)
            }
            .sorted { $0.name < $1.name }
            arcadeLog.info("bonjour: \(self.found.count) game(s): \(self.found.map(\.name).joined(separator: ", "), privacy: .public)")
            self.report(.searching)
        }
        self.browser = browser
        browser.start(queue: .main)
        report(.searching)
    }

    func stop() {
        retry?.cancel()
        retry = nil
        browser?.cancel()
        browser = nil
        found = []
        report(.idle)
    }

    private func restartSoon() {
        browser?.cancel()
        browser = nil
        let work = DispatchWorkItem { [weak self] in self?.start() }
        retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    private func report(_ status: Status) {
        guard let onChange else { return }
        let list = found
        if Thread.isMainThread {
            MainActor.assumeIsolated { onChange(list, status) }
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated { onChange(list, status) } }
        }
    }

    private static func isPolicyDenied(_ error: NWError) -> Bool {
        if case let .dns(code) = error { return code == DNSServiceErrorType(kDNSServiceErr_PolicyDenied) }
        return false
    }

    /// The service's address. Uses TXT `host`/`port` when the game publishes them; otherwise opens (and at once closes)
    /// a TCP connection to the service and reads the address it reached, preferring IPv4 so the URL stays simple.
    static func resolve(_ found: Found, timeout: TimeInterval = 4) async -> ArcadeLink.Target? {
        if let host = found.txt["host"], !host.isEmpty {
            return ArcadeLink.Target(host: host, port: found.txt["port"].flatMap(Int.init) ?? ArcadeProtocol.defaultPort)
        }
        if let target = await resolve(found.endpoint, ipv4: true, timeout: timeout) { return target }
        guard !Task.isCancelled else { return nil }
        return await resolve(found.endpoint, ipv4: false, timeout: timeout)
    }

    private static func resolve(_ endpoint: NWEndpoint, ipv4: Bool, timeout: TimeInterval) async -> ArcadeLink.Target? {
        let parameters = NWParameters.tcp
        if ipv4, let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options { ip.version = .v4 }
        let connection = NWConnection(to: endpoint, using: parameters)
        let once = ResolveOnce()
        return await withCheckedContinuation { continuation in
            once.continuation = continuation
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    var target: ArcadeLink.Target?
                    if case let .hostPort(host, port)? = connection.currentPath?.remoteEndpoint {
                        target = ArcadeLink.Target(host: Self.text(host), port: Int(port.rawValue))
                    }
                    connection.cancel()
                    once.finish(target)
                case .failed, .waiting:
                    connection.cancel()
                    once.finish(nil)
                default: break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                connection.cancel()
                once.finish(nil)
            }
        }
    }

    private static func text(_ host: NWEndpoint.Host) -> String {
        switch host {
        case .ipv4(let address):
            // Drop an interface scope ("%en0"); IPv4 doesn't need it.
            return "\(address)".split(separator: "%").first.map(String.init) ?? "\(address)"
        case .ipv6(let address): return "\(address)"
        case .name(let name, _): return name
        @unknown default: return "\(host)"
        }
    }

    private final class ResolveOnce: @unchecked Sendable {
        private let lock = NSLock()
        var continuation: CheckedContinuation<ArcadeLink.Target?, Never>?
        func finish(_ value: ArcadeLink.Target?) {
            lock.lock()
            let c = continuation
            continuation = nil
            lock.unlock()
            c?.resume(returning: value)
        }
    }
}
