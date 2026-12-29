import Foundation

/// A rolling window of completed workouts for one person. Dates are the gym's local days.
/// Health data is intentionally transient. No persistence, export or network representation.
public struct ActivityMix: Sendable {
    /// New exports are prefixed by the server-scoped rider ID. Older seeded profiles wrote bare IDs.
    /// Never treat an empty prefix as a match for a different member's scoped export.
    public static func machineID(from key: String, scopedOwner: String?) -> String? {
        guard !key.isEmpty else { return nil }
        guard let scopedOwner else { return key.contains("/") ? nil : key }
        let prefix = scopedOwner + "/"
        guard key.hasPrefix(prefix), key.count > prefix.count else { return nil }
        return String(key.dropFirst(prefix.count))
    }

    public struct Workout: Identifiable, Sendable {
        public let id: String
        public let kind: String
        public let source: String
        public let title: String
        public let start: Date
        public let end: Date
        public let seconds: Double
        public var pounds: Double?
        public var reps: Double?
        public var sets: Int?
        public var meters: Double?
        public var watts: Double?
        public var calories: Double?
        public let facts: [String]
        /// The machine record whose copy was saved to Health, if known.
        public let exportedID: String?

        public init(id: String, kind: String, source: String, title: String, start: Date, end: Date,
                    seconds: Double, pounds: Double? = nil, reps: Double? = nil, sets: Int? = nil,
                    meters: Double? = nil, watts: Double? = nil, calories: Double? = nil,
                    facts: [String] = [], exportedID: String? = nil) {
            self.id = id
            self.kind = kind
            self.source = source
            self.title = title
            self.start = start
            self.end = end
            self.seconds = seconds
            self.pounds = pounds
            self.reps = reps
            self.sets = sets
            self.meters = meters
            self.watts = watts
            self.calories = calories
            self.facts = facts
            self.exportedID = exportedID
        }

        private func overlaps(_ other: Workout) -> Bool {
            let overlap = min(end, other.end).timeIntervalSince(max(start, other.start))
            let shorter = min(end.timeIntervalSince(start), other.end.timeIntervalSince(other.start))
            return kind == other.kind && shorter > 0 && overlap > shorter / 2
        }

        fileprivate func matches(_ other: Workout) -> Bool {
            if let exportedID {
                if let previous = other.exportedID { return exportedID == previous }
                if other.id == exportedID { return true }
            }
            return overlaps(other)
        }

        fileprivate mutating func supplement(from copy: Workout) {
            pounds = pounds ?? copy.pounds
            reps = reps ?? copy.reps
            sets = sets ?? copy.sets
            meters = meters ?? copy.meters
            watts = watts ?? copy.watts
            calories = calories ?? copy.calories
        }
    }

    public struct Activity: Identifiable, Sendable {
        public let id: String
        public let workouts: [Workout]
        public let dailySeconds: [Double]
        public var seconds: Double { dailySeconds.reduce(0, +) }
        public var pounds: Double { workouts.compactMap(\.pounds).reduce(0, +) }
        public var meters: Double { workouts.compactMap(\.meters).reduce(0, +) }
        public var calories: Double { workouts.compactMap(\.calories).reduce(0, +) }
        public var sets: Int? {
            guard workouts.allSatisfy({ $0.sets != nil }) else { return nil }
            return workouts.compactMap(\.sets).reduce(0, +)
        }
        public var reps: Double { workouts.compactMap(\.reps).reduce(0, +) }
        public var watts: Double? {
            let measured = workouts.filter { $0.watts != nil }
            let duration = measured.reduce(0) { $0 + $1.seconds }
            guard duration > 0 else { return nil }
            return measured.reduce(0) { $0 + ($1.watts ?? 0) * $1.seconds } / duration
        }
    }

    public let days: [Date]
    public let workouts: [Workout]
    public let activities: [Activity]
    public let activeDays: Int
    public var seconds: Double { workouts.reduce(0) { $0 + $1.seconds } }

    public static func days(ending now: Date, count: Int, calendar: Calendar) -> [Date] {
        let today = calendar.startOfDay(for: now)
        return (0..<max(1, count)).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
    }

    public init(machines: [Workout], health: [Workout], now: Date, count: Int, calendar: Calendar,
                unscopedExports: Bool = false) {
        let days = Self.days(ending: now, count: count, calendar: calendar)
        let since = days.first ?? now
        var ids = Set<String>()
        func valid(_ workout: Workout) -> Bool {
            workout.start >= since && workout.start <= now && workout.end >= workout.start &&
            workout.seconds.isFinite && workout.seconds >= 0 && ids.insert(workout.id).inserted
        }
        // A Watch and an importing app may each save a copy. Never collapse distinct machine sessions.
        var merged = machines.filter(valid)
        for copy in health.filter(valid).sorted(by: { $0.seconds > $1.seconds }) {
            let exact = copy.exportedID.flatMap { id in merged.firstIndex { $0.id == id } }
            // Bare export IDs cannot safely be assigned by time. Require this person's actual machine record.
            if unscopedExports, copy.exportedID != nil, exact == nil { continue }
            if let index = exact ?? merged.firstIndex(where: copy.matches) {
                merged[index].supplement(from: copy)
            } else {
                merged.append(copy)
            }
        }
        self.days = days
        let sorted = merged.sorted { $0.start == $1.start ? $0.id < $1.id : $0.start > $1.start }
        workouts = sorted
        activeDays = Set(sorted.map { calendar.startOfDay(for: $0.start) }).count
        activities = Dictionary(grouping: sorted, by: \.kind).map { kind, records in
            let byDay = Dictionary(grouping: records) { calendar.startOfDay(for: $0.start) }
            let values = days.map { byDay[$0]?.reduce(0.0) { $0 + $1.seconds } ?? 0 }
            return Activity(id: kind, workouts: records, dailySeconds: values)
        }.sorted { $0.seconds == $1.seconds ? $0.id < $1.id : $0.seconds > $1.seconds }
    }
}
