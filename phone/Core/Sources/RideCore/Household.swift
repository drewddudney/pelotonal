import Foundation

/// One saved bike ride, as the bike hands it to the home's server or a household's iCloud container.
/// Field rules match the bike (Android) app so every device shows the same board.
public struct HouseholdRide: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var rider: Rider
    public var mode: String
    public var title: String
    public var classURL: String?
    public var completedAt: Date?
    public var durationMs: Int64
    public var measuredMs: Int64
    public var workJoules: Double
    public var distanceMeters: Double
    public var averageCadence: Double
    public var maxWatts: Double
    /// Heart rate the bike heard during the ride (from the rider's watch or strap); nil when none.
    public var averageHeart: Int?
    public var maxHeart: Int?
    /// Ms in heart-rate zones 1–5 (the bike's `heart` JSON "zones"); nil when no heart rate was heard.
    public var zoneMs: [Int64]?
    /// The zone threshold reference, distinct from the highest measured BPM.
    public var zoneMax: Int?
    /// Its chart is on the home's server. Nil where the rides come from somewhere else.
    public var trace: Bool?
    /// Explicit credit for one unmonitored ride, in hundredths. Never part of the Health export.
    private var pointEstimate: Int64?
    public init(id: String, rider: Rider, mode: String = "free", title: String = "Free ride", classURL: String? = nil,
                completedAt: Date?, durationMs: Int64, measuredMs: Int64, workJoules: Double, distanceMeters: Double,
                averageCadence: Double = 0, maxWatts: Double = 0, averageHeart: Int? = nil, maxHeart: Int? = nil,
                zoneMs: [Int64]? = nil, zoneMax: Int? = nil, estimatedPoints: Int64? = nil, trace: Bool? = nil) {
        self.id = id; self.rider = rider; self.mode = mode; self.title = title; self.classURL = classURL
        self.completedAt = completedAt; self.durationMs = durationMs; self.measuredMs = measuredMs
        self.workJoules = workJoules; self.distanceMeters = distanceMeters; self.averageCadence = averageCadence; self.maxWatts = maxWatts
        self.averageHeart = averageHeart; self.maxHeart = maxHeart
        self.zoneMs = zoneMs
        self.zoneMax = zoneMax.flatMap { Effort.validMax($0) ? $0 : nil }
        self.pointEstimate = estimatedPoints
        self.trace = trace
    }
    /// Active calories from measured work, the same estimate the bike shows.
    public var activeCalories: Double? { hasMeasuredWork && workJoules > 0 ? Effort.calories(workJoules: workJoules) : nil }
    /// When the ride happened: it ended at completedAt after durationMs.
    public var interval: DateInterval? {
        guard let end = completedAt, durationMs > 0 else { return nil }
        return DateInterval(start: end.addingTimeInterval(-Double(durationMs) / 1000), end: end)
    }
    /// Distance and power are derived only from measured bike readings.
    public var hasMeasuredWork: Bool {
        workJoules.isFinite && workJoules >= 0 && measuredMs > 0 && Double(measuredMs) <= Double(durationMs) + 2000
            && workJoules <= Double(measuredMs) / 1000 * 2500
    }
    public var hasMeasuredDistance: Bool {
        distanceMeters.isFinite && distanceMeters >= 0 && measuredMs > 0 && Double(measuredMs) <= Double(durationMs) + 2000
            && distanceMeters <= Distance.maximumMeters(measuredMs: Double(measuredMs)) + 1
    }
    public var averageWatts: Double? { hasMeasuredWork && measuredMs > 0 ? workJoules * 1000 / Double(measuredMs) : nil }
    public var usableZones: [Int64]? { ZoneScore.validated(zoneMs, durationMs: durationMs) }
    public var estimatedPoints: Int64? {
        guard zoneMs == nil, zoneMax == nil, averageHeart == nil, maxHeart == nil,
              let pointEstimate, pointEstimate > 0, (1_000...86_400_000).contains(durationMs),
              pointEstimate <= ZoneScore.ridePoints(zoneMs: [0, 0, 0, 0, durationMs], durationMs: durationMs) else { return nil }
        return pointEstimate
    }
    public var racePoints: Int64 {
        estimatedPoints ?? ZoneScore.ridePoints(zoneMs: zoneMs, durationMs: durationMs)
    }

    public func countable(now: Date) -> Bool {
        guard let completedAt, completedAt.timeIntervalSince1970 >= 0, completedAt <= now else { return false }
        return !id.isEmpty && (1_000...86_400_000).contains(durationMs)
    }
}

/// The single JSON "heart" field on a bike backup. A missing zone summary doesn't discard the readings.
public struct RideHeartSummary: Sendable {
    public let average: Int
    public let maximum: Int
    public let zoneMs: [Int64]?
    public let zoneMax: Int?

    public init?(_ json: String) {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let avg = object["avg"] as? Int, (30...230).contains(avg) else { return nil }
        average = avg
        maximum = object["max"] as? Int ?? avg
        if (object["ms"] as? NSNumber)?.int64Value ?? 0 > 0,
           let max = (object["zoneMax"] as? NSNumber)?.intValue, Effort.validMax(max),
           let zones = object["zones"] as? [Any], zones.count == 5 {
            zoneMax = max
            zoneMs = zones.map { ($0 as? NSNumber)?.int64Value ?? -1 }
        } else {
            zoneMax = nil
            zoneMs = nil
        }
    }
}

/// Calories and heart-rate zones, matching the bike's Effort rules.
public enum Effort {
    /// About 24% of food energy becomes work at the pedals; 4,184 J per kcal (≈1 kcal per kJ of work).
    public static func calories(workJoules: Double) -> Double {
        workJoules.isFinite && workJoules > 0 ? workJoules / 4184 / 0.24 : 0
    }
}

/// Which bike rides to save to this phone owner's Apple Health.
public enum HealthExport {
    public static func eligible(_ ride: HouseholdRide, owner: Rider, saved: Set<String>, now: Date) -> Bool {
        ride.rider == owner && !saved.contains(ride.id) && ride.countable(now: now)
            && ride.durationMs >= 60_000 && ride.activeCalories != nil
    }

    /// Preserve the caller's ride order, skipping any already covered by other workouts.
    public static func pending(_ rides: [HouseholdRide], owner: Rider, saved: Set<String>, existingWorkouts: [DateInterval], now: Date) -> [HouseholdRide] {
        let candidates = rides.filter { eligible($0, owner: owner, saved: saved, now: now) }
        guard !candidates.isEmpty else { return [] }
        let coverage = WorkoutCoverage(existingWorkouts, checks: candidates.count)
        return candidates.filter { ride in
            guard let span = ride.interval else { return false }
            return !coverage.coversHalf(of: span)
        }
    }
}

/// What a home has set, and what its riders' iPhones counted for it. It accompanies one ride source, so another home
/// never inherits a race or a prize.
public struct HouseholdSettings: Codable, Equatable, Sendable {
    public var goalMinutes: [Rider: Int64] = [:]
    /// What a rider saves a prize for.
    public var fundName: [Rider: String] = [:]
    public var fundTarget: [Rider: Int64] = [:]
    public var participants: [Rider]?
    public var race = RaceRules.off
    public var move = MoveMonths()
    public var club: HouseholdClub?
    public init() {}

    private enum CodingKeys: String, CodingKey { case goalMinutes, fundName, fundTarget, participants, race, move, club, calorieRace }

    /// Also reads the copy an older version saved, which kept the readings under another name and the rules in the app.
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        goalMinutes = try fields.decodeIfPresent([Rider: Int64].self, forKey: .goalMinutes) ?? [:]
        fundName = try fields.decodeIfPresent([Rider: String].self, forKey: .fundName) ?? [:]
        fundTarget = try fields.decodeIfPresent([Rider: Int64].self, forKey: .fundTarget) ?? [:]
        participants = try fields.decodeIfPresent([Rider].self, forKey: .participants)
        race = try fields.decodeIfPresent(RaceRules.self, forKey: .race) ?? .off
        move = (try? fields.decode(MoveMonths.self, forKey: .move)) ?? (try? fields.decode(MoveMonths.self, forKey: .calorieRace)) ?? MoveMonths()
        club = try? fields.decode(HouseholdClub.self, forKey: .club)
    }

    public func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(goalMinutes, forKey: .goalMinutes)
        try fields.encode(fundName, forKey: .fundName)
        try fields.encode(fundTarget, forKey: .fundTarget)
        try fields.encodeIfPresent(participants, forKey: .participants)
        try fields.encode(race, forKey: .race)
        try fields.encode(move, forKey: .move)
        try fields.encodeIfPresent(club, forKey: .club)
    }

    public var riders: [Rider] { participants ?? [] }

    /// Everybody in the race of the month containing `date`; nobody while there is none.
    public func racers(on date: Date) -> [Rider] { race.rule(on: date).isOn ? race.racers(in: riders) : [] }
    public func races(_ rider: Rider, on date: Date) -> Bool { racers(on: date).contains(rider) }
    /// The two who have challenges in the week containing `date`; nobody else does.
    public func pair(on date: Date) -> [Rider] {
        let racers = race.racers(in: riders)
        return racers.count == 2 && race.hasChallenges(Challenges.mondayOf(Challenges.ms(date))) ? racers : []
    }
    /// What the month containing `date` pays its winner, or 0.
    public func prize(for date: Date) -> Int { racers(on: date).isEmpty ? 0 : race.rule(on: date).dollars }

    public func name(for rider: Rider) -> String { fundName[rider] ?? rider.name }

    public func current(_ rides: [HouseholdRide], at now: Date) -> Prize.Month { month(containing: now, rides: rides, now: now) }

    public func month(containing date: Date, rides: [HouseholdRide], now: Date) -> Prize.Month {
        Prize.month(Prize.monthStart(containing: date), rides: rides, settings: self, now: now)
    }

    /// What decides the month containing `date` in this home. Without a race a month is told in miles.
    public func scoring(for date: Date) -> RaceRules.Counts { race.rule(on: date).counts ?? .distance }

    /// Whether a weekly challenge's bonus still adds to the monthly race. It belongs to the month it's earned in (a
    /// co-op when it's done, a head-to-head when the week ends), and not every measure takes one.
    public func pays(_ progress: Challenges.Progress, in week: Challenges.Week, now: Date) -> Bool {
        let coop = progress.challenge.kind == Challenges.coop
        let earned = !coop ? Challenges.date(week.endMs - 1) : progress.doneAt > 0 ? Challenges.date(progress.doneAt) : now
        return race.rule(on: earned).paysBonus
    }
}

extension Rider {
    /// Stable order for imported records when the source supplies no directory.
    static func participants(in rides: [HouseholdRide], members: [Rider]?) -> [Rider] {
        var seen = Set<Rider>()
        if let members { return members.filter { $0.isAssigned && seen.insert($0).inserted } }
        var result: [Rider] = []
        for ride in rides where seen.insert(ride.rider).inserted {
            result.append(ride.rider)
            if ride.rider.hasPartner, seen.insert(ride.rider.partner).inserted { result.append(ride.rider.partner) }
        }
        return result.sorted { $0.id < $1.id }
    }
}

/// Peloton-style virtual speed from power (PeloMon research, as used by Grupetto). The Bike+ has no wheel sensor.
public enum Distance {
    public static let metersPerMile = 1609.344
    public static func speedMph(watts: Double) -> Double {
        guard watts.isFinite, watts >= 0.1 else { return 0 }
        let r = watts.squareRoot()
        let mph = watts < 26 ? 0.057 - 0.172 * r + 0.759 * r * r - 0.079 * r * r * r
                             : -1.635 + 2.325 * r - 0.064 * r * r + 0.001 * r * r * r
        return max(0, mph)
    }
    public static func maximumMeters(measuredMs: Double) -> Double { measuredMs / 1000 * speedMph(watts: 2500) * 0.44704 }
    public static func miles(_ meters: Double) -> String {
        let mi = max(0, meters) / metersPerMile
        return String(format: mi >= 100 ? "%.1f" : "%.2f", mi)
    }
    /// 0.01 mi, the precision riders see; ranks and ties use it.
    public static func score(_ meters: Double) -> Int64 { Int64((meters / 16.09344).rounded()) }
}

/// The heart-zone points of a month that is raced on them.
/// Both clients round once per ride to hundredths.
public enum ZoneScore {
    /// Quarter-points per minute in zones 1–5.
    public static let quarterWeights: [Int64] = [2, 3, 4, 8, 12]
    public static let pointsPerMinute = quarterWeights.map { Double($0) / 4 }

    /// A credit occupies the backup's scoring summary by itself. It has no pulse or zone samples.
    public static func estimate(from summary: String) -> Int64? {
        let key = "estimatedRacePointsHundredths"
        guard summary.contains(key),
              let fields = try? JSONDecoder().decode([String: Int64].self, from: Data(summary.utf8)),
              fields.count == 1, let value = fields[key], value > 0 else { return nil }
        return value
    }

    /// Both the monthly score and weekly challenge use the bike's two-second
    /// tolerance. Count down from a bounded duration so malformed packets
    /// cannot overflow while summing their zones.
    public static func validated(_ zones: [Int64]?, durationMs: Int64) -> [Int64]? {
        guard let zones, zones.count == quarterWeights.count, (1...86_400_000).contains(durationMs) else { return nil }
        var remaining = durationMs + 2_000
        for value in zones {
            guard (0...remaining).contains(value) else { return nil }
            remaining -= value
        }
        return zones
    }

    /// Weight every recorded millisecond, then round the ride once to hundredths of a point.
    public static func ridePoints(zoneMs: [Int64]?, durationMs: Int64) -> Int64 {
        guard let zones = validated(zoneMs, durationMs: durationMs) else { return 0 }
        let weighted = zip(zones, quarterWeights).reduce(Int64(0)) { $0 + $1.0 * $1.1 }
        return (weighted + 1_200) / 2_400
    }

    /// Show the same hundredths that decide the race, without trailing zeros.
    public static func text(_ hundredths: Int64) -> String {
        (Decimal(max(0, hundredths)) / 100)
            .formatted(.number.locale(Locale(identifier: "en_US")).precision(.fractionLength(0...2)))
    }
}

/// The months of a home: what its riders did, who won by that month's rule (RaceRules) and what the month paid.
public enum Prize {
    public struct Month: Identifiable, Equatable, Sendable {
        public let start: Date
        public let end: Date
        public let complete: Bool
        public var meters: [Rider: Double]
        public var winners: [Rider]
        public var dollars: [Rider: Int]
        /// Weekly challenge bonus per rider, hundredths of a mile (Challenges.bonus). Counted in the race, never in meters,
        /// and only in a month whose rule takes one.
        public var bonus: [Rider: Int64] = [:]
        public var rule = RaceRules.Rule.none
        /// What the month goes by. Without a race it is told in miles.
        public var scoring: RaceRules.Counts { rule.counts ?? .distance }
        /// Ride points in hundredths, including explicit estimates and excluding the challenge bonus.
        public var points: [Rider: Int64] = [:]
        /// Each rider's month as their iPhone last shared it (move months). Nobody listed has shared nothing yet.
        public var move: [Rider: MoveMonths.Total] = [:]
        /// What the rides came to in the measures a home can choose: whole calories, milliseconds, and how many.
        public var burned: [Rider: Int64] = [:]
        public var duration: [Rider: Int64] = [:]
        public var rides: [Rider: Int64] = [:]
        public var id: Date { start }
        /// Every surface ranks riders using exactly the same amount, including earned bonuses.
        public var ranked: [Rider] {
            meters.keys.sorted { a, b in
                let first = total(a), second = total(b)
                return first == second ? a.rawValue < b.rawValue : first > second
            }
        }
        public func formatted(_ value: Int64) -> String {
            switch scoring {
            case .distance: Challenges.miles(value) + " mi"
            case .points: ZoneScore.text(value) + " pts"
            case .move, .calories: MoveMonths.text(value) + " cal"
            case .time: RideTime.text(seconds: value)
            case .rides: value.formatted(.number.locale(Locale(identifier: "en_US"))) + (value == 1 ? " ride" : " rides")
            }
        }
        /// By how much one total is ahead of another, as shown.
        private func lead(_ first: Int64, _ second: Int64) -> String {
            formatted(scoring == .time ? RideTime.lead(first, second) : first - second)
        }
        public func totalText(_ rider: Rider) -> String {
            if scoring == .move, move[rider] == nil { return "—" }
            return formatted(total(rider))
        }
        public func gap(for rider: Rider) -> Int64 {
            guard let first = ranked.first else { return 0 }
            return total(first) - total(rider)
        }
        /// "1.25 mi", "2 rides": how far a rider is behind the first.
        public func gapText(for rider: Rider) -> String { ranked.first.map { lead(total($0), total(rider)) } ?? formatted(0) }
        public var hasBonus: Bool { bonus.values.contains { $0 > 0 } }
        /// A rider's bonus in the month's unit: hundredths of a mile or of a point.
        public func bonusScore(_ rider: Rider) -> Int64 { rule.bonus(bonus[rider] ?? 0) }
        /// What a rider did in the month's unit: calories, hundredths of a point or of a mile, seconds or rides.
        public func own(_ rider: Rider) -> Int64 {
            switch scoring {
            case .distance: Distance.score(meters[rider] ?? 0)
            case .points: points[rider] ?? 0
            case .move: move[rider]?.calories ?? 0
            case .calories: burned[rider] ?? 0
            case .time: (duration[rider] ?? 0) / 1000
            case .rides: rides[rider] ?? 0
            }
        }
        /// A rider's race total: what they did, after their percentage, plus their challenge bonus.
        public func total(_ rider: Rider) -> Int64 { rule.share(own(rider), for: rider) + bonusScore(rider) }
        /// Leader margin in meters (miles months). Where more than the miles count, the margin of the race totals (as the bike's Prize.Month.margin).
        public var margin: Double {
            if hasBonus || !rule.percent.isEmpty {
                let t = meters.keys.map { total($0) }.sorted(by: >)
                return Double(t.count < 2 ? (t.first ?? 0) : t[0] - t[1]) * 16.09344
            }
            let v = meters.values.map { $0 }.sorted(by: >)
            return v.count < 2 ? (v.first ?? 0) : v[0] - v[1]
        }
        /// The leader's margin as shown: "420 cal", "12 pts" or "1.25 mi".
        public var marginText: String {
            let totals = meters.keys.map { total($0) }.sorted(by: >)
            return totals.count < 2 ? formatted(totals.first ?? 0) : lead(totals[0], totals[1])
        }
        /// One rider's score as shown, without the bonus: "8,039 cal", "152 pts" or "12.40 mi".
        public func scoreText(_ rider: Rider) -> String {
            switch scoring {
            case .distance where rule.multiplier(rider) == nil: Distance.miles(meters[rider] ?? 0) + " mi"
            case .distance, .points: formatted(rule.share(own(rider), for: rider))
            case .move, .calories, .time, .rides: totalText(rider)
            }
        }
        /// The riders whose iPhones still owe this month's number: any number yet, or once it's over the final one.
        public func waiting(at now: Date) -> [Rider] {
            guard scoring == .move else { return [] }
            let over = now >= end
            return ranked.filter { over ? move[$0]?.isFinal != true : move[$0] == nil }
        }
    }
    public static func monthStart(containing date: Date) -> Date { start(of: .init(containing: date)) }
    static func start(of month: Challenges.YearMonth) -> Date { Challenges.date(Challenges.startMs(month.firstDay)) }

    /// The month beginning at `start`, by its own rule.
    public static func month(_ start: Date, rides: [HouseholdRide], settings: HouseholdSettings, now: Date) -> Month {
        let home = Home(rides, settings: settings, now: now)
        return month(start, rides: rides, home: home, now: now)
    }

    /// One calculation's riders, rules and challenge history, shared by all its months.
    private struct Home {
        let riders: [Rider], racers: [Rider]
        let race: RaceRules, move: MoveMonths
        let history: Challenges.History?

        init(_ rides: [HouseholdRide], settings: HouseholdSettings, now: Date) {
            riders = Rider.participants(in: rides, members: settings.participants)
            race = settings.race
            racers = race.racers(in: riders)
            move = settings.move
            history = racers.count == 2 && race.rules.contains(where: \.paysBonus)
                ? Challenges.History(rides: rides, now: now, race: race, members: racers) : nil
        }
    }

    private static func month(_ start: Date, rides: some Sequence<HouseholdRide>, home: Home, now: Date) -> Month {
        let key = Challenges.YearMonth(containing: start), end = self.start(of: key.plusMonths(1))
        let racers = home.racers, rule = racers.isEmpty ? .none : home.race.rule(in: key)
        // Everybody's totals while there's no race.
        let riders = rule.isOn ? racers : home.riders
        var worked: [Rider: Int64] = [:], duration: [Rider: Int64] = [:], count: [Rider: Int64] = [:]
        var meters = Dictionary(uniqueKeysWithValues: riders.map { ($0, 0.0) })
        var points = Dictionary(uniqueKeysWithValues: riders.map { ($0, Int64(0)) })
        var seen = Set<String>()
        // Claim each ride ID once, in input order, even when its first record has no usable distance (as the bike does).
        for ride in rides {
            guard let at = ride.completedAt, at >= start, at < end, ride.countable(now: now),
                  meters[ride.rider] != nil, seen.insert(ride.id).inserted else { continue }
            if ride.hasMeasuredDistance { meters[ride.rider, default: 0] += ride.distanceMeters }
            points[ride.rider, default: 0] += ride.racePoints
            // Whole calories for every ride, so that a month is the sum of what its rides' pages say.
            worked[ride.rider, default: 0] += Int64((ride.activeCalories ?? 0).rounded())
            duration[ride.rider, default: 0] += ride.durationMs
            count[ride.rider, default: 0] += 1
        }
        var bonus: [Rider: Int64] = [:]
        if let history = home.history, rule.paysBonus {
            bonus = Challenges.bonus(history: history, month: start, members: riders).filter { $0.value > 0 }
        }
        let ended = end <= now
        var move: [Rider: MoveMonths.Total] = [:]
        if rule.counts == .move {
            for rider in riders {
                // A fast phone cannot settle a past month early. Keep the reading for the next refresh.
                guard let total = home.move.total(rider, in: key.description), !ended || total.read <= now else { continue }
                move[rider] = total
            }
        }
        let complete = ended && (rule.counts != .move || riders.allSatisfy { move[$0]?.isFinal == true })
        var month = Month(start: start, end: end, complete: complete, meters: meters, winners: [], dollars: [:], bonus: bonus,
                          rule: rule, points: points, move: move)
        (month.burned, month.duration, month.rides) = (worked, duration, count)
        let best = rule.isOn ? riders.map(month.total).max() ?? 0 : 0
        if best > 0, month.waiting(at: now).isEmpty {
            month.winners = riders.filter { month.total($0) == best }
        }
        var dollars = Dictionary(uniqueKeysWithValues: riders.map { ($0, 0) })
        if complete { for w in month.winners { dollars[w] = rule.dollars / month.winners.count } }
        month.dollars = dollars
        return month
    }

    /// The phone and widget refresh both need the live month and awards.
    /// Build one ordered challenge history for the entire calculation.
    public struct Standings: Sendable {
        public let current: Month
        /// Every raced month that has ended, newest first. A month by the Move ring that still waits for an iPhone's final
        /// reading is in the list too, not yet `complete` and with nothing paid.
        public let completed: [Month]
        /// Months that ended while one or more phones still owed a final reading.
        public var pendingMoveMonths: [Date] {
            completed.filter { $0.scoring == .move && !$0.complete }.map(\.start)
        }

        /// `since`: where a widget's own rides begin. It carries the awards before that, and only looks again at `pendingMoveMonths`.
        public init(rides: [HouseholdRide], settings: HouseholdSettings, now: Date, since: Date? = nil, pendingMoveMonths: [Date] = []) {
            let home = Home(rides, settings: settings, now: now), race = home.race
            current = Prize.month(Prize.monthStart(containing: now), rides: rides, home: home, now: now)
            // Nobody won or lost a month in a home without a race.
            let oldest = rides.lazy.filter { home.racers.contains($0.rider) && $0.countable(now: now) }.compactMap(\.completedAt).min()
            guard !home.racers.isEmpty, let begun = race.start(firstRide: oldest) else { completed = []; return }
            let first = max(begun, since.map(Challenges.YearMonth.init(containing:)) ?? begun)
            let cutoff = min(first, Challenges.YearMonth(containing: now))
            let unpaid = Set(pendingMoveMonths.map(Challenges.YearMonth.init(containing:))).filter {
                $0 >= begun && $0 < cutoff && race.rule(in: $0).counts == .move
            }
            completed = Prize.archive(rides: rides, first: first, home: home, now: now)
                + unpaid.sorted(by: >).map { Prize.month(Prize.start(of: $0), rides: [], home: home, now: now) }
        }
    }

    private static func archive(rides: [HouseholdRide], first: Challenges.YearMonth, home: Home, now: Date) -> [Month] {
        // Work out the boundaries once, newest first. Retain empty months and the original order within each month for duplicate IDs.
        var months: [(start: Date, indices: [Int])] = []
        let end = Challenges.YearMonth(containing: now), endOfRides = start(of: end)
        var cursor = end
        while cursor > first {
            cursor = cursor.plusMonths(-1)
            months.append((start(of: cursor), []))
        }
        guard let start = months.last?.start else { return [] }
        for (index, ride) in rides.enumerated() {
            guard let at = ride.completedAt, start <= at, at < endOfRides else { continue }
            // The first boundary at or before this timestamp owns the ride.
            var low = 0, high = months.count
            while low < high {
                let mid = (low + high) / 2
                if months[mid].start > at { low = mid + 1 } else { high = mid }
            }
            months[low].indices.append(index)
        }
        return months.filter { home.race.rule(on: $0.start).isOn }.map { group in
            month(group.start, rides: group.indices.lazy.map { rides[$0] }, home: home, now: now)
        }
    }

    public static func totals(_ months: [Month]) -> [Rider: Int] {
        var t: [Rider: Int] = [:]
        for m in months { for (r, d) in m.dollars { t[r, default: 0] += d } }
        return t
    }
    public static func daysLeft(now: Date) -> Int {
        let today = Challenges.day(Challenges.ms(now)), next = Challenges.YearMonth(containing: now).plusMonths(1)
        return next.firstDay - today - 1
    }
}

/// Per-rider totals and bests, computed the same way as the bike.
public struct RiderSummary: Equatable, Sendable {
    public var rides = 0
    public var totalMeters = 0.0
    public var farthestMeters = 0.0
    public var longestMs: Int64 = 0
    public var bestAverageWatts = 0.0
    public static func of(_ rider: Rider, rides: [HouseholdRide], now: Date) -> RiderSummary {
        var s = RiderSummary(); var seen = Set<String>()
        for r in rides where r.rider == rider && r.countable(now: now) && seen.insert(r.id).inserted {
            s.rides += 1; s.longestMs = max(s.longestMs, r.durationMs)
            if r.hasMeasuredDistance { s.totalMeters += r.distanceMeters; s.farthestMeters = max(s.farthestMeters, r.distanceMeters) }
            if r.hasMeasuredWork, r.durationMs >= 300_000, Double(r.measuredMs) >= Double(r.durationMs) * 0.9, let w = r.averageWatts {
                s.bestAverageWatts = max(s.bestAverageWatts, w)
            }
        }
        return s
    }
}
