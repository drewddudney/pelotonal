import Foundation

/// This week on the Tonal for one person, as the watch's Lift complications show it (HOMEGYM).
///
/// The iPhone makes it from the server's summary after each Tonal load (`make`) and hands it to the watch over
/// WatchConnectivity; the watch keeps it in the App Group for its complications. Weeks run Monday to Sunday in the
/// phone's time zone, as the server counts them. `at(_:)` carries a stored week into a later one, so a complication on
/// Monday morning shows a fresh week before the phone has loaded again.
public struct LiftWeek: Codable, Equatable, Sendable {
    public var rider: Rider
    /// The week's Monday, "2026-11-23".
    public var weekStart: String
    /// Workouts on each day, Monday first (seven numbers).
    public var days: [Int]
    public var workouts: Int
    /// Weight moved this week, lb.
    public var volume: Double
    public var minutes: Double
    public var lastWeekWorkouts: Int?
    public var lastWeekVolume: Double?
    /// Weeks in a row with a workout, as the Tonal counts them (the current week counts once it has one).
    public var streakWeeks: Int?
    /// The latest workout.
    public var last: Recent?
    /// When the phone made it.
    public var updated: Date

    public struct Recent: Codable, Equatable, Sendable {
        public var name: String
        /// "2026-11-22".
        public var date: String
        public var minutes: Double?
        public var volume: Double?
        public init(name: String, date: String, minutes: Double? = nil, volume: Double? = nil) {
            self.name = name; self.date = date; self.minutes = minutes; self.volume = volume
        }
    }

    public init(rider: Rider, weekStart: String, days: [Int], workouts: Int, volume: Double, minutes: Double,
                lastWeekWorkouts: Int? = nil, lastWeekVolume: Double? = nil, streakWeeks: Int? = nil, last: Recent? = nil,
                updated: Date) {
        self.rider = rider
        self.weekStart = weekStart
        self.days = Self.seven(days)
        self.workouts = max(0, workouts)
        self.volume = max(0, volume.isFinite ? volume : 0)
        self.minutes = max(0, minutes.isFinite ? minutes : 0)
        self.lastWeekWorkouts = lastWeekWorkouts
        self.lastWeekVolume = lastWeekVolume
        self.streakWeeks = streakWeeks
        self.last = last
        self.updated = updated
    }

    // MARK: Making it

    /// Monday-first weeks in `zone` (the phone's own, by default).
    public static func calendar(_ zone: TimeZone = .current) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    /// This week from the server's summary for `rider`, as of `now`.
    public static func make(_ summary: GymSummary, rider: Rider, now: Date = Date(), calendar: Calendar = LiftWeek.calendar()) -> LiftWeek {
        let monday = Self.monday(containing: now, calendar)
        let start = Self.day(monday, calendar)
        let previous = Self.day(calendar.date(byAdding: .day, value: -7, to: monday) ?? monday, calendar)
        let weeks = summary.dashboard.weeks ?? []
        let this = weeks.first { $0.start == start }
        let before = weeks.first { $0.start == previous }
        let current = summary.dashboard.coversWeek(of: now, calendar: calendar)
        // The weekly and daily series are independently optional. Never use an undated total from a different week.
        let byDate = Dictionary((summary.dashboard.days ?? []).map { ($0.date, $0) }, uniquingKeysWith: { a, _ in a })
        func entry(_ offset: Int) -> GymDay? {
            guard let date = calendar.date(byAdding: .day, value: offset, to: monday) else { return nil }
            return byDate[Self.day(date, calendar)]
        }
        let entries = (0..<7).map(entry)
        let days = entries.map { $0?.workouts ?? 0 }
        let prior = before == nil ? (-7..<0).compactMap(entry) : []
        let lastCount = before?.workouts ?? (prior.isEmpty ? nil : prior.reduce(0) { $0 + $1.workouts })
        let lastVolume = before?.volume ?? (current ? summary.dashboard.summary?.lastWeekVolume : nil)
            ?? (prior.isEmpty ? nil : prior.reduce(0) { $0 + $1.volume })
        let volume = this?.volume ?? (current ? summary.dashboard.summary?.thisWeekVolume : nil)
            ?? entries.reduce(0) { $0 + ($1?.volume ?? 0) }
        let latest = summary.dashboard.recent?.first.map { Recent(name: $0.name, date: $0.date, minutes: $0.minutes, volume: $0.volume) }
        return LiftWeek(rider: rider, weekStart: start, days: days,
                        workouts: this?.workouts ?? days.reduce(0, +),
                        volume: volume,
                        minutes: this?.minutes ?? 0,
                        lastWeekWorkouts: lastCount, lastWeekVolume: lastVolume,
                        streakWeeks: current || (lastCount ?? 0) > 0 ? summary.streak.currentWeeks : nil,
                        last: latest, updated: now)
    }

    /// The week as of `date`. In the next week it starts empty, with this week as last week (the streak holds if
    /// this week had a workout); any later, only the last workout is kept.
    public func at(_ date: Date, calendar: Calendar = LiftWeek.calendar()) -> LiftWeek {
        let monday = Self.monday(containing: date, calendar)
        let start = Self.day(monday, calendar)
        guard start != weekStart else { return self }
        guard let stored = Self.date(weekStart, calendar), stored < monday else { return self }
        let next = calendar.date(byAdding: .day, value: 7, to: stored).map { Self.day($0, calendar) }
        if next == start {
            return LiftWeek(rider: rider, weekStart: start, days: [], workouts: 0, volume: 0, minutes: 0,
                            lastWeekWorkouts: workouts, lastWeekVolume: volume,
                            streakWeeks: workouts > 0 ? streakWeeks : nil, last: last, updated: updated)
        }
        return LiftWeek(rider: rider, weekStart: start, days: [], workouts: 0, volume: 0, minutes: 0, last: last, updated: updated)
    }

    /// Today's place in the week (0 is Monday), or nil outside it.
    public func dayIndex(of date: Date, calendar: Calendar = LiftWeek.calendar()) -> Int? {
        guard let monday = Self.date(weekStart, calendar),
              let offset = calendar.dateComponents([.day], from: monday, to: calendar.startOfDay(for: date)).day,
              (0..<7).contains(offset) else { return nil }
        return offset
    }

    /// The days with a workout this week.
    public var liftedDays: Int { days.filter { $0 > 0 }.count }

    /// Older dashboards can supply weight without a count. A bodyweight workout can have the opposite.
    public var hasLifts: Bool { workouts > 0 || volume > 0 }

    // MARK: Words

    /// "1 lift", "3 lifts", "No lifts".
    public static func lifts(_ count: Int) -> String { count == 0 ? "No lifts" : count == 1 ? "1 lift" : "\(count) lifts" }

    /// Pounds for a complication: "9,143", "16.9k", "107k".
    public static func pounds(_ value: Double) -> String {
        let v = max(0, value.isFinite ? value : 0)
        if v < 10_000 { return Int(v.rounded()).formatted(.number.grouping(.automatic)) }
        if v < 100_000 { return String(format: "%.1fk", (v / 100).rounded(.down) / 10) }
        return "\(Int((v / 1000).rounded()))k"
    }

    /// "21-wk streak", or nil under two weeks.
    public var streakText: String? {
        guard let weeks = streakWeeks, weeks >= 2 else { return nil }
        return "\(weeks)-wk streak"
    }

    // MARK: Storage (the watch's App Group)

    public static let storageKey = "lift-week-v1"

    public static func load(from defaults: UserDefaults?) -> LiftWeek? {
        guard let data = defaults?.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(LiftWeek.self, from: data)
    }

    /// Stores it unless an equal or newer week is already there. True when it changed what's stored.
    @discardableResult
    public func save(to defaults: UserDefaults?) -> Bool {
        if let stored = Self.load(from: defaults), stored.updated > updated || stored.sameContent(as: self) { return false }
        guard let data = try? JSONEncoder().encode(self) else { return false }
        defaults?.set(data, forKey: Self.storageKey)
        return true
    }

    /// Equal apart from when it was made: nothing on the watch face would change.
    public func sameContent(as other: LiftWeek) -> Bool {
        var a = self, b = other
        a.updated = .distantPast; b.updated = .distantPast
        return a == b
    }

    // MARK: Dates

    private static func monday(containing date: Date, _ calendar: Calendar) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    static func day(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private static func date(_ text: String, _ calendar: Calendar) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    private static func seven(_ days: [Int]) -> [Int] {
        let clean = days.prefix(7).map { max(0, $0) }
        return clean + Array(repeating: 0, count: 7 - clean.count)
    }
}

extension GymDashboard {
    /// The dashboard's “this week” totals belong to its final week. Older servers may send only undated totals.
    public func coversWeek(of date: Date, calendar: Calendar) -> Bool {
        guard let monday = calendar.dateInterval(of: .weekOfYear, for: date)?.start else { return false }
        let start = LiftWeek.day(monday, calendar)
        if let newest = weeks?.last?.start { return newest == start }
        guard let day = days?.last?.date, let end = calendar.date(byAdding: .day, value: 7, to: monday) else { return true }
        return start <= day && day < LiftWeek.day(end, calendar)
    }
}
