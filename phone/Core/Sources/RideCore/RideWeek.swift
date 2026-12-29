import Foundation

/// The bike counts elapsed ride time, even when it has no heart readings.
/// Keep the daily marks, weekly goal and Watch complication on the same rule.
public struct RideWeek: Equatable, Sendable {
    public let start: Date
    public private(set) var days = Array(repeating: 0, count: 7)
    public private(set) var durationMs: Int64 = 0
    /// Added up first, then rounded once, half up: what the bike (`RaceMath.savedMinutes`) and the home's server say.
    public var minutes: Int { Self.minutes(for: durationMs) }
    public static func minutes(for elapsedMs: Int64) -> Int { Int((Double(elapsedMs) / 60_000).rounded()) }
    public var rides: Int { days.reduce(0, +) }

    public static func start(containing date: Date, zone: TimeZone = HomeTime.zone) -> Date {
        let calendar = LiftWeek.calendar(zone)
        return calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    /// Home can align calendar days with a remote gym. The bike’s weekly
    /// goals and competition keep the bike’s own boundaries, the home's time zone.
    public init(_ rider: Rider, rides: [HouseholdRide], now: Date, zone: TimeZone = HomeTime.zone) {
        start = Self.start(containing: now, zone: zone)
        let calendar = LiftWeek.calendar(zone)
        var seen = Set<String>()
        for ride in rides where rider == ride.rider && ride.countable(now: now) {
            guard let date = ride.completedAt, date >= start, seen.insert(ride.id).inserted else { continue }
            let day = (calendar.component(.weekday, from: date) + 5) % 7
            days[day] += 1
            durationMs += ride.durationMs
        }
    }
}
