import Foundation

// HOMEGYM earned app time: workouts earn minutes that open the apps a person has locked with Apple's Screen Time
// (the lock itself lives in the iPhone app and its three extensions; everything that decides is here, tested).
//
// As it comes: one minute under tension on the Tonal earns 5 app minutes, one bike mile earns 1, 1,000 steps earn 10.
// "Lock Now" gives back what's left of an unlock. With nothing banked there are two ways in: a 5-minute emergency pass
// once a day, and a single-use code shown on the partner's phone (`PartnerCode`). Each phone has its own bank.
//
// The bank has no limit unless one is set, and each day starts at zero unless carry-over is switched on. An unlock is
// any length from the ladder (`EarnSettings.presetLadder`: 1 to 5 minutes, from there in 5-minute steps), picked in
// Pelotonal or on its notification (`UnlockChoices`); the lengths offered wherever "Use Now" asks are the person's own
// (`presetMinutes`).
//
// An unlock of N minutes is N minutes of use, counted by Apple's Screen Time (`EarnedTime.Meter`), with the clock as a
// check on it. `EarnSettings.countsUse` switches back to the clock. An unlock that ends leaves a `Receipt`, and
// `LockedNotice` puts it into words.
//
// Tracked workouts earn away from the gym: a ride or a lift someone recorded, on the watch or in any fitness app,
// wherever they are (`TrackedWorkout`), by its minutes (`perWorkoutMinute`). Other kinds of workout earn through their
// steps. Typed-in workouts don't count; Pelotonal's own records of a Tonal or bike session earn at those rates; and a
// workout that shares its time with a lift or a ride is that session, counted once (`EarnedTime.sameSession`).

/// What earns app time.
public enum EarnSource: String, Codable, CaseIterable, Sendable {
    /// Seconds under tension on the Tonal.
    case tension
    /// Metres on the bike.
    case bike
    /// Steps, from Apple Health.
    case steps
    /// Seconds of a tracked ride or lift from Apple Health (`TrackedWorkout`): cycling or strength training recorded on
    /// the watch or in any fitness app, at home or away.
    case workout
}

/// A workout as Apple Health has it, recorded on the watch (Apple's Workout app, Pelotonal) or by another fitness app.
/// The iPhone app reads these (`WorkoutReader`); the rule for which earn is here (`earns`).
public struct TrackedWorkout: Equatable, Sendable {
    /// The kinds that earn. Everything else, from basketball to a run, earns through its steps instead.
    public enum Activity: String, Equatable, Sendable {
        /// Health's `cycling` (indoor or outdoor) and `handCycling`.
        case cycling
        /// Health's `traditionalStrengthTraining` and `functionalStrengthTraining`.
        case strength
        /// Any other kind: earns nothing as a workout.
        case other
    }

    /// Which machine a Pelotonal workout was on, as the watch app writes it into the workout's metadata under
    /// `machineKey`. Other apps, and older Pelotonal watch builds, don't say.
    public enum Machine: String, Equatable, Sendable {
        /// A lift the Tonal had open for the wearer: it earns from the server, at the Tonal's rate.
        case tonal
        /// A ride tied to the bike (the bike's ride, or the bike's power reached the watch): it earns from iCloud.
        case bike
        /// Neither: a ride or a lift started by hand on the watch, away from the machines. Earns as a tracked workout.
        case noMachine = "none"
    }

    /// The metadata key the Pelotonal watch app writes `Machine` under.
    public static let machineKey = "HomeGymMachine"
    /// Bundle ids of Pelotonal and everything it ships (the watch app, the preview build).
    public static let homeGymSource = AppBuild.id

    /// Health's id for it (a UUID).
    public var id: String
    /// "Outdoor Cycle", "Traditional Strength Training".
    public var title: String
    public var activity: Activity
    public var start: Date
    public var end: Date
    /// How long it ran, pauses left out.
    public var seconds: Double
    /// The bundle id of the app that saved it.
    public var source: String
    /// Typed into Health by hand rather than recorded (Health's `HKMetadataKeyWasUserEntered`).
    public var userEntered: Bool
    /// Pelotonal's own word on the machine (nil when it said nothing). The phone's copies of bike rides (`HealthSync`,
    /// with a `RideTogetherRideID`) are read as `.bike`.
    public var machine: Machine?

    public init(id: String, title: String, activity: Activity, start: Date, end: Date, seconds: Double, source: String,
                userEntered: Bool = false, machine: Machine? = nil) {
        self.id = id; self.title = title; self.activity = activity; self.start = start; self.end = end
        self.seconds = seconds; self.source = source; self.userEntered = userEntered; self.machine = machine
    }

    /// Saved by Pelotonal: the watch app's lifts and rides, and the phone's copies of bike rides.
    public var isHomeGym: Bool { source == Self.homeGymSource || source.hasPrefix(Self.homeGymSource + ".") }

    /// Whether it earns app time: a ride or a lift; recorded, not typed in; some time long; and, if Pelotonal saved it,
    /// one the watch says was on neither machine (a Tonal or bike session earns from the server or iCloud, and one from a
    /// watch build that doesn't say is taken for one of those).
    public var earns: Bool {
        guard !id.isEmpty, activity != .other, !userEntered, end > start, seconds.isFinite, seconds > 0 else { return false }
        return !isHomeGym || machine == .noMachine
    }
}

/// The adjustable part of the deal.
public struct EarnSettings: Codable, Equatable, Sendable {
    /// App minutes for one minute under tension on the Tonal.
    public var perTensionMinute: Double = 5
    /// App minutes for one bike mile.
    public var perBikeMile: Double = 1
    /// App minutes for 1,000 steps.
    public var perThousandSteps: Double = 10
    /// App minutes for one minute of a tracked ride or lift.
    public var perWorkoutMinute: Double = 1
    /// The most the bank holds, in minutes. 0 is no limit, and the default.
    public var capMinutes: Int = 0
    /// Whether unused time is still there the next day. Off by default: each day starts at zero.
    public var carryOver: Bool = false
    /// The emergency pass, in minutes, once a day (0 turns it off).
    public var emergencyMinutes: Int = 5
    /// How an unlock's minutes run down. On: only time spent in the locked apps counts, by Apple's Screen Time counter
    /// (`EarnedTime.Meter`). Off: by the clock, open or not.
    public var countsUse: Bool = true
    /// The lengths, in minutes, offered wherever "Use Now" asks how long: the lock screen's menu, the notification's
    /// buttons and the picker's quick choices. One to three, shortest first, each one of `presetLadder`.
    public var presetMinutes: [Int] = EarnSettings.defaultPresets

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case perTensionMinute, perBikeMile, perThousandSteps, perWorkoutMinute, capMinutes, carryOver, emergencyMinutes
        case countsUse, presetMinutes
    }

    /// Reads settings saved by any build. The oldest have no `carryOver`, and their 3-hour cap was the old default, not a
    /// choice: they take the new deal (no limit, nothing carried over).
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        let fresh = EarnSettings()
        perTensionMinute = try box.decodeIfPresent(Double.self, forKey: .perTensionMinute) ?? fresh.perTensionMinute
        perBikeMile = try box.decodeIfPresent(Double.self, forKey: .perBikeMile) ?? fresh.perBikeMile
        perThousandSteps = try box.decodeIfPresent(Double.self, forKey: .perThousandSteps) ?? fresh.perThousandSteps
        // Older settings have none: tracked workouts start at the default.
        perWorkoutMinute = try box.decodeIfPresent(Double.self, forKey: .perWorkoutMinute) ?? fresh.perWorkoutMinute
        if let carry = try box.decodeIfPresent(Bool.self, forKey: .carryOver) {
            carryOver = carry
            capMinutes = try box.decodeIfPresent(Int.self, forKey: .capMinutes) ?? fresh.capMinutes
        } else {
            carryOver = fresh.carryOver
            capMinutes = fresh.capMinutes
        }
        emergencyMinutes = try box.decodeIfPresent(Int.self, forKey: .emergencyMinutes) ?? fresh.emergencyMinutes
        // Older settings also carry "partnerMinutes", the most a code opened. A code opens up to `PartnerCode.longest`
        // now, so it is no longer read, and it is left out when they are saved again.
        // The oldest have neither of these: they take counting by use and 15 / 30.
        countsUse = try box.decodeIfPresent(Bool.self, forKey: .countsUse) ?? fresh.countsUse
        presetMinutes = try box.decodeIfPresent([Int].self, forKey: .presetMinutes) ?? fresh.presetMinutes
        self = clamped()
    }

    public static let rateRange: ClosedRange<Double> = 0...60
    /// A bank limit, when there is one.
    public static let capRange: ClosedRange<Int> = 15...720
    /// The limits the screen steps through, smallest first; 0 (no limit) is the loosest and comes last.
    public static let capLadder = [15, 30, 45, 60, 90, 120, 180, 240, 360, 480, 720, 0]
    public static let emergencyRange: ClosedRange<Int> = 0...30
    /// The "Use Now" lengths as they come.
    public static let defaultPresets = [15, 30]
    /// A length moves a minute at a time below this many minutes, and in steps of it from there.
    public static let presetStep = 5
    /// One minute is the least Screen Time counts (`EarnedTime.Meter`) and the least the bank calls banked.
    public static let presetRange: ClosedRange<Int> = 1...240
    /// Every length there is, shortest first: 1, 2, 3, 4, 5, then 10, 15 and on in 5-minute steps to 4 hours.
    public static let presetLadder: [Int] = Array(presetRange.lowerBound..<presetStep)
        + Array(stride(from: presetStep, through: presetRange.upperBound, by: presetStep))
    /// Apple's lock-screen menu has three lines, and a notification shows four buttons.
    public static let mostPresets = 3

    /// The length of the ladder nearest to `minutes`: itself under 5 minutes, the nearest 5 from there, 4 hours at most.
    static func onLadder(_ minutes: Int) -> Int {
        let inside = min(max(minutes, presetRange.lowerBound), presetRange.upperBound)
        return inside < presetStep ? inside : (inside + presetStep / 2) / presetStep * presetStep
    }

    /// Lengths made fit to offer: each one of the ladder (anything under a minute isn't a length), no repeats,
    /// shortest first, three at most. Never empty: with nothing usable it is 15 and 30.
    public static func presets(_ raw: [Int]) -> [Int] {
        var seen = Set<Int>()
        let tidy = raw.filter { $0 >= presetRange.lowerBound }
            .map(onLadder)
            .filter { seen.insert($0).inserted }
            .sorted()
        return tidy.isEmpty ? defaultPresets : Array(tidy.prefix(mostPresets))
    }

    /// The lengths after one of them is moved a step along the ladder (4 goes up to 5, 5 up to 10, 5 down to 4). A
    /// length stops at its neighbour: it never passes or meets it.
    public func presetsStepping(_ index: Int, up: Bool) -> [Int] {
        var out = presetMinutes
        let ladder = Self.presetLadder
        guard out.indices.contains(index), let rung = ladder.firstIndex(of: Self.onLadder(out[index])) else { return out }
        let next = rung + (up ? 1 : -1)
        guard ladder.indices.contains(next) else { return out }
        if up, index < out.count - 1, ladder[next] >= out[index + 1] { return out }
        if !up, index > 0, ladder[next] <= out[index - 1] { return out }
        out[index] = ladder[next]
        return Self.presets(out)
    }
    /// One more length, after the longest: twice it (15, 30, then 60; 1, 2, then 4; 3, then 5), kept on the ladder.
    /// Unchanged at three.
    public func presetsAdding() -> [Int] {
        guard presetMinutes.count < Self.mostPresets, let longest = presetMinutes.last, longest < Self.presetRange.upperBound else { return presetMinutes }
        return Self.presets(presetMinutes + [min(longest * 2, Self.presetRange.upperBound)])
    }
    /// Without the last length. There is always at least one.
    public func presetsDroppingLast() -> [Int] {
        presetMinutes.count > 1 ? Array(presetMinutes.dropLast()) : presetMinutes
    }

    public func rate(_ source: EarnSource) -> Double {
        switch source {
        case .tension: return perTensionMinute
        case .bike: return perBikeMile
        case .steps: return perThousandSteps
        case .workout: return perWorkoutMinute
        }
    }

    /// Bank seconds earned by one unit of the source: a second under tension, a metre, a step, a second of a workout.
    public func secondsPerUnit(_ source: EarnSource) -> Double {
        switch source {
        case .tension: return perTensionMinute
        case .bike: return perBikeMile * 60 / Distance.metersPerMile
        case .steps: return perThousandSteps * 60 / 1000
        case .workout: return perWorkoutMinute
        }
    }

    /// The bank limit in seconds, or nil when there is none.
    public var capSeconds: Int? { capMinutes > 0 ? capMinutes * 60 : nil }
    /// How many more seconds a bank holding `balance` can take.
    public func room(over balance: Int) -> Int { capSeconds.map { max(0, $0 - balance) } ?? .max }
    /// For comparing limits: no limit is the highest.
    public var capRank: Int { capMinutes > 0 ? capMinutes : .max }
    /// The next limit down or up the ladder from this one.
    public func capStepped(up: Bool) -> Int {
        let ladder = Self.capLadder
        if up {
            return capMinutes == 0 ? 0 : ladder.first { $0 == 0 || $0 > capMinutes } ?? 0
        }
        return capMinutes == 0 ? ladder[ladder.count - 2] : ladder.last { $0 != 0 && $0 < capMinutes } ?? ladder[0]
    }
    public var emergencySeconds: Int { emergencyMinutes * 60 }

    /// The same settings with every value inside what the screen offers (a hand-edited or damaged file can't break the bank).
    public func clamped() -> EarnSettings {
        func rate(_ value: Double) -> Double {
            value.isFinite ? min(max(value, Self.rateRange.lowerBound), Self.rateRange.upperBound) : 0
        }
        var out = self
        out.perTensionMinute = rate(perTensionMinute)
        out.perBikeMile = rate(perBikeMile)
        out.perThousandSteps = rate(perThousandSteps)
        out.perWorkoutMinute = rate(perWorkoutMinute)
        out.capMinutes = capMinutes <= 0 ? 0 : min(max(capMinutes, Self.capRange.lowerBound), Self.capRange.upperBound)
        out.emergencyMinutes = min(max(emergencyMinutes, Self.emergencyRange.lowerBound), Self.emergencyRange.upperBound)
        out.presetMinutes = Self.presets(presetMinutes)
        return out
    }
}

/// One person's bank on one phone, in whole seconds.
///
/// Credits are idempotent: each lift, ride, tracked workout and day of steps has a key, and the ledger remembers how much of it has
/// already been counted, so reading the same workout again (every refresh does) adds nothing, and a day's steps add
/// only what's new since the last look. Nothing dated before `since` (the day the lock was set up) ever counts.
public struct EarnedTime: Codable, Equatable, Sendable {
    /// Whose workouts earn here. Fixed when the lock is set up; switching the app's profile doesn't change it.
    public var owner: Rider
    public private(set) var settings: EarnSettings
    /// Workouts and steps count from this moment (a start of day).
    public private(set) var since: Date
    /// Banked seconds: 0 to the cap, if there is one. With carry-over off this is only good on `day`: readers go
    /// through `rolled`, and every change runs `rollOver` first.
    public private(set) var balance: Int
    /// The day ("2026-03-24") the balance belongs to. Nil in a bank saved before days were tracked: it counts as today's.
    public private(set) var day: String?
    public private(set) var counted: [String: Counted]
    /// The open unlock, if any. It may already be over: `settle` clears it.
    public private(set) var window: Window?
    /// The day ("2026-03-23") the emergency pass was last used.
    public private(set) var emergencyDay: String?
    /// What was earned and spent lately, oldest first (30 days at most).
    public private(set) var entries: [Entry]
    /// How many sets of use alarms have been made here, so each has a number of its own (`Meter.set`). Nil in a bank
    /// saved before use was counted.
    public private(set) var alarmSets: Int?
    /// How many unlocks in a row today ran to their latest end with no use counted at all. Either they weren't used,
    /// or the phone's counter is sending nothing; after `Meter.mostSilent` the rest of the day's unlocks run by the
    /// clock (`countsNextUnlock`). Any counted alarm clears it, and so does a new day.
    public private(set) var silentUnlocks: Int?

    /// How much of one lift, ride, tracked workout or day of steps is already in the bank.
    public struct Counted: Codable, Equatable, Sendable {
        /// Seconds under tension, metres, steps or seconds of a workout.
        public var amount: Double
        public var date: Date
        /// When a lift, ride or tracked workout began (nil in older records, and for steps): a tracked workout at the
        /// same time as a lift or a ride is that session (`sameSession`).
        public var start: Date?
        /// A lift or ride: seconds of this session the bank already paid through a tracked workout read before it
        /// (another app's copy of the same session), still to be taken off what it earns.
        public var owed: Int?
        /// A tracked workout already set against a lift or ride (its seconds went into that one's `owed`).
        public var merged: Bool?

        var interval: DateInterval? { start.map { DateInterval(start: $0, end: max($0, date)) } }
        /// This record, with what an earlier one knew that this one doesn't (its start, `owed`, `merged`).
        func keeping(_ earlier: Counted?) -> Counted {
            guard let earlier else { return self }
            var out = self
            out.start = start ?? earlier.start
            out.owed = owed ?? earlier.owed
            out.merged = merged ?? earlier.merged
            return out
        }
    }

    /// An unlock: the locked apps are open from `start` to `end`.
    public struct Window: Codable, Equatable, Sendable {
        public var start: Date
        /// When it ends by the clock. For an unlock that counts use this is only the latest it can end
        /// (`Meter.ceiling`): it is over sooner, once its use is counted.
        public var end: Date
        /// The seconds of it that came out of the bank, which "Lock Now" can give back. The rest was the emergency
        /// pass or a partner code.
        public var paid: Int
        /// The use counter, when this unlock counts use and not the clock.
        public var meter: Meter? = nil
        /// Identifies this unlock even when the system clock goes back. Absent on older windows.
        public var opener: UUID? = nil
    }

    /// The use counter of one unlock: its minutes run down only while a locked app is in use.
    ///
    /// Apple's Screen Time does the counting. The unlock asks for an alarm at each minute of use in the locked apps
    /// (a "set" of alarms, made in the phone's Screen Time by `ScreenTimeLock.follow`), and each alarm that arrives
    /// moves `used` up to its mark. When the last one arrives the apps lock. The bank paid for the whole unlock when
    /// it was made; what wasn't used goes back when it ends.
    ///
    /// The clock checks the counter, because on iOS 26 these alarms can fire early: all at once at the first pick-up
    /// of the day, when a charger is plugged in, right after they are set, the moment a locked app is opened, with
    /// no use at all (Apple developer forums 809410, 811305, 814559; called a known issue by Apple since December
    /// 2025, and still reported on 26.5 and 26.6). A real count climbs one minute at a time, no faster than the
    /// clock. So an alarm is believed only if all three hold (`Doubt`):
    ///
    /// - it comes no sooner after its set was made than its own mark (a 5-minute alarm 2 seconds in is false);
    /// - it is at most `mostStep` past what is counted (one missed alarm can be made up by the next; a jump of ten
    ///   minutes is a burst);
    /// - it adds no more use than the clock has moved since the last counted minute, give or take `latency` (so of
    ///   a burst that arrives late, when every mark has become possible, at most one or two alarms count).
    ///
    /// One that isn't believed counts nothing, and a new set is made from what is counted so far (the old set's
    /// alarms have gone off and won't come again). Each set has a number; an alarm from any other set is ignored.
    /// After `mostEarly` of those in one unlock the counter isn't to be trusted: what's left runs by the clock.
    /// Whatever the counter does, the unlock ends at `Window.end`: three times its length by the clock, at least
    /// half an hour (`ceiling`). And if unlock after unlock runs to that end with nothing counted, the day's
    /// later unlocks run by the clock (`mostSilent`).
    public struct Meter: Codable, Equatable, Sendable {
        /// Seconds of use this unlock allows in all.
        public var allowance: Int
        /// Seconds of use counted so far.
        public var used: Int
        /// The number of the live set of alarms.
        public var set: Int
        /// When the live set was made. Its alarms count use from here.
        public var armedAt: Date
        /// `used` when the live set was made: an alarm at mark `m` of this set means `base + m` seconds used.
        public var base: Int
        /// How many alarms weren't believed (each had the set made again).
        public var early: Int
        /// When `used` last moved; the unlock's start to begin with.
        public var countedAt: Date

        /// An alarm at every minute of use.
        public static let minute = 60
        /// The most alarms in one set: an hour of use. A longer unlock gets its next set when the last of these arrives.
        public static let alarmsPerSet = 60
        /// How much sooner than its mark an alarm may come and still count: the phone's count and this clock
        /// needn't agree to the second.
        public static let tolerance: TimeInterval = 5
        /// The furthest past the count an alarm may be: two minutes, so one alarm that never came is made up by
        /// the next.
        public static let mostStep = 2 * minute
        /// How late an alarm may reach the extension after the use it reports. The time of the last counted minute
        /// is when its alarm arrived, which can be a little after the minute was really reached, so the next
        /// honest alarm can seem this much too soon.
        public static let latency: TimeInterval = 20
        /// Alarms that weren't believed, forgiven in one unlock. One more and the rest runs by the clock.
        public static let mostEarly = 3
        /// Unlocks in a row that may end with nothing counted before the day's later ones run by the clock.
        public static let mostSilent = 2
        /// An unlock stays open this many times its length by the clock…
        public static let ceilingFactor = 3
        /// …and at least this long (seconds): also comfortably past the 15 minutes Apple's shortest schedule lasts.
        public static let ceilingFloor = 30 * 60

        public var left: Int { max(0, allowance - used) }
        public var isUsedUp: Bool { used >= allowance }

        /// How long by the clock an unlock with `seconds` of use still allowed may stay open.
        public static func ceiling(forUse seconds: Int) -> TimeInterval { Double(max(seconds * ceilingFactor, ceilingFloor)) }

        /// The last mark the live set counts to, in seconds of use since it was made: the last whole minute of the
        /// allowance, or an hour if more than that is left. 0 when under a minute is left to count.
        public var lastMark: Int {
            min(max(0, allowance - base), Self.alarmsPerSet * Self.minute) / Self.minute * Self.minute
        }

        /// The marks of the live set: 60, 120, … up to `lastMark`, and `spare` more minutes after it. Whole minutes
        /// only: Screen Time isn't known to keep a threshold under a minute, so an unlock is over when less than a
        /// minute of it is left, and that remainder goes back ("All 22 minutes" of a bank holding 22:37 ends at
        /// 22:00 of use and returns 37 seconds). The spare marks are there in case the last one never arrives:
        /// without them a single lost alarm would leave the apps open to the unlock's latest end.
        public var alarms: [Int] {
            let last = lastMark
            guard last > 0 else { return [] }
            return Array(stride(from: Self.minute, through: last + Self.spare * Self.minute, by: Self.minute))
        }
        /// Marks after the last one, so its work is still done if it is lost.
        public static let spare = 2
    }

    /// Why a use alarm wasn't believed (`Meter`).
    public enum Doubt: String, Equatable, Sendable {
        /// It came sooner after its set was made than its own mark.
        case beforeItsMark = "sooner than its mark"
        /// It is more than `Meter.mostStep` past what is counted.
        case tooFarAhead = "too far past the count"
        /// It adds more use than the clock has moved since the last counted minute.
        case fasterThanTheClock = "more use than clock since the last count"
    }

    /// What became of a use alarm (`useAlarm`), and so what the caller has to do next.
    public enum UseVerdict: Equatable, Sendable {
        /// Not an alarm of the live set, or no unlock is counting use: nothing changed, nothing to do.
        case stale
        /// Counted. Nothing to do.
        case counted(used: Int, left: Int)
        /// Counted, and it was the last mark of its set (or a spare after it) with use still left: the next set has
        /// to be made.
        case nextSet(used: Int, left: Int)
        /// Counted, and that was all of it (less than a minute is left, which goes back): the unlock is over. Lock
        /// the apps.
        case finished(used: Int)
        /// Not believed (`why`; it came `after` seconds from its set being made), so nothing was counted. `again`:
        /// a new set has to be made. Otherwise that was one too many, and what's left now runs by the clock
        /// (the unlock ends at `window.end`; set the clock's wake-up).
        case early(after: Int, again: Bool, why: Doubt)
    }

    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public enum Kind: String, Codable, Sendable { case lift, ride, steps, workout, unlock, refund, emergency, partner, expired }
        public var id: UUID
        public var date: Date
        public var kind: Kind
        /// Seconds added to the bank (earned, refunded) or taken from it (an unlock, negative). A pass or a partner
        /// code is 0: it costs nothing.
        public var seconds: Int
        /// Seconds earned but not banked because the bank was full.
        public var capped: Int
        /// The workout's name, "Steps", or what the unlock was.
        public var title: String
        /// Seconds under tension, metres or steps for an earning; the seconds opened for an unlock, pass or code.
        public var amount: Double
        /// The earning's key, so a later look at the same workout or day updates this line instead of adding one.
        public var key: String?
        public static let trimTitle = "Over the new limit"
    }

    /// Something that earns: one lift, one ride, or one day's steps so far.
    public struct Earning: Equatable, Sendable {
        public var key: String
        public var source: EarnSource
        public var title: String
        /// Seconds under tension, metres or steps: the whole amount, not what's new.
        public var amount: Double
        /// When it happened (a workout's end; the day's start for steps).
        public var date: Date
        /// When a lift, ride or tracked workout began, if known (`sameSession`).
        public var start: Date? = nil

        var interval: DateInterval? { start.map { DateInterval(start: $0, end: max($0, date)) } }

        /// A Tonal lift. `tensionSeconds` is the Tonal's time under tension: the sum of its sets' durations.
        public static func lift(id: String, title: String, tensionSeconds: Double, ended: Date, started: Date? = nil) -> Earning {
            Earning(key: "lift:" + id, source: .tension, title: title, amount: tensionSeconds, date: ended, start: started)
        }
        /// A household bike ride, when its distance was measured by the bike.
        public static func ride(_ ride: HouseholdRide) -> Earning? {
            guard !ride.id.isEmpty, let ended = ride.completedAt, ride.hasMeasuredDistance, ride.distanceMeters > 0 else { return nil }
            return Earning(key: "ride:" + ride.id, source: .bike, title: ride.shownTitle, amount: ride.distanceMeters, date: ended,
                           start: ride.interval?.start)
        }
        /// A tracked ride or lift, at home or away, by its minutes (pauses left out). Nil for a workout that doesn't
        /// earn here (`TrackedWorkout.earns`).
        public static func workout(_ workout: TrackedWorkout) -> Earning? {
            guard workout.earns else { return nil }
            return Earning(key: "workout:" + workout.id, source: .workout, title: workout.title,
                           amount: min(workout.seconds, EarnedTime.mostWorkout), date: workout.end, start: workout.start)
        }
        /// A day's steps so far (the day is the calendar's).
        public static func steps(_ count: Double, on day: Date, calendar: Calendar = .current) -> Earning {
            let start = calendar.startOfDay(for: day)
            return Earning(key: "steps:" + EarnedTime.dayKey(start, calendar: calendar), source: .steps, title: "Steps",
                           amount: count, date: start)
        }
    }

    public enum UnlockError: Error, Equatable, Sendable {
        /// The bank holds less than was asked for.
        case notEnough(have: Int)
        /// Today's emergency pass is gone.
        case emergencyUsed
        /// The emergency pass is set to 0 minutes.
        case emergencyOff
        /// The emergency pass is only for when nothing is banked.
        case hasBank
    }

    /// Under a minute counts as nothing banked: the screen shows whole minutes, so this is when it says 0.
    public static let leastBank = 60
    /// The most one lift can earn from: a row with more time under tension than this is damaged.
    public static let mostTension: Double = 3 * 3600
    /// Bound even a damaged Health total before converting it to integer seconds.
    static let mostEarned: Double = 1_000_000_000
    /// The most one tracked workout earns from: past this it was most likely left running.
    public static let mostWorkout: Double = 3 * 3600
    /// How long earnings stay in the list and in the idempotency record.
    public static let memory: TimeInterval = 30 * 86_400

    public init(owner: Rider, settings: EarnSettings = EarnSettings(), now: Date, calendar: Calendar = .current) {
        self.owner = owner
        self.settings = settings.clamped()
        since = calendar.startOfDay(for: now)
        balance = 0
        day = Self.dayKey(now, calendar: calendar)
        counted = [:]
        window = nil
        emergencyDay = nil
        entries = []
        alarmSets = nil
        silentUnlocks = nil
    }

    // MARK: Earning

    /// The seconds a lift's detail earns from: every set's duration, on the machine or off it, which is what the Tonal
    /// calls time under tension.
    public static func tensionSeconds(_ detail: GymActivityDetail) -> Double {
        let total = detail.movements.reduce(0.0) { sum, group in
            sum + group.sets.reduce(0.0) { $0 + max(0, $1.durationSec.flatMap { $0.isFinite ? $0 : nil } ?? 0) }
        }
        return min(total, mostTension)
    }

    /// Whether a lift, ride or day already has a record here (a lift's detail needn't be fetched again).
    public func hasCounted(_ key: String) -> Bool { counted[key] != nil }

    /// Whether something dated `date` can earn: on or after the day the lock was set up, and not in the future.
    public func counts(_ date: Date, now: Date) -> Bool { date >= since && date <= now.addingTimeInterval(86_400) }

    // MARK: Days

    /// A new day: with carry-over off, what's left from an earlier day is gone. Every change runs this first.
    /// Returns the seconds that expired.
    @discardableResult
    public mutating func rollOver(now: Date, calendar: Calendar = .current) -> Int {
        let today = Self.dayKey(now, calendar: calendar)
        // Same day, or the clock went back (a flight west over midnight): nothing expires.
        if let day, day >= today { return 0 }
        let stale = day != nil && !settings.carryOver
        day = today
        silentUnlocks = nil
        guard stale, balance > 0 else { return 0 }
        let gone = balance
        balance = 0
        entries.append(Entry(id: UUID(), date: calendar.startOfDay(for: now), kind: .expired, seconds: -gone, capped: 0,
                             title: "Yesterday’s unused time", amount: Double(gone)))
        return gone
    }

    /// The bank as it stands at `now`, for readers that can't save (the lock screen) or shouldn't (a view).
    public func rolled(now: Date, calendar: Calendar = .current) -> EarnedTime {
        var copy = self
        copy.rollOver(now: now, calendar: calendar)
        return copy
    }

    /// Banks what's new in these earnings and returns the seconds added. Safe to call with the same earnings again.
    @discardableResult
    public mutating func credit(_ earnings: [Earning], now: Date, calendar: Calendar = .current) -> Int {
        rollOver(now: now, calendar: calendar)
        // iCloud supplies the entire ride history. Only the bank's current window needs ordering.
        var candidates = earnings.filter { counts($0.date, now: now) && !$0.key.isEmpty && $0.amount.isFinite }
        guard !candidates.isEmpty else { return 0 }
        candidates.sort { $0.date < $1.date }
        let dayStart = calendar.startOfDay(for: now)
        let sessions = machineSessions(earnings, for: candidates)
        var added = 0
        for earning in candidates {
            let seen = Counted(amount: max(0, earning.amount), date: earning.date, start: earning.start)
            // A tracked workout at the same time as a Tonal lift or a bike ride is that session recorded again (by
            // another app, or by the watch when it lost the machine): it earns at the machine's rate, not twice.
            // Marked seen, so it stays that way.
            if earning.source == .workout, counted[earning.key] == nil, let interval = earning.interval,
               sessions.contains(where: { Self.sameSession(interval, $0) }) {
                counted[earning.key] = seen
                continue
            }
            // With carry-over off, a workout from an earlier day was that day's time. It's marked seen (so a lift's
            // detail isn't fetched again) and earns nothing now.
            if !settings.carryOver && earning.date < dayStart {
                if (counted[earning.key]?.amount ?? -1) < earning.amount { counted[earning.key] = seen.keeping(counted[earning.key]) }
                continue
            }
            // A lift or ride seen for the first time may be a session the bank already paid for through a tracked
            // workout read before it: that much comes off what it earns.
            if earning.source == .tension || earning.source == .bike, counted[earning.key] == nil, let interval = earning.interval {
                var first = seen
                first.amount = 0
                first.owed = absorb(interval)
                counted[earning.key] = first
            }
            let old = counted[earning.key]?.amount ?? 0
            let fresh = earning.amount - old
            guard fresh > 0 else {
                if counted[earning.key] == nil { counted[earning.key] = seen }
                continue
            }
            let rate = settings.secondsPerUnit(earning.source)
            // Mark the whole credited fraction (including the floating point tolerance) as paid.
            // Otherwise incremental reads can pay an extra second. Ignore the excess of an
            // implausibly large total permanently so repeated reads cannot earn it again.
            let whole = (fresh * rate + 1e-6).rounded(.down)
            let earned = rate > 0 ? Int(min(whole, Self.mostEarned)) : 0
            let paidThrough = rate > 0 && whole < Self.mostEarned ? old + Double(earned) / rate : earning.amount
            var record = Counted(amount: paidThrough, date: earning.date, start: earning.start).keeping(counted[earning.key])
            let offset = min(earned, record.owed ?? 0)
            if offset > 0 { record.owed = (record.owed ?? 0) - offset }
            counted[earning.key] = record
            let payable = earned - offset
            guard payable > 0 else { continue }
            let banked = min(payable, settings.room(over: balance))
            balance += banked
            added += banked
            note(earning, banked: banked, capped: payable - banked, now: now)
        }
        return added
    }

    /// Only new tracked workouts need matching. Keep machine sessions outside the bank's window
    /// if they could overlap a workout that straddles its start.
    private func machineSessions(_ earnings: [Earning], for candidates: [Earning]) -> [DateInterval] {
        let first = candidates.lazy.filter { $0.source == .workout && counted[$0.key] == nil }.compactMap(\.start).min()
        guard let first else { return [] }
        var sessions: [DateInterval] = []
        for item in earnings where item.source == .tension || item.source == .bike {
            if let span = item.interval, span.end >= first { sessions.append(span) }
        }
        for (key, item) in counted where key.hasPrefix("lift:") || key.hasPrefix("ride:") {
            if let span = item.interval, span.end >= first { sessions.append(span) }
        }
        return sessions
    }

    /// The seconds the bank already paid for the session in `interval` through tracked workouts read before its lift
    /// or ride. Those workouts are marked, so no other lift or ride takes them off again.
    private mutating func absorb(_ interval: DateInterval) -> Int {
        var paid = 0
        for (key, record) in counted where key.hasPrefix("workout:") && record.merged != true {
            guard let other = record.interval, Self.sameSession(other, interval) else { continue }
            for entry in entries where entry.key == key { paid += max(0, entry.seconds) }
            counted[key]?.merged = true
        }
        return paid
    }

    /// Whether two stretches of time are one session: they share at least half of the shorter one. A walk that starts
    /// as a lift ends, or a ride that runs a few minutes into another, is a workout of its own.
    public static func sameSession(_ a: DateInterval, _ b: DateInterval) -> Bool {
        guard let shared = a.intersection(with: b) else { return false }
        let shorter = min(a.duration, b.duration)
        return shorter > 0 ? shared.duration >= shorter / 2 : a.start >= b.start && a.start <= b.end
    }

    private mutating func note(_ earning: Earning, banked: Int, capped: Int, now: Date) {
        let kind: Entry.Kind
        switch earning.source {
        case .tension: kind = .lift
        case .bike: kind = .ride
        case .steps: kind = .steps
        case .workout: kind = .workout
        }
        // A workout is listed when it ended; a day's steps when they were last counted, kept inside their own day.
        let stamp = kind == .steps ? max(earning.date, min(now, earning.date.addingTimeInterval(86_399))) : earning.date
        if let index = entries.lastIndex(where: { $0.key == earning.key }) {
            entries[index].seconds += banked
            entries[index].capped += capped
            entries[index].amount = earning.amount
            entries[index].date = stamp
        } else {
            entries.append(Entry(id: UUID(), date: stamp, kind: kind, seconds: banked, capped: capped, title: earning.title,
                                 amount: earning.amount, key: earning.key))
        }
    }

    // MARK: Spending

    public var hasBank: Bool { balance >= Self.leastBank }

    /// Whether the locked apps are open right now: an unlock that hasn't reached its end by the clock, and, when it
    /// counts use, hasn't used all it allows.
    public func isOpen(at now: Date) -> Bool {
        guard let window, window.end > now else { return false }
        return !(window.meter?.isUsedUp ?? false)
    }

    /// Seconds until the open unlock ends by the clock (0 when locked). For an unlock that counts use this is the
    /// latest it can end, not what's left of it: that is `useLeft`.
    public func remaining(at now: Date) -> Int {
        guard let window, isOpen(at: now) else { return 0 }
        return Int(window.end.timeIntervalSince(now).rounded(.up))
    }

    /// Seconds of use the open unlock still allows. Nil when locked, and for an unlock that runs by the clock.
    public func useLeft(at now: Date) -> Int? {
        isOpen(at: now) ? window?.meter?.left : nil
    }

    /// Opens the locked apps for `seconds` out of the bank: of use in them when `settings.countsUse`, by the clock
    /// otherwise. While they're already open it adds to what's left, in whichever way that unlock runs.
    @discardableResult
    public mutating func unlock(seconds: Int, now: Date, calendar: Calendar = .current) throws -> Window {
        // An unlock that has run out gives back what it didn't use before a new one is paid for.
        settle(now: now, calendar: calendar)
        guard seconds > 0, balance >= seconds else { throw UnlockError.notEnough(have: balance) }
        balance -= seconds
        entries.append(Entry(id: UUID(), date: now, kind: .unlock, seconds: -seconds, capped: 0, title: "Unlocked", amount: Double(seconds)))
        return open(seconds, paid: seconds, now: now, calendar: calendar)
    }

    public func emergencyAvailable(now: Date, calendar: Calendar = .current) -> Bool {
        settings.emergencyMinutes > 0 && !rolled(now: now, calendar: calendar).hasBank && emergencyDay != Self.dayKey(now, calendar: calendar)
    }

    /// The emergency pass: a few minutes, once a calendar day, only with nothing banked. No code.
    @discardableResult
    public mutating func useEmergencyPass(now: Date, calendar: Calendar = .current) throws -> Window {
        guard settings.emergencyMinutes > 0 else { throw UnlockError.emergencyOff }
        settle(now: now, calendar: calendar)
        guard !hasBank else { throw UnlockError.hasBank }
        let today = Self.dayKey(now, calendar: calendar)
        guard emergencyDay != today else { throw UnlockError.emergencyUsed }
        emergencyDay = today
        let seconds = settings.emergencySeconds
        entries.append(Entry(id: UUID(), date: now, kind: .emergency, seconds: 0, capped: 0, title: "Emergency pass", amount: Double(seconds)))
        return open(seconds, paid: 0, now: now, calendar: calendar)
    }

    /// A partner code checked out (`PartnerCodeGate`): open for `seconds`, the length picked once the code was
    /// accepted, kept between a minute and four hours (`PartnerCode.length`). The bank isn't touched.
    @discardableResult
    public mutating func partnerUnlock(seconds asked: Int, now: Date, calendar: Calendar = .current) -> Window {
        settle(now: now, calendar: calendar)
        let seconds = PartnerCode.length(asked)
        entries.append(Entry(id: UUID(), date: now, kind: .partner, seconds: 0, capped: 0, title: "Partner code", amount: Double(seconds)))
        return open(seconds, paid: 0, now: now, calendar: calendar)
    }

    /// A monitor callback from a refused unlock must never name a later unlock.
    mutating func keepAlarmSequence(from other: EarnedTime) {
        if (other.alarmSets ?? 0) > (alarmSets ?? 0) { alarmSets = other.alarmSets }
    }

    /// For comparing the persisted purchase before and after scheduling.
    mutating func normalizeSchedule(from other: EarnedTime) {
        window = other.window
        alarmSets = other.alarmSets
    }

    /// The number for a new set of use alarms.
    private mutating func newSet() -> Int {
        let next = (alarmSets ?? 0) + 1
        alarmSets = next
        return next
    }

    /// Whether the next unlock made here will count use: the setting, unless today's unlocks keep ending with
    /// nothing counted (`Meter.mostSilent`), which is what a counter that sends nothing looks like.
    public var countsNextUnlock: Bool { settings.countsUse && (silentUnlocks ?? 0) < Meter.mostSilent }

    private mutating func open(_ seconds: Int, paid: Int, now: Date, calendar: Calendar) -> Window {
        let opener = entries.last?.id
        var next: Window
        if let window, isOpen(at: now) {
            // More time for an unlock that's running: it goes on the way it runs, whatever the setting says now.
            next = window
            // Of what the running unlock was paid, only the part it could still give back carries into the longer
            // one; the rest has been used. (Without this, a code typed after 14 of 15 banked minutes were used
            // would turn those 14 into "free" ones and hand the banked 15 back.)
            next.paid = unused(closing: window, now: now, byHand: false, calendar: calendar) + paid
            // Yesterday's unlock (carry-over off) has nothing to give back; what is added now is today's.
            if !settings.carryOver, window.start < calendar.startOfDay(for: now) {
                next.start = now
                next.opener = opener
            }
            if var meter = window.meter {
                // The alarms were set for the old allowance, and a set can't be added to: a new one, from what's
                // counted so far. The latest end moves out to suit what's now left.
                meter.allowance += seconds
                meter.set = newSet()
                meter.armedAt = now
                meter.base = meter.used
                next.meter = meter
                next.end = max(window.end, now.addingTimeInterval(Meter.ceiling(forUse: meter.left)))
            } else {
                next.end = window.end.addingTimeInterval(Double(seconds))
            }
        } else if countsNextUnlock {
            next = Window(start: now, end: now.addingTimeInterval(Meter.ceiling(forUse: seconds)), paid: paid,
                          meter: Meter(allowance: seconds, used: 0, set: newSet(), armedAt: now, base: 0, early: 0, countedAt: now),
                          opener: opener)
        } else {
            next = Window(start: now, end: now.addingTimeInterval(Double(seconds)), paid: paid, opener: opener)
        }
        window = next
        return next
    }

    // MARK: Counting use

    /// A use alarm arrived: `seconds` of use in the locked apps since alarm set number `set` was made, says the
    /// phone's Screen Time. Believed only if the clock allows it (`Meter`); the verdict says what to do next.
    @discardableResult
    public mutating func useAlarm(set: Int, seconds: Int, now: Date, calendar: Calendar = .current) -> UseVerdict {
        guard var window, var meter = window.meter, meter.set == set, seconds > 0, isOpen(at: now) else { return .stale }
        let after = now.timeIntervalSince(meter.armedAt)
        let total = min(meter.allowance, meter.base + seconds)
        var doubt: Doubt?
        if after + Meter.tolerance < Double(seconds) {
            doubt = .beforeItsMark
        } else if total - meter.used > Meter.mostStep {
            doubt = .tooFarAhead
        } else if total > meter.used, Double(total - meter.used) > now.timeIntervalSince(meter.countedAt) + Meter.latency {
            doubt = .fasterThanTheClock
        }
        if let doubt {
            meter.early += 1
            if meter.early > Meter.mostEarly {
                byClock(window, left: meter.left, now: now)
                return .early(after: Int(after), again: false, why: doubt)
            }
            // Its set is spent (an alarm goes off once), so a new one, counting on from what's counted.
            meter.set = newSet()
            meter.armedAt = now
            meter.base = meter.used
            window.meter = meter
            self.window = window
            return .early(after: Int(after), again: true, why: doubt)
        }
        guard total > meter.used else { return .counted(used: meter.used, left: meter.left) }   // one that arrived late
        let wasLast = seconds >= meter.lastMark
        meter.used = total
        meter.countedAt = now
        silentUnlocks = nil   // the counter works
        window.meter = meter
        if meter.left < Meter.minute {
            // Nothing more can be counted (the alarms are whole minutes), so it is over; the odd seconds go back.
            self.window = nil
            giveBack(unused(closing: window, now: now, byHand: false, calendar: calendar), title: "Unused time", now: now)
            return .finished(used: meter.used)
        }
        if wasLast {
            meter.set = newSet()
            meter.armedAt = now
            meter.base = meter.used
            window.meter = meter
        }
        self.window = window
        return wasLast ? .nextSet(used: meter.used, left: meter.left) : .counted(used: meter.used, left: meter.left)
    }

    /// The live set of alarms is no longer in the phone's Screen Time (it was never made, or was lost): a new set,
    /// counting on from what's counted so far. Nil when no open unlock counts use.
    @discardableResult
    public mutating func remakeAlarms(now: Date) -> Meter? {
        guard var window, var meter = window.meter, isOpen(at: now) else { return nil }
        meter.set = newSet()
        meter.armedAt = now
        meter.base = meter.used
        window.meter = meter
        self.window = window
        return meter
    }

    /// Alarm set number `set` couldn't be made at all (Screen Time refused it, or under a minute is left to count):
    /// what's left of the open unlock runs by the clock from now. Returns its new end; nil when that set isn't the
    /// live one of an open unlock (another process has moved on, and this one's failure says nothing about it).
    @discardableResult
    public mutating func countByClock(set: Int, now: Date) -> Date? {
        guard let window, let meter = window.meter, meter.set == set, isOpen(at: now) else { return nil }
        byClock(window, left: meter.left, now: now)
        return self.window?.end
    }

    /// Turns an unlock that counts use into one that runs by the clock for the `left` seconds it still allows. Of
    /// those, only the part the bank paid for can still be given back (a pass or a code was used first).
    private mutating func byClock(_ window: Window, left: Int, now: Date) {
        self.window = Window(start: window.start, end: min(window.end, now.addingTimeInterval(Double(left))), paid: min(window.paid, left),
                             opener: window.opener)
    }

    // MARK: Ending an unlock

    /// The paid seconds of `window` that are unused at `now`: what ending it gives back, before any bank limit.
    /// `byHand`: it is being locked early ("Lock Now", the shortcut, the lock being turned off); otherwise it ran out.
    ///
    /// By the clock, an unlock locked early gives back the seconds left; one that ran out, nothing. Counting use,
    /// either gives back the use that was never counted, except that locking early counts the minute in progress
    /// as used as far as the clock allows (the seconds since the last counted minute, 60 at most): otherwise
    /// opening an app for 50 seconds and locking again would be free every time. A pass or a partner code gives
    /// nothing back, and they are used before the banked part. With carry-over off, an unlock made on an earlier
    /// day spent that day's time: after midnight it gives nothing back.
    private func unused(closing window: Window, now: Date, byHand: Bool, calendar: Calendar) -> Int {
        guard settings.carryOver || window.start >= calendar.startOfDay(for: now) else { return 0 }
        let left: Int
        if let meter = window.meter {
            var used = meter.used
            if byHand {
                let since = max(0, Int(now.timeIntervalSince(meter.countedAt).rounded(.up)))
                used = min(meter.allowance, used + min(Meter.minute, since))
            }
            left = meter.allowance - used
        } else {
            guard window.end > now else { return 0 }
            left = Int(window.end.timeIntervalSince(now).rounded(.down))
        }
        return min(max(0, left), window.paid)
    }

    /// Banks `seconds` given back by an unlock, as far as a bank limit leaves room, and lists it. Returns what was banked.
    @discardableResult
    private mutating func giveBack(_ seconds: Int, title: String, now: Date) -> Int {
        let banked = min(seconds, settings.room(over: balance))
        guard banked > 0 else { return 0 }
        balance += banked
        entries.append(Entry(id: UUID(), date: now, kind: .refund, seconds: banked, capped: seconds - banked, title: title, amount: Double(seconds)))
        return banked
    }

    /// What "Lock Now" would give back at `now`, for the screen to say before it's pressed.
    public func lockRefund(at now: Date, calendar: Calendar = .current) -> Int {
        let bank = rolled(now: now, calendar: calendar)
        guard let window = bank.window, bank.isOpen(at: now) else { return 0 }
        return min(bank.unused(closing: window, now: now, byHand: true, calendar: calendar), bank.settings.room(over: bank.balance))
    }

    /// "Lock Now": closes the unlock and gives back what's unused of the part that came from the bank (`unused`).
    /// Returns the seconds given back.
    @discardableResult
    public mutating func lockNow(now: Date, calendar: Calendar = .current) -> Int {
        rollOver(now: now, calendar: calendar)
        guard let window else { return 0 }
        let open = isOpen(at: now)
        self.window = nil
        // One that had already run out, found still unsettled, ends as it would have by itself.
        guard open || window.meter != nil else { return 0 }
        return giveBack(unused(closing: window, now: now, byHand: open, calendar: calendar), title: open ? "Locked early" : "Unused time", now: now)
    }

    /// Clears an unlock that has run out: its end by the clock has come, or all its use is counted. True when it
    /// did: the apps must be locked again. One that counted use gives back what wasn't used. `slack` lets a wake-up
    /// that comes a little early (Apple's end-of-window warning) still count as the end.
    @discardableResult
    public mutating func settle(now: Date, slack: TimeInterval = 0, calendar: Calendar = .current) -> Bool {
        // Every wake-up settles (the app coming forward, an unlock's end, midnight), so this is also where a new day starts.
        rollOver(now: now, calendar: calendar)
        guard let window, window.end <= now.addingTimeInterval(slack) || (window.meter?.isUsedUp ?? false) else { return false }
        self.window = nil
        if let meter = window.meter {
            giveBack(unused(closing: window, now: now, byHand: false, calendar: calendar), title: "Unused time", now: now)
            // It ran its whole length by the clock and not one minute was counted.
            if meter.used == 0 { silentUnlocks = (silentUnlocks ?? 0) + 1 }
        }
        return true
    }

    // MARK: What an unlock came to

    /// What an unlock came to when it ended, for the notification that says the apps are locked again
    /// (`LockedNotice`).
    public struct Receipt: Equatable, Sendable {
        /// Seconds the unlock cost the bank: what it took out, less what came back when it ended. So for an unlock
        /// that counts use it is the use that was counted (and, locked early, the minute in progress), never the
        /// length that was picked; by the clock, the time it was open.
        public var used: Int
        /// Some or all of it was free: an emergency pass or a partner code, which are used before the banked part.
        public var free: Bool
        /// Banked seconds now, with what came back.
        public var left: Int
        /// Unused time is still there tomorrow (the carry-over setting), so what's left isn't only today's.
        public var carries: Bool

        public init(used: Int, free: Bool, left: Int, carries: Bool) {
            self.used = used; self.free = free; self.left = left; self.carries = carries
        }
    }

    /// The receipt for the unlock that the change from `before` to this bank ended: by "Lock Now", by its use being
    /// counted up, or by its end by the clock. Nil when that change ended nothing, which is how the three processes
    /// that can end an unlock (the app, the monitor, the shortcut in the app) tell which of them did.
    public func receipt(since before: EarnedTime, now: Date, calendar: Calendar = .current) -> Receipt? {
        guard let ended = before.window, window == nil else { return nil }
        // What it took out of the bank: its "Unlocked" lines, one from its start and one for each time more was added.
        let opener = ended.opener.flatMap { id in before.entries.lastIndex { $0.id == id } }
            ?? before.entries.lastIndex { $0.date == ended.start && [.unlock, .emergency, .partner].contains($0.kind) }
        let its = opener.map { before.entries[$0...] } ?? before.entries.filter { $0.date >= ended.start }[...]
        let took = its.filter { $0.kind == .unlock }.reduce(0) { $0 - $1.seconds }
        // What came back: the bank's gain across the change, from where it stood once any new day had begun.
        let back = max(0, balance - before.rolled(now: now, calendar: calendar).balance)
        let free = took == 0 || its.contains { $0.kind == .emergency || $0.kind == .partner }
        return Receipt(used: max(0, took - back), free: free, left: balance, carries: settings.carryOver)
    }

    // MARK: Settings and upkeep

    /// Account for yesterday under the old rules before recording a reduction in the bank limit.
    public mutating func apply(_ settings: EarnSettings, now: Date = Date(), calendar: Calendar = .current) {
        let next = settings.clamped()
        if let cap = next.capSeconds, balance > cap { rollOver(now: now, calendar: calendar) }
        self.settings = next
        guard let cap = next.capSeconds, balance > cap else { return }
        entries.append(Entry(id: UUID(), date: now, kind: .expired, seconds: cap - balance, capped: 0,
                             title: Entry.trimTitle, amount: Double(balance - cap)))
        balance = cap
    }

    /// Forgets what's older than `memory`. `since` moves up with it, so a forgotten workout can't be banked twice.
    public mutating func trim(now: Date, calendar: Calendar = .current) {
        let horizon = calendar.startOfDay(for: now.addingTimeInterval(-Self.memory))
        guard horizon > since else { return }
        since = horizon
        counted = counted.filter { $0.value.date >= horizon }
        entries.removeAll { $0.date < horizon }
    }

    // MARK: Reading

    /// Today's lines, newest first.
    public func today(now: Date, calendar: Calendar = .current) -> [Entry] {
        let start = calendar.startOfDay(for: now)
        return entries.filter { $0.date >= start }.sorted { $0.date > $1.date }
    }

    /// Seconds banked today from workouts and steps (refunds aren't earnings).
    public func earnedToday(now: Date, calendar: Calendar = .current) -> Int {
        today(now: now, calendar: calendar).filter { [.lift, .ride, .workout, .steps].contains($0.kind) }.reduce(0) { $0 + $1.seconds }
    }

    /// "2026-03-23" in the calendar's time zone.
    public static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Whole minutes in words: "0 min", "45 min", "1 h 5 min", "3 h".
    public static func minutesText(_ seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    /// A countdown: "14:59", "1:02:07".
    public static func clockText(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// How long to open the locked apps for. The picker in Pelotonal starts at 1 minute, moves a minute at a time up to 5
/// and from there in 5-minute steps (`EarnSettings.presetLadder`). The notification carries up to three lengths that
/// fit the bank, plus a way into the picker.
///
/// The lengths offered are the person's own (`EarnSettings.presetMinutes`, 15 and 30 until they change them): on the
/// lock screen's menu, on the notification's buttons and as the picker's quick choices.
public enum UnlockChoices {
    /// The picker's step, in minutes, from 5 minutes up. Under that it moves a minute at a time.
    public static let stepMinutes = EarnSettings.presetStep

    /// What the picker offers for a bank of `balance` seconds, in seconds: 1, 2, 3, 4, 5, then 10, 15 … minutes, then
    /// all of it when that is at least a minute more than the last step (so the last few minutes can be used too).
    /// Unlike a saved length it has no 4-hour end: it goes as far as the bank does. Empty with under a minute banked.
    public static func picker(balance: Int) -> [Int] {
        guard balance >= EarnedTime.leastBank else { return [] }
        let step = stepMinutes * 60
        var out = Array(stride(from: 60, to: step, by: 60).prefix { $0 <= balance })
        if balance >= step { out += stride(from: step, through: balance, by: step) }
        if balance - (out.last ?? 0) >= 60 { out.append(balance) }
        return out
    }

    /// What the picker offers once a partner code is accepted, in seconds: 1 to 5 minutes and 5-minute steps to an
    /// hour, as for the bank, then quarter hours up to `most` (four hours, `PartnerCode.longest`), so the long end is
    /// a few presses away. The person's Use Now lengths (`presets`, in minutes) are steps too, so each quick pick
    /// lands on one.
    public static func code(most: Int = PartnerCode.longest, presets: [Int] = EarnSettings.defaultPresets) -> [Int] {
        guard most >= EarnedTime.leastBank else { return [] }
        let hour = 3600, quarter = 15 * 60
        var out = picker(balance: min(most, hour))
        if most > hour {
            out += stride(from: hour + quarter, through: most, by: quarter)
            if most - (out.last ?? 0) >= 60 { out.append(most) }
        }
        let quick = presets.map { $0 * 60 }.filter { (EarnedTime.leastBank...most).contains($0) }
        return Array(Set(out + quick)).sorted()
    }

    /// "1 minute", "15 minutes": a length in the words of the lock screen's menu and the notification's buttons.
    public static func words(minutes: Int) -> String { "\(minutes) \(minutes == 1 ? "minute" : "minutes")" }

    /// What the "How long?" notification offers when held.
    public struct Quick: Equatable, Hashable, Sendable {
        /// A button for each of these lengths, in minutes, shortest first: the person's lengths that the bank covers.
        public var minutes: [Int]
        /// A "Use All of It" button too: the bank is smaller than one of their lengths.
        public var all: Bool
        public init(minutes: [Int], all: Bool) { self.minutes = minutes; self.all = all }
        /// What each button spends of a bank of `balance` seconds, in their order.
        public func seconds(of balance: Int) -> [Int] { minutes.map { $0 * 60 } + (all ? [balance] : []) }
    }

    /// The notification's buttons for a bank of `balance` seconds and the person's lengths (`presets`, minutes).
    public static func quick(balance: Int, presets: [Int]) -> Quick {
        let fit = presets.filter { $0 * 60 <= balance }
        return Quick(minutes: fit, all: fit.count < presets.count)
    }

    /// In the open app and on the widget the buttons spend what they say, and no two say the same time. A length that is
    /// the whole bank needs no “All” beside it; one that would only leave the bank's last seconds behind gives way to it
    /// ("All 15 min" of 15:30), so that nothing is lost.
    /// A notification may be used later with a different balance and still uses its registered set of actions.
    public static func buttons(balance: Int, presets: [Int]) -> Quick {
        let choices = quick(balance: balance, presets: presets), minutes = balance / 60
        guard choices.all, choices.minutes.contains(minutes) else { return choices }
        return balance % 60 == 0 ? Quick(minutes: choices.minutes, all: false)
                                 : Quick(minutes: choices.minutes.filter { $0 != minutes }, all: true)
    }

    /// Every set of buttons `quick` can return for these lengths: none of them fit, the shortest fits, the shortest
    /// two… iOS wants a notification's buttons registered ahead of time, as a category, so the app registers these
    /// at launch and again whenever the lengths change.
    public static func quickSets(presets: [Int]) -> [Quick] {
        (0...presets.count).map { Quick(minutes: Array(presets.prefix($0)), all: $0 < presets.count) }
    }

    public static let categoryPrefix = "homegym.unlock."
    /// "homegym.unlock.15-30", "homegym.unlock.15-all", "homegym.unlock.all".
    public static func category(_ quick: Quick) -> String {
        categoryPrefix + (quick.minutes.map(String.init) + (quick.all ? ["all"] : [])).joined(separator: "-")
    }
    /// The category a notification sent with this much banked should carry.
    public static func category(balance: Int, presets: [Int]) -> String { category(quick(balance: balance, presets: presets)) }

    public static let usePrefix = "homegym.unlock.use."
    public static func useAction(_ minutes: Int) -> String { usePrefix + String(minutes) }
    /// "Use All of It", when the bank is smaller than one of the person's lengths.
    public static let useAllAction = "homegym.unlock.use.all"
    /// "Other Amount…": opens Pelotonal on the picker.
    public static let otherAction = "homegym.unlock.other"
    /// The one notification that asks; sending again replaces it.
    public static let noticeID = "homegym.unlock.ask"

    /// The seconds a tapped button asks for, never more than the bank holds. Nil for anything that isn't a length
    /// (a plain tap, "Other Amount…", another notification's button). "Use All of It" is only offered when the bank
    /// is smaller than one of the person's lengths (`presets`, minutes), so it never opens more than the longest of
    /// them, however much the bank has grown since the notification was sent.
    public static func seconds(forAction id: String, balance: Int, presets: [Int]) -> Int? {
        if id == useAllAction { return min(balance, presets.max().map { $0 * 60 } ?? balance) }
        guard id.hasPrefix(usePrefix), let minutes = Int(id.dropFirst(usePrefix.count)), minutes > 0 else { return nil }
        return min(minutes * 60, balance)
    }

    // MARK: The lock screen's own menu (iOS 26.4 and later)

    /// Apple's menu under the lock screen's small button has this many lines.
    public static let menuLines = 3

    /// One line of the menu under the lock screen's small button.
    public enum MenuChoice: Equatable, Sendable {
        /// Open the locked apps for this long, there and then.
        case unlock(seconds: Int)
        /// "Other Amount…": send the notification, whose tap opens the picker.
        case other
    }

    /// The menu for a bank of `balance` seconds and the person's lengths (`presets`, minutes, shortest first). Since
    /// iOS 26.4 Apple's lock screen can hang up to three choices under its small button, so the lengths can be
    /// picked right there, with no notification in between.
    ///
    /// Each position always means the same thing: line 1 is the first length or all of a smaller bank, line 2 the
    /// second, and so on; "Other Amount…" is the line after the last length, which exists only with fewer than
    /// three lengths. That is deliberate. A press is judged by the bank as it is at the press, and nothing records
    /// what the menu said when it was drawn (the lock-screen extension can't save), so if the bank changed in
    /// between, a press can open less than its line said, never more than its position's length, and "Other
    /// Amount…" can never spend.
    public static func menu(balance: Int, presets: [Int], canAsk: Bool) -> [MenuChoice] {
        guard balance >= EarnedTime.leastBank, let shortest = presets.first else { return [] }
        var out: [MenuChoice] = []
        for minutes in presets.prefix(menuLines) {
            out.append(.unlock(seconds: min(minutes * 60, balance)))
            if minutes * 60 >= balance { break }   // that line is all of it: there's nothing longer to offer
        }
        // "Other Amount…" needs its own place (the line after every length), a bank bigger than the shortest length,
        // and a notification to send: without one, other amounts are in Pelotonal.
        if canAsk, out.count == presets.count, presets.count < menuLines, balance > shortest * 60 { out.append(.other) }
        return out
    }

    /// What position `index` of the menu means for a bank of `balance` seconds now, whatever the menu showed. Nil
    /// when there is nothing banked, or no such position.
    public static func menuChoice(at index: Int, balance: Int, presets: [Int]) -> MenuChoice? {
        guard balance >= EarnedTime.leastBank, index >= 0, index < menuLines else { return nil }
        if index < presets.count { return .unlock(seconds: min(presets[index] * 60, balance)) }
        return index == presets.count ? .other : nil
    }

    /// "15 minutes", "All 22 minutes", "Other Amount…".
    public static func menuLabel(_ choice: MenuChoice, balance: Int) -> String {
        switch choice {
        case .other: return "Other Amount…"
        case .unlock(let seconds):
            let words = words(minutes: max(1, seconds / 60))
            return seconds >= balance ? "All \(words)" : words
        }
    }

    public static let noticeTitle = "How long?"
    public static func noticeBody(_ ledger: EarnedTime, now: Date, calendar: Calendar = .current) -> String {
        let bank = ledger.rolled(now: now, calendar: calendar)
        let earned = "\(EarnedTime.minutesText(bank.balance)) earned\(bank.settings.carryOver ? "" : " today")."
        return quick(balance: bank.balance, presets: bank.settings.presetMinutes).minutes.isEmpty
            ? "\(earned) Hold this to use it, or tap to open Pelotonal."
            : "\(earned) Hold this to pick, or tap to choose in Pelotonal."
    }
}

/// The notification that says the apps are locked again and what the unlock came to. It is sent when the apps lock
/// without a press in Pelotonal: the "Lock My Apps Now" shortcut (an automation can run it when a locked app closes),
/// and an unlock ending by itself (its use counted up, or its end by the clock). A press on Lock Now in the app sends
/// none: the numbers are on the screen.
public enum LockedNotice {
    /// Every one of these notifications has an id starting with this; a new one replaces the last.
    public static let idPrefix = "homegym.lock.locked"
    public static func id(at now: Date) -> String { "\(idPrefix).\(Int(now.timeIntervalSince1970))" }
    public static let thread = "homegym.lock"
    public static let title = "Apps locked"

    /// "Used 7 min. 23 min left today." Whole minutes, as the bank is shown everywhere else: what's left rounded
    /// down as always, and what was used rounded up, so the two add up to what the bank held (7:20 used of 30
    /// minutes reads "Used 8 min. 22 min left today.").
    public static func body(_ receipt: EarnedTime.Receipt) -> String {
        let when = receipt.carries ? "" : " today"
        let left = receipt.left >= EarnedTime.leastBank ? "\(EarnedTime.minutesText(receipt.left)) left\(when)." : "Nothing left\(when)."
        if receipt.used > 0 { return "Used \(EarnedTime.minutesText((receipt.used + 59) / 60 * 60)). \(left)" }
        // Nothing billed. Either a pass or a code covered it, or an unlock that counts use saw under a minute of it
        // (a minute is the least it counts).
        return (receipt.free ? "That time wasn’t from your bank. " : "Under a minute used, so it all came back. ") + left
    }
}

/// The lock screen's "Enter Sam’s Code": with nothing banked and no emergency pass left, the button leads to Pelotonal's
/// entry for the partner's code. Apple's lock screen can't hold a text field, and before iOS 26.5 its button can't open
/// an app either (`ShieldActionResponse.openParentalControlsApp` is new in 26.5). So the press leaves a mark in the
/// shared state (`LockState.codeAsked`), and:
///
/// - **iOS 26.5 and later:** the lock screen opens Pelotonal, which sees the fresh mark as it comes forward and puts
///   up the code entry. A notification is queued a few seconds out as well, in case the lock screen couldn't open
///   it (Apple documents nothing more than the one line); Pelotonal takes it back when it opens.
/// - **Before 26.5:** the notification goes at once ("Enter Sam’s Code"); its tap opens Pelotonal on the code entry.
///   The lock screen says it was sent and offers "Send Again".
///
/// Opening Pelotonal by hand within two minutes of a press lands on the code entry too.
public enum PartnerCodeAsk {
    /// The notification's category; tapping one opens the code entry.
    public static let category = "homegym.code"
    /// The notification's identifier, with the time of the press after it; a new press clears the older ones.
    public static let noticeID = "homegym.code.ask"
    /// How long after a press Pelotonal, coming forward, opens on the code entry (and the lock screen says the
    /// notification was sent).
    public static let wantedFor: TimeInterval = 120
    /// From iOS 26.5 the notification waits this long, so Pelotonal can take it back once the lock screen has opened it.
    public static let fallbackDelay: TimeInterval = 5

    /// "Enter Sam’s Code" on Alex's phone, "Enter Alex’s Code" on Sam's.
    public static func button(_ owner: Rider) -> String { "Enter \(owner.partner.name)’s Code" }
    public static func noticeTitle(_ owner: Rider) -> String { button(owner) }
    public static func noticeBody(_ ledger: EarnedTime) -> String {
        "Tap to type the code showing on \(ledger.owner.partner.name)’s iPhone. You pick how long it opens your apps, up to \(PartnerCode.longestWords)."
    }
    /// Whether a press at `asked` is still one Pelotonal should answer. A time in the future is ignored.
    public static func isFresh(_ asked: Date?, now: Date) -> Bool {
        asked.map { (0..<wantedFor).contains(now.timeIntervalSince($0)) } ?? false
    }
}

/// What the lock screen over a locked app says, shows and offers. Apple's lock screen has a picture, a title, a line
/// of text and at most two buttons. Since iOS 26.4 the small one, "Use Now", can open a menu of three choices: 15
/// minutes, 30 minutes and "Other Amount…" (`UnlockChoices.menu`). Before that it can't ask how long, so "Use Now"
/// has Pelotonal send a notification that can: held, it offers lengths; tapped, it opens the picker. "Other
/// Amount…" sends the same notification.
///
/// With nothing banked and no emergency pass left, the small button is "Enter Sam’s Code", which leads to Pelotonal's
/// code entry (`PartnerCodeAsk`).
///
/// The title is the bank ("25 min banked") and the picture is its gauge (`LockDial`). The line under them always says
/// what to do next.
///
/// The big button only ever closes. A phone can show Apple's plain lock screen instead, with a single "OK": so nothing
/// a one-button screen can press may spend.
public struct LockScreen: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        /// Leave the app locked.
        case close
        /// Send the Pelotonal notification that asks how long.
        case ask
        /// Use today's emergency pass.
        case emergency
        /// Take the person to Pelotonal's entry for the partner's code: the lock screen opens Pelotonal (iOS 26.5 and
        /// later), or sends the notification that does (`PartnerCodeAsk`). Nothing is spent.
        case code
        /// Open the locked apps for this long out of the bank. Only a line of the small button's menu does this.
        case unlock(seconds: Int)
    }
    public enum Button: Sendable { case primary, secondary }

    /// "25 min banked", "Notification sent", "Nothing banked"; "Locked" when the bank can't be read.
    public var title: String
    public var subtitle: String
    /// The big button: "Stay Locked" or "OK". It only ever closes.
    public var primary: String
    /// The small button, when there is a way in: "Use Now", "Send Again", "Emergency Pass · 5 min", "Enter Sam’s Code".
    public var secondary: String?
    /// What the small button does (`.close` when there isn't one).
    public var secondaryAction: Action
    /// The picture over the title: the bank as a gauge.
    public var dial: LockDial
    /// The lines of the small button's menu, where the lock screen can show one (iOS 26.4 and later): "15 minutes",
    /// "30 minutes", "Other Amount…". Empty when there is no menu.
    public var menu: [String] = []

    /// How long after "Use Now" the screen says the notification was sent.
    public static let askedFor: TimeInterval = 120

    /// `canNotify`: whether Pelotonal may post notifications (when it can't, "Use Now" would do nothing, so the screen
    /// sends the person to the app instead). `asked`: when "Use Now" was last pressed. `picksHere`: whether this
    /// lock screen can show a menu under its small button (iOS 26.4 and later), so lengths are picked on it.
    /// `opensApp`: whether its button can open Pelotonal (iOS 26.5 and later), so "Enter Sam’s Code" needs no
    /// notification. `codeAsked`: when that button last sent its notification (only without `opensApp`).
    public static func make(_ saved: EarnedTime, paired: Bool = true, canNotify: Bool = true, asked: Date? = nil, picksHere: Bool = false,
                            opensApp: Bool = false, codeAsked: Date? = nil, now: Date, calendar: Calendar = .current) -> LockScreen {
        let ledger = saved.rolled(now: now, calendar: calendar)
        let dial = LockDial.make(ledger, now: now, calendar: calendar)
        let partner = ledger.owner.partner.name
        let code = paired ? " \(partner)’s Pelotonal has a code for up to \(PartnerCode.longestWords): enter it in Pelotonal." : ""
        if ledger.hasBank {
            let banked = "\(EarnedTime.minutesText(ledger.balance)) banked"
            let earned = earnedToday(dial)
            let sent = asked.map { (0..<askedFor).contains(now.timeIntervalSince($0)) } ?? false
            let choices = picksHere ? UnlockChoices.menu(balance: ledger.balance, presets: ledger.settings.presetMinutes, canAsk: canNotify) : []
            if !choices.isEmpty {
                // The lengths open the apps right here, so this works with notifications off too; only "Other
                // Amount…" needs one. A plain press, if iOS ever sends one with a menu up, still asks by notification.
                let menu = choices.map { UnlockChoices.menuLabel($0, balance: ledger.balance) }
                let more = choices.contains(.other) || choices.count < 2 ? "" : " For another amount, open Pelotonal."
                return LockScreen(title: sent ? "Notification sent" : banked,
                                  subtitle: sent ? "Hold the Pelotonal notification to pick how long, or tap it. Nothing arrived? Open Pelotonal."
                                                 : "\(earned)Tap Use Now to pick how long.\(more)",
                                  primary: "Stay Locked", secondary: "Use Now", secondaryAction: .ask, dial: dial, menu: menu)
            }
            guard canNotify else {
                return LockScreen(title: banked, subtitle: "\(earned)Open Pelotonal to use it. It can’t send a notification to ask here.",
                                  primary: "OK", secondary: nil, secondaryAction: .close, dial: dial)
            }
            if sent {
                // The title changes so the press is seen to have done something; the gauge still shows the bank.
                return LockScreen(title: "Notification sent", subtitle: "Hold the Pelotonal notification to pick how long, or tap it. Nothing arrived? Open Pelotonal.",
                                  primary: "Stay Locked", secondary: "Send Again", secondaryAction: .ask, dial: dial)
            }
            return LockScreen(title: banked, subtitle: "\(earned)Tap Use Now, then hold the Pelotonal notification to pick how long.",
                              primary: "Stay Locked", secondary: "Use Now", secondaryAction: .ask, dial: dial)
        }
        let earns = "A lift, a ride or a walk earns app time."
        if ledger.emergencyAvailable(now: now, calendar: calendar) {
            return LockScreen(title: "Nothing banked", subtitle: "\(earns)\(code)",
                              primary: "Stay Locked", secondary: "Emergency Pass · \(ledger.settings.emergencyMinutes) min", secondaryAction: .emergency, dial: dial)
        }
        let pass = ledger.settings.emergencyMinutes > 0 ? "Today’s emergency pass is used. " : ""
        // The only way in left is the partner's code: a button that leads to where it is typed, when the lock
        // screen can open Pelotonal or send the notification that does.
        if paired, opensApp || canNotify {
            if !opensApp, PartnerCodeAsk.isFresh(codeAsked, now: now) {
                return LockScreen(title: "Notification sent", subtitle: "Tap the Pelotonal notification to type \(partner)’s code. Nothing arrived? Open Pelotonal.",
                                  primary: "Stay Locked", secondary: "Send Again", secondaryAction: .code, dial: dial)
            }
            return LockScreen(title: "Nothing banked",
                              subtitle: "\(pass)\(earns) \(partner)’s Pelotonal shows a code that opens up to \(PartnerCode.longestWords).",
                              primary: "Stay Locked", secondary: PartnerCodeAsk.button(ledger.owner), secondaryAction: .code, dial: dial)
        }
        return LockScreen(title: "Nothing banked", subtitle: "\(pass)\(earns)\(code)",
                          primary: "OK", secondary: nil, secondaryAction: .close, dial: dial)
    }

    /// "Earned today: Tonal 25 min, steps 1 h 20 min. ": the gauge's colours in words. Empty when nothing today earned a
    /// whole minute.
    private static func earnedToday(_ dial: LockDial) -> String {
        let named = dial.parts.compactMap { part -> String? in
            guard part.seconds >= 60 else { return nil }
            switch part.source {
            case .lift: return "Tonal \(EarnedTime.minutesText(part.seconds))"
            case .ride: return "Peloton \(EarnedTime.minutesText(part.seconds))"
            case .workout: return "tracked workouts \(EarnedTime.minutesText(part.seconds))"
            case .steps: return "steps \(EarnedTime.minutesText(part.seconds))"
            case .earlier: return nil
            }
        }
        return named.isEmpty ? "" : "Earned today: \(named.joined(separator: ", ")). "
    }

    /// The lock screen when the bank can't be read: still ours, and with nothing on it that spends.
    public static let unreadable = LockScreen(title: "Locked", subtitle: "Open Pelotonal to see your earned time and unlock.",
                                              primary: "OK", secondary: nil, secondaryAction: .close, dial: .unreadable)

    /// What a button press should do now. The big button always closes. The small one does what the bank allows
    /// now. That is judged afresh because nothing records what the screen offered when it was drawn: the lock-screen
    /// extension can read the shared state but nothing it writes arrives. `nil` means there is nothing left to offer:
    /// redraw, and the screen comes back with only "OK".
    public static func resolve(_ button: Button, _ ledger: EarnedTime, paired: Bool = true, canNotify: Bool = true, opensApp: Bool = false,
                               now: Date, calendar: Calendar = .current) -> Action? {
        guard button == .secondary else { return .close }
        let current = make(ledger, paired: paired, canNotify: canNotify, opensApp: opensApp, now: now, calendar: calendar).secondaryAction
        return current == .close ? nil : current
    }

    /// What a press on line `index` of the small button's menu should do now: open the apps for a length, send the
    /// notification ("Other Amount…"), or `nil` to redraw because nothing is banked any more. Judged by the bank as
    /// it is now and by the line's position alone (`UnlockChoices.menuChoice`), so it never opens more than that
    /// position's cap whatever the menu said when it was drawn.
    public static func resolve(menuItem index: Int, _ saved: EarnedTime, now: Date, calendar: Calendar = .current) -> Action? {
        let ledger = saved.rolled(now: now, calendar: calendar)
        switch UnlockChoices.menuChoice(at: index, balance: ledger.balance, presets: ledger.settings.presetMinutes) {
        case .unlock(let seconds)?: return .unlock(seconds: seconds)
        case .other?: return .ask
        case nil: return nil
        }
    }
}
