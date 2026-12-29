import Foundation

/// The race between a home's riders, as it is set there: who races, and by which rule each month went. There is none until
/// somebody turns one on. A month keeps the rule it was raced by, so no result of a month that's over moves.
/// The bike has the same rules (Race.java) and can turn a race on itself; the phone only follows what the home's server says.
public struct RaceRules: Equatable, Sendable {
    /// What a month goes by, named as on the server and the bike. `calories` are the rides' own, worked out from their
    /// power; `move` are Apple's active calories of the whole day, which only each rider's iPhone can count.
    public enum Counts: String, Codable, CaseIterable, Sendable { case distance, calories, time, rides, points, move }

    /// How the months from `from` on are decided, until the next rule.
    public struct Rule: Equatable, Sendable {
        /// The first month it holds for; nil for every month back to the first ride.
        public let from: Challenges.YearMonth?
        /// Nil: nobody races.
        public let counts: Counts?
        /// Three challenges a week, for two riders.
        public let challenges: Bool
        /// What a month's winner gets, in whole dollars. 0 is a race that pays nothing.
        public let dollars: Int
        /// How much of somebody's score counts, by profile key. Who isn't listed counts in full.
        public let percent: [String: Int]

        static let none = Rule(counts: nil)

        public init(from: Challenges.YearMonth? = nil, counts: Counts?, challenges: Bool = false, dollars: Int = 0, percent: [String: Int] = [:]) {
            self.from = from
            self.counts = counts
            self.challenges = challenges && counts != nil
            self.dollars = counts == nil || !(1...1_000_000).contains(dollars) ? 0 : dollars
            self.percent = percent.filter { (1..<100).contains($0.value) }
        }

        public var isOn: Bool { counts != nil }
        /// Whole-number arithmetic, half up, so that the bike, the phones and the server always agree.
        public func share(_ score: Int64, for rider: Rider) -> Int64 { (max(0, score) * Int64(percent[rider.profileKey] ?? 100) + 50) / 100 }
        /// "0.95", or nil when everything counts.
        public func multiplier(_ rider: Rider) -> String? {
            percent[rider.profileKey].map { String(format: "%d.%02d", $0 / 100, $0 % 100) }
        }
        /// Challenges add to a race for miles or for points, and to no other.
        public var paysBonus: Bool { challenges && (counts == .distance || counts == .points) }
        /// A challenge bonus, kept in hundredths of a mile, in what this month counts.
        public func bonus(_ hundredthsMile: Int64) -> Int64 {
            switch counts { case .distance: max(0, hundredthsMile); case .points: max(0, hundredthsMile) * 10; default: 0 }
        }

        func since(_ month: Challenges.YearMonth) -> Rule { Rule(from: month, counts: counts, challenges: challenges, dollars: dollars, percent: percent) }
    }

    /// Oldest first.
    public let rules: [Rule]
    /// The profile keys of everybody in it; nil for the whole home.
    public let riders: [String]?
    /// The Monday the weekly challenges began, where that isn't simply the first one of a month with them.
    public let challengesFrom: Int?

    public static let off = RaceRules(rules: [])

    public init(rules: [Rule], riders: [String]? = nil, challengesFrom: Int? = nil) {
        let raced = rules.contains(where: \.isOn)
        self.rules = !raced ? [] : rules.sorted { a, b in
            guard let second = b.from else { return false }
            return a.from.map { $0 < second } ?? true
        }
        self.riders = raced ? riders : nil
        self.challengesFrom = raced ? challengesFrom : nil
    }
    /// One rule for all months back to the first ride.
    public init(counts: Counts?, challenges: Bool = false, riders: [String]? = nil) {
        self.init(rules: [Rule(counts: counts, challenges: challenges)], riders: riders)
    }

    /// Whether any month at all was or is raced.
    public var isOn: Bool { !rules.isEmpty }
    /// Whether any month has a prize. Without one there's no word about it, and nobody saves for anything.
    public var hasPrizes: Bool { rules.contains { $0.dollars > 0 } }

    public func rule(in month: Challenges.YearMonth) -> Rule { rules.last { $0.from.map { $0 <= month } ?? true } ?? .none }
    public func rule(on date: Date) -> Rule { rule(in: .init(containing: date)) }
    /// The first month that goes by `counts` from `month` on; nil when none does or it goes back to the first ride.
    public func first(_ counts: Counts, from month: Challenges.YearMonth) -> Challenges.YearMonth? {
        rule(in: month).counts == counts ? month : rules.first { $0.counts == counts && $0.from.map { $0 > month } == true }?.from
    }

    /// Whether the week from this Monday has challenges. It goes by its Monday's month, also when a new month begins in it.
    public func hasChallenges(_ monday: Int) -> Bool {
        let day = Challenges.civil(monday)
        return rule(in: .init(year: day.year, month: day.month)).challenges && monday >= challengesFrom ?? .min
    }

    /// The race's first month: its first rule's, or the one of the first ride. Nil while there is none.
    public func start(firstRide: Date?) -> Challenges.YearMonth? {
        guard let first = rules.first(where: \.isOn) else { return nil }
        return first.from ?? firstRide.map(Challenges.YearMonth.init(containing:))
    }

    /// Everybody in the race. Nobody races alone, and a phone that may not see one of them would show another winner than
    /// the bike: to it there is no race.
    public func racers(in roster: [Rider]) -> [Rider] {
        guard isOn else { return [] }
        let racers = riders.map { keys in roster.filter { keys.contains($0.profileKey) } } ?? roster
        return racers.count > 1 && racers.count == riders.map({ Set($0).count }) ?? racers.count ? racers : []
    }

    /// The same race begun in `month`.
    public func starting(in month: Challenges.YearMonth) -> RaceRules {
        guard let oldest = rules.first, oldest.from != month else { return self }
        let earlier = oldest.from.map { month < $0 } == true
        let rest = earlier ? Array(rules.dropFirst()) : rules.filter { $0.from.map { $0 > month } == true }
        return RaceRules(rules: [(earlier ? oldest : rule(in: month)).since(month)] + rest, riders: riders, challengesFrom: challengesFrom)
    }

    func rekeyed(_ key: (String) -> String) -> RaceRules {
        let rules = rules.map { rule in
            Rule(from: rule.from, counts: rule.counts, challenges: rule.challenges, dollars: rule.dollars,
                 percent: Dictionary(rule.percent.map { (key($0.key), $0.value) }, uniquingKeysWith: { first, _ in first }))
        }
        return RaceRules(rules: rules, riders: riders?.map(key), challengesFrom: challengesFrom)
    }
}

/// As the server sends it, and as it is saved here. Something this version doesn't know is a month nobody races, and it
/// never costs anybody their rides.
extension RaceRules: Codable {
    private enum Keys: String, CodingKey { case counts, challenges, riders, months, challengesFrom }

    public init(from decoder: Decoder) throws {
        guard let fields = try? decoder.container(keyedBy: Keys.self) else { self = .off; return }
        var rules: [Rule] = []
        if var months = try? fields.nestedUnkeyedContainer(forKey: .months) {
            while !months.isAtEnd {
                guard let row = try? months.superDecoder() else { break }
                if let rule = try? Rule(from: row) { rules.append(rule) }
            }
        } else if let rule = try? Rule(from: decoder) {
            // A server that sends no months has one rule for all of them.
            rules = [rule]
        }
        self.init(rules: rules, riders: try? fields.decode([String].self, forKey: .riders),
                  challengesFrom: (try? fields.decode(String.self, forKey: .challengesFrom)).flatMap(Challenges.civilDay))
    }

    public func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: Keys.self)
        try fields.encode(rules, forKey: .months)
        try fields.encodeIfPresent(riders, forKey: .riders)
        try fields.encodeIfPresent(challengesFrom.map(Challenges.text), forKey: .challengesFrom)
    }
}

extension RaceRules.Rule: Codable {
    private enum Keys: String, CodingKey { case from, counts, challenges, dollars, percent }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Keys.self)
        var first: Challenges.YearMonth?
        if let text = try fields.decodeIfPresent(String.self, forKey: .from) {
            guard let month = Challenges.YearMonth(text) else {
                throw DecodingError.dataCorruptedError(forKey: .from, in: fields, debugDescription: "Not a month")
            }
            first = month
        }
        let percent = (try? fields.decode([String: Lenient<Int>].self, forKey: .percent))?.compactMapValues(\.value) ?? [:]
        self.init(from: first, counts: (try? fields.decode(String.self, forKey: .counts)).flatMap(RaceRules.Counts.init(rawValue:)),
                  challenges: (try? fields.decode(Bool.self, forKey: .challenges)) ?? false,
                  dollars: (try? fields.decode(Int.self, forKey: .dollars)) ?? 0, percent: percent)
    }

    public func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: Keys.self)
        try fields.encodeIfPresent(from?.description, forKey: .from)
        try fields.encode(counts?.rawValue ?? "none", forKey: .counts)
        try fields.encode(challenges, forKey: .challenges)
        try fields.encode(dollars, forKey: .dollars)
        try fields.encode(percent, forKey: .percent)
    }
}

/// One unreadable value among good ones.
struct Lenient<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

/// Ride time in words, as the bike says it (RideText.hours): "19 h 2 min", "3 h", "45 min", "40 s".
public enum RideTime {
    public static func text(seconds: Int64) -> String {
        let seconds = max(0, seconds), minutes = seconds / 60
        if minutes < 60 { return minutes > 0 ? "\(minutes) min" : "\(seconds) s" }
        return "\((minutes / 60).formatted(.number.locale(Locale(identifier: "en_US")))) h" + (minutes % 60 > 0 ? " \(minutes % 60) min" : "")
    }

    /// By how much `first` leads, as the two totals beside it say it: they stand there in whole minutes, so the lead is
    /// between those (BoardScreen.lead).
    public static func lead(_ first: Int64, _ second: Int64) -> Int64 {
        second >= 60 && first / 60 > second / 60 ? (first / 60 - second / 60) * 60 : max(0, first - second)
    }
}
