import Foundation

/// Background state connections for either piece of equipment. BLE addresses
/// can rotate soon after a disconnect. Waiting forever for the previous
/// peripheral prevents detection of a subsequent workout.
///
/// - **The search runs until a link is up**, also while a connection is being made. In the background iOS reports an
///   address once per search and wakes the app for it, so a new address always gets through, without any timer.
/// - **The newest address wins:** seeing another one ends the wait for the old one.
/// - **The same address again** after `patience` means the attempt is stuck: it is made anew.
/// - Every time the app wakes (opened, or for anything else in the background) an unlinked phone searches afresh.
///
/// Only decisions here; WorkoutStateLink carries them out.
public struct EquipmentPhoneLink: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        /// Start the search over: iOS then reports addresses it has already reported.
        case search
        case stopSearch
        case connect(UUID)
        case cancel(UUID)
        /// The link is up: read the workout state.
        case readState(UUID)
        /// Search again after this many seconds.
        case searchLater(TimeInterval)
    }
    private enum Stage: Equatable, Sendable {
        case idle
        case connecting(UUID, since: Date)
        case linked(UUID, since: Date)
    }

    /// An attempt older than this is stuck when its address is seen again.
    public static let patience: TimeInterval = 10
    /// A link shorter than this counts as a failed one: the phone is at the edge of the Tonal's reach.
    public static let shortLink: TimeInterval = 10

    private var stage: Stage = .idle
    private var failures = 0

    public init() {}

    public var linked: Bool { if case .linked = stage { return true } else { return false } }

    /// Bluetooth is on (the app started, or Bluetooth came back). `known`: the address of the last link, if iOS still
    /// knows it. `restored`: a peripheral iOS kept for the app while it wasn't running, and whether its link is up.
    public mutating func ready(known: UUID?, restored: (id: UUID, linked: Bool)? = nil, now: Date) -> [Action] {
        if let restored, restored.linked {
            stage = .linked(restored.id, since: now)
            return [.stopSearch, .readState(restored.id)]
        }
        // iOS may still be waiting for a restored address; it counts as stuck from the start.
        if let restored { stage = .connecting(restored.id, since: .distantPast); return [.search] }
        guard let known else { stage = .idle; return [.search] }
        stage = .connecting(known, since: now)
        return [.connect(known), .search]
    }

    /// The app was opened or woke up for something else.
    public func awake() -> [Action] { linked ? [] : [.search] }

    /// The search saw a device with the expected service.
    public mutating func found(_ id: UUID, now: Date) -> [Action] {
        switch stage {
        case .linked:
            return [.stopSearch]
        case .connecting(let old, let since) where old == id:
            guard now.timeIntervalSince(since) >= Self.patience else { return [] }
            stage = .connecting(id, since: now)
            return [.cancel(id), .connect(id)]
        case .connecting(let old, _):
            stage = .connecting(id, since: now)
            return [.cancel(old), .connect(id)]
        case .idle:
            stage = .connecting(id, since: now)
            return [.connect(id)]
        }
    }

    /// A connection came up. One the phone no longer waits for is let go.
    public mutating func connected(_ id: UUID, now: Date) -> [Action] {
        switch stage {
        case .connecting(let wanted, _) where wanted != id: return [.cancel(id)]
        case .linked(let current, _) where current != id: return [.cancel(id)]
        default:
            stage = .linked(id, since: now)
            return [.stopSearch, .readState(id)]
        }
    }

    /// A link or an attempt ended. One that was given up for a newer address changes nothing.
    public mutating func ended(_ id: UUID, now: Date) -> [Action] {
        switch stage {
        case .linked(let current, let since) where current == id:
            failures = now.timeIntervalSince(since) >= Self.shortLink ? 0 : failures + 1
        case .connecting(let current, _) where current == id:
            failures += 1
        default:
            return []
        }
        stage = .idle
        return failures == 0 ? [.search] : [.searchLater(wait)]   // after a real link at once: then something is always pending with iOS
    }

    /// Bluetooth was switched off: nothing is left of the links.
    public mutating func off() { stage = .idle; failures = 0 }

    /// 3 s, and up to 20 s when link after link fails at once, so the phone doesn't crowd the watch's link out.
    private var wait: TimeInterval { failures < 3 ? 3 : failures < 6 ? 10 : 20 }
}
