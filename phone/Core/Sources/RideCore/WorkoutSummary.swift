import Foundation

/// A finished workout as the watch saw it: a summary on the watch, and on the phone a notification that leads to more.
///
/// The flow:
/// - The watch makes one when its workout ends and saves (a lift with the Tonal, or a ride on the bike), shows it, and
///   sends it to the iPhone (`messageKey`).
/// - The iPhone turns it into "Lift done" or "Ride done" (`notificationTitle`, `notificationBody`).
/// - A tap on that notification opens the workout's own page: the Tonal's set-by-set breakdown (`matchingLift`) or the
///   bike's ride with its charts (`matchingRide`), with these watch figures on top.
///
/// A ride the bike throws away, or a workout Health never got going, makes no summary.
public struct WorkoutSummary: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case lift, ride }
    /// The watch workout's id (for a ride, also its `RideRecord` id).
    public var id: UUID
    public var kind: Kind
    public var rider: Rider
    public var title: String
    public var started: Date
    public var ended: Date
    /// Seconds of workout (pauses left out), as Health has it.
    public var duration: Double
    public var activeCalories: Double?
    public var averageHeart: Double?
    public var maxHeart: Double?
    /// A ride's average power from the bike samples the watch saved.
    public var averageWatts: Double?
    /// The bike's ride, as the watch link's session number (`BikeSession.hash` of the ride id); nil for a lift or a ride
    /// without a v2 bike.
    public var bikeSession: UInt32?
    public var healthSaved: Bool

    public init(id: UUID, kind: Kind, rider: Rider, title: String, started: Date, ended: Date, duration: Double,
                activeCalories: Double? = nil, averageHeart: Double? = nil, maxHeart: Double? = nil,
                averageWatts: Double? = nil, bikeSession: UInt32? = nil, healthSaved: Bool) {
        self.id = id; self.kind = kind; self.rider = rider; self.title = title; self.started = started; self.ended = ended
        self.duration = duration; self.activeCalories = activeCalories; self.averageHeart = averageHeart
        self.maxHeart = maxHeart; self.averageWatts = averageWatts; self.bikeSession = bikeSession; self.healthSaved = healthSaved
    }

    /// The WatchConnectivity key (a message and a user-info transfer both carry it; the iPhone keeps the first).
    public static let messageKey = "workoutSummary"
    /// The iPhone's notification: identifier prefix and category.
    public static let notificationPrefix = "homegym.finished."
    public static let category = "homegym.finished"
    /// The notification's userInfo key for the summary's id.
    public static let idKey = "workoutSummaryID"
    /// A summary reaching the iPhone later than this after the workout is kept for its page but makes no notification.
    public static let noticeWindow: TimeInterval = 30 * 60
    /// How long the watch keeps the summary up when nobody taps Done.
    public static let watchShowsFor: TimeInterval = 15 * 60
    /// The watch and the Tonal or bike start and stop a little apart: this much slack either side when matching.
    public static let matchSlack: TimeInterval = 5 * 60

    public var notificationID: String { Self.notificationPrefix + id.uuidString }
    /// Whether it should still make a notification at `now`.
    public func noticeDue(now: Date) -> Bool {
        let age = now.timeIntervalSince(ended)
        return age < Self.noticeWindow && age > -Self.matchSlack
    }
    /// Whether the watch still shows it at `now`.
    public func watchShows(now: Date) -> Bool { now.timeIntervalSince(ended) < Self.watchShowsFor }

    /// "Lift done" / "Ride done".
    public var headline: String { kind == .lift ? "Lift done" : "Ride done" }
    /// "Lift done · 42:18".
    public var notificationTitle: String { headline + " · " + Self.clock(duration) }
    /// "312 cal · avg 128 bpm · max 171. Tap for the breakdown." The figures the watch has, then where a tap goes.
    public var notificationBody: String {
        var figures: [String] = []
        if let kcal = activeCalories, kcal >= 1 { figures.append("\(Int(kcal.rounded())) cal") }
        if let watts = averageWatts, watts >= 1 { figures.append("avg \(Int(watts.rounded())) W") }
        if let bpm = averageHeart, bpm >= 1 {
            figures.append("avg \(Int(bpm.rounded())) bpm" + (maxHeart.map { $0 >= 1 ? " · max \(Int($0.rounded()))" : "" } ?? ""))
        }
        let tail = kind == .lift ? "Tap for every set." : "Tap for the ride’s charts."
        return figures.isEmpty ? tail : figures.joined(separator: " · ") + ". " + tail
    }

    /// "42:18", or "1:02:05" past an hour.
    public static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) }
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private var window: DateInterval {
        DateInterval(start: started.addingTimeInterval(-Self.matchSlack), end: max(ended, started).addingTimeInterval(Self.matchSlack))
    }

    /// The Tonal's record of this lift: of the activities that overlap the watch's time (with `matchSlack` either side),
    /// the one that overlaps most. Nil until the server has it.
    public func matchingLift(in activities: [GymActivity]) -> GymActivity? {
        guard kind == .lift else { return nil }
        return activities.compactMap { activity -> (GymActivity, TimeInterval)? in
            guard let start = activity.start else { return nil }
            let end = max(start, activity.end ?? start.addingTimeInterval(activity.durationSec ?? 0))
            guard let shared = window.intersection(with: DateInterval(start: start, end: end)) else { return nil }
            return (activity, shared.duration)
        }.max { $0.1 < $1.1 }?.0
    }

    /// The bike's record of this ride: the one whose id is the watch's session number, else this rider's ride that
    /// overlaps the watch's time most. Nil until the bike has synced it.
    public func matchingRide(in rides: [HouseholdRide]) -> HouseholdRide? {
        guard kind == .ride else { return nil }
        if let session = bikeSession, session != 0, let ride = rides.first(where: { BikeSession.hash($0.id) == session }) {
            return ride
        }
        return rides.filter { $0.rider == rider }.compactMap { ride -> (HouseholdRide, TimeInterval)? in
            guard let interval = ride.interval, let shared = window.intersection(with: interval) else { return nil }
            return (ride, shared.duration)
        }.max { $0.1 < $1.1 }?.0
    }
}

/// The bike's ride id as the watch link's u32 (the bike's `BlePackets.sessionHash`): Java's `String.hashCode` read as
/// unsigned, with 0 kept for "no ride" (an id that hashes to 0 is 1).
public enum BikeSession {
    public static func hash(_ rideID: String) -> UInt32 {
        guard !rideID.isEmpty else { return 0 }
        var h: Int32 = 0
        for unit in rideID.utf16 { h = h &* 31 &+ Int32(unit) }
        let value = UInt32(bitPattern: h)
        return value == 0 ? 1 : value
    }
}
