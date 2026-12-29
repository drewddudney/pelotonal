import Foundation

/// The months that go by Apple's active calories: the number on the red Move ring, all day, whatever burned them. Each
/// rider's own iPhone reads its owner's month from Apple Health and shares that one number, through the home's server or
/// the household's iCloud container. The bike has the same rules (CalorieRace.java) and only reads them.
///
/// Walking a mile takes energy in proportion to body weight, so the heavier rider would win with the same walk. A home can
/// let a rider's score count by a percentage (RaceRules.Rule).
public struct MoveMonths: Codable, Equatable, Sendable {
    /// The Event kind the iPhones share their totals with in iCloud. Nobody subscribes to it, so it never alerts.
    public static let eventKind = "calories"
    /// A Watch can hand over the last evening's calories late. A month read this long after it ended is final.
    static let settling: TimeInterval = 6 * 3600

    /// One rider's month, as their own iPhone last read it.
    public struct Total: Codable, Equatable, Sendable {
        public let rider: Rider
        /// "2027-01", in the home's time zone.
        public let month: String
        /// Apple's own number, before the rider's percentage.
        public let calories: Int64
        public let read: Date

        /// Nil for anything that can't be a month of calories. Zero isn't shared: Health answers the same way when
        /// reading isn't allowed.
        public init?(rider: Rider, month: String, calories: Int64, read: Date) {
            guard rider.isAssigned, Challenges.YearMonth(month)?.description == month, (1...1_000_000).contains(calories),
                  let stamp = Int64(exactly: (read.timeIntervalSince1970 * 1000).rounded()), stamp > 0 else { return nil }
            self.rider = rider; self.month = month; self.calories = calories; self.read = read
        }

        public init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            guard let reading = try Self(rider: fields.decode(Rider.self, forKey: .rider),
                                         month: fields.decode(String.self, forKey: .month),
                                         calories: fields.decode(Int64.self, forKey: .calories),
                                         read: fields.decode(Date.self, forKey: .read)) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid monthly calorie reading"))
            }
            self = reading
        }

        /// From the shared Event record: the month is its title and the plain number its body.
        public init?(rider: String?, title: String?, body: String?, at: Date?) {
            guard let rider = rider.flatMap(Rider.init(rawValue:)), let title, let calories = body.flatMap({ Int64($0) }), let at else { return nil }
            self.init(rider: rider, month: title, calories: calories, read: at)
        }

        /// Read after the month had ended and the Watch had time to hand everything over.
        public var isFinal: Bool {
            guard let next = Challenges.YearMonth(month)?.plusMonths(1) else { return false }
            return read >= Challenges.date(Challenges.startMs(next.firstDay)).addingTimeInterval(MoveMonths.settling)
        }
    }

    public private(set) var totals: [Total] = []

    public init(_ totals: [Total] = []) { merge(totals) }

    /// One unreadable reading must not cost the household its other months, settings or rides.
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        self.init(try fields.decode([Lenient<Total>].self, forKey: .totals).compactMap(\.value))
    }

    /// Keeps the newest reading of each rider's month.
    public mutating func merge(_ more: [Total]) {
        for total in more {
            if let index = totals.firstIndex(where: { $0.rider == total.rider && $0.month == total.month }) {
                if total.read > totals[index].read { totals[index] = total }
            } else {
                totals.append(total)
            }
        }
    }

    public static func month(of date: Date) -> String { Challenges.YearMonth(containing: date).description }

    public func total(_ rider: Rider, in month: String) -> Total? {
        totals.first { $0.rider == rider && $0.month == month }
    }

    /// "8,039"
    public static func text(_ calories: Int64) -> String {
        max(0, calories).formatted(.number.locale(Locale(identifier: "en_US")))
    }

    // MARK: The lead

    /// The alert to send when `new` just put its rider ahead of the other one: they were level or behind before it.
    /// Nothing on a month's first day, when the lead changes with every walk to the kitchen.
    public func overtaking(_ new: Total, riders: [Rider], race: RaceRules) -> (id: String, title: String, body: String)? {
        let day = Challenges.civil(Challenges.day(Challenges.ms(new.read))), rule = race.rule(on: new.read)
        guard rule.counts == .move, new.month == Self.month(of: new.read), day.day > 1, riders.count == 2,
              let other = riders.first(where: { $0 != new.rider }), riders.contains(new.rider),
              let old = total(new.rider, in: new.month), old.read < new.read,
              let theirs = total(other, in: new.month) else { return nil }
        let rival = rule.share(theirs.calories, for: other)
        let gap = rule.share(new.calories, for: new.rider) - rival
        guard gap > 0, rule.share(old.calories, for: new.rider) <= rival else { return nil }
        let left = Prize.daysLeft(now: new.read)
        let month = new.read.formatted(Date.FormatStyle(locale: Locale(identifier: "en_US"), timeZone: HomeTime.zone).month(.wide))
        let body = "Up \(Self.text(gap)) cal on \(other.name) in \(month) · "
            + (left == 0 ? "last day" : "\(left) day\(left == 1 ? "" : "s") left")
            + (rule.dollars > 0 ? " · $\(rule.dollars) on the line" : "")
        // One a day per rider, however often two close numbers trade places.
        let date = String(format: "%04d-%02d-%02d", day.year, day.month, day.day)
        return ("event-lead-\(date)-\(new.rider.rawValue)", "\(new.rider.name) takes the lead", body)
    }
}
