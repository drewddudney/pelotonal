import Foundation

/// A HealthKit launch configuration only identifies a sport. Send a matching
/// short-lived request over WatchConnectivity so a delayed launch cannot start
/// the wrong wearer's workout after a profile or household change.
public struct WatchLaunch: Codable, Equatable, Sendable {
    public enum Sport: String, Codable, Sendable { case cycling, strength }
    public static let contextKey = "homegym.watch.launch.v1"
    public static let queryKey = "homegym.watch.request.v1"
    public static let lifetime: TimeInterval = 30

    public let id: UUID
    public let selection: WatchProfile.Selection
    public let sport: Sport
    public let bikeSession: UInt32?
    public let issued: Date

    private let accessID: UUID?
    private let equipmentSlot: UInt8?

    /// Both a local observation and an iPhone wakeup need the same proof
    /// of ownership if Health authorization delays the actual recording.
    public init?(profile: WatchProfile, sport: Sport, bikeSession: UInt32? = nil, at date: Date) {
        guard profile.automatic, let wearer = profile.owner, let selection = profile.selection else { return nil }
        if sport == .cycling {
            guard wearer.bikeSlot != nil, (bikeSession ?? 0) > 0 else { return nil }
        } else if bikeSession != nil { return nil }
        id = UUID()
        self.selection = selection
        self.sport = sport
        self.bikeSession = bikeSession
        issued = date
        accessID = profile.directory.accessID
        equipmentSlot = sport == .cycling ? wearer.bikeSlot : wearer.tonalSlot
    }

    public func matches(_ profile: WatchProfile, sport: Sport, at date: Date) -> Bool {
        guard profile.automatic, self.sport == sport, let wearer = profile.owner,
              profile.directory.accessID == accessID, profile.selection == selection,
              (-5...Self.lifetime).contains(date.timeIntervalSince(issued)) else { return false }
        switch sport {
        case .cycling: return equipmentSlot != nil && equipmentSlot == wearer.bikeSlot && (bikeSession ?? 0) > 0
        case .strength: return equipmentSlot == wearer.tonalSlot && bikeSession == nil
        }
    }

    /// A fresh phone observation can arrive ahead of either Watch link.
    /// Once the Watch has state, the latest observation must agree.
    public func canBegin(for profile: WatchProfile, bike: BikeRideState?, tonal: TonalLinkState?, at date: Date) -> Bool {
        guard matches(profile, sport: sport, at: date), let owner = profile.owner else { return false }
        switch sport {
        case .cycling:
            guard let bike else { return true }
            return bike.phase == .recording && bike.session == bikeSession && bike.rider == owner
        case .strength:
            return tonal?.lifting(for: owner) ?? true
        }
    }
}

/// One per assignment. Only an actual HealthKit request counts as a try.
/// A lost link is unknown. Only a confirmed close ends a lift.
public struct WatchLaunchGate: Sendable {
    public static let attempts = 3
    public static let retryAfter: TimeInterval = 5
    // Tonal has no session ID. After a minute without a link, an open
    // workout may be a new one. A quiet, connected link is still current.
    private static let liftGap: TimeInterval = 60
    private static let snapshotLifetime: TimeInterval = 12
    /// A lift the phone heard of so short ago is taken as still open when its link is gone, for a first or second try.
    private static let stillLifting: TimeInterval = 20

    private struct Attempts: Sendable {
        private var used = 0
        private var earliest = Date.distantPast
        var availableAt: Date? { used < WatchLaunchGate.attempts ? earliest : nil }
        mutating func record(at date: Date) {
            used += 1
            earliest = date.addingTimeInterval(WatchLaunchGate.retryAfter)
        }
    }

    private let profile: WatchProfile
    private var rideSession: UInt32?
    private var ridePhase: BikeRideState.Phase?
    private var startedRide: UInt32?
    private var rideAttempts = Attempts()

    private var liftLinked = false
    private var liftOpenUntil: Date?
    private var startedLift = false
    private var liftAttempts = Attempts()

    public private(set) var pending: WatchLaunch?
    /// Reconsider at this time without waiting for another packet. The
    /// Tonal only sends state changes, so a retry may be its only wakeup.
    public private(set) var recheckAt: Date?

    public init(profile: WatchProfile) { self.profile = profile }

    public mutating func bike(_ state: BikeRideState?) {
        guard let state, state.rider == profile.owner, profile.owner?.bikeSlot != nil,
              state.inProgress, state.session > 0 else {
            ridePhase = nil
            cancelPending(.cycling)
            return
        }
        if state.session != rideSession {
            cancelPending(.cycling)
            rideSession = state.session
            rideAttempts = Attempts()
        }
        // A pause preserves both the session and its retry budget.
        ridePhase = state.phase
        if ridePhase == .paused { cancelPending(.cycling) }
    }

    /// Return the last instant known open. The Watch uses it to reject a
    /// delayed end notification for a previous lift.
    @discardableResult
    public mutating func tonal(open: Bool?, at date: Date) -> Date? {
        if liftLinked, liftOpenUntil != nil { liftOpenUntil = date }
        guard let open else {
            // Not an end: the Tonal hangs up on the phones as soon as they know, to keep its places for the watches.
            // A start already asked for stands until it is answered or too old.
            liftLinked = false
            return nil
        }
        if !liftLinked { cancelPending(.strength) }
        let previous = liftOpenUntil
        let longDrop = !liftLinked && previous.map { date.timeIntervalSince($0) >= Self.liftGap } == true
        if !open || longDrop {
            cancelPending(.strength)
            liftAttempts = Attempts()
            startedLift = false
        }
        liftLinked = true
        liftOpenUntil = open ? date : nil
        return open ? nil : previous
    }

    /// The phone heard the Tonal call its wearer's Watch to an open workout. It has no link, so it never hears of the end:
    /// calls close together are the same workout. After a minute without one the Watch was there, and is called because
    /// it left or because there's a new workout: ask again. A Watch that records already takes no notice.
    public mutating func called(at date: Date) {
        if liftOpenUntil.map({ date.timeIntervalSince($0) >= Self.liftGap }) ?? true {
            cancelPending(.strength)
            liftAttempts = Attempts()
            startedLift = false
        }
        liftLinked = false
        liftOpenUntil = date
    }

    private mutating func cancelPending(_ sport: WatchLaunch.Sport) {
        if pending?.sport == sport {
            pending = nil
            recheckAt = nil
        }
    }

    public mutating func next(at date: Date, live: WatchSnapshot? = nil) -> WatchLaunch? {
        guard profile.automatic, profile.owner != nil else { return nil }
        recheckAt = nil
        if let pending {
            let expiry = pending.issued.addingTimeInterval(WatchLaunch.lifetime)
            guard date >= expiry else { recheckAt = expiry; return nil }
            self.pending = nil
        }

        let lifting = liftOpenUntil.map { liftLinked || date.timeIntervalSince($0) < Self.stillLifting } ?? false
        if lifting && startedLift { return nil }
        if ridePhase != nil && startedRide == rideSession { return nil }
        let strength = lifting ? liftAttempts.availableAt : nil
        let cycling = ridePhase == .recording ? rideAttempts.availableAt : nil
        let sport: WatchLaunch.Sport
        if let strength, strength <= date { sport = .strength }
        else if let cycling, cycling <= date { sport = .cycling }
        else {
            recheckAt = [strength, cycling].compactMap { $0 }.min()
            return nil
        }

        if let live, WatchOwner.activePhases.contains(live.state),
           (-5..<Self.snapshotLifetime).contains(date.timeIntervalSince(live.timestamp)) {
            // Starting, saving and recovery block an overlapping request.
            // Only a recording for this wearer confirms the current workout.
            let sameMachine = sport == .strength
                ? live.activity == WatchSnapshot.tonalActivity
                : live.activity != WatchSnapshot.tonalActivity && (live.bikeSession == nil || live.bikeSession == rideSession)
            if live.state != "running" && live.state != "paused" {
                recheckAt = live.timestamp.addingTimeInterval(Self.snapshotLifetime)
            } else if live.rider == profile.owner && sameMachine {
                recordSuccess(sport)
            }
            return nil
        }
        guard let request = WatchLaunch(profile: profile, sport: sport,
                                        bikeSession: sport == .cycling ? rideSession : nil, at: date) else { return nil }
        if sport == .strength { liftAttempts.record(at: date) }
        else { rideAttempts.record(at: date) }
        pending = request
        recheckAt = request.issued.addingTimeInterval(WatchLaunch.lifetime)
        return request
    }

    /// A superseded completion cannot consume a newer session's attempts.
    @discardableResult
    public mutating func answered(_ request: WatchLaunch, started: Bool) -> Bool {
        guard request.id == pending?.id else { return false }
        cancelPending(request.sport)
        if started {
            recordSuccess(request.sport)
            return false
        }
        return request.sport == .strength ? liftAttempts.availableAt != nil : rideAttempts.availableAt != nil
    }

    private mutating func recordSuccess(_ sport: WatchLaunch.Sport) {
        switch sport {
        case .cycling: startedRide = rideSession
        case .strength: startedLift = true
        }
    }
}
