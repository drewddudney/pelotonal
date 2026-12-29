import Foundation

/// Which Tonal lifts go to the phone owner's Apple Health, and what each one carries. The iPhone app does the
/// HealthKit part (`TonalHealthSync`); everything that decides lives here so it can be tested.
///
/// Only lifts recorded at home go in, no history imported from Tonal's cloud. The server says which those are
/// (`GymActivity.source`) or lists them without their sets. A server that has since got the sets of the old history too
/// changes nothing: what the first pass left out stays out (`since`).
///
/// Each lift becomes one traditional strength workout (indoor) over the Tonal's start and end, with the Tonal's
/// calories as active energy. Heart rate (average and max, when the Tonal had it), volume and reps go in as metadata;
/// no heart-rate samples are made up.
public enum TonalHealthExport {
    /// Health's sync identifier for a lift: the same lift is never saved twice, even after reinstalling the app.
    public static func syncIdentifier(_ activityId: String) -> String { "homegym-tonal-" + activityId }

    /// Marks what the iPhone saved of the Tonal's history (metadata: whose, and the server's id of the lift).
    public static let activityKey = "HomeGymTonalActivityID"

    /// The longest a real lift runs; anything longer is a row the Tonal never closed properly.
    public static let longestLift: TimeInterval = 6 * 3600
    /// The shortest worth saving.
    public static let shortestLift: TimeInterval = 60

    /// The lift's time in Health: both ends known, finished, one minute to six hours.
    public static func span(_ lift: GymActivity, now: Date) -> DateInterval? {
        guard let start = lift.start, let end = lift.end, end <= now, end.timeIntervalSince(start) >= shortestLift,
              end.timeIntervalSince(start) <= longestLift else { return nil }
        return DateInterval(start: start, end: end)
    }

    /// Whether a lift was recorded at home rather than imported from Tonal's cloud.
    public static func recordedAtHome(_ lift: GymActivity) -> Bool { lift.hasSets && lift.source != "imported" }

    /// From when on a pass looks for lifts. The first one takes them all; what is older than the ones after it was left out
    /// for a reason. A first pass that never got to its end began with the oldest it wanted.
    public static func since(horizon: Date?, saved: Set<String>, in lifts: [GymActivity]) -> Date? {
        horizon ?? lifts.lazy.filter { saved.contains($0.id) }.compactMap(\.start).min()
    }

    public static func candidateSpan(_ lift: GymActivity, saved: Set<String>, since: Date? = nil, now: Date) -> DateInterval? {
        guard recordedAtHome(lift), !lift.id.isEmpty, !saved.contains(lift.id), let span = span(lift, now: now),
              since.map({ span.start >= $0 }) ?? true else { return nil }
        return span
    }

    /// The lifts still to save, oldest first: only lifts recorded at home. A lift is skipped when it's already saved, or
    /// when another workout already in Health covers at least half of it (the watch's "Lift on the Tonal" workout, or the
    /// Tonal app's own export), or a lift picked earlier in this pass does (a duplicate row), so calories are never
    /// counted twice. `watch`: the lifts our watch recorded. One of those that covers any of the lift is enough, the watch
    /// makes it whole itself (`WholeLift`).
    public static func pending(_ lifts: [GymActivity], saved: Set<String>, existingWorkouts: [DateInterval], watch: [DateInterval] = [],
                               since: Date? = nil, now: Date) -> [GymActivity] {
        let ordered = lifts.compactMap { lift -> (GymActivity, DateInterval)? in
            guard let interval = candidateSpan(lift, saved: saved, since: since, now: now) else { return nil }
            return (lift, interval)
        }.sorted { $0.1.start < $1.1.start }
        guard !ordered.isEmpty else { return [] }

        let coverage = WorkoutCoverage(existingWorkouts, checks: ordered.count)
        var seen = Set<String>()
        var accepted: [DateInterval] = []
        var out: [GymActivity] = []
        for (lift, span) in ordered {
            guard seen.insert(lift.id).inserted else { continue }
            // Candidates are oldest first, so an expired interval can never overlap another lift.
            accepted.removeAll { $0.end <= span.start }
            guard !coverage.coversHalf(of: span, including: accepted) else { continue }
            guard !watch.contains(where: { (span.intersection(with: $0)?.duration ?? 0) >= shortestLift }) else { continue }
            out.append(lift)
            accepted.append(span)
        }
        return out
    }

    /// What one lift puts in Health.
    public struct Record: Equatable, Sendable {
        public var activityId: String
        public var title: String
        public var start: Date
        public var end: Date
        /// Active energy, kilocalories.
        public var activeKcal: Double?
        public var averageHeartRate: Double?
        public var maxHeartRate: Double?
        public var volumeLb: Double?
        public var reps: Double?
        public var syncIdentifier: String { TonalHealthExport.syncIdentifier(activityId) }
    }

    /// The record for a lift, from its detail (calories and heart rate are only there). Values outside what a person
    /// can do are left out rather than saved: calories 0 or over 3,000, heart rate outside 30–240.
    public static func record(_ lift: GymActivity, detail: GymActivityDetail?, now: Date) -> Record? {
        guard let span = span(lift, now: now) else { return nil }
        func plausible(_ value: Double?, _ range: ClosedRange<Double>) -> Double? {
            guard let value, value.isFinite, range.contains(value) else { return nil }
            return value
        }
        let heart = detail?.pulse
        var average = plausible(heart?.avg, 30...240)
        var top = plausible(heart?.max, 30...240)
        if let a = average, let m = top, m < a { average = nil; top = nil }
        let title = (detail?.title ?? lift.title).trimmingCharacters(in: .whitespacesAndNewlines)
        return Record(activityId: lift.id, title: title.isEmpty ? "Tonal workout" : title, start: span.start, end: span.end,
                      activeKcal: plausible(detail?.calories, 0.5...3000),
                      averageHeartRate: average, maxHeartRate: top,
                      volumeLb: plausible(detail?.volumeLb ?? lift.volumeLb, 0...1_000_000),
                      reps: plausible(detail?.reps ?? lift.reps, 0...100_000))
    }

    /// Paging the history, newest first: whether another (older) page is needed. A page with no lift recorded at home
    /// ends it (everything older is imported cloud history); a first pass (`horizon` nil) otherwise reads on, later
    /// passes stop once a page reaches back past the horizon.
    public static func needsOlderPage(_ page: [GymActivity], limit: Int, horizon: Date?) -> Bool {
        guard page.count >= limit, page.contains(where: recordedAtHome) else { return false }
        guard let horizon else { return true }
        let oldest = page.compactMap(\.start).min() ?? .distantFuture
        return oldest >= horizon
    }

    /// The lifts this app saved to Health earlier from the imported cloud history (the old "whole history" first pass):
    /// `ownSaved` is every Pelotonal Tonal workout in Health (lift id), `cloudLifts` every lift the server lists that was NOT
    /// recorded at home, from a read of the whole list. Only ids on both lists come back, so a lift recorded at home,
    /// an id the server no longer lists, the watch's workouts, rides and the Tonal app's own export never do.
    /// `known`: the ones found before, for a server that no longer tells them apart.
    public static func savedFromCloudHistory(ownSaved: [String], cloudLifts: Set<String>, known: [String] = []) -> [String] {
        Array(Set(ownSaved).intersection(cloudLifts.union(known))).sorted()
    }

    /// Where the next pass can stop: a week before the newest lift this pass read, so a lift the Tonal uploads a little
    /// late is still picked up.
    public static func nextHorizon(after lifts: [GymActivity]) -> Date? {
        lifts.compactMap(\.start).max().map { $0.addingTimeInterval(-7 * 86_400) }
    }
}
