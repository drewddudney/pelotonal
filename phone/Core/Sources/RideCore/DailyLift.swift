import Foundation

// HOMEGYM Daily Lift: the workout a local model plans for each day, read through the companion.
//
// - `GET /v1/profiles/{p}/daily-lift?from=&to=` (companion 2.0): the planned days, `DailyLiftList`.
// - `GET|PUT /v1/profiles/{p}/daily-lift/settings` (companion 2.1): how the model plans them, `DailyLiftSettingsAnswer`.
//   An older companion answers 404 ("Unknown path"): `HomeGymError.isMissingRoute`.
//
// Everything here is read tolerantly: the companion may add fields and values later. A missing field takes its
// default, a value of the wrong type reads as missing, an unreadable list entry is skipped, and a value this build
// doesn't know (a new split, say) is kept as it came and shown with the label `options` gives it. The PUT body is
// exactly the contract's settings: split {type, rotation}, goal, length {source, minMinutes, maxMinutes}, blockSetup.

// MARK: - The planned days

/// One day's Daily Lift: a Custom workout of the profile assigned to that calendar day.
public struct DailyLiftDay: Decodable, Equatable, Identifiable, Sendable {
    /// The companion's calendar day, "2026-12-09".
    public var date: String
    public var workoutId: String?
    public var title: String?
    public var durationSec: Double?
    /// The assigned workout still exists on the Tonal.
    public var live: Bool?
    /// A model planned it (as opposed to a workout assigned by hand).
    public var modelMade: Bool?
    /// "planned" or "completed".
    public var status: String?
    /// The history row that ran it, when it was done.
    public var activityId: String?
    public var id: String { date }
    public var completed: Bool { status == "completed" }

    public init(date: String, workoutId: String? = nil, title: String? = nil, durationSec: Double? = nil, live: Bool? = nil,
                modelMade: Bool? = nil, status: String? = nil, activityId: String? = nil) {
        self.date = date; self.workoutId = workoutId; self.title = title; self.durationSec = durationSec; self.live = live
        self.modelMade = modelMade; self.status = status; self.activityId = activityId
    }

    enum CodingKeys: String, CodingKey { case date, workoutId, title, durationSec, live, modelMade, status, activityId }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = try c.decode(String.self, forKey: .date)
        workoutId = c.lenient(String.self, .workoutId)
        title = c.lenient(String.self, .title)
        durationSec = c.lenient(Double.self, .durationSec)
        live = c.lenient(Bool.self, .live)
        modelMade = c.lenient(Bool.self, .modelMade)
        status = c.lenient(String.self, .status)
        activityId = c.lenient(String.self, .activityId)
    }
}

public struct DailyLiftList: Decodable, Equatable, Sendable {
    public var from: String?
    public var to: String?
    /// "Today" on the companion's calendar (the server's, not the phone's).
    public var today: String?
    public var timeZone: String?
    public var items: [DailyLiftDay]

    public init(from: String? = nil, to: String? = nil, today: String? = nil, timeZone: String? = nil, items: [DailyLiftDay] = []) {
        self.from = from; self.to = to; self.today = today; self.timeZone = timeZone; self.items = items
    }

    /// Today's Daily Lift, if one is planned.
    public var todayItem: DailyLiftDay? { today.flatMap { day in items.first { $0.date == day } } }

    enum CodingKeys: String, CodingKey { case from, to, today, timeZone, items }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        from = c.lenient(String.self, .from)
        to = c.lenient(String.self, .to)
        today = c.lenient(String.self, .today)
        timeZone = c.lenient(String.self, .timeZone)
        items = c.lossy(DailyLiftDay.self, .items)
    }
}

// MARK: - Settings

/// How the model plans the profile's Daily Lift. Values are the companion's strings; the known ones are below.
public struct DailyLiftSettings: Codable, Equatable, Sendable {
    public struct Split: Codable, Equatable, Sendable {
        /// `SplitType`: auto, push_pull_legs, upper_lower, full_body, body_part, custom.
        public var type: String
        /// The day types in order; it matters only for `custom` (1 to 7 of `options.dayTypes`).
        public var rotation: [String]
        public init(type: String, rotation: [String] = []) { self.type = type; self.rotation = rotation }

        enum CodingKeys: String, CodingKey { case type, rotation }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            type = c.lenient(String.self, .type) ?? SplitType.auto
            rotation = c.lossy(String.self, .rotation)
        }
        /// Only a custom split sends its days. The companion fills in a preset's own days and refuses any others
        /// (2.1: "settings.split.rotation of upper_lower is always upper, lower"), so a preset goes without them.
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(type, forKey: .type)
            if type == SplitType.custom { try c.encode(rotation, forKey: .rotation) }
        }
    }
    public struct Length: Codable, Equatable, Sendable {
        /// `LengthSource`: tonal (the length set on the Tonal) or custom.
        public var source: String
        public var minMinutes: Int
        public var maxMinutes: Int
        public init(source: String, minMinutes: Int, maxMinutes: Int) {
            self.source = source; self.minMinutes = minMinutes; self.maxMinutes = maxMinutes
        }

        enum CodingKeys: String, CodingKey { case source, minMinutes, maxMinutes }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            source = c.lenient(String.self, .source) ?? LengthSource.tonal
            minMinutes = c.integer(.minMinutes) ?? DailyLiftSettings.defaults.length.minMinutes
            maxMinutes = c.integer(.maxMinutes) ?? DailyLiftSettings.defaults.length.maxMinutes
        }
    }

    public var split: Split
    /// `Goal`: tonal (follow the goal set on the Tonal), strength, muscle, endurance.
    public var goal: String
    public var length: Length
    /// `BlockSetup`: same (gear and arm position), same_gear, any.
    public var blockSetup: String

    public init(split: Split, goal: String, length: Length, blockSetup: String) {
        self.split = split; self.goal = goal; self.length = length; self.blockSetup = blockSetup
    }

    /// What the companion uses when nothing is stored.
    public static let defaults = DailyLiftSettings(split: Split(type: SplitType.auto), goal: Goal.tonal,
                                                   length: Length(source: LengthSource.tonal, minMinutes: 45, maxMinutes: 60),
                                                   blockSetup: BlockSetup.same)

    public enum SplitType {
        public static let auto = "auto", pushPullLegs = "push_pull_legs", upperLower = "upper_lower", fullBody = "full_body"
        public static let bodyPart = "body_part", custom = "custom"
    }
    public enum Goal {
        public static let tonal = "tonal", strength = "strength", muscle = "muscle", endurance = "endurance"
    }
    public enum LengthSource {
        public static let tonal = "tonal", custom = "custom"
    }
    public enum BlockSetup {
        public static let same = "same", sameGear = "same_gear", any = "any"
    }
    /// A custom rotation holds 1 to 7 days.
    public static let rotationDays = 1...7

    enum CodingKeys: String, CodingKey { case split, goal, length, blockSetup }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        split = c.lenient(Split.self, .split) ?? Self.defaults.split
        goal = c.lenient(String.self, .goal) ?? Self.defaults.goal
        length = c.lenient(Length.self, .length) ?? Self.defaults.length
        blockSetup = c.lenient(String.self, .blockSetup) ?? Self.defaults.blockSetup
    }

    /// What has to change before these can be saved, in words for the screen (nil when they can be). The companion
    /// checks again and has the last word (400).
    public func problem(minutes: DailyLiftOptions.Minutes) -> String? {
        rotationProblem ?? lengthProblem(minutes: minutes)
    }

    /// A custom split's rotation: 1 to 7 days, each kind of day once (the companion's rule: the next day is always
    /// the one done longest ago, so a day listed twice would mean nothing).
    public var rotationProblem: String? {
        guard split.type == SplitType.custom else { return nil }
        if split.rotation.isEmpty { return "Add a day to your rotation" }
        if split.rotation.count > Self.rotationDays.upperBound { return "A rotation has at most \(Self.rotationDays.upperBound) days" }
        if Set(split.rotation).count < split.rotation.count { return "Each kind of day can be in the rotation once" }
        return nil
    }

    /// A custom length: both ends inside `minutes`, the shortest no longer than the longest.
    public func lengthProblem(minutes: DailyLiftOptions.Minutes) -> String? {
        guard length.source == LengthSource.custom else { return nil }
        let range = minutes.min...minutes.max
        if !range.contains(length.minMinutes) || !range.contains(length.maxMinutes) {
            return "Pick a length from \(minutes.min) to \(minutes.max) minutes"
        }
        if length.minMinutes > length.maxMinutes { return "The shortest can’t be longer than the longest" }
        return nil
    }
}

/// What the settings come to on one day: the goal and length in force, and which day type the model plans next.
public struct DailyLiftEffective: Decodable, Equatable, Sendable {
    public struct NextDay: Decodable, Equatable, Sendable {
        public var type: String?
        public var label: String?
        public var muscleGroups: [String]
        /// One sentence: why this day comes next.
        public var reason: String?
        public init(type: String? = nil, label: String? = nil, muscleGroups: [String] = [], reason: String? = nil) {
            self.type = type; self.label = label; self.muscleGroups = muscleGroups; self.reason = reason
        }

        enum CodingKeys: String, CodingKey { case type, label, muscleGroups, reason }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            type = c.lenient(String.self, .type)
            label = c.lenient(String.self, .label)
            muscleGroups = c.lossy(String.self, .muscleGroups)
            reason = c.lenient(String.self, .reason)
        }
    }

    public var date: String?
    /// strength, muscle or endurance: the goal the plans follow.
    public var goal: String?
    /// tonal, settings or default: where `goal` came from.
    public var goalSource: String?
    /// The goal set on the Tonal, in the Tonal's words ("Build Muscle"); nil when it has none.
    public var tonalGoal: String?
    public var minMinutes: Int?
    public var maxMinutes: Int?
    /// tonal, settings or default.
    public var lengthSource: String?
    public var blockSetup: String?
    public var nextDay: NextDay?

    public init(date: String? = nil, goal: String? = nil, goalSource: String? = nil, tonalGoal: String? = nil,
                minMinutes: Int? = nil, maxMinutes: Int? = nil, lengthSource: String? = nil, blockSetup: String? = nil,
                nextDay: NextDay? = nil) {
        self.date = date; self.goal = goal; self.goalSource = goalSource; self.tonalGoal = tonalGoal
        self.minMinutes = minMinutes; self.maxMinutes = maxMinutes; self.lengthSource = lengthSource
        self.blockSetup = blockSetup; self.nextDay = nextDay
    }

    /// "45–60 min", when both ends are known.
    public var minutesText: String? {
        guard let minMinutes, let maxMinutes else { return nil }
        return DailyLiftOptions.minutesText(minMinutes, maxMinutes)
    }

    enum CodingKeys: String, CodingKey {
        case date, goal, goalSource, tonalGoal, minMinutes, maxMinutes, lengthSource, blockSetup, nextDay
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = c.lenient(String.self, .date)
        goal = c.lenient(String.self, .goal)
        goalSource = c.lenient(String.self, .goalSource)
        tonalGoal = c.lenient(String.self, .tonalGoal)
        minMinutes = c.integer(.minMinutes)
        maxMinutes = c.integer(.maxMinutes)
        lengthSource = c.lenient(String.self, .lengthSource)
        blockSetup = c.lenient(String.self, .blockSetup)
        nextDay = c.lenient(NextDay.self, .nextDay)
    }
}

/// The choices the companion offers, with its labels. Empty lists fall back to the app's own (`fallback`).
public struct DailyLiftOptions: Decodable, Equatable, Sendable {
    public struct Split: Decodable, Equatable, Identifiable, Sendable {
        public var type: String
        public var label: String?
        public var rotation: [String]
        public var id: String { type }
        public init(type: String, label: String? = nil, rotation: [String] = []) { self.type = type; self.label = label; self.rotation = rotation }

        enum CodingKeys: String, CodingKey { case type, label, rotation }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            type = try c.decode(String.self, forKey: .type)
            label = c.lenient(String.self, .label)
            rotation = c.lossy(String.self, .rotation)
        }
    }
    public struct DayType: Decodable, Equatable, Identifiable, Sendable {
        public var type: String
        public var label: String?
        public var muscleGroups: [String]
        public var id: String { type }
        public init(type: String, label: String? = nil, muscleGroups: [String] = []) {
            self.type = type; self.label = label; self.muscleGroups = muscleGroups
        }

        enum CodingKeys: String, CodingKey { case type, label, muscleGroups }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            type = try c.decode(String.self, forKey: .type)
            label = c.lenient(String.self, .label)
            muscleGroups = c.lossy(String.self, .muscleGroups)
        }
    }
    /// A goal or a block setup.
    public struct Choice: Decodable, Equatable, Identifiable, Sendable {
        public var value: String
        public var label: String?
        public var id: String { value }
        public init(value: String, label: String? = nil) { self.value = value; self.label = label }

        enum CodingKeys: String, CodingKey { case value, label }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            value = try c.decode(String.self, forKey: .value)
            label = c.lenient(String.self, .label)
        }
    }
    /// The workout lengths a custom length may use, in minutes.
    public struct Minutes: Decodable, Equatable, Sendable {
        public var min: Int
        public var max: Int
        public init(min: Int, max: Int) { self.min = min; self.max = max }

        enum CodingKeys: String, CodingKey { case min, max }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let low = c.integer(.min) ?? DailyLiftOptions.fallback.minutes.min
            let high = c.integer(.max) ?? DailyLiftOptions.fallback.minutes.max
            (min, max) = low <= high ? (low, high) : (high, low)
        }
    }

    public var splits: [Split]
    public var dayTypes: [DayType]
    public var goals: [Choice]
    public var blockSetups: [Choice]
    public var minutes: Minutes

    public init(splits: [Split] = [], dayTypes: [DayType] = [], goals: [Choice] = [], blockSetups: [Choice] = [],
                minutes: Minutes = Minutes(min: 10, max: 120)) {
        self.splits = splits; self.dayTypes = dayTypes; self.goals = goals; self.blockSetups = blockSetups; self.minutes = minutes
    }

    enum CodingKeys: String, CodingKey { case splits, dayTypes, goals, blockSetups, minutes }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        splits = c.lossy(Split.self, .splits)
        dayTypes = c.lossy(DayType.self, .dayTypes)
        goals = c.lossy(Choice.self, .goals)
        blockSetups = c.lossy(Choice.self, .blockSetups)
        minutes = c.lenient(Minutes.self, .minutes) ?? Self.fallback.minutes
    }

    /// The app's own lists and labels, for an answer that leaves any of them out: companion 2.1's own
    /// (dailysettings.py), so a fallback never sends a value the companion refuses.
    public static let fallback: DailyLiftOptions = {
        let push = ["Chest", "Shoulders", "Triceps"], pull = ["Back", "Biceps", "Forearms"]
        let legs = ["Quads", "Glutes", "Hamstrings", "Calves"], core = ["Abs", "Obliques"]
        typealias Kind = DailyLiftSettings.SplitType
        return DailyLiftOptions(
            splits: [Split(type: Kind.auto, label: "No split: the planner balances the week"),
                     Split(type: Kind.pushPullLegs, label: "Push, pull, legs", rotation: ["push", "pull", "legs"]),
                     Split(type: Kind.upperLower, label: "Upper and lower body", rotation: ["upper", "lower"]),
                     Split(type: Kind.fullBody, label: "Full body", rotation: ["full"]),
                     Split(type: Kind.bodyPart, label: "One body part a day", rotation: ["chest", "back", "legs", "shoulders", "arms"]),
                     Split(type: Kind.custom, label: "Custom")],
            dayTypes: [DayType(type: "push", label: "Push", muscleGroups: push),
                       DayType(type: "pull", label: "Pull", muscleGroups: pull),
                       DayType(type: "legs", label: "Legs", muscleGroups: legs),
                       DayType(type: "upper", label: "Upper body", muscleGroups: push + pull),
                       DayType(type: "lower", label: "Lower body", muscleGroups: legs),
                       DayType(type: "full", label: "Full body", muscleGroups: push + pull + legs + core),
                       DayType(type: "chest", label: "Chest", muscleGroups: ["Chest"]),
                       DayType(type: "back", label: "Back", muscleGroups: ["Back"]),
                       DayType(type: "shoulders", label: "Shoulders", muscleGroups: ["Shoulders"]),
                       DayType(type: "arms", label: "Arms", muscleGroups: ["Biceps", "Triceps", "Forearms"]),
                       DayType(type: "core", label: "Core", muscleGroups: core)],
            goals: [Choice(value: DailyLiftSettings.Goal.tonal, label: "Follow my trainer goal"),
                    Choice(value: DailyLiftSettings.Goal.strength, label: "Strength"),
                    Choice(value: DailyLiftSettings.Goal.muscle, label: "Build muscle"),
                    Choice(value: DailyLiftSettings.Goal.endurance, label: "Calorie burn")],
            blockSetups: [Choice(value: DailyLiftSettings.BlockSetup.same, label: "Same gear and arm position"),
                          Choice(value: DailyLiftSettings.BlockSetup.sameGear, label: "Same gear"),
                          Choice(value: DailyLiftSettings.BlockSetup.any, label: "No rule")],
            minutes: Minutes(min: 10, max: 120))
    }()

    /// The lists to show: the companion's, else the app's.
    public var shownSplits: [Split] { splits.isEmpty ? Self.fallback.splits : splits }
    public var shownDayTypes: [DayType] { dayTypes.isEmpty ? Self.fallback.dayTypes : dayTypes }
    public var shownGoals: [Choice] { goals.isEmpty ? Self.fallback.goals : goals }
    public var shownBlockSetups: [Choice] { blockSetups.isEmpty ? Self.fallback.blockSetups : blockSetups }

    /// A label for every value: the companion's, else the app's, else the value itself in words ("body_part" → "Body part").
    public func splitLabel(_ type: String) -> String {
        Self.label(splits.first { $0.type == type }?.label, Self.fallback.splits.first { $0.type == type }?.label, type)
    }
    public func dayLabel(_ type: String) -> String {
        Self.label(dayTypes.first { $0.type == type }?.label, Self.fallback.dayTypes.first { $0.type == type }?.label, type)
    }
    public func goalLabel(_ value: String) -> String {
        Self.label(goals.first { $0.value == value }?.label, Self.fallback.goals.first { $0.value == value }?.label, value)
    }
    public func blockSetupLabel(_ value: String) -> String {
        Self.label(blockSetups.first { $0.value == value }?.label, Self.fallback.blockSetups.first { $0.value == value }?.label, value)
    }
    /// A day type's muscle groups: the companion's, else the app's.
    public func muscleGroups(_ type: String) -> [String] {
        if let given = dayTypes.first(where: { $0.type == type }), !given.muscleGroups.isEmpty { return given.muscleGroups }
        return Self.fallback.dayTypes.first { $0.type == type }?.muscleGroups ?? []
    }
    /// Muscle groups in words: "Chest · Shoulders · Triceps", or "Every muscle group" for a day that works every
    /// group the day types name (Full body's twelve).
    public func musclesText(_ groups: [String]) -> String {
        worksEveryGroup(groups) ? "Every muscle group" : groups.joined(separator: " · ")
    }
    public func worksEveryGroup(_ groups: [String]) -> Bool {
        let every = Set(shownDayTypes.flatMap { muscleGroups($0.type) })
        return every.count > 4 && every.isSubset(of: groups)
    }
    /// A split's own order of days: the companion's, else the app's.
    public func rotation(of type: String) -> [String] {
        if let given = splits.first(where: { $0.type == type }), !given.rotation.isEmpty { return given.rotation }
        return Self.fallback.splits.first { $0.type == type }?.rotation ?? []
    }

    /// "45–60 min" (one figure when both ends are the same).
    public static func minutesText(_ low: Int, _ high: Int) -> String {
        low == high ? "\(low) min" : "\(low)–\(high) min"
    }

    static func label(_ given: String?, _ fallback: String?, _ value: String) -> String {
        if let given = given?.trimmingCharacters(in: .whitespacesAndNewlines), !given.isEmpty { return given }
        if let fallback { return fallback }
        let words = value.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

/// `GET|PUT /v1/profiles/{p}/daily-lift/settings`: the stored settings, what they come to, and the choices.
public struct DailyLiftSettingsAnswer: Decodable, Equatable, Sendable {
    public var profile: String?
    public var settings: DailyLiftSettings
    public var effective: DailyLiftEffective?
    public var options: DailyLiftOptions
    /// ISO 8601; nil when the settings were never saved.
    public var updatedAt: String?

    public init(profile: String? = nil, settings: DailyLiftSettings = .defaults, effective: DailyLiftEffective? = nil,
                options: DailyLiftOptions = DailyLiftOptions(), updatedAt: String? = nil) {
        self.profile = profile; self.settings = settings; self.effective = effective; self.options = options; self.updatedAt = updatedAt
    }

    public var updated: Date? { updatedAt.flatMap(HomeGymDecoding.parseDate) }

    enum CodingKeys: String, CodingKey { case profile, settings, effective, options, updatedAt }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        profile = c.lenient(String.self, .profile)
        settings = c.lenient(DailyLiftSettings.self, .settings) ?? .defaults
        effective = c.lenient(DailyLiftEffective.self, .effective)
        options = c.lenient(DailyLiftOptions.self, .options) ?? DailyLiftOptions()
        updatedAt = c.lenient(String.self, .updatedAt)
    }
}

/// The PUT body: `{"settings": {...}}`.
struct DailyLiftSettingsRequest: Encodable {
    var settings: DailyLiftSettings
}

// MARK: - Training preferences (companion 2.0)

/// The profile's training preferences as set on the Tonal (`GET /v1/profiles/{p}/preferences`), for showing what
/// "follow my trainer" means.
public struct GymPreferences: Decodable, Equatable, Sendable {
    public var primaryGoal: String?
    public var durationMinSec: Double?
    public var durationMaxSec: Double?

    public init(primaryGoal: String? = nil, durationMinSec: Double? = nil, durationMaxSec: Double? = nil) {
        self.primaryGoal = primaryGoal; self.durationMinSec = durationMinSec; self.durationMaxSec = durationMaxSec
    }

    /// The workout length set on the Tonal, in whole minutes, when it has one.
    public var minutes: ClosedRange<Int>? {
        guard let low = durationMinSec, let high = durationMaxSec, low > 0, high >= low else { return nil }
        return Int((low / 60).rounded())...Int((high / 60).rounded())
    }

    private struct Goal: Decodable { var name: String? }
    enum CodingKeys: String, CodingKey { case primaryGoal, durationMinSec, durationMaxSec }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        primaryGoal = c.lenient(Goal.self, .primaryGoal)?.name
        durationMinSec = c.lenient(Double.self, .durationMinSec)
        durationMaxSec = c.lenient(Double.self, .durationMaxSec)
    }
}

extension HomeGymError {
    /// The companion doesn't know the route (404): one older than the feature, such as companion 2.0 for the Daily
    /// Lift settings.
    public var isMissingRoute: Bool {
        if case .server(let status, _) = self { return status == 404 }
        return false
    }
}

// MARK: - Tolerant reading

private struct Skipped: Decodable { init(from decoder: Decoder) throws {} }

extension KeyedDecodingContainer {
    /// The value, or nil when it's missing, null or of another type.
    fileprivate func lenient<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }

    /// A whole number, also from 45.0.
    fileprivate func integer(_ key: Key) -> Int? {
        if let value = lenient(Int.self, key) { return value }
        if let value = lenient(Double.self, key), value.isFinite, abs(value) < 1e9 { return Int(value.rounded()) }
        return nil
    }

    /// The entries that read; the others are skipped. Missing or not a list: empty.
    fileprivate func lossy<T: Decodable>(_ type: T.Type, _ key: Key) -> [T] {
        guard var list = try? nestedUnkeyedContainer(forKey: key) else { return [] }
        var out: [T] = []
        while !list.isAtEnd {
            if let value = try? list.decode(T.self) {
                out.append(value)
            } else if (try? list.decode(Skipped.self)) == nil {
                break
            }
        }
        return out
    }
}
