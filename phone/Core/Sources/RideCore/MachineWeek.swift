import Foundation

/// One person's week over every machine of the gym (companion 2.4, `GET /v1/week`), Monday to Sunday in the gym's time
/// zone. Words and numbers come ready made, so a machine this app has never heard of needs no new app.
public struct MachineWeek: Codable, Equatable, Sendable {
    public struct Total: Codable, Equatable, Sendable {
        public var sessions: Int
        public var minutes: Int
        public var activeDays: Int
        public var streakWeeks: Int?
    }
    /// "12.4K lb lifted": the two machines used most, then the active days.
    public struct Figure: Codable, Equatable, Sendable {
        public var value: Double
        public var text: String
        public var word: String
        public var kind: String?
    }
    public struct Kind: Codable, Equatable, Identifiable, Sendable {
        public var kind: String
        public var sessions: Int
        public var minutes: Int
        public var metrics: [String: Double]?
        public var goalMinutes: Int?
        public var id: String { kind }
    }
    public struct Day: Codable, Equatable, Identifiable, Sendable {
        /// "2026-12-10"
        public var date: String
        public var kinds: [String]
        public var minutes: Int
        public var id: String { date }
    }
    public struct Session: Codable, Equatable, Identifiable, Sendable {
        public var kind: String
        public var id: String
        public var title: String
        /// An ISO time, or only the day ("2026-12-08") when the gym doesn't know the hour.
        public var at: String
        public var minutes: Int
        /// "46 min", "15.4 mi", "174 W".
        public var facts: [String]
        public var date: Date? { HomeGymDecoding.parseDate(at) }
        /// The day it was, for sorting beside sessions that have an hour.
        public func date(in zone: TimeZone) -> Date? {
            if let date { return date }
            let parts = at.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3 else { return nil }
            return LiftWeek.calendar(zone).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        }
    }

    public var total: Total
    public var figures: [Figure]
    public var kinds: [Kind]
    /// Always seven.
    public var days: [Day]
    /// The newest first, ten at most.
    public var recent: [Session]
    /// How each machine is drawn. A missing table still lets the week use its usual fallback marks.
    public var marks: [String: String] {
        get { reportedMarks ?? [:] }
        set { reportedMarks = newValue }
    }
    private var reportedMarks: [String: String]?

    /// Only a readable table can say a machine is absent. An explicit empty table means an empty gym.
    public func hasMachine(_ kind: String) -> Bool? {
        reportedMarks.map { $0[kind] != nil }
    }

    public func mark(_ kind: String) -> WeekMark { WeekMark(marks[kind]) }
    /// What a workout on it is called where one word has to do: "Run".
    public func word(_ kind: String) -> String {
        switch marks[kind] {
        case "lift": return "Lift"
        case "ride": return "Ride"
        case "walk": return "Walk"
        case "run": return "Run"
        case "row": return "Row"
        default: return "Workout"
        }
    }

    /// Only what these machines didn't do. The app knows its lifts and rides better than this summary; Home adds the
    /// rest to its own week.
    public func beyond(_ known: Set<String> = MachineWeek.ownSources) -> (days: [Day], recent: [Session]) {
        (days.map { day in
            var day = day
            day.kinds.removeAll(where: known.contains)
            return day
        }, recent.filter { !known.contains($0.kind) })
    }
    /// The machines whose workouts the app reads itself.
    public static let ownSources: Set<String> = ["tonal", "peloton-bike"]

    /// Which machines have a figure on Home, in this order: the ones the server chose (the two used most), and one it has
    /// never heard of although the app has its workouts (`own`), such as a bike nobody has paired with this gym yet.
    /// Without a word from the server the two the app reads itself.
    public static func figured(_ week: MachineWeek?, own: Set<String>) -> [String] {
        let both = ["tonal", "peloton-bike"]
        guard let week else { return both }
        // A missing or unreadable list of figures still leaves the machine list and our own history.
        guard !week.figures.isEmpty else {
            return both.filter { own.contains($0) || week.hasMachine($0) != false }
        }
        let named = week.figures.compactMap(\.kind)
        return named + both.filter { own.contains($0) && !named.contains($0) && week.hasMachine($0) != true }
    }

    /// Home formats pounds and minutes as whole numbers. A missing or unusable reading stays unknown.
    public func reportedValue(for kind: String) -> Double? {
        guard let figure = figures.first(where: { $0.kind == kind && $0.text != "—" }),
              figure.value >= 0, Int(exactly: figure.value.rounded()) != nil else { return nil }
        return figure.value
    }

    private enum CodingKeys: String, CodingKey {
        case total, figures, kinds, days, recent
        case reportedMarks = "marks"
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        total = try fields.decode(Total.self, forKey: .total)
        days = try fields.decode([Day].self, forKey: .days)
        // A list this app can't read stays empty; the week itself still shows.
        figures = (try? fields.decode([Figure].self, forKey: .figures)) ?? []
        kinds = (try? fields.decode([Kind].self, forKey: .kinds)) ?? []
        recent = (try? fields.decode([Session].self, forKey: .recent)) ?? []
        reportedMarks = try? fields.decode([String: String].self, forKey: .reportedMarks)
    }
}

/// The answer of `GET /v1/week`: everybody this login may read, by profile key.
public struct MachineWeeks: Codable, Equatable, Sendable {
    public var version: Int
    public var people: [String: MachineWeek]
}

/// How a day of the week strip marks a workout, the same on every device: a ride is an open ring (a wheel), a lift and
/// anything else a filled dot.
public enum WeekMark: Hashable, Sendable {
    case dot, ring
    public init(_ word: String?) { self = word == "ride" ? .ring : .dot }
}

extension HomeGymClient {
    /// Only when `GymMe.gym` is true: an older companion has no such route.
    public func weeks() async throws -> MachineWeeks { try await get("/v1/week") }
}
