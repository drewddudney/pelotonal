import Foundation

/// Weekly two-person challenges mirror the bike's ChallengeRules.java
/// and share its fixtures. Keep inputs in the directory's stable order
/// and use member IDs internally, even when two people share a name.
/// Times are milliseconds, distances are hundredths of a mile and ratios
/// use thousandths. Keep the bike's integer division when scoring.
public enum Challenges {
    public static let coop = "coop", h2h = "h2h", wild = "wild"
    /// The Event record kind for challenge notifications (new week, lead change, co-op done, head-to-head result).
    public static let eventKind = "challenge"
    /// A day counts toward days and streaks with at least this much saved riding that day.
    public static let dayMs: Int64 = 10 * 60000
    /// Baselines look back this many weeks.
    public static let baseWeeks: Int64 = 4

    // MARK: - Inputs

    /// A saved ride as the challenges see it. zoneMs: ms in heart-rate zones 1–5, or nil when no heart rate was heard.
    /// Every mode counts the same (an old ride saved with mode "game" is an ordinary ride here).
    public struct Ride: Equatable, Sendable {
        public let id, rider, mode: String
        public let durationMs, measuredMs, completedAtMs: Int64
        public let distanceMeters: Double
        public let zoneMs: [Int64]?
        public let qa: Bool
        public init(id: String?, rider: String?, mode: String?, durationMs: Int64, measuredMs: Int64, distanceMeters: Double,
                    completedAtMs: Int64, zoneMs: [Int64]?, qa: Bool) {
            self.id = id ?? ""; self.rider = rider ?? ""; self.mode = mode ?? ""; self.durationMs = durationMs; self.measuredMs = measuredMs
            self.distanceMeters = distanceMeters; self.completedAtMs = completedAtMs; self.zoneMs = zoneMs; self.qa = qa
        }
    }

    // MARK: - Days (a LocalDate is its epoch day: days since 1970-01-01)

    /// Epoch day of a civil date (proleptic Gregorian).
    public static func civilDay(_ y: Int, _ m: Int, _ d: Int) -> Int {
        let yy = m <= 2 ? y - 1 : y
        let era = (yy >= 0 ? yy : yy - 399) / 400
        let yoe = yy - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe - 719468
    }
    /// The civil date (year, month, day) of an epoch day.
    public static func civil(_ day: Int) -> (year: Int, month: Int, day: Int) {
        let z = day + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp + (mp < 10 ? 3 : -9)
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, d)
    }
    /// "2026-03-02" as an epoch day, and back.
    static func civilDay(_ text: String) -> Int? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (2000...9999).contains(parts[0]), (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        let day = civilDay(parts[0], parts[1], parts[2])
        return civil(day) == (parts[0], parts[1], parts[2]) ? day : nil
    }
    static func text(_ day: Int) -> String { let c = civil(day); return String(format: "%04d-%02d-%02d", c.year, c.month, c.day) }
    /// Midnight at home at the start of this day, epoch ms.
    public static func startMs(_ day: Int) -> Int64 {
        let c = civil(day)
        let date = HomeTime.calendar.date(from: DateComponents(year: c.year, month: c.month, day: c.day))!
        return Int64((date.timeIntervalSince1970 * 1000).rounded())
    }
    /// The date at home at this moment.
    public static func day(_ atMs: Int64) -> Int {
        let offset = Int64(HomeTime.zone.secondsFromGMT(for: Date(timeIntervalSince1970: Double(atMs) / 1000))) * 1000
        let local = atMs + offset
        return Int(local >= 0 ? local / 86_400_000 : (local - 86_399_999) / 86_400_000)
    }
    /// Monday = 1 … Sunday = 7.
    static func weekday(_ day: Int) -> Int { (((day + 3) % 7) + 7) % 7 + 1 }
    /// The Monday of the week containing this moment.
    public static func mondayOf(_ atMs: Int64) -> Int { let d = day(atMs); return d - (weekday(d) - 1) }
    /// "2026-W42": the ISO week of that Monday.
    public static func weekId(_ monday: Int) -> String {
        let thursday = monday - (weekday(monday) - 1) + 3
        let year = civil(thursday).year
        let week = (thursday - civilDay(year, 1, 1)) / 7 + 1
        return String(format: "%d-W%02d", year, week)
    }
    static func ms(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }

    /// A calendar month at home ("2026-03").
    public struct YearMonth: Hashable, Comparable, Sendable, CustomStringConvertible {
        public let year: Int
        public let month: Int
        public init(year: Int, month: Int) { self.year = year; self.month = month }
        public init?(_ text: String) {
            let parts = text.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 2, (1...12).contains(parts[1]) else { return nil }
            self.init(year: parts[0], month: parts[1])
        }
        /// The month containing this moment.
        public init(containing date: Date) {
            let c = Challenges.civil(Challenges.day(Challenges.ms(date)))
            self.init(year: c.year, month: c.month)
        }
        public func plusMonths(_ n: Int) -> YearMonth {
            let i = year * 12 + (month - 1) + n
            return YearMonth(year: Int((Double(i) / 12).rounded(.down)), month: ((i % 12) + 12) % 12 + 1)
        }
        /// Midnight at home at its beginning.
        public var start: Date { Challenges.date(Challenges.startMs(firstDay)) }
        public var firstDay: Int { Challenges.civilDay(year, month, 1) }
        public var description: String { String(format: "%04d-%02d", year, month) }
        public static func < (a: YearMonth, b: YearMonth) -> Bool { (a.year, a.month) < (b.year, b.month) }
    }

    // MARK: - Weeks

    public struct Week: Sendable {
        public let id: String
        /// The Monday's epoch day.
        public let monday: Int
        public let startMs, endMs: Int64
        public internal(set) var challenges: [Challenge] = []
        public init(monday: Int) {
            self.monday = monday; id = Challenges.weekId(monday)
            startMs = Challenges.startMs(monday); endMs = Challenges.startMs(monday + 7)
        }
        public func slot(_ slot: String) -> Challenge? { challenges.first { $0.slot == slot } }
    }

    // MARK: - Seeded choice (FNV-1a 64 → SplitMix64; mirrors ChallengeRules.java)

    public static func seed(_ weekId: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in ("ride-together/challenges/" + weekId).utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return h
    }
    public struct Rng {
        private var state: UInt64
        public init(_ seed: UInt64) { state = seed }
        public mutating func next() -> UInt64 {
            state = state &+ 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        public mutating func pick(_ n: Int) -> Int { Int(next() % UInt64(n)) }
    }

    // MARK: - Baselines (the four weeks before, per rider)

    /// One rider's usual week, from the four weeks before this one (fewer if they started riding more recently).
    public struct Baseline: Sendable {
        public var history = false
        public var weeks: Int64 = 0, minutes: Int64 = 0, dayTenths: Int64 = 0, hundredths: Int64 = 0, zoneMinutes: Int64 = 0
        public var rideMs: Int64 = 0, heartRides: Int64 = 0
    }
    /// Fallbacks for a rider with no saved rides yet, and floors so a quiet month never makes a challenge trivial.
    static let defaultMinutes: Int64 = 60, defaultDayTenths: Int64 = 20, defaultHundredths: Int64 = 1000, defaultZoneMinutes: Int64 = 15
    static let defaultRideMs: Int64 = 30 * 60000
    static let floorMinutes: Int64 = 30, floorDayTenths: Int64 = 10, floorHundredths: Int64 = 500, floorZoneMinutes: Int64 = 10
    static let floorRideMs: Int64 = 15 * 60000

    public static func baseline(_ clean: [Ride], rider: String, monday: Int) -> Baseline {
        let start = startMs(monday)
        let from = startMs(monday - 7 * Int(baseWeeks))
        let prior = clean.lazy.filter { $0.rider == rider && $0.completedAtMs < start }
        let recent = prior.filter { $0.completedAtMs >= from }.sorted { $0.completedAtMs < $1.completedAtMs }
        return baseline(recent[...], rider: rider, monday: monday, first: prior.map(\.completedAtMs).min())
    }

    private static func baseline(_ recent: ArraySlice<Ride>, rider: String, monday: Int, first: Int64?) -> Baseline {
        var b = Baseline()
        guard let first, day(first) < monday else {
            b.minutes = defaultMinutes
            b.dayTenths = defaultDayTenths
            b.hundredths = defaultHundredths
            b.zoneMinutes = defaultZoneMinutes
            b.rideMs = defaultRideMs
            return b
        }

        var usual = Tally()
        for ride in recent where ride.rider == rider { usual.add(ride) }
        b.history = true
        let sinceFirst = Int64((monday - mondayOf(first)) / 7)
        b.weeks = max(1, min(baseWeeks, sinceFirst))
        b.minutes = max(floorMinutes, usual.ms / (60000 * b.weeks))
        b.dayTenths = max(floorDayTenths, usual.days * 10 / b.weeks)
        b.hundredths = max(floorHundredths, usual.hundredths / b.weeks)
        b.zoneMinutes = max(floorZoneMinutes, usual.zone / (60000 * b.weeks))
        b.rideMs = max(floorRideMs, usual.count == 0 ? 0 : usual.ms / usual.count)
        b.heartRides = usual.heartRides
        return b
    }

    // MARK: - The three challenges

    public struct Challenge: Identifiable, Sendable {
        /// id: "2026-W42/coop". slot: coop, h2h or wild. kind: coop (together) or h2h (head-to-head).
        public let id, slot, type, kind, title, detail: String
        /// coop kinds: the combined target (minutes, hundredths of a mile, zone minutes) or 0 when per rider.
        public let target: Int64
        /// Per-rider targets (days, streak days).
        public internal(set) var targets: [String: Int64] = [:]
        /// The h2h baseline each rider is measured against (ms for minutes/longest, hundredths for miles).
        public internal(set) var baselines: [String: Int64] = [:]
        init(week: String, slot: String, type: String, kind: String, title: String, detail: String, target: Int64) {
            id = week + "/" + slot; self.slot = slot; self.type = type; self.kind = kind; self.title = title; self.detail = detail
            self.target = target
        }
    }
    public static let coopTypes = ["coop-minutes", "coop-days", "coop-miles"]
    public static let h2hTypes = ["h2h-minutes", "h2h-longest", "h2h-miles", "h2h-days"]

    /// The week's three challenges: one co-op, one head-to-head, one wildcard. Empty where the race has none.
    /// types: nil for the seeded choice; otherwise the three types to use (tests and the shared fixtures).
    public static func generate(monday: Int, rides: [Ride], riders: [String], includeSamples: Bool, race: RaceRules, types: [String]? = nil) -> Week {
        let week = Week(monday: monday)
        let history = History(rides, riders: riders, now: week.startMs, includeSamples: includeSamples, race: race)
        return history.generate(week, types: types)
    }

    private static func challenges(_ week: Week, riders: [String], base: [String: Baseline], types: [String]?) -> Week {
        var w = week
        let types = types ?? pick(weekId: w.id, base: riders.map { base[$0]! })
        w.challenges.append(make(week: w.id, slot: coop, type: types[0], base: base, riders: riders))
        w.challenges.append(make(week: w.id, slot: h2h, type: types[1], base: base, riders: riders))
        w.challenges.append(make(week: w.id, slot: wild, type: types[2], base: base, riders: riders))
        return w
    }
    /// The seeded choice: a co-op type, a head-to-head type, then a wildcard among those these two can do.
    public static func pick(weekId: String, base: [Baseline]) -> [String] {
        var rng = Rng(seed(weekId))
        let coopType = coopTypes[rng.pick(coopTypes.count)], h2hType = h2hTypes[rng.pick(h2hTypes.count)]
        // The zone wildcard needs what it measures: heart rate from both riders in the last four weeks.
        var hearts = true
        for b in base { hearts = hearts && b.heartRides > 0 }
        var wildTypes: [String] = []
        if hearts { wildTypes.append("wild-zone") }
        wildTypes.append("wild-streak")
        return [coopType, h2hType, wildTypes[rng.pick(wildTypes.count)]]
    }
    private static func make(week: String, slot: String, type: String, base: [String: Baseline], riders: [String]) -> Challenge {
        var sumMinutes: Int64 = 0, sumHundredths: Int64 = 0, sumZone: Int64 = 0, minDays = Int64.max
        for r in riders {
            let b = base[r]!
            sumMinutes += b.minutes; sumHundredths += b.hundredths; sumZone += b.zoneMinutes; minDays = min(minDays, (b.dayTenths + 5) / 10)
        }
        var c: Challenge
        var d = ""
        switch type {
        case "coop-minutes":
            let n = clamp(round5(sumMinutes * 11 / 10), 60, 900)
            c = Challenge(week: week, slot: slot, type: type, kind: coop, title: "Ride \(n) minutes together",
                          detail: "Combined, any kind of ride · your usual is about \(sumMinutes) min a week", target: n)
        case "coop-miles":
            let n = clamp((sumHundredths * 11 / 10 + 50) / 100 * 100, 1000, 20000)
            c = Challenge(week: week, slot: slot, type: type, kind: coop, title: "Ride \(n / 100) miles together",
                          detail: "Combined measured miles · your usual is about \(miles(sumHundredths)) mi a week", target: n)
        case "coop-days":
            for r in riders {
                let t = clamp((base[r]!.dayTenths + 5) / 10 + 1, 2, 5)
                d += (d.isEmpty ? "" : " · ") + r + " \(t) days"
            }
            c = Challenge(week: week, slot: slot, type: type, kind: coop, title: "Both hit your ride days",
                          detail: d + " · a day counts with 10+ minutes", target: 0)
            for r in riders { c.targets[r] = clamp((base[r]!.dayTenths + 5) / 10 + 1, 2, 5) }
        case "h2h-minutes":
            for r in riders { d += (d.isEmpty ? "Your usual week: " : " · ") + r + " \(base[r]!.minutes) min" }
            c = Challenge(week: week, slot: slot, type: type, kind: h2h, title: "Most minutes, vs your usual", detail: d, target: 0)
            for r in riders { c.baselines[r] = base[r]!.minutes * 60000 }
        case "h2h-longest":
            for r in riders { d += (d.isEmpty ? "Your usual ride: " : " · ") + r + " \(base[r]!.rideMs / 60000) min" }
            c = Challenge(week: week, slot: slot, type: type, kind: h2h, title: "Longest single ride, vs your usual", detail: d, target: 0)
            for r in riders { c.baselines[r] = base[r]!.rideMs }
        case "h2h-miles":
            for r in riders { d += (d.isEmpty ? "Your usual week: " : " · ") + r + " " + miles(base[r]!.hundredths) + " mi" }
            c = Challenge(week: week, slot: slot, type: type, kind: h2h, title: "Most miles, vs your usual", detail: d, target: 0)
            for r in riders { c.baselines[r] = base[r]!.hundredths }
        case "h2h-days":
            c = Challenge(week: week, slot: slot, type: type, kind: h2h, title: "Most ride days",
                          detail: "A day counts with 10+ minutes · a tie is a tie", target: 0)
        case "wild-zone":
            let n = clamp(round5(sumZone * 11 / 10), 20, 300)
            c = Challenge(week: week, slot: slot, type: type, kind: coop, title: "Hold Zone 3+ for \(n) minutes together",
                          detail: "Heart rate in zones 3 to 5 · your usual is about \(sumZone) min a week", target: n)
        case "wild-streak":
            let n = clamp(minDays, 2, 4)
            c = Challenge(week: week, slot: slot, type: type, kind: coop, title: "Both ride \(n) days in a row",
                          detail: "A day counts with 10+ minutes", target: 0)
            for r in riders { c.targets[r] = n }
        default:
            // Java: throw new IllegalArgumentException("Unknown challenge type: "+type).
            preconditionFailure("Unknown challenge type: " + type)
        }
        return c
    }
    static func clamp(_ v: Int64, _ lo: Int64, _ hi: Int64) -> Int64 { max(lo, min(hi, v)) }
    static func round5(_ v: Int64) -> Int64 { (max(0, v) + 2) / 5 * 5 }

    // MARK: - Progress

    public struct Progress: Identifiable, Sendable {
        public let challenge: Challenge
        public var id: String { challenge.id }
        /// Per rider, in the challenge's unit: ms (minutes, longest, zone), hundredths of a mile, days, streak.
        public internal(set) var values: [String: Int64] = [:]
        /// h2h: each rider's score in permille of their own usual (days: the raw count × 1000).
        public internal(set) var relative: [String: Int64] = [:]
        /// coop with a combined target: the two riders' total in the target's unit.
        public internal(set) var combined: Int64 = 0
        /// open, done, missed (coop); open, won, tied, none (h2h).
        public internal(set) var status = "open"
        /// h2h: who's ahead now ("" when tied or nobody has scored); the winner once the week is over.
        public internal(set) var leader = "", winner = ""
        /// coop: when the ride that completed it finished (0 if not done).
        public internal(set) var doneAt: Int64 = 0
        /// Home's row: "75 of 150 min", "Alex 120% · Sam 150%".
        public internal(set) var line = ""
        /// "Done", "Sam leads", "Tied", "Alex won", "Missed", "Not started".
        public internal(set) var state = ""
        /// coop: 0–100, how full the row's bar is. h2h: the first rider's share of the scores, 0–100 (50 when nobody scored).
        public internal(set) var percent = 0
        init(_ c: Challenge) { challenge = c }
        public var finished: Bool { status != "open" }
    }

    /// Rides that count: this home's riders, valid, saved by `now`, not QA-simulated (QA samples only when allowed), one per id.
    public static func clean(_ rides: [Ride], riders: [String], now: Int64, includeSamples: Bool) -> [Ride] {
        History(rides, riders: riders, now: now, includeSamples: includeSamples, race: .off).ordered
    }

    /// One scoring request. A month or an archive shares one ordered history across all its weeks.
    struct History {
        private let source: [Ride]
        let riders: [String]
        let now: Int64
        private let includeSamples: Bool
        private let race: RaceRules
        let ordered: [Ride]
        private let first: [String: Int64]
        private let duplicates: Bool

        init(_ source: [Ride], riders: [String], now: Int64, includeSamples: Bool, race: RaceRules) {
            self.source = source
            self.riders = riders
            self.now = now
            self.includeSamples = includeSamples
            self.race = race

            var seen = Set<String>()
            var ordered: [Ride] = []
            var duplicates = false
            seen.reserveCapacity(source.count)
            ordered.reserveCapacity(source.count)
            for ride in source {
                guard !ride.id.isEmpty, riders.contains(ride.rider), (1000...86_400_000).contains(ride.durationMs),
                      ride.completedAtMs > 0, ride.completedAtMs <= now, !ride.qa || includeSamples else { continue }
                if seen.insert(ride.id).inserted { ordered.append(ride) }
                else { duplicates = true }
            }
            ordered.sort { a, b in
                a.completedAtMs == b.completedAtMs ? javaLess(a.id, b.id) : a.completedAtMs < b.completedAtMs
            }
            self.ordered = ordered
            self.duplicates = duplicates
            var first: [String: Int64] = [:]
            for ride in ordered where first[ride.rider] == nil {
                first[ride.rider] = ride.completedAtMs
                if first.count == riders.count { break }
            }
            self.first = first
        }

        /// The first Monday that can have challenges: where the race says they began, or the week of the first ride. The week
        /// under way has them before anybody rode.
        var firstWeek: Int { race.challengesFrom ?? min(ordered.first.map { mondayOf($0.completedAtMs) } ?? .max, mondayOf(now)) }
        func hasChallenges(_ monday: Int) -> Bool { race.hasChallenges(monday) && monday >= firstWeek }

        private func lowerBound(_ time: Int64) -> Int {
            var low = 0, high = ordered.count
            while low < high {
                let mid = (low + high) / 2
                if ordered[mid].completedAtMs < time { low = mid + 1 }
                else { high = mid }
            }
            return low
        }

        func rides(in week: Week) -> ArraySlice<Ride> {
            ordered[lowerBound(week.startMs)..<lowerBound(week.endMs)]
        }

        func generate(_ week: Week, types: [String]?) -> Week {
            guard riders.count == 2, hasChallenges(week.monday) else { return week }
            // The first eligible copy of an ID wins. At Monday's cutoff a newer copy may not exist yet.
            let prior = (duplicates && now != week.startMs) || now < week.startMs
                ? History(source, riders: riders, now: week.startMs, includeSamples: includeSamples, race: race) : self
            let from = startMs(week.monday - 7 * Int(baseWeeks))
            let recent = prior.ordered[prior.lowerBound(from)..<prior.lowerBound(week.startMs)]
            var base: [String: Baseline] = [:]
            for rider in riders {
                base[rider] = baseline(recent, rider: rider, monday: week.monday, first: prior.first[rider])
            }
            return challenges(week, riders: riders, base: base, types: types)
        }

        func result(monday: Int, types: [String]? = nil) -> Result {
            let week = generate(Week(monday: monday), types: types)
            let scores = progress(week, rides: rides(in: week), riders: riders, now: now)
            return Result(week: week, progress: scores, rewards: rewards(week, progress: scores, riders: riders))
        }
    }

    /// Java's String.compareTo: UTF-16 code units.
    static func javaLess(_ a: String, _ b: String) -> Bool { a.utf16.lexicographicallyPrecedes(b.utf16) }
    /// The same rule as HouseholdRide.hasMeasuredDistance (the bike's Leaderboard.measuredDistance).
    static func measuredDistance(_ r: Ride) -> Bool {
        r.distanceMeters.isFinite && r.distanceMeters >= 0 && r.measuredMs > 0 && Double(r.measuredMs) <= Double(r.durationMs) + 2000
            && r.distanceMeters <= Distance.maximumMeters(measuredMs: Double(r.measuredMs)) + 1
    }
    /// Ms in zones 3–5, or -1 when the ride has no usable zone record.
    static func zone3(_ r: Ride) -> Int64 {
        guard let z = ZoneScore.validated(r.zoneMs, durationMs: r.durationMs) else { return -1 }
        return z[2] + z[3] + z[4]
    }

    /// Rides arrive in time order. Only crossing ten minutes can add a day or extend a streak.
    private struct Tally {
        var ms: Int64 = 0, longest: Int64 = 0, zone: Int64 = 0, days: Int64 = 0, streak: Int64 = 0
        var count: Int64 = 0, heartRides: Int64 = 0
        var meters = 0.0
        private var currentDay: Int?
        private var lastQualified: Int?
        private var todayMs: Int64 = 0
        private var run: Int64 = 0
        var hundredths: Int64 { Distance.score(meters) }

        mutating func add(_ ride: Ride) {
            count += 1
            ms += ride.durationMs
            longest = max(longest, ride.durationMs)
            if measuredDistance(ride) { meters += ride.distanceMeters }
            let hard = zone3(ride)
            if hard >= 0 {
                heartRides += 1
                zone += hard
            }

            let date = day(ride.completedAtMs)
            if date != currentDay {
                currentDay = date
                todayMs = 0
            }
            guard todayMs < dayMs else { return }
            todayMs += ride.durationMs
            guard todayMs >= dayMs else { return }
            days += 1
            run = lastQualified == date - 1 ? run + 1 : 1
            lastQualified = date
            streak = max(streak, run)
        }
    }

    /// Each challenge's progress from the week's saved rides up to `now`.
    public static func progress(_ week: Week, rides: [Ride], riders: [String], now: Int64, includeSamples: Bool) -> [Progress] {
        let history = History(rides, riders: riders, now: now, includeSamples: includeSamples, race: .off)
        return progress(week, rides: history.rides(in: week), riders: riders, now: now)
    }

    private static func progress(_ week: Week, rides: ArraySlice<Ride>, riders: [String], now: Int64) -> [Progress] {
        var scores = week.challenges.map(Progress.init)
        var totals: [String: Tally] = [:]
        for ride in rides {
            totals[ride.rider, default: Tally()].add(ride)
            for i in scores.indices where scores[i].challenge.kind == coop && scores[i].doneAt == 0 {
                evaluate(&scores[i], totals, riders: riders)
                if scores[i].status == "done" { scores[i].doneAt = ride.completedAtMs }
            }
        }
        for i in scores.indices {
            evaluate(&scores[i], totals, riders: riders)
            if now >= week.endMs { finish(&scores[i]) }
            describe(&scores[i], riders: riders)
        }
        return scores
    }

    private static func finish(_ score: inout Progress) {
        if score.challenge.kind == coop {
            if !score.finished { score.status = "missed" }
        } else if !score.leader.isEmpty {
            score.status = "won"
            score.winner = score.leader
        } else {
            score.status = score.relative.values.contains { $0 > 0 } ? "tied" : "none"
        }
    }

    private static func evaluate(_ score: inout Progress, _ totals: [String: Tally], riders: [String]) {
        let challenge = score.challenge
        for rider in riders {
            let tally = totals[rider, default: Tally()]
            score.values[rider] = switch challenge.type {
            case "coop-minutes", "h2h-minutes": tally.ms
            case "coop-miles", "h2h-miles": tally.hundredths
            case "coop-days", "h2h-days": tally.days
            case "h2h-longest": tally.longest
            case "wild-zone": tally.zone
            default: tally.streak
            }
        }
        if challenge.kind == coop {
            if metTarget(&score, riders: riders) { score.status = "done" }
            return
        }

        var best: Int64 = 0
        score.leader = ""
        for rider in riders {
            let base = max(1, challenge.baselines[rider] ?? 1)
            let relative = score.values[rider]! * 1000 / base
            score.relative[rider] = relative
            if relative > best {
                best = relative
                score.leader = rider
            } else if relative == best {
                score.leader = ""
            }
        }
    }

    private static func metTarget(_ score: inout Progress, riders: [String]) -> Bool {
        let challenge = score.challenge
        if challenge.target == 0 {
            return riders.allSatisfy { score.values[$0]! >= challenge.targets[$0]! }
        }
        let sum = riders.reduce(Int64(0)) { $0 + score.values[$1]! }
        let minutes = challenge.type == "coop-minutes" || challenge.type == "wild-zone"
        score.combined = minutes ? sum / 60000 : sum
        return score.combined >= challenge.target
    }

    /// Home's line, state word and bar.
    private static func describe(_ p: inout Progress, riders: [String]) {
        let c = p.challenge
        var b = ""
        if c.kind == coop {
            if c.target > 0 {
                if c.type == "coop-miles" { b += miles(p.combined) + " of \(c.target / 100) mi" }
                else { b += "\(p.combined) of \(c.target) min" }
                p.percent = Int(min(100, p.combined * 100 / max(1, c.target)))
            } else {
                var have: Int64 = 0, need: Int64 = 0
                for r in riders {
                    let v = p.values[r]!, t = c.targets[r]!
                    have += min(v, t); need += t
                    b += (b.isEmpty ? "" : " · ") + r + " \(min(v, t))/\(t)"
                }
                p.percent = Int(min(100, have * 100 / max(1, need)))
            }
            p.state = p.status == "done" ? "Done" : p.status == "missed" ? "Missed" : "Together"
            if p.status == "done" { p.percent = 100 }
        } else {
            let relative = !c.baselines.isEmpty
            var sum: Int64 = 0
            for r in riders {
                let rel = p.relative[r]!
                sum += rel
                b += (b.isEmpty ? "" : " · ") + r + " "
                if relative { b += "\(rel / 10)%" } else { b += "\(p.values[r]!)" }
            }
            // A tug-of-war bar: the first rider's share of the scores (50 when nobody has scored).
            p.percent = sum == 0 ? 50 : Int(p.relative[riders[0]]! * 100 / sum)
            switch p.status {
            case "won": p.state = p.winner + " won"
            case "tied": p.state = "Tied"
            case "none": p.state = "No contest"
            default:
                let any = p.relative.values.contains { $0 > 0 }
                p.state = !p.leader.isEmpty ? p.leader + " leads" : any ? "Tied" : "Not started"
            }
        }
        p.line = b
    }

    // MARK: - Rewards

    /// What a finished challenge pays one rider: bonus, in hundredths of a mile for the monthly race (never real miles),
    /// dated when it was earned.
    public struct Reward: Identifiable, Sendable {
        public let id, week, challengeId, rider: String
        public let bonus, at: Int64
        init(week: String, challenge c: Challenge, rider: String, bonus: Int64, at: Int64) {
            self.week = week; challengeId = c.id; self.rider = rider; self.bonus = bonus; self.at = at
            id = c.id + "/" + rider
        }
    }
    public static let coopBonus: Int64 = 50, winBonus: Int64 = 100, tieBonus: Int64 = 50

    /// Rewards earned so far: co-op ones (each rider) as soon as they're done, head-to-head ones once the week is over
    /// (the winner only, or each rider for a tie).
    public static func rewards(_ w: Week, progress: [Progress], riders: [String]) -> [Reward] {
        var out: [Reward] = []
        for p in progress {
            let c = p.challenge
            if p.status == "done" {
                for r in riders { out.append(Reward(week: w.id, challenge: c, rider: r, bonus: coopBonus, at: p.doneAt)) }
            } else if p.status == "won" {
                out.append(Reward(week: w.id, challenge: c, rider: p.winner, bonus: winBonus, at: w.endMs - 1))
            } else if p.status == "tied" {
                for r in riders { out.append(Reward(week: w.id, challenge: c, rider: r, bonus: tieBonus, at: w.endMs - 1)) }
            }
        }
        return out
    }

    // MARK: - A week, whole

    public struct Result: Identifiable, Sendable {
        public let week: Week
        public let progress: [Progress]
        public let rewards: [Reward]
        public var id: String { week.id }
        public func slot(_ slot: String) -> Progress? { progress.first { $0.challenge.slot == slot } }
    }
    public static func result(monday: Int, rides: [Ride], riders: [String], now: Int64, includeSamples: Bool, race: RaceRules, types: [String]? = nil) -> Result {
        History(rides, riders: riders, now: now, includeSamples: includeSamples, race: race).result(monday: monday, types: types)
    }
    /// This week's challenges (empty where the race has none).
    public static func current(rides: [Ride], riders: [String], now: Int64, includeSamples: Bool, race: RaceRules) -> Result {
        result(monday: mondayOf(now), rides: rides, riders: riders, now: now, includeSamples: includeSamples, race: race)
    }
    /// Finished weeks, newest first, at most `max`.
    public static func past(rides: [Ride], riders: [String], now: Int64, max: Int, includeSamples: Bool, race: RaceRules) -> [Result] {
        let history = History(rides, riders: riders, now: now, includeSamples: includeSamples, race: race)
        return past(history, max: max)
    }

    private static func past(_ history: History, max: Int) -> [Result] {
        var out: [Result] = []
        var monday = mondayOf(history.now) - 7
        // Months without challenges can lie between months with them.
        while monday >= history.firstWeek && out.count < max {
            if history.hasChallenges(monday) { out.append(history.result(monday: monday)) }
            monday -= 7
        }
        return out
    }

    /// Head-to-head wins per rider, ties, and co-op challenges done out of tried, over finished weeks.
    public struct Record: Equatable, Sendable {
        public var wins: [String: Int] = [:]
        public var ties = 0, coopDone = 0, coopTotal = 0
    }
    public static func record(_ weeks: [Result], riders: [String]) -> Record {
        var rec = Record()
        for r in riders { rec.wins[r] = 0 }
        for w in weeks {
            for p in w.progress {
                if p.challenge.kind == coop { rec.coopTotal += 1; if p.status == "done" { rec.coopDone += 1 } }
                else if p.status == "won" { rec.wins[p.winner]! += 1 }
                else if p.status == "tied" { rec.ties += 1 }
            }
        }
        return rec
    }

    /// Bonus miles (hundredths) each rider earned in a calendar month, by `now`: every reward dated in that month.
    /// This is what the monthly race adds on top of real miles (Prize.Month.bonus); it is never added to the miles themselves.
    public static func bonus(rides: [Ride], riders: [String], month: YearMonth, now: Int64, includeSamples: Bool, race: RaceRules) -> [String: Int64] {
        let history = History(rides, riders: riders, now: now, includeSamples: includeSamples, race: race)
        return bonus(history, month: month)
    }

    private static func bonus(_ history: History, month: YearMonth) -> [String: Int64] {
        let from = startMs(month.firstDay)
        let to = startMs(month.plusMonths(1).firstDay)
        let last = mondayOf(min(history.now, to - 1))
        let weeks = stride(from: mondayOf(from), through: last, by: 7).lazy.filter(history.hasChallenges).map { history.result(monday: $0) }
        return sumRewards(weeks, riders: history.riders, from: from, to: to, now: history.now)
    }

    private static func sumRewards(_ weeks: some Sequence<Result>, riders: [String], from: Int64, to: Int64,
                                   now: Int64) -> [String: Int64] {
        var out: [String: Int64] = [:]
        for rider in riders { out[rider] = 0 }
        for week in weeks {
            for reward in week.rewards where reward.bonus > 0 && reward.at >= from && reward.at < to && reward.at <= now {
                out[reward.rider, default: 0] += reward.bonus
            }
        }
        return out
    }

    // MARK: - Notifications (Event records, kind "challenge")

    /// One Event record (same shape as the bike's EventRules.Event).
    public struct Note: Equatable, Sendable, CustomStringConvertible {
        public let recordName, rider, title, body, rideId: String
        public let at: Int64
        init(_ recordName: String, _ rider: String, _ title: String, _ body: String, _ at: Int64, _ rideId: String) {
            self.recordName = recordName; self.rider = rider; self.title = title; self.body = body; self.at = at; self.rideId = rideId
        }
        public var description: String { recordName + ": " + title + " | " + body }
    }
    /// Every challenge notification the week has caused by `now`, oldest first. Record names are deterministic
    /// (event-challenge-new-<week>, -lead-<week>-<slot>-<ride id>, -done-<week>-<slot>, -result-<week>-<slot>).
    public static func notes(monday: Int, rides: [Ride], riders: [String], now: Int64, includeSamples: Bool, race: RaceRules, types: [String]? = nil) -> [Note] {
        var out: [Note] = []
        let history = History(rides, riders: riders, now: now, includeSamples: includeSamples, race: race)
        let res = history.result(monday: monday, types: types)
        let w = res.week
        if w.challenges.isEmpty || now < w.startMs { return out }
        out.append(Note("event-challenge-new-" + w.id, "", "New challenges", w.challenges.map(\.title).joined(separator: " · "), w.startMs, ""))
        let week = history.rides(in: w)
        for p in res.progress {
            let c = p.challenge
            if c.kind == h2h {
                var was = ""
                var told: Int?
                var totals: [String: Tally] = [:]
                var at = Progress(c)
                for r in week {
                    totals[r.rider, default: Tally()].add(r)
                    evaluate(&at, totals, riders: riders)
                    let lead = at.leader
                    // A tie keeps the previous leader. Announce at most one change a day.
                    if !lead.isEmpty && !was.isEmpty && lead != was && day(r.completedAtMs) != told {
                        told = day(r.completedAtMs)
                        describe(&at, riders: riders)
                        out.append(Note("event-challenge-lead-" + w.id + "-" + c.slot + "-" + r.id, lead, lead + " just took the lead on " + c.title,
                                        at.line + " · ends Sunday", r.completedAtMs, r.id))
                    }
                    if !lead.isEmpty { was = lead }
                }
                if p.status == "won" || p.status == "tied" {
                    let won = p.status == "won"
                    let title = won ? p.winner + " won " + c.title : "Tied: " + c.title
                    // Notifications mirror the bike's current wording even on replay. Prize.month
                    // still uses each historical month's scoring unit for payouts and archived standings.
                    let pay = won ? "+\(bonusPointsText(winBonus)) bonus pts to \(p.winner)"
                                  : "+\(bonusPointsText(tieBonus)) bonus pts each"
                    out.append(Note("event-challenge-result-" + w.id + "-" + c.slot, won ? p.winner : "", title, p.line + " · " + pay, w.endMs - 1, ""))
                }
            } else if p.status == "done" {
                out.append(Note("event-challenge-done-" + w.id + "-" + c.slot, "", "Co-op challenge complete!",
                                c.title + " · +" + bonusPointsText(coopBonus) + " bonus pts each", p.doneAt, ""))
            }
        }
        out.sort { a, b in a.at != b.at ? a.at < b.at : javaLess(a.recordName, b.recordName) }
        return out
    }
    /// The bike stores challenge rewards in hundredths of a mile. One bonus mile pays ten points.
    public static func bonusPointsText(_ hundredths: Int64) -> String {
        let n = max(0, hundredths)
        return String(n / 10 + (n % 10 >= 5 ? 1 : 0))
    }

    /// Hundredths of a mile as the bonus is shown: "1.0", "0.5", "2.25".
    public static func bonusText(_ hundredths: Int64) -> String {
        let h = max(0, hundredths)
        return h % 10 == 0 ? "\(h / 100).\(h % 100 / 10)" : String(format: "%lld.%02lld", h / 100, h % 100)
    }
    /// Hundredths of a mile as the race shows them (the bike's RaceMath.miles): "41.20" under 100 mi, "123.5" from 100.
    /// Whole-number arithmetic; from 100 mi it rounds half up to tenths, like Java's %.1f of h/100.0.
    public static func miles(_ hundredths: Int64) -> String {
        let h = max(0, hundredths)
        if h >= 10000 { let tenths = (h + 5) / 10; return "\(tenths / 10).\(tenths % 10)" }
        return String(format: "%lld.%02lld", h / 100, h % 100)
    }
}

// MARK: - The phone's rides

public extension Challenges {
    static func ride(_ r: HouseholdRide) -> Ride {
        Ride(id: r.id, rider: r.rider.id, mode: r.mode, durationMs: r.durationMs, measuredMs: r.measuredMs,
             distanceMeters: r.distanceMeters, completedAtMs: r.completedAt.map(ms) ?? 0, zoneMs: r.zoneMs, qa: false)
    }

    static func rides(_ list: [HouseholdRide]) -> [Ride] { list.map(ride) }

    static func current(rides: [HouseholdRide], now: Date, race: RaceRules, members: [Rider]? = nil) -> Result {
        let history = History(rides: rides, now: now, race: race, members: members)
        return history.result(monday: mondayOf(history.now))
    }

    static func past(rides: [HouseholdRide], now: Date, max: Int = 12, race: RaceRules, members: [Rider]? = nil) -> [Result] {
        past(History(rides: rides, now: now, race: race, members: members), max: max)
    }

    static func bonus(rides: [HouseholdRide], month: Date, now: Date, race: RaceRules, members: [Rider]? = nil) -> [Rider: Int64] {
        let riders = Rider.participants(in: rides, members: members)
        return bonus(history: History(rides: rides, now: now, race: race, members: riders), month: month, members: riders)
    }

    internal static func bonus(history: History, month: Date, members: [Rider]) -> [Rider: Int64] {
        byRider(bonus(history, month: YearMonth(containing: month)), members)
    }

    private static func byRider(_ values: [String: Int64], _ members: [Rider]) -> [Rider: Int64] {
        Dictionary(uniqueKeysWithValues: members.map { ($0, values[$0.id] ?? 0) })
    }

    /// The sheet shows every week that can pay a bonus this month, including weeks spanning two months.
    static func overview(rides: [HouseholdRide], now: Date, race: RaceRules, members: [Rider]? = nil) -> (current: Result, past: [Result], bonus: [Rider: Int64]) {
        let riders = Rider.participants(in: rides, members: members)
        let history = History(rides: rides, now: now, race: race, members: riders)
        let current = history.result(monday: mondayOf(history.now))
        let past = past(history, max: 12)
        let month = YearMonth(containing: now)
        let earned = sumRewards([current] + past, riders: history.riders, from: startMs(month.firstDay),
                                to: startMs(month.plusMonths(1).firstDay), now: history.now)
        return (current, past, byRider(earned, riders))
    }

    /// A Date for an epoch-ms value from these rules.
    static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }
}

extension Challenges.History {
    init(rides: [HouseholdRide], now: Date, race: RaceRules, members: [Rider]? = nil) {
        let roster = Rider.participants(in: rides, members: members)
        self.init(Challenges.rides(rides), riders: roster.map(\.id), now: Challenges.ms(now), includeSamples: false, race: race)
    }
}
