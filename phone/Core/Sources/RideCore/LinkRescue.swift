import Foundation

/// What the watch does by itself when it wants the Tonal and has had no Bluetooth link for a while.
///
/// A link can drop and stay down with the watch's workout healthy throughout, until Bluetooth is turned off and on.
/// Retrying the ordinary way (the remembered Tonal, then a scan) doesn't bring it back then. The ladder:
///
/// 1. `restartAfter` seconds without a link: drop whatever attempt is under way and search from the start
///    (the Reconnect to Tonal button, pressed for you).
/// 2. `rebuildAfter` seconds: throw away the app's Bluetooth session and make a new one, the nearest an app can get
///    to turning Bluetooth off and on.
/// 3. Still nothing: rebuild again, at first every `firstRepeat` seconds, doubling up to `longestRepeat`, so a Tonal
///    that is simply switched off isn't hammered.
///
/// Fed once a second. A link that is up, or Bluetooth that can't be used (off, not allowed, not wanted), starts over.
public struct LinkRescue: Equatable, Sendable {
    public enum Step: String, Equatable, Sendable {
        case restartSearch = "restart"
        case rebuildBluetooth = "rebuild"
    }

    public static let restartAfter: TimeInterval = 20
    public static let rebuildAfter: TimeInterval = 45
    public static let firstRepeat: TimeInterval = 60
    public static let longestRepeat: TimeInterval = 300

    private var downSince: Date?
    private var lastStep: Date?
    private var taken = 0

    public init() {}

    /// How long the link has been down, for the journal.
    public func down(at now: Date) -> TimeInterval { downSince.map { now.timeIntervalSince($0) } ?? 0 }

    /// - Parameters:
    ///   - linked: the Bluetooth link to the Tonal is up.
    ///   - able: the watch wants the link and Bluetooth is on and allowed.
    public mutating func step(linked: Bool, able: Bool, now: Date) -> Step? {
        guard able, !linked else { self = LinkRescue(); return nil }
        guard let since = downSince else { downSince = now; return nil }
        let down = now.timeIntervalSince(since)
        switch taken {
        case 0:
            guard down >= Self.restartAfter else { return nil }
            taken = 1; lastStep = now
            return .restartSearch
        case 1:
            guard down >= Self.rebuildAfter else { return nil }
            taken = 2; lastStep = now
            return .rebuildBluetooth
        default:
            // 60, 120, 240, then every 300 s.
            let wait = min(Self.longestRepeat, Self.firstRepeat * pow(2, Double(taken - 2)))
            guard let last = lastStep, now.timeIntervalSince(last) >= wait else { return nil }
            taken += 1; lastStep = now
            return .rebuildBluetooth
        }
    }
}

/// One thing that happened to the watch's Bluetooth link to the Tonal.
public struct LinkEvent: Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        /// Scanning for the Tonal's link service.
        case scan
        /// A scan found it (detail: signal strength).
        case found
        /// Asking to connect (detail: remembered or found).
        case connect
        /// The connect attempt ran out of time; back to scanning.
        case timeout
        /// Connected at the radio level; finding the service next.
        case linked
        /// The link is usable: heart rate can be written (detail: seconds since it went down).
        case ready
        /// The Tonal's weight and controls arrived.
        case controls
        /// An established link was lost (detail: CoreBluetooth's reason, how long it was up, last signal strength).
        case drop
        /// A connect attempt failed, or a half-made link went (detail: the reason).
        case fail
        /// The Tonal didn't offer the link service, or its services changed.
        case service
        /// The search was started over (detail: button or auto).
        case restart
        /// The app's Bluetooth session was thrown away and made again (detail: auto).
        case rebuild
        /// Bluetooth's own state changed (detail: on, off, not allowed…).
        case bluetooth
        /// A lift started or ended on the watch, to read the rest against.
        case lift
        /// The watch's screen: on (active), dim (inactive: wrist down, Always On) or off (background). To line drops up
        /// against the wrist.
        case screen
    }
    public var at: Date
    public var kind: Kind
    public var detail: String

    public init(at: Date, kind: Kind, detail: String = "") { self.at = at; self.kind = kind; self.detail = detail }
}

/// The watch's diary of its Bluetooth link to the Tonal: the last `limit` events, kept across launches and sent to
/// the iPhone, which keeps the latest copy in `Documents/tonal-link-journal.txt`. One event a line:
/// `seconds-since-1970 kind detail`.
public struct LinkJournal: Equatable, Sendable {
    public static let limit = 600

    public private(set) var events: [LinkEvent] = []

    public init() {}

    public mutating func add(_ kind: LinkEvent.Kind, _ detail: String = "", at: Date) {
        events.append(LinkEvent(at: at, kind: kind, detail: detail.replacingOccurrences(of: "\n", with: " ")))
        if events.count > Self.limit { events.removeFirst(events.count - Self.limit) }
    }

    public var text: String {
        events.map { event in
            let time = String(format: "%.1f", event.at.timeIntervalSince1970)
            return event.detail.isEmpty ? "\(time) \(event.kind.rawValue)" : "\(time) \(event.kind.rawValue) \(event.detail)"
        }.joined(separator: "\n")
    }

    /// Reads `text` back; lines it can't read are skipped.
    public init(text: String) {
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count >= 2, let time = Double(parts[0]), let kind = LinkEvent.Kind(rawValue: String(parts[1])) else { continue }
            events.append(LinkEvent(at: Date(timeIntervalSince1970: time), kind: kind, detail: parts.count > 2 ? String(parts[2]) : ""))
        }
        if events.count > Self.limit { events.removeFirst(events.count - Self.limit) }
    }

    /// A stretch without a usable link: from a drop (or from `from`, if the link wasn't up then) to the next `ready`.
    public struct Outage: Equatable, Sendable {
        public var from: Date
        /// nil: still down at `to`.
        public var until: Date?
        /// What ended the link (the drop's detail); empty when it was never up.
        public var reason: String
        /// Automatic or button restarts and rebuilds during it.
        public var rescues: Int
        public func length(endingBy end: Date) -> TimeInterval { (until ?? end).timeIntervalSince(from) }
    }

    /// The outages between `from` and `to`, oldest first. The link counts as up at `from` only if the last `ready`
    /// before it had no `drop` after it.
    public func outages(from: Date, to: Date) -> [Outage] {
        var up = false
        for event in events where event.at < from {
            switch event.kind {
            case .ready: up = true
            case .drop, .rebuild: up = false
            default: break
            }
        }
        var out: [Outage] = []
        var open: Outage? = up ? nil : Outage(from: from, until: nil, reason: "", rescues: 0)
        for event in events where event.at >= from && event.at <= to {
            switch event.kind {
            case .drop:
                if open == nil { open = Outage(from: event.at, until: nil, reason: event.detail, rescues: 0) }
            case .restart, .rebuild:
                if open == nil, event.kind == .rebuild { open = Outage(from: event.at, until: nil, reason: "rebuild", rescues: 0) }
                open?.rescues += 1
            case .ready:
                if var done = open { done.until = event.at; out.append(done); open = nil }
            default:
                break
            }
        }
        if let open { out.append(open) }
        return out
    }
}

/// One Tonal may advertise the link under several Bluetooth identities. A fast but
/// unresponsive advertiser must not win every scan. Keep failures across a central
/// rebuild, but never try an identity unless it was seen in the current scan.
public struct TonalSearch: Sendable {
    public static let alternativeWait: TimeInterval = 1.5
    private var failed: [UUID] = []
    public init() {}

    /// Short connections can still be part of the same outage. In particular,
    /// hearing two failing addresses in turn must not hide a third one.
    public mutating func missed(_ id: UUID, connectedFor seconds: TimeInterval = 0) {
        if seconds >= 10 { failed.removeAll() }
        failed.removeAll { $0 == id }
        failed.append(id)
        if failed.count > 3 { failed.removeFirst() }
    }

    /// Zero means try immediately. Among previously tried radios prefer the least recent.
    public func priority(_ id: UUID) -> Int {
        failed.firstIndex(of: id).map { $0 + 1 } ?? 0
    }

    /// Keep the fast first try. When only a previously failed address is visible,
    /// give the controller longer to establish the connection, even with both partners nearby.
    public func connectWait(_ id: UUID) -> TimeInterval {
        failed.contains(id) ? 10 : 4
    }
}
