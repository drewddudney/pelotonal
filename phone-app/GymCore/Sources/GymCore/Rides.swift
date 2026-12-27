import Foundation

/// One saved bike ride. Every figure comes from the bike's own readings; what it didn't measure is nil or 0.
public struct Ride: Codable, Equatable, Identifiable, Hashable, Sendable {
    public var id: String
    /// The person's key.
    public var rider: String
    public var completedAt: Date
    public var durationMs: Int64
    public var measuredMs: Int64?
    public var workJoules: Double?
    public var distanceMeters: Double?
    public var averageCadence: Double?
    public var maxWatts: Double?
    public var averageHeart: Int?
    public var maxHeart: Int?
    /// Milliseconds in heart rate zones 1 to 5.
    public var zoneMs: [Int64]?
    public var title: String?

    public init(id: String, rider: String, completedAt: Date, durationMs: Int64, measuredMs: Int64? = nil, workJoules: Double? = nil,
                distanceMeters: Double? = nil, averageHeart: Int? = nil, maxHeart: Int? = nil, zoneMs: [Int64]? = nil, title: String? = nil) {
        self.id = id; self.rider = rider; self.completedAt = completedAt; self.durationMs = durationMs; self.measuredMs = measuredMs
        self.workJoules = workJoules; self.distanceMeters = distanceMeters; self.averageHeart = averageHeart; self.maxHeart = maxHeart
        self.zoneMs = zoneMs; self.title = title
    }

    public var name: String { title.flatMap { $0.isEmpty ? nil : $0 } ?? "Ride" }
    public var seconds: Double { Double(durationMs) / 1000 }
    public var start: Date { completedAt.addingTimeInterval(-seconds) }

    static let day: Int64 = 86_400_000

    /// Finished, and as long as a ride can be.
    public func counts(at now: Date) -> Bool {
        !id.isEmpty && (1000...Self.day).contains(durationMs) && completedAt.timeIntervalSince1970 > 0 && completedAt <= now
    }

    /// The seconds with readings, or nil when they can't be right.
    private var measuredSeconds: Double? {
        guard let measuredMs, measuredMs > 0, measuredMs <= durationMs + 2000 else { return nil }
        return Double(measuredMs) / 1000
    }
    public var work: Double? {
        guard let workJoules, let seconds = measuredSeconds, (0...seconds * Effort.mostWatts).contains(workJoules) else { return nil }
        return workJoules
    }
    public var meters: Double? {
        guard let distanceMeters, distanceMeters > 0, let seconds = measuredSeconds,
              distanceMeters <= seconds * Distance.fastest + 1 else { return nil }
        return distanceMeters
    }
    public var averageWatts: Double? { work.flatMap { work in measuredSeconds.map { work / $0 } } }
    public var calories: Double? { work.flatMap { $0 > 0 ? Effort.calories(joules: $0) : nil } }
    public var zones: [Int64]? { ZonePoints.checked(zoneMs, durationMs: durationMs) }
    /// Hundredths of a point.
    public var points: Int64 { ZonePoints.of(zoneMs, durationMs: durationMs) }
}

public enum Effort {
    static let mostWatts = 2500.0
    /// About 24% of the energy from food reaches the pedals, and a kilocalorie is 4184 joules.
    public static func calories(joules: Double) -> Double { joules.isFinite && joules > 0 ? joules / 4184 / 0.24 : 0 }
}

/// Miles, counted in hundredths wherever they decide something.
public enum Distance {
    public static let metersPerMile = 1609.344
    /// Meters a second at the highest power a ride can hold. The server uses the same ceiling.
    static let fastest = 23.13
    public static func hundredths(_ meters: Double) -> Int64 { Int64((meters / 16.09344).rounded()) }
    public static func text(hundredths: Int64) -> String {
        let h = max(0, hundredths)
        if h >= 10_000 { let tenths = (h + 5) / 10; return "\(tenths / 10).\(tenths % 10)" }
        return String(format: "%lld.%02lld", h / 100, h % 100)
    }
    public static func text(_ meters: Double) -> String { text(hundredths: hundredths(meters)) }
}

/// Points for time in a heart rate zone. They decide the monthly race, so whole numbers are used until the end.
public enum ZonePoints {
    /// Quarter points a minute in zones 1 to 5.
    static let quarters: [Int64] = [2, 3, 4, 8, 12]
    public static let perMinute = quarters.map { Double($0) / 4 }

    /// The five zones when they fit into the ride, with two seconds to spare.
    static func checked(_ zones: [Int64]?, durationMs: Int64) -> [Int64]? {
        guard let zones, zones.count == quarters.count, (1...Ride.day).contains(durationMs) else { return nil }
        var left = durationMs + 2000
        for zone in zones {
            guard (0...left).contains(zone) else { return nil }
            left -= zone
        }
        return zones
    }

    /// Every recorded millisecond counts. A ride is rounded once, to hundredths.
    static func of(_ zones: [Int64]?, durationMs: Int64) -> Int64 {
        guard let zones = checked(zones, durationMs: durationMs) else { return 0 }
        return (zip(zones, quarters).reduce(0) { $0 + $1.0 * $1.1 } + 1200) / 2400
    }

    public static func text(_ hundredths: Int64) -> String {
        (Decimal(max(0, hundredths)) / 100).formatted(.number.precision(.fractionLength(0...2)))
    }
}

/// One page of `/v1/rides`.
struct RidePage: Decodable {
    struct Settings: Decodable {
        var goalMinutes: [String: Int]?
        var fundName: [String: String]?
        var fundTarget: [String: Int]?
        var prizeStartMonth: String?
        var monthlyDollars: Int?
    }
    var settings: Settings?
    var total: Int?
    var offset: Int?
    var items: [Ride]
}

/// Every ride of the household and what it plays for.
public struct RideBook: Equatable, Sendable {
    /// Newest first.
    public let rides: [Ride]
    /// Minutes a week each person wants to ride.
    public let goalMinutes: [String: Int]
    /// What each person saves the prize for, and how much it takes.
    public let fundName: [String: String]
    public let fundTarget: [String: Int]
    /// The prize for a month, and the first month that has one. Nil without a prize.
    public let monthlyDollars: Int?
    public let firstPrizeMonth: Date?
    public let calendar: HouseholdCalendar

    public init(rides: [Ride], calendar: HouseholdCalendar, monthlyDollars: Int? = nil, firstPrizeMonth: Date? = nil) {
        self.rides = rides; self.calendar = calendar
        self.monthlyDollars = monthlyDollars; self.firstPrizeMonth = firstPrizeMonth
        goalMinutes = [:]; fundName = [:]; fundTarget = [:]
    }

    init(rides: [Ride], settings: RidePage.Settings, calendar: HouseholdCalendar) {
        self.rides = rides
        self.calendar = calendar
        goalMinutes = settings.goalMinutes?.filter { (1...10_080).contains($0.value) } ?? [:]
        fundName = settings.fundName?.filter { !$0.value.isEmpty } ?? [:]
        fundTarget = settings.fundTarget?.filter { $0.value > 0 } ?? [:]
        monthlyDollars = settings.monthlyDollars.flatMap { (1...1_000_000).contains($0) ? $0 : nil }
        firstPrizeMonth = settings.prizeStartMonth.flatMap(calendar.month)
    }

    public func rides(of person: String) -> [Ride] { rides.filter { $0.rider == person } }

    public func prize(for month: Date) -> Int {
        guard let monthlyDollars, let firstPrizeMonth, month >= firstPrizeMonth else { return 0 }
        return monthlyDollars
    }
}

/// What one person rode between two moments.
public struct RideTotals: Equatable, Sendable {
    public private(set) var rides = 0
    public private(set) var minutes = 0
    public private(set) var meters = 0.0
    public private(set) var calories = 0.0
    public private(set) var farthest: Ride?

    public init(_ person: String, in book: RideBook, since: Date = .distantPast) {
        var ms: Int64 = 0
        for ride in book.rides where ride.rider == person && ride.completedAt >= since {
            rides += 1
            ms += ride.durationMs
            calories += ride.calories ?? 0
            if let distance = ride.meters {
                meters += distance
                if distance > (farthest?.meters ?? 0) { farthest = ride }
            }
        }
        minutes = Int(ms / 60_000)
    }
}
