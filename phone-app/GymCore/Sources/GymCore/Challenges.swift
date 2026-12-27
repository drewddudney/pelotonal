import Foundation

/// Three weekly challenges for a household of two: one to do together, one against each other, and a wild card.
///
/// Nobody stores them. They follow from the week's name and the rides saved before that week, so every phone and the bike
/// arrive at the same three, and they never change while the week runs. Targets follow each person's last four weeks.
/// Everything is counted in whole numbers (milliseconds, hundredths of a mile, thousandths of somebody's usual) for the
/// same reason. The bike has the same rules: change them in both places or in neither.
public struct Challenges: Sendable {
    public enum Kind: Sendable { case together, against }

    public struct Challenge: Equatable, Sendable {
        public let type: String
        public let kind: Kind
        public let title: String
        public let detail: String
        /// One target for both (minutes, or hundredths of a mile), or 0 when each person has one.
        let target: Int64
        let targets: [String: Int64]
        /// What each person usually does in a week, in the challenge's own unit.
        let usual: [String: Int64]
    }

    public enum Outcome: Equatable, Sendable { case open, done, missed, won(String), tied, nobody }

    public struct Progress: Identifiable, Equatable, Sendable {
        public let id: String
        public let challenge: Challenge
        public fileprivate(set) var outcome = Outcome.open
        /// Who is ahead, or nil while it's even.
        public fileprivate(set) var leader: String?
        /// Where it stands: "75 of 150 min", "Alex 120% · Sam 150%".
        public fileprivate(set) var line = ""
        /// "Done", "Sam leads", "Even".
        public fileprivate(set) var state = ""
        /// Together: how full the bar is. Against: the first person's share.
        public fileprivate(set) var share = 0.0
        /// Each person's own number, in words.
        public fileprivate(set) var figures: [String: String] = [:]
        fileprivate var doneAt: Date?
        fileprivate init(_ week: String, _ challenge: Challenge) { id = week + challenge.type; self.challenge = challenge }
    }

    public struct Week: Identifiable, Sendable {
        public let id: String
        public let days: DateInterval
        public let progress: [Progress]
        public let rewards: [Reward]
    }

    /// Points for the monthly race, in hundredths, dated when they were earned.
    public struct Reward: Equatable, Sendable {
        public let person: String
        public let points: Int64
        public let at: Date
    }

    public struct Record: Equatable, Sendable {
        public var wins: [String: Int] = [:]
        public var ties = 0, done = 0, together = 0
    }

    public static let togetherPays: Int64 = 500, winPays: Int64 = 1000, tiePays: Int64 = 500
    /// A day counts from ten minutes of riding.
    static let dayMs: Int64 = 600_000
    static let togetherTypes = ["coop-minutes", "coop-days", "coop-miles"]
    static let againstTypes = ["h2h-minutes", "h2h-longest", "h2h-miles", "h2h-days"]

    public let people: [Person]
    private let calendar: HouseholdCalendar
    /// Oldest first.
    private let rides: [Entry]
    private let firstWeek: Date

    /// Nil unless exactly two people ride here and one of them has started.
    public init?(_ book: RideBook, people: [Person]) {
        guard people.count == 2 else { return nil }
        let keys = Set(people.map(\.key)), calendar = book.calendar
        let rides = book.rides.filter { keys.contains($0.rider) }.map { Entry($0, zone: calendar.zone) }
            .sorted { ($0.at, $0.id) < ($1.at, $1.id) }
        guard let first = rides.first else { return nil }
        self.people = people; self.calendar = calendar; self.rides = rides
        firstWeek = calendar.week(of: first.at).start
    }

    // MARK: Asking

    /// The week containing `date`, as it stood at `now`. `types` replaces the drawn challenges in tests.
    public func week(of date: Date, now: Date, types: [String]? = nil) -> Week {
        let days = calendar.week(of: date), name = calendar.weekName(days.start)
        guard days.start >= firstWeek else { return Week(id: name, days: days, progress: [], rewards: []) }
        let usual = people.map { baseline($0.key, before: days.start) }
        let types = types ?? Self.draw(name, hearts: usual.allSatisfy { $0.heartRides > 0 })
        let entries = rides[index(days.start)..<index(min(days.end, now.addingTimeInterval(0.001)))]
        let progress = types.map { score(Progress(name, make($0, usual)), entries, isOver: now >= days.end) }
        return Week(id: name, days: days, progress: progress, rewards: progress.flatMap { rewards($0, end: days.end) })
    }

    /// Finished weeks, newest first.
    public func past(now: Date, most: Int = 12) -> [Week] {
        var out: [Week] = [], start = calendar.adding(-7, .day, to: calendar.week(of: now).start)
        while start >= firstWeek, out.count < most {
            out.append(week(of: start, now: now))
            start = calendar.adding(-7, .day, to: start)
        }
        return out
    }

    func rewards(until now: Date) -> [Reward] {
        var out: [Reward] = [], start = firstWeek
        while start <= now {
            out += week(of: start, now: now).rewards.filter { $0.at <= now }
            start = calendar.adding(7, .day, to: start)
        }
        return out
    }

    public static func record(_ weeks: [Week]) -> Record {
        var out = Record()
        for progress in weeks.flatMap(\.progress) {
            if progress.challenge.kind == .together { out.together += 1 }
            switch progress.outcome {
            case .done: out.done += 1
            case .won(let key): out.wins[key, default: 0] += 1
            case .tied: out.ties += 1
            default: break
            }
        }
        return out
    }

    // MARK: Rides

    fileprivate struct Entry: Sendable {
        let id: String, rider: String, at: Date, ms: Int64, meters: Double, hard: Int64?, day: Int
        init(_ ride: Ride, zone: TimeZone) {
            id = ride.id; rider = ride.rider; at = ride.completedAt; ms = ride.durationMs; meters = ride.meters ?? 0
            hard = ride.zones.map { $0[2] + $0[3] + $0[4] }
            day = Self.day(ride.completedAt, zone)
        }
        static func day(_ date: Date, _ zone: TimeZone) -> Int {
            Int(((date.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: date))) / 86_400).rounded(.down))
        }
    }

    /// The first ride at or after a moment.
    private func index(_ date: Date) -> Int {
        var low = 0, high = rides.count
        while low < high {
            let middle = (low + high) / 2
            if rides[middle].at < date { low = middle + 1 } else { high = middle }
        }
        return low
    }

    /// One person's rides added up in time order. A day counts once it reaches ten minutes.
    private struct Tally {
        var ms: Int64 = 0, longest: Int64 = 0, hard: Int64 = 0, days: Int64 = 0, streak: Int64 = 0
        var count: Int64 = 0, heartRides: Int64 = 0, meters = 0.0
        private var today: Int?, todayMs: Int64 = 0, last: Int?, run: Int64 = 0
        var hundredths: Int64 { Distance.hundredths(meters) }

        mutating func add(_ ride: Entry) {
            count += 1; ms += ride.ms; meters += ride.meters
            longest = max(longest, ride.ms)
            if let part = ride.hard { heartRides += 1; hard += part }
            if ride.day != today { today = ride.day; todayMs = 0 }
            guard todayMs < Challenges.dayMs else { return }
            todayMs += ride.ms
            guard todayMs >= Challenges.dayMs else { return }
            days += 1
            run = last == ride.day - 1 ? run + 1 : 1
            last = ride.day
            streak = max(streak, run)
        }
    }

    // MARK: Somebody's usual week

    /// The averages of up to four weeks before. Somebody new gets modest ones, and nobody's fall so low that a target
    /// means nothing.
    private struct Baseline {
        var minutes: Int64 = 60, dayTenths: Int64 = 20, hundredths: Int64 = 1000, hardMinutes: Int64 = 15
        var rideMs: Int64 = 1_800_000, heartRides: Int64 = 0
    }

    private func baseline(_ person: String, before monday: Date) -> Baseline {
        guard let first = rides.first(where: { $0.rider == person })?.at, first < monday else { return Baseline() }
        var tally = Tally()
        for ride in rides[index(calendar.adding(-28, .day, to: monday))..<index(monday)] where ride.rider == person { tally.add(ride) }
        let sinceFirst = calendar.calendar.dateComponents([.day], from: calendar.week(of: first).start, to: monday).day ?? 7
        let weeks = min(4, max(1, Int64(sinceFirst / 7)))
        return Baseline(minutes: max(30, tally.ms / (60_000 * weeks)), dayTenths: max(10, tally.days * 10 / weeks),
                        hundredths: max(500, tally.hundredths / weeks), hardMinutes: max(10, tally.hard / (60_000 * weeks)),
                        rideMs: max(900_000, tally.count == 0 ? 0 : tally.ms / tally.count), heartRides: tally.heartRides)
    }

    // MARK: Drawing

    /// The week's name decides: FNV-1a for the start, SplitMix64 for the draws.
    static func seed(_ week: String) -> UInt64 {
        ("ride-together/challenges/" + week).utf8.reduce(0xcbf29ce484222325) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
    }

    struct Draw {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        mutating func pick(_ list: [String]) -> String { list[Int(next() % UInt64(list.count))] }
    }

    /// Heart rate zones come up only when both people ride with a sensor.
    static func draw(_ week: String, hearts: Bool) -> [String] {
        var draw = Draw(state: seed(week))
        return [draw.pick(togetherTypes), draw.pick(againstTypes), draw.pick(hearts ? ["wild-zone", "wild-streak"] : ["wild-streak"])]
    }

    private func make(_ type: String, _ usual: [Baseline]) -> Challenge {
        func sum(_ value: (Baseline) -> Int64) -> Int64 { usual.reduce(0) { $0 + value($1) } }
        func limit(_ value: Int64, _ low: Int64, _ high: Int64) -> Int64 { max(low, min(high, value)) }
        func fives(_ value: Int64) -> Int64 { (max(0, value) + 2) / 5 * 5 }
        func each(_ value: (Baseline) -> Int64) -> [String: Int64] {
            Dictionary(uniqueKeysWithValues: zip(people, usual).map { ($0.key, value($1)) })
        }
        func words(_ value: (Baseline) -> String) -> String { zip(people, usual).map { "\($0.name) \(value($1))" }.joined(separator: " · ") }
        func new(_ kind: Kind, _ title: String, _ detail: String, target: Int64 = 0, targets: [String: Int64] = [:],
                 usual: [String: Int64] = [:]) -> Challenge {
            Challenge(type: type, kind: kind, title: title, detail: detail, target: target, targets: targets, usual: usual)
        }
        switch type {
        case "coop-minutes":
            let minutes = sum(\.minutes), n = limit(fives(minutes * 11 / 10), 60, 900)
            return new(.together, "Ride \(n) minutes together", "Usually about \(minutes) min a week", target: n)
        case "coop-miles":
            let miles = sum(\.hundredths), n = limit((miles * 11 / 10 + 50) / 100 * 100, 1000, 20_000)
            return new(.together, "Ride \(n / 100) miles together", "Usually about \(Distance.text(hundredths: miles)) mi a week", target: n)
        case "coop-days":
            let targets = each { limit(($0.dayTenths + 5) / 10 + 1, 2, 5) }
            return new(.together, "Both hit your ride days", people.map { "\($0.name) \(targets[$0.key]!) days" }.joined(separator: " · ")
                       + ". A day counts from 10 minutes", targets: targets)
        case "h2h-minutes":
            return new(.against, "Most minutes, vs your usual", "Usual week: " + words { "\($0.minutes) min" }, usual: each { $0.minutes * 60_000 })
        case "h2h-longest":
            return new(.against, "Longest single ride, vs your usual", "Usual ride: " + words { "\($0.rideMs / 60_000) min" }, usual: each(\.rideMs))
        case "h2h-miles":
            return new(.against, "Most miles, vs your usual", "Usual week: " + words { "\(Distance.text(hundredths: $0.hundredths)) mi" },
                       usual: each(\.hundredths))
        case "h2h-days":
            return new(.against, "Most ride days", "A day counts from 10 minutes")
        case "wild-zone":
            let minutes = sum(\.hardMinutes), n = limit(fives(minutes * 11 / 10), 20, 300)
            return new(.together, "Hold Zone 3+ for \(n) minutes together", "Usually about \(minutes) min a week", target: n)
        default:
            let n = limit(usual.map { ($0.dayTenths + 5) / 10 }.min() ?? 2, 2, 4)
            return new(.together, "Both ride \(n) days in a row", "A day counts from 10 minutes", targets: each { _ in n })
        }
    }

    // MARK: Scoring

    private func score(_ start: Progress, _ entries: ArraySlice<Entry>, isOver: Bool) -> Progress {
        var out = start, tallies: [String: Tally] = [:]
        let challenge = start.challenge
        func value(_ key: String) -> Int64 {
            let tally = tallies[key] ?? Tally()
            switch challenge.type {
            case "coop-minutes", "h2h-minutes": return tally.ms
            case "coop-miles", "h2h-miles": return tally.hundredths
            case "coop-days", "h2h-days": return tally.days
            case "h2h-longest": return tally.longest
            case "wild-zone": return tally.hard
            default: return tally.streak
            }
        }
        /// What both have towards one target.
        func both() -> Int64 {
            let sum = people.reduce(0) { $0 + value($1.key) }
            return challenge.type == "coop-miles" ? sum : sum / 60_000
        }
        func reached() -> Bool {
            challenge.target > 0 ? both() >= challenge.target : people.allSatisfy { value($0.key) >= challenge.targets[$0.key]! }
        }
        for entry in entries {
            tallies[entry.rider, default: Tally()].add(entry)
            if challenge.kind == .together, out.doneAt == nil, reached() { out.doneAt = entry.at }
        }
        for person in people { out.figures[person.key] = figure(challenge, value(person.key), person.key) }

        if challenge.kind == .together {
            out.outcome = out.doneAt != nil ? .done : isOver ? .missed : .open
            if challenge.target > 0 {
                out.line = challenge.type == "coop-miles" ? "\(Distance.text(hundredths: both())) of \(challenge.target / 100) mi"
                                                          : "\(both()) of \(challenge.target) min"
                out.share = Double(both()) / Double(challenge.target)
            } else {
                let have = people.map { min(value($0.key), challenge.targets[$0.key]!) }, need = people.map { challenge.targets[$0.key]! }
                out.line = people.indices.map { "\(people[$0].name) \(have[$0])/\(need[$0])" }.joined(separator: " · ")
                out.share = Double(have.reduce(0, +)) / Double(max(1, need.reduce(0, +)))
            }
            out.share = out.outcome == .done ? 1 : min(1, out.share)
            out.state = out.outcome == .done ? "Done" : out.outcome == .missed ? "Missed" : "Together"
            return out
        }

        // Against each other everybody is measured by their own usual, so the one who rides less can win.
        let relative = people.map { value($0.key) * 1000 / max(1, challenge.usual[$0.key] ?? 1) }
        let best = relative.max() ?? 0
        if best > 0, relative.filter({ $0 == best }).count == 1 { out.leader = people[relative.firstIndex(of: best)!].key }
        if isOver { out.outcome = out.leader.map(Outcome.won) ?? (best > 0 ? .tied : .nobody) }
        out.line = people.indices.map { "\(people[$0].name) " + (challenge.usual.isEmpty ? "\(relative[$0] / 1000)" : "\(relative[$0] / 10)%") }
            .joined(separator: " · ")
        let sum = relative.reduce(0, +)
        out.share = sum == 0 ? 0.5 : Double(relative[0]) / Double(sum)
        let ahead = people.first { $0.key == out.leader }?.name
        out.state = ahead.map { $0 + (isOver ? " won" : " leads") } ?? (best > 0 ? "Even" : isOver ? "Nobody rode" : "Not started")
        return out
    }

    private func figure(_ challenge: Challenge, _ value: Int64, _ key: String) -> String {
        let usual = challenge.usual[key].map { " · \(value * 100 / max(1, $0))% of usual" } ?? ""
        let target = challenge.targets[key]
        switch challenge.type {
        case "coop-miles", "h2h-miles": return Distance.text(hundredths: value) + " mi" + usual
        case "coop-days": return "\(min(value, target ?? value)) of \(target ?? value) days"
        case "h2h-days": return value == 1 ? "1 day" : "\(value) days"
        case "wild-streak": return "\(value) in a row"
        default: return "\(value / 60_000) min" + usual
        }
    }

    private func rewards(_ progress: Progress, end: Date) -> [Reward] {
        let atTheEnd = end.addingTimeInterval(-0.001)
        switch progress.outcome {
        case .done: return people.map { Reward(person: $0.key, points: Self.togetherPays, at: progress.doneAt ?? atTheEnd) }
        case .won(let key): return [Reward(person: key, points: Self.winPays, at: atTheEnd)]
        case .tied: return people.map { Reward(person: $0.key, points: Self.tiePays, at: atTheEnd) }
        default: return []
        }
    }
}
