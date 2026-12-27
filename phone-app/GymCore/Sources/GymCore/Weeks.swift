import Foundation

/// Seven days of one person, Monday first.
public struct ActiveWeek: Equatable, Sendable {
    public let start: Date
    /// Workouts and rides on each day.
    public let lifts: [Int]
    public let rides: [Int]
    public let pounds: Double
    public let rideMinutes: Int
    public let streakWeeks: Int

    public init(_ person: String, summary: GymSummary?, book: RideBook?, calendar: HouseholdCalendar, now: Date) {
        let week = calendar.week(of: now)
        start = week.start
        let days = Dictionary((summary?.dashboard.days ?? []).map { ($0.date, $0) }, uniquingKeysWith: { first, _ in first })
        let these = (0..<7).map { days[calendar.name(calendar.adding($0, .day, to: week.start))] }
        lifts = these.map { $0?.workouts ?? 0 }
        pounds = summary?.dashboard.summary?.thisWeekVolume ?? these.reduce(0) { $0 + ($1?.volume ?? 0) }
        streakWeeks = summary?.streak.currentWeeks ?? 0
        var counts = Array(repeating: 0, count: 7), ms: Int64 = 0
        for ride in book?.rides ?? [] where ride.rider == person && week.contains(ride.completedAt) && ride.completedAt < week.end {
            counts[calendar.weekday(ride.completedAt)] += 1
            ms += ride.durationMs
        }
        rides = counts
        rideMinutes = Int(ms / 60_000)
    }

    public var activeDays: Int { zip(lifts, rides).filter { $0 + $1 > 0 }.count }
    public var rideCount: Int { rides.reduce(0, +) }
}

/// Things with a date, grouped by month or week for a list. They keep the order they came in.
public struct DatedGroup<Item: Sendable>: Identifiable, Sendable {
    public let start: Date
    public private(set) var items: [Item]
    public var id: Date { start }

    public static func by(_ span: (Date) -> DateInterval, _ items: [Item], date: (Item) -> Date?) -> [DatedGroup] {
        var out: [DatedGroup] = [], current: DateInterval?
        for item in items {
            guard let at = date(item) else { continue }
            if let current, current.start <= at, at < current.end { out[out.count - 1].items.append(item); continue }
            let next = span(at)
            current = next
            out.append(DatedGroup(start: next.start, items: [item]))
        }
        return out
    }
}
