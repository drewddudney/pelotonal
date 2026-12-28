import Foundation

// What the server answers. Weights are pounds, work is joules, durations are seconds.
// server/companion/README.md in this repository describes every route.

// MARK: - People

/// `/v1/me`: whose key this is, and whose workouts it opens.
public struct GymMe: Codable, Equatable, Sendable {
    public struct User: Codable, Equatable, Sendable {
        public var name: String?
        public var profile: String?
        /// How the server recognised this request: "token" for a phone key.
        public var via: String?
    }
    public var user: User
    public var profiles: [GymProfile]
    public var version: Int
    /// The server knows friends in other homes.
    public var friends: Bool?
}

public struct GymProfile: Codable, Equatable, Sendable {
    public var key: String
    public var name: String
    /// "#RRGGBB", or nil when nobody picked one.
    public var color: String?
    public var canWrite: Bool?
}

/// The part of `/v1/status` this app uses: the calendar the household lives by.
struct GymStatus: Decodable {
    struct Calendar: Decodable { var timeZone: String? }
    var calendar: Calendar?
}

// MARK: - Summary

public struct GymSummary: Codable, Equatable, Sendable {
    public var dashboard: GymDashboard
    public var streak: GymStreak
    public var totals: GymTotals
}

public struct GymDashboard: Codable, Equatable, Sendable {
    public var weeks: [GymWeek]?
    public var days: [GymDay]?
    public var trend: [GymTrendPoint]?
    public var lifts: [GymLift]?
    public var bests: GymBests?
    public var mix: [GymMix]?
    public var summary: GymDashboardSummary?
}

extension GymDashboard {
    /// A chart the server can't fill may come as a placeholder. It is left out by itself, so the others still show.
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        weeks = try? fields.decode([GymWeek].self, forKey: .weeks)
        days = try? fields.decode([GymDay].self, forKey: .days)
        trend = try? fields.decode([GymTrendPoint].self, forKey: .trend)
        lifts = try? fields.decode([GymLift].self, forKey: .lifts)
        bests = try? fields.decode(GymBests.self, forKey: .bests)
        mix = try? fields.decode([GymMix].self, forKey: .mix)
        summary = try? fields.decode(GymDashboardSummary.self, forKey: .summary)
    }
}

extension GymDashboard {
    /// The charts count the weight on one arm, also for the bar, which both arms pull. The trainer and the lists of sets
    /// show the whole bar, so the figures of these movements are doubled.
    public func showingWholeBar(_ movements: [GymMovement]) -> GymDashboard {
        let bars = Set(movements.filter { $0.accessory == "StraightBar" }.map(\.id))
        guard !bars.isEmpty else { return self }
        var out = self
        out.lifts = lifts?.map { lift in
            guard bars.contains(lift.movementId) else { return lift }
            return GymLift(movementId: lift.movementId, name: lift.name, current: lift.current.map { $0 * 2 },
                           best: lift.best.map { $0 * 2 }, series: lift.series.map { $0 * 2 })
        }
        if let items = bests?.items {
            out.bests?.items = items.map { best in
                guard bars.contains(best.movementId) else { return best }
                return GymBest(movementId: best.movementId, name: best.name, before: best.before.map { $0 * 2 },
                               after: best.after.map { $0 * 2 }, gain: best.gain.map { $0 * 2 }, date: best.date)
            }
        }
        return out
    }
}

/// A week of lifting. `start` is its Monday, "YYYY-MM-DD".
public struct GymWeek: Codable, Equatable, Sendable {
    public var start: String
    public var volume: Double
    public var workouts: Int
    public var minutes: Double?
}

public struct GymDay: Codable, Equatable, Sendable {
    public var date: String
    public var volume: Double
    public var workouts: Int
    public var future: Bool?
}

public struct GymTrendPoint: Codable, Equatable, Sendable {
    public var start: String
    public var volume: Double
    public var workouts: Int
}

/// One of the movements done most: its heaviest set per session, oldest first.
public struct GymLift: Codable, Equatable, Identifiable, Sendable {
    public var movementId: String
    public var name: String
    public var current: Double?
    public var best: Double?
    public var series: [Double]
    public var id: String { movementId }
}

public struct GymBests: Codable, Equatable, Sendable {
    public var days: Int
    public var count: Int
    public var items: [GymBest]
}

public struct GymBest: Codable, Equatable, Identifiable, Sendable {
    public var movementId: String
    public var name: String
    public var before: Double?
    public var after: Double?
    public var gain: Double?
    public var date: String?
    public var id: String { movementId }
}

public struct GymMix: Codable, Equatable, Sendable {
    public var label: String
    public var workouts: Int
    public var volume: Double
}

public struct GymDashboardSummary: Codable, Equatable, Sendable {
    public var thisWeekVolume: Double?
    public var lastWeekVolume: Double?
    public var activeDays30: Int?
    public var totalWorkouts: Int?
    public var totalVolume: Double?
    public var avgWeekVolume12: Double?
}

public struct GymStreak: Codable, Equatable, Sendable {
    public var currentWeeks: Int?
    public var maxWeeks: Int?
}

public struct GymTotals: Codable, Equatable, Sendable {
    public var volumeLb: Double?
    public var workouts: Int?
    public var durationSec: Double?
    public var movements: Int?
}

// MARK: - Workouts done

public struct GymActivityPage: Codable, Equatable, Sendable {
    public var total: Int?
    public var offset: Int
    public var limit: Int
    public var items: [GymActivity]
}

public struct GymActivity: Codable, Equatable, Identifiable, Hashable, Sendable {
    public var id: String
    public var workoutId: String?
    public var title: String
    public var start: Date?
    public var end: Date?
    public var durationSec: Double?
    public var volumeLb: Double?
    public var reps: Double?
    public var targetArea: String?
    /// The server has every set of it.
    public var hasSets: Bool
}

public struct GymActivityDetail: Codable, Equatable, Sendable {
    public struct HeartRate: Codable, Equatable, Sendable {
        public var avgBpm: Double?
        public var maxBpm: Double?
    }
    public var id: String
    public var title: String
    public var start: Date?
    public var end: Date?
    public var durationSec: Double?
    public var volumeLb: Double?
    public var reps: Double?
    public var calories: Double?
    public var heartRateSummary: HeartRate?
    public var movements: [GymMovementGroup]
}

/// The sets of one movement in one block of a workout.
public struct GymMovementGroup: Codable, Equatable, Sendable {
    public var movementId: String
    public var name: String
    public var block: Int?
    public var volumeLb: Double?
    public var reps: Double?
    public var offMachine: Bool
    public var sets: [GymSet]
}

public struct GymSet: Codable, Equatable, Sendable {
    public struct Units: Codable, Equatable, Sendable {
        /// The weight as the trainer shows it: per arm, or the whole bar.
        public var displayedLb: Double?
    }
    public var round: Int?
    public var reps: Double?
    public var repGoal: Double?
    public var weightLb: Double?
    public var volumeLb: Double?
    public var durationSec: Double?
    public var warmUp: Bool?
    public var dropSet: Bool?
    public var burnout: Bool?
    public var spotter: Bool?
    public var eccentric: Bool?
    public var chains: Bool?
    public var units: Units?

    public var shownWeight: Double? { units?.displayedLb ?? weightLb }

    /// The special modes that were on, in words.
    public var modes: [String] {
        [(warmUp, "Warm-up"), (eccentric, "Eccentric"), (chains, "Chains"), (burnout, "Burnout"), (dropSet, "Drop set")]
            .compactMap { $0.0 == true ? $0.1 : nil }
    }
}

// MARK: - Movements

public struct GymMovement: Codable, Equatable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var muscleGroups: [String]
    public var bodyRegion: String?
    public var onMachine: Bool
    public var countReps: Bool
    public var imageAssetId: String?
    public var accessory: String?
    /// Modes this movement must not use, in the server's words ("eccentric", "dropSets").
    public var disabledModes: [String]?
    /// "Any move" for lifting without a plan. It can't be planned.
    public var generic: Bool?
    public var hiddenInMovePicker: Bool?

    public var isPlannable: Bool { generic != true && hiddenInMovePicker != true }

    public func allows(_ mode: LiftMode) -> Bool {
        guard onMachine else { return false }
        guard let disabledModes else { return true }
        return !disabledModes.contains(mode.serverName)
    }
}

/// The modes the builder offers. Each one belongs to a movement in a block.
public enum LiftMode: String, CaseIterable, Sendable {
    case warmUp, eccentric, chains, burnout, dropSet, spotter

    public var title: String {
        switch self {
        case .warmUp: return "Warm-up set first"
        case .eccentric: return "Eccentric"
        case .chains: return "Chains"
        case .burnout: return "Burnout on the last set"
        case .dropSet: return "Drop set on the last set"
        case .spotter: return "Spotter"
        }
    }
    var serverName: String { self == .dropSet ? "dropSets" : rawValue }
}

struct GymItems<Item: Decodable>: Decodable { var items: [Item] }

/// How often one person did a movement, and the best of it.
public struct GymMovementStat: Codable, Equatable, Identifiable, Hashable, Sendable {
    public var movementId: String
    public var name: String
    public var muscleGroups: [String]
    public var bodyRegion: String?
    public var imageAssetId: String?
    public var totalSets: Int
    public var lastPerformed: Date?
    /// An estimate: what could be lifted once. The best ever and the latest.
    public var best1RMLb: Double?
    public var latest1RMLb: Double?
    public var id: String { movementId }
}

public struct GymMovementDetail: Codable, Equatable, Sendable {
    public var stat: GymMovementStat
    public var movement: GymMovement?
    /// Newest first.
    public var sessions: [GymMovementSession]
}

public struct GymMovementSession: Codable, Equatable, Sendable {
    public struct Units: Codable, Equatable, Sendable { public var topDisplayedLb: Double? }
    public var date: Date?
    public var topWeightLb: Double?
    public var units: Units?
    public var shownWeight: Double? { units?.topDisplayedLb ?? topWeightLb }
    public var volumeLb: Double?
    public var sets: [GymSet]
}

// MARK: - Workouts to do

public struct GymCustomWorkout: Codable, Equatable, Identifiable, Hashable, Sendable {
    public var workoutId: String
    public var title: String
    public var durationSec: Double?
    public var targetArea: String?
    public var completed: Bool?
    public var lastCompletedAt: Date?
    /// Built through this interface. Only these can be deleted here.
    public var madeHere: Bool?
    public var id: String { workoutId }
}

public struct GymCustomWorkoutDetail: Codable, Equatable, Sendable {
    public var workoutId: String
    public var title: String
    public var description: String?
    public var durationSec: Double?
    public var targetArea: String?
    public var blocks: [GymBlock]
    public var madeHere: Bool?
}

public struct GymBlock: Codable, Equatable, Sendable {
    public var number: Int?
    public var rounds: Int
    public var items: [GymBlockItem]
}

public struct GymBlockItem: Codable, Equatable, Sendable {
    public var movementId: String
    public var name: String?
    public var reps: Int?
    public var seconds: Int?
    public var restSec: Int?
    public var warmUp: Bool?
    public var eccentric: Bool?
    public var chains: Bool?
    public var burnout: Bool?
    public var spotter: Bool?
    public var dropSet: Bool?
    public var warmUpSet: Bool?
    public var lastSet: String?

    public var modes: [String] {
        var out: [String] = []
        if warmUpSet == true { out.append("Warm-up set first") } else if warmUp == true { out.append("Warm-up") }
        if eccentric == true { out.append("Eccentric") }
        if chains == true { out.append("Chains") }
        if lastSet == "burnout" { out.append("Burnout on the last set") } else if burnout == true { out.append("Burnout") }
        if lastSet == "dropSet" { out.append("Drop set on the last set") } else if dropSet == true { out.append("Drop set") }
        if spotter == true { out.append("Spotter") }
        return out
    }
}

public struct GymCreated: Codable, Equatable, Sendable {
    public var workoutId: String
    public var title: String
    public var durationSec: Double?
}

/// The workouts planned for the coming days, on a server that plans them.
public struct GymPlan: Codable, Equatable, Sendable {
    public struct Day: Codable, Equatable, Sendable {
        public var date: String
        public var workoutId: String?
        public var status: String?
    }
    public var today: String?
    public var items: [Day]
    /// Today's workout, unless it is done already.
    public var openToday: String? {
        items.first { $0.date == today && $0.status != "completed" }?.workoutId
    }
}
