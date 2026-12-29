import Foundation

/// A lift counts from its first minute to its last, however late the watch came in.
///
/// The watch may reach the Tonal only for the last part of a lift; the time and the calories should still be the whole
/// lift's. So when the watch's workout covers only a part of it, the watch replaces it by one over the whole lift
/// (`LiftHealth` on the watch does the HealthKit part; only the app that saved a workout may delete it). It learns the
/// whole lift from the Tonal, which says since when its workout is open, and in any case from the iPhone, which reads it
/// from the home server once the Tonal has saved it (`WholeLift.messageKey`).
///
/// The minutes the watch missed get the calories per minute of the minutes it measured. Nothing measured is dropped.
public struct WholeLift: Codable, Equatable, Sendable {
    /// iPhone to watch: a lift the home server has.
    public static let messageKey = "wholeLift"
    /// Watch to iPhone: Health has all of it now (`Done`).
    public static let doneKey = "wholeLiftDone"
    /// Marks the workout that replaced a part (metadata, true).
    public static let metadataKey = "HomeGymWholeLift"

    /// The server's id of the lift; empty when only the Tonal told of it.
    public var id: String
    public var rider: Rider
    public var start: Date
    public var end: Date

    public init(id: String, rider: Rider, start: Date, end: Date) {
        self.id = id; self.rider = rider; self.start = start; self.end = end
    }

    /// The watch's answer.
    public struct Done: Codable, Equatable, Sendable {
        public var id: String
        /// What the whole lift has in Health now, when a part was replaced; nil when nothing had to be.
        public var kcal: Double?
        public init(id: String, kcal: Double?) { self.id = id; self.kcal = kcal }
    }

    /// Health's identifier for the replacement: the same lift never gets two.
    public var syncIdentifier: String { "homegym-whole-lift-\(rider.rawValue)-\(Int(start.timeIntervalSince1970))" }

    /// How far back the iPhone tells the watch of lifts it may have recorded only in part.
    public static let lookBack: TimeInterval = 3 * 86_400
    /// A partner who joins later has this long to begin a first set and still counts from the workout's start.
    static let late: TimeInterval = 10 * 60

    /// The lift as the server has it, for the person who did it. The server lets a partner who joined in the middle begin
    /// with the workout; the first set tells when they really did.
    public static func from(_ lift: GymActivity, detail: GymActivityDetail, rider: Rider, now: Date) -> WholeLift? {
        guard TonalHealthExport.recordedAtHome(lift), let span = TonalHealthExport.span(lift, now: now) else { return nil }
        var start = span.start
        if let first = detail.movements.flatMap(\.sets).compactMap(\.start).min(), first.timeIntervalSince(start) > late, first < span.end {
            start = first.addingTimeInterval(-60)
        }
        return WholeLift(id: lift.id, rider: rider, start: start, end: span.end)
    }

    // MARK: What the watch missed

    /// Less than this is the watch starting and stopping a little apart from the Tonal.
    public static let slack: TimeInterval = 90
    /// Measured for less than this, the minutes say nothing about the rest yet.
    static let telling: TimeInterval = 5 * 60
    /// Kilocalories a minute a lift can cost.
    static let possible: ClosedRange<Double> = 0.5...20

    /// Kilocalories a minute of what was measured, or `usual` (this person's lifts before) while that is too little to go by.
    public static func rate(kcal: Double?, seconds: Double, usual: Double?) -> Double? {
        if let kcal, seconds >= telling, possible.contains(kcal / (seconds / 60)) { return kcal / (seconds / 60) }
        return usual.flatMap { possible.contains($0) ? $0 : nil }
    }
    /// The calories of the whole time: what was measured, and the minutes missed at the same rate.
    public static func kcal(measured: Double?, over seconds: Double, missed: Double, usual: Double?) -> Double? {
        guard missed > 0, let rate = rate(kcal: measured, seconds: seconds, usual: usual) else { return measured }
        return (measured ?? 0) + missed / 60 * rate
    }

    /// A lift the Tonal says it has open since `began`: when this workout should have begun. Nil when that is just now, or
    /// can't be (a clock that is off, a workout nobody closed).
    public static func missedStart(began: Date?, now: Date) -> Date? {
        guard let began, now.timeIntervalSince(began) > slack, now.timeIntervalSince(began) < TonalHealthExport.longestLift else { return nil }
        return began
    }

    /// One of the watch's own workouts in Health.
    public struct Part: Equatable, Sendable {
        public var id: UUID
        public var start: Date
        public var end: Date
        /// Without the pauses.
        public var seconds: Double
        public var kcal: Double?
        /// It already is a replacement (`metadataKey`).
        public var whole: Bool
        public init(id: UUID, start: Date, end: Date, seconds: Double, kcal: Double?, whole: Bool) {
            self.id = id; self.start = start; self.end = end; self.seconds = seconds; self.kcal = kcal; self.whole = whole
        }
    }

    public enum Step: Equatable, Sendable {
        /// The watch has no workout of this lift, or one that covers it: leave everything as it is.
        case nothing
        /// Save one workout over `start`–`end` with `kcal`, then delete these.
        case replace(start: Date, end: Date, kcal: Double?, parts: [UUID])
        /// The whole one is there; these were left over when the last attempt was interrupted.
        case delete([UUID])
    }

    /// What to do about this lift, given the watch's own strength workouts around it.
    public func step(_ all: [Part], usual: Double?) -> Step {
        let span = DateInterval(start: start, end: end)
        // Only a workout that lies in this lift for the most part is a part of it.
        let parts = all.filter {
            let own = DateInterval(start: $0.start, end: max($0.start, $0.end))
            return own.duration > 0 && (span.intersection(with: own)?.duration ?? 0) >= own.duration / 2
        }.sorted { $0.start < $1.start }
        guard let first = parts.first else { return .nothing }
        if let whole = parts.first(where: \.whole) {
            let left = parts.filter { !$0.whole && $0.start >= whole.start.addingTimeInterval(-1) && $0.end <= whole.end.addingTimeInterval(1) }
            return left.isEmpty ? .nothing : .delete(left.map(\.id))
        }
        var covered = 0.0, until = span.start
        for part in parts {
            let from = max(part.start, until), to = min(part.end, span.end)
            if to > from { covered += to.timeIntervalSince(from); until = to }
        }
        let missed = span.duration - covered
        guard missed > Self.slack else { return .nothing }
        let measured = parts.compactMap(\.kcal)
        let kcal = Self.kcal(measured: measured.isEmpty ? nil : measured.reduce(0, +), over: parts.reduce(0) { $0 + $1.seconds },
                             missed: missed, usual: usual)
        return .replace(start: min(span.start, first.start), end: max(span.end, parts.map(\.end).max() ?? span.end),
                        kcal: kcal, parts: parts.map(\.id))
    }
}
