import Foundation

/// What goes into Apple Health. The app does the saving; everything that decides is here, where it can be tested.
public enum HealthExport {
    /// One workout for Health.
    public struct Item: Equatable, Sendable {
        public enum Kind: Sendable { case lift, ride }
        public let kind: Kind
        /// Stays the same for the same workout, so Health never gets it twice, even after the app was deleted.
        public let id: String
        public let title: String
        public let span: DateInterval
        public let calories: Double?
        public let meters: Double?
        public let averageHeart: Double?
        public let maxHeart: Double?
        public let pounds: Double?
    }

    public static func id(lift: String, of person: String) -> String { "org.homegym.lift.\(person).\(lift)" }
    public static func id(ride: String, of person: String) -> String { "org.homegym.ride.\(person).\(ride)" }

    /// The lifts and rides still to save, oldest first. One is left out when another workout in Health already covers half
    /// of it, usually the one a watch recorded: nobody's calories count twice.
    public static func waiting<Workout>(_ workouts: [Workout], span: (Workout) -> DateInterval?, isSaved: (Workout) -> Bool,
                                        existing: [DateInterval], now: Date) -> [Workout] {
        var taken = existing
        return workouts.compactMap { workout in span(workout).map { (workout, $0) } }
            .sorted { $0.1.start < $1.1.start }
            .filter { workout, span in
                guard !isSaved(workout), span.end <= now, (60...21_600).contains(span.duration) else { return false }
                let covered = taken.reduce(0) { $0 + (span.intersection(with: $1)?.duration ?? 0) }
                guard covered < span.duration / 2 else { return false }
                taken.append(span)
                return true
            }
            .map(\.0)
    }

    public static func span(_ lift: GymActivity) -> DateInterval? {
        guard lift.hasSets, let start = lift.start, let end = lift.end, start < end else { return nil }
        return DateInterval(start: start, end: end)
    }
    public static func span(_ ride: Ride) -> DateInterval? { ride.calories == nil ? nil : DateInterval(start: ride.start, end: ride.completedAt) }

    /// Values nobody can reach are left out instead of saved.
    private static func sane(_ value: Double?, _ range: ClosedRange<Double>) -> Double? { value.flatMap { range.contains($0) ? $0 : nil } }

    public static func item(_ lift: GymActivityDetail, of person: String) -> Item? {
        guard let start = lift.start, let end = lift.end, start < end else { return nil }
        return Item(kind: .lift, id: id(lift: lift.id, of: person), title: lift.title, span: DateInterval(start: start, end: end),
                    calories: sane(lift.calories, 0.5...3000), meters: nil,
                    averageHeart: sane(lift.heartRateSummary?.avgBpm, 30...240), maxHeart: sane(lift.heartRateSummary?.maxBpm, 30...240),
                    pounds: sane(lift.volumeLb, 1...1_000_000))
    }
    public static func item(_ ride: Ride) -> Item? {
        guard let span = span(ride) else { return nil }
        return Item(kind: .ride, id: id(ride: ride.id, of: ride.rider), title: ride.name, span: span, calories: ride.calories, meters: ride.meters,
                    averageHeart: ride.averageHeart.map(Double.init), maxHeart: ride.maxHeart.map(Double.init), pounds: nil)
    }
}
