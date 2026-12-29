import Foundation

/// The wearer's lifts and rides this week from the watch's Apple Health, for the watch's large complications between
/// workouts (HOMEGYM).
///
/// The watch app reads its own Health workouts (strength and cycling, from the watch, the iPhone's Tonal export or the
/// bike's export) and keeps the result in the App Group; the complications read it there. Weeks run Monday to Sunday in
/// the phone's time zone, like LiftWeek. Only the wearer's own workouts: never anyone else's.
public struct WeekTotals: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case lift, ride }

    /// One Health workout.
    public struct Workout: Equatable, Sendable {
        public var kind: Kind
        public var start: Date
        public var end: Date
        /// Active energy, kilocalories; nil when Health has none for it.
        public var kcal: Double?
        public init(kind: Kind, start: Date, end: Date, kcal: Double?) {
            self.kind = kind; self.start = start; self.end = end; self.kcal = kcal
        }
        var seconds: TimeInterval { max(0, end.timeIntervalSince(start)) }
    }

    public var rider: Rider
    /// The week's Monday, "2026-11-23".
    public var weekStart: String
    public var lifts: Int
    public var rides: Int
    public var liftMinutes: Int
    public var rideMinutes: Int
    /// Active energy over the week's lifts and rides.
    public var kcal: Int
    /// When the watch read Health.
    public var updated: Date

    public init(rider: Rider, weekStart: String, lifts: Int, rides: Int, liftMinutes: Int, rideMinutes: Int, kcal: Int,
                updated: Date) {
        self.rider = rider; self.weekStart = weekStart; self.lifts = lifts; self.rides = rides
        self.liftMinutes = liftMinutes; self.rideMinutes = rideMinutes; self.kcal = kcal; self.updated = updated
    }

    /// This week's totals from Health's workouts. The same workout often reaches Health twice (the watch recorded the
    /// lift and the iPhone also exported it from the Tonal), so workouts of one kind that mostly overlap count once,
    /// with the longer time and the larger calories. Workouts that started before this week's Monday are left out.
    public static func make(_ workouts: [Workout], rider: Rider, now: Date = Date(),
                            calendar: Calendar = LiftWeek.calendar()) -> WeekTotals {
        let monday = Self.monday(containing: now, calendar)
        let next = calendar.date(byAdding: .day, value: 7, to: monday) ?? now
        var kept: [Workout] = []
        for workout in workouts.sorted(by: { $0.start < $1.start })
        where workout.start >= monday && workout.start < next && workout.seconds > 0 {
            if let index = kept.firstIndex(where: { $0.kind == workout.kind && Self.same($0, workout) }) {
                var merged = kept[index]
                if workout.seconds > merged.seconds { merged.start = workout.start; merged.end = workout.end }
                merged.kcal = [merged.kcal, workout.kcal].compactMap { $0 }.max()
                kept[index] = merged
            } else {
                kept.append(workout)
            }
        }
        func minutes(_ kind: Kind) -> Int {
            Int((kept.filter { $0.kind == kind }.reduce(0) { $0 + $1.seconds } / 60).rounded())
        }
        let kcal = kept.compactMap(\.kcal).filter { $0.isFinite && $0 > 0 }.reduce(0, +)
        return WeekTotals(rider: rider, weekStart: Self.day(monday, calendar),
                          lifts: kept.filter { $0.kind == .lift }.count, rides: kept.filter { $0.kind == .ride }.count,
                          liftMinutes: minutes(.lift), rideMinutes: minutes(.ride), kcal: Int(kcal.rounded()), updated: now)
    }

    /// Two records of one workout: they overlap by more than half of the shorter one.
    private static func same(_ a: Workout, _ b: Workout) -> Bool {
        let overlap = min(a.end, b.end).timeIntervalSince(max(a.start, b.start))
        return overlap > 0 && overlap > min(a.seconds, b.seconds) / 2
    }

    /// The totals as of `date`: in a later week, a fresh week with nothing in it yet.
    public func at(_ date: Date, calendar: Calendar = LiftWeek.calendar()) -> WeekTotals {
        let start = Self.day(Self.monday(containing: date, calendar), calendar)
        guard start != weekStart else { return self }
        return WeekTotals(rider: rider, weekStart: start, lifts: 0, rides: 0, liftMinutes: 0, rideMinutes: 0, kcal: 0,
                          updated: updated)
    }

    // MARK: Storage (the watch's App Group)

    public static let storageKey = "week-totals-v1"

    public static func load(from defaults: UserDefaults?) -> WeekTotals? {
        guard let data = defaults?.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(WeekTotals.self, from: data)
    }

    /// Stores it. True when that changed a number the complications show.
    @discardableResult
    public func save(to defaults: UserDefaults?) -> Bool {
        let stored = Self.load(from: defaults)
        guard let data = try? JSONEncoder().encode(self) else { return false }
        defaults?.set(data, forKey: Self.storageKey)
        guard var before = stored else { return true }
        before.updated = updated
        return before != self
    }

    // MARK: Dates

    private static func monday(containing date: Date, _ calendar: Calendar) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    private static func day(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

/// What the large complication shows between workouts: this week's lifts, rides, minutes and calories, the wearer's
/// own. Lifts reach the watch two ways, from Health (WeekTotals) and from the Tonal through the iPhone (LiftWeek), and
/// rides from Health and from the bike's iCloud backup (the household snapshot's ride time); each counts the same
/// workouts, so each sport takes whichever source has more. Calories come from Health only.
public struct WeekSummary: Equatable, Sendable {
    public var lifts: Int
    public var rides: Int
    public var minutes: Int
    /// Nil until the watch has read Health this week.
    public var kcal: Int?

    public init(lifts: Int, rides: Int, minutes: Int, kcal: Int?) {
        self.lifts = lifts; self.rides = rides; self.minutes = minutes; self.kcal = kcal
    }

    /// `lift` and `totals` must already be carried to the moment shown (`at(_:)`); either is ignored when it's someone
    /// else's. `rides` and `rideMinutes` are the wearer's rides this week from the household snapshot.
    public static func make(totals: WeekTotals?, lift: LiftWeek?, rides: Int? = nil, rideMinutes: Int? = nil,
                            rider: Rider) -> WeekSummary {
        let totals = totals?.rider == rider ? totals : nil
        let lift = lift?.rider == rider ? lift : nil
        let liftMinutes = max(totals?.liftMinutes ?? 0, Int((lift?.minutes ?? 0).rounded()))
        let rideMinutes = max(totals?.rideMinutes ?? 0, max(0, rideMinutes ?? 0))
        return WeekSummary(lifts: max(totals?.lifts ?? 0, lift?.workouts ?? 0),
                           rides: max(totals?.rides ?? 0, max(0, rides ?? 0)),
                           minutes: liftMinutes + rideMinutes, kcal: totals.map { $0.kcal })
    }

    /// A figure for a narrow column: "840", "1.2k", "16k".
    public static func figure(_ value: Int) -> String {
        let v = max(0, value)
        if v < 1_000 { return "\(v)" }
        if v < 10_000 { return String(format: "%.1fk", (Double(v) / 100).rounded(.down) / 10) }
        return "\(Int((Double(v) / 1_000).rounded()))k"
    }
}
