import XCTest
@testable import RideCore

final class EarnedTimeTests: HomeTestCase {
    private let central: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Winnipeg")!
        return calendar
    }()
    private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    /// A Monday, 4 pm.
    private var now: Date { at("2026-11-23T22:00:00Z") }
    /// The oldest deal: a 3-hour bank that carries over, and an unlock that runs by the clock. Most of these tests pin
    /// how a limit, a carried-over bank and a clock unlock behave; the defaults have their own tests.
    private var classic: EarnSettings {
        var settings = EarnSettings()
        settings.capMinutes = 180
        settings.carryOver = true
        settings.countsUse = false
        return settings
    }
    /// Today's deal, but with unlocks by the clock (the setting switched back).
    private var byClock: EarnSettings {
        var settings = EarnSettings()
        settings.countsUse = false
        return settings
    }
    private func ledger(_ settings: EarnSettings? = nil) -> EarnedTime {
        EarnedTime(owner: .alex, settings: settings ?? classic, now: now, calendar: central)
    }
    private func lift(_ id: String = "a", minutes: Double, ended: Date? = nil) -> EarnedTime.Earning {
        .lift(id: id, title: "Pull Progression", tensionSeconds: minutes * 60, ended: ended ?? now.addingTimeInterval(-3600))
    }
    private func ride(_ id: String = "r", miles: Double, ended: Date? = nil, measured: Bool = true) -> HouseholdRide {
        HouseholdRide(id: id, rider: .alex, completedAt: ended ?? now.addingTimeInterval(-1800), durationMs: 1_800_000,
                      measuredMs: measured ? 1_800_000 : 0, workJoules: 300_000, distanceMeters: miles * Distance.metersPerMile)
    }
    private func steps(_ count: Double, on day: Date? = nil) -> EarnedTime.Earning { .steps(count, on: day ?? now, calendar: central) }
    /// A workout recorded on the watch (Apple's Workout app saves as `com.apple.health.<id>`): `minutes` running and
    /// `paused` seconds more on the clock, ending two hours ago unless said.
    private func tracked(_ id: String = "w", _ activity: TrackedWorkout.Activity = .cycling, minutes: Double, ended: Date? = nil,
                         paused: Double = 0, title: String = "Outdoor Cycle", source: String = "com.apple.health.7A3B1C2D",
                         userEntered: Bool = false, machine: TrackedWorkout.Machine? = nil) -> TrackedWorkout {
        let end = ended ?? now.addingTimeInterval(-7200)
        return TrackedWorkout(id: id, title: title, activity: activity, start: end.addingTimeInterval(-(minutes * 60 + paused)), end: end,
                              seconds: minutes * 60, source: source, userEntered: userEntered, machine: machine)
    }
    private func workout(_ id: String = "w", _ activity: TrackedWorkout.Activity = .cycling, minutes: Double, ended: Date? = nil) -> EarnedTime.Earning {
        .workout(tracked(id, activity, minutes: minutes, ended: ended))!
    }

    // MARK: Earning

    func testAlexsRates() {
        // One minute under tension gives 5 min, 1 mile 1 min, 1,000 steps 10 min; no bank limit, nothing carried over.
        var bank = ledger(EarnSettings())
        XCTAssertEqual(bank.settings.capMinutes, 0, "no limit")
        XCTAssertNil(bank.settings.capSeconds)
        XCTAssertFalse(bank.settings.carryOver)
        XCTAssertEqual(bank.credit([lift(minutes: 10)], now: now, calendar: central), 50 * 60, "a lift with 10 minutes under tension earns 50")
        XCTAssertEqual(bank.credit([EarnedTime.Earning.ride(ride(miles: 9))!], now: now, calendar: central), 9 * 60, "a 9-mile ride earns 9")
        XCTAssertEqual(bank.credit([steps(8000)], now: now, calendar: central), 80 * 60, "8,000 steps earn 80")
        XCTAssertEqual(bank.balance, 139 * 60)
        XCTAssertEqual(bank.earnedToday(now: now, calendar: central), 139 * 60)
        XCTAssertEqual(bank.today(now: now, calendar: central).map(\.kind), [.steps, .ride, .lift], "newest first")
    }

    func testTheSameWorkoutNeverCountsTwice() {
        var bank = ledger()
        let earnings = [lift(minutes: 4), EarnedTime.Earning.ride(ride(miles: 3))!, steps(2000)]
        XCTAssertEqual(bank.credit(earnings, now: now), (20 + 3 + 20) * 60)
        let after = bank
        XCTAssertEqual(bank.credit(earnings, now: now), 0)
        XCTAssertEqual(bank.credit(earnings + earnings, now: now.addingTimeInterval(600)), 0)
        XCTAssertEqual(bank, after, "reading the same workouts again changes nothing")
        XCTAssertTrue(bank.hasCounted("lift:a"))
        XCTAssertFalse(bank.hasCounted("lift:b"))
    }

    func testStepsAddOnlyWhatIsNewAndEachDayIsItsOwn() {
        var bank = ledger()
        XCTAssertEqual(bank.credit([steps(1000)], now: now), 600)
        XCTAssertEqual(bank.credit([steps(1500)], now: now.addingTimeInterval(3600)), 300, "500 more steps: 5 more minutes")
        XCTAssertEqual(bank.credit([steps(1400)], now: now.addingTimeInterval(4000)), 0, "Health corrected the day down: nothing is taken back")
        XCTAssertEqual(bank.credit([steps(1500)], now: now.addingTimeInterval(4100)), 0, "…and nothing is paid twice on the way back up")
        XCTAssertEqual(bank.entries.filter { $0.kind == .steps }.count, 1, "one line for the day")
        XCTAssertEqual(bank.entries.first?.amount, 1500)
        XCTAssertEqual(bank.entries.first?.seconds, 900)

        let tomorrow = now.addingTimeInterval(86_400)
        XCTAssertEqual(bank.credit([steps(1500, on: now), steps(300, on: tomorrow)], now: tomorrow), 180)
        XCTAssertEqual(bank.entries.filter { $0.kind == .steps }.count, 2)
        XCTAssertEqual(bank.earnedToday(now: tomorrow, calendar: central), 180, "yesterday's steps stay in yesterday")
    }

    func testFractionsOfASecondCarryOver() {
        // A step is 0.6 s: one step alone earns nothing, but it isn't lost.
        var bank = ledger()
        XCTAssertEqual(bank.credit([steps(1)], now: now), 0)
        XCTAssertEqual(bank.credit([steps(2)], now: now), 1)
        XCTAssertEqual(bank.credit([steps(1000)], now: now), 599)
        XCTAssertEqual(bank.balance, 600)
    }

    func testTheBankStopsAtTheCap() {
        var bank = ledger()
        XCTAssertEqual(bank.credit([lift("a", minutes: 30), lift("b", minutes: 30)], now: now), 180 * 60, "300 earned, 180 banked")
        XCTAssertEqual(bank.balance, 180 * 60)
        XCTAssertEqual(bank.entries.map(\.capped).reduce(0, +), 120 * 60)
        XCTAssertEqual(bank.credit([steps(5000)], now: now), 0, "full: these steps are gone")
        try! bank.unlock(seconds: 3600, now: now)
        XCTAssertEqual(bank.credit([lift("a", minutes: 30), lift("b", minutes: 30), steps(5000)], now: now), 0,
                       "spending doesn't bring back what the cap turned away")
        XCTAssertEqual(bank.credit([steps(6000)], now: now), 600, "new steps bank again")
        XCTAssertEqual(bank.balance, 130 * 60)
    }

    func testNothingFromBeforeTheLockWasSetUpCounts() {
        var bank = ledger()
        let yesterday = now.addingTimeInterval(-86_400)
        XCTAssertEqual(bank.credit([lift("old", minutes: 20, ended: yesterday), steps(9000, on: yesterday),
                                    EarnedTime.Earning.ride(ride("old", miles: 12, ended: yesterday))!], now: now), 0)
        XCTAssertEqual(bank.balance, 0)
        XCTAssertFalse(bank.hasCounted("lift:old"))
        // This morning, before it was set up at 4 pm, does count: the day it's set up is the first day.
        XCTAssertEqual(bank.credit([lift("am", minutes: 2, ended: at("2026-11-23T13:00:00Z"))], now: now), 600)
        XCTAssertEqual(bank.credit([lift("future", minutes: 2, ended: now.addingTimeInterval(3 * 86_400))], now: now), 0)
    }

    func testOnlyMeasuredRidesEarn() {
        XCTAssertNil(EarnedTime.Earning.ride(ride(miles: 5, measured: false)), "no bike readings, no miles")
        XCTAssertNil(EarnedTime.Earning.ride(ride(miles: 0)))
        var unfinished = ride(miles: 5); unfinished.completedAt = nil
        XCTAssertNil(EarnedTime.Earning.ride(unfinished))
        XCTAssertEqual(EarnedTime.Earning.ride(ride("x", miles: 5))?.key, "ride:x")
    }

    // MARK: Tracked rides and lifts

    func testStepsStillEarnAndTrackedRidesAndLiftsAwayFromHomeEarnBesideThem() throws {
        var bank = ledger(EarnSettings())
        XCTAssertEqual(EarnSource.allCases, [.tension, .bike, .steps, .workout], "steps stay; tracked workouts are one more")
        XCTAssertEqual(bank.settings.perThousandSteps, 10)
        XCTAssertEqual(bank.settings.perWorkoutMinute, 1)
        XCTAssertEqual(bank.credit([steps(8000)], now: now, calendar: central), 80 * 60, "8,000 steps still earn 80")
        // A hotel week: an outdoor ride and a gym lift on the watch, no Tonal, no bike, nothing from the server or iCloud.
        // 45 minutes riding (and 5 stopped at lights) earn 45; 30 minutes of lifting earn 30.
        let ride = try XCTUnwrap(EarnedTime.Earning.workout(tracked("ride", minutes: 45, ended: now.addingTimeInterval(-600), paused: 300)))
        let lift = try XCTUnwrap(EarnedTime.Earning.workout(tracked("lift", .strength, minutes: 30, title: "Traditional Strength Training")))
        XCTAssertEqual(ride.key, "workout:ride")
        XCTAssertEqual(ride.source, .workout)
        XCTAssertEqual(bank.credit([ride, lift], now: now, calendar: central), 75 * 60)
        XCTAssertEqual(bank.balance, 155 * 60)
        XCTAssertEqual(bank.earnedToday(now: now, calendar: central), 155 * 60)
        XCTAssertEqual(bank.today(now: now, calendar: central).map(\.kind), [.steps, .workout, .workout], "newest first")
        XCTAssertEqual(bank.today(now: now, calendar: central).map(\.title), ["Steps", "Outdoor Cycle", "Traditional Strength Training"])
        XCTAssertEqual(bank.credit([ride, lift, steps(8000)], now: now.addingTimeInterval(600), calendar: central), 0, "each counts once")
        // Indoor cycling and functional strength are rides and lifts too.
        XCTAssertNotNil(EarnedTime.Earning.workout(tracked("spin", minutes: 20, title: "Indoor Cycle")))
        XCTAssertNotNil(EarnedTime.Earning.workout(tracked("circuit", .strength, minutes: 20, title: "Functional Strength Training")))
    }

    func testOtherWorkoutsEarnThroughTheirStepsNotAsWorkouts() {
        // Basketball, pickleball, a run: "those would just go into steps".
        for (id, title) in [("hoops", "Basketball"), ("pickle", "Pickleball"), ("run", "Outdoor Run"), ("walk", "Outdoor Walk")] {
            XCTAssertNil(EarnedTime.Earning.workout(tracked(id, .other, minutes: 60, title: title)), title)
        }
        var bank = ledger(EarnSettings())
        let pickleball = [tracked("pickle", .other, minutes: 60, title: "Pickleball")].compactMap(EarnedTime.Earning.workout)
        XCTAssertEqual(bank.credit(pickleball + [steps(6000)], now: now, calendar: central), 60 * 60, "only its 6,000 steps earn")
        XCTAssertEqual(bank.today(now: now, calendar: central).map(\.kind), [.steps])
    }

    func testARideOrLiftThatWasNotRecordedEarnsNothing() {
        XCTAssertNil(EarnedTime.Earning.workout(tracked("typed", minutes: 60, userEntered: true)), "typed into Health by hand")
        XCTAssertNil(EarnedTime.Earning.workout(tracked("empty", minutes: 0)), "no time running")
        XCTAssertNil(EarnedTime.Earning.workout(tracked("", minutes: 20)), "no id to count it once by")
        var backwards = tracked("odd", minutes: 20); backwards.end = backwards.start
        XCTAssertNil(EarnedTime.Earning.workout(backwards), "ends before it starts")
        var broken = tracked("nan", minutes: 20); broken.seconds = .nan
        XCTAssertNil(EarnedTime.Earning.workout(broken))
    }

    func testHomeGymsOwnRecordsEarnAsWorkoutsOnlyWhenOnNeitherMachine() {
        // The watch app saves every Tonal lift and bike ride to Health, and the phone saves bike rides there too.
        // Those sessions earn from the server and iCloud. A ride or lift started by hand on the watch away from both is
        // nobody's session but its own: no household ride comes of it (the watch's ride record stays on the phone,
        // and a ride needs the bike's own distance), so it earns as a tracked workout.
        let watch = AppBuild.id + ".watch"
        XCTAssertNil(EarnedTime.Earning.workout(tracked("lift", .strength, minutes: 40, source: watch, machine: .tonal)), "a Tonal lift")
        XCTAssertNil(EarnedTime.Earning.workout(tracked("ride", minutes: 40, source: watch, machine: .bike)), "a bike ride")
        XCTAssertNil(EarnedTime.Earning.workout(tracked("copy", minutes: 40, source: AppBuild.id, machine: .bike)), "the phone's copy")
        XCTAssertNil(EarnedTime.Earning.workout(tracked("old", minutes: 40, source: watch)), "a watch build that doesn't say: taken for a machine")
        XCTAssertNotNil(EarnedTime.Earning.workout(tracked("away", minutes: 40, source: watch, machine: .noMachine)), "hand-started, away")
        XCTAssertNotNil(EarnedTime.Earning.workout(tracked("hotel", .strength, minutes: 40, source: watch, machine: .noMachine)), "a lift off the Tonal")
        XCTAssertNotNil(EarnedTime.Earning.workout(tracked("x", minutes: 40, source: AppBuild.id + "fake")), "only Pelotonal's own ids")
        XCTAssertNil(EarnedTime.Earning.ride(HouseholdRide(id: "", rider: .alex, completedAt: now, durationMs: 2_400_000, measuredMs: 0,
                                                           workJoules: 0, distanceMeters: 0)), "the bike path needs the bike")
    }

    func testAWorkoutAtTheSameTimeAsALiftOrARideIsThatSessionCountedOnce() {
        var bank = ledger(EarnSettings())
        // A Tonal lift from 2:00 to 2:30 (10 minutes under tension), with Apple's Workout app also recording
        // strength over it: the lift earns at the Tonal's rate and the workout adds nothing.
        let liftStart = now.addingTimeInterval(-7200), liftEnd = now.addingTimeInterval(-5400)
        let tonal = EarnedTime.Earning.lift(id: "t", title: "Pull Progression", tensionSeconds: 600, ended: liftEnd, started: liftStart)
        let copy = TrackedWorkout(id: "copy", title: "Traditional Strength Training", activity: .strength, start: liftStart.addingTimeInterval(-60),
                                  end: liftEnd.addingTimeInterval(60), seconds: 1900, source: "com.apple.health.7A3B1C2D")
        // A ride that starts as the lift ends is a workout of its own.
        let after = TrackedWorkout(id: "after", title: "Outdoor Cycle", activity: .cycling, start: liftEnd, end: liftEnd.addingTimeInterval(1200),
                                   seconds: 1200, source: "com.apple.health.7A3B1C2D")
        let both = [tonal] + [copy, after].compactMap(EarnedTime.Earning.workout)
        XCTAssertEqual(bank.credit(both, now: now, calendar: central), (50 + 20) * 60)
        XCTAssertTrue(bank.hasCounted("workout:copy"), "seen, so a later look doesn't pay it either")
        XCTAssertEqual(bank.entries.map(\.kind), [.lift, .workout], "no line for the copy")
        XCTAssertEqual(bank.credit(both, now: now.addingTimeInterval(600), calendar: central), 0)

        // A bike ride already banked in an earlier look, then another app's copy of it on its own (a Health wake-up
        // reads only Health): still the same session.
        let bike = EarnedTime.Earning.ride(ride("r", miles: 9, ended: now.addingTimeInterval(-600)))!
        XCTAssertEqual(bank.credit([bike], now: now, calendar: central), 9 * 60)
        let cycle = TrackedWorkout(id: "cycle", title: "Indoor Cycle", activity: .cycling, start: now.addingTimeInterval(-2430),
                                   end: now.addingTimeInterval(-570), seconds: 1860, source: "com.example.cycling")
        XCTAssertEqual(bank.credit([EarnedTime.Earning.workout(cycle)!], now: now, calendar: central), 0)
        XCTAssertEqual(bank.balance, 79 * 60)
        XCTAssertEqual(try JSONDecoder().decode(EarnedTime.self, from: JSONEncoder().encode(bank)), bank, "what it knows is saved")
    }

    func testAWorkoutReadBeforeItsLiftOrRideIsPaidForOnce() {
        // At home, the watch lost the bike and recorded the ride as its own (no machine), and Health woke the phone
        // for it before the bike's ride came from iCloud: 30 minutes banked. The bike's ride (9 miles) is the same
        // session and adds nothing more; what the bank already paid stays.
        var bank = ledger(EarnSettings())
        let watchRide = TrackedWorkout(id: "watch", title: "Indoor Cycle", activity: .cycling, start: now.addingTimeInterval(-2400),
                                       end: now.addingTimeInterval(-600), seconds: 1800, source: AppBuild.id + ".watch", machine: .noMachine)
        XCTAssertEqual(bank.credit([EarnedTime.Earning.workout(watchRide)!], now: now, calendar: central), 30 * 60)
        let bike = EarnedTime.Earning.ride(ride("r", miles: 9, ended: now.addingTimeInterval(-600)))!
        XCTAssertEqual(bank.credit([bike], now: now, calendar: central), 0, "already paid for through the watch's copy")
        XCTAssertEqual(bank.credit([bike, EarnedTime.Earning.workout(watchRide)!], now: now.addingTimeInterval(60), calendar: central), 0)
        XCTAssertEqual(bank.balance, 30 * 60)

        // Apple's Workout app recorded strength through a Tonal lift and was read first (20 minutes). The lift (10
        // minutes under tension, 50) pays the rest: the session earns 50 in all, at the Tonal's rate.
        var lifted = ledger(EarnSettings())
        let start = now.addingTimeInterval(-7200), end = now.addingTimeInterval(-5400)
        let strength = TrackedWorkout(id: "s", title: "Traditional Strength Training", activity: .strength, start: start, end: end,
                                      seconds: 1200, source: "com.apple.health.7A3B1C2D")
        XCTAssertEqual(lifted.credit([EarnedTime.Earning.workout(strength)!], now: now, calendar: central), 20 * 60)
        let tonal = EarnedTime.Earning.lift(id: "t", title: "Pull Progression", tensionSeconds: 600, ended: end, started: start)
        XCTAssertEqual(lifted.credit([tonal], now: now, calendar: central), 30 * 60)
        XCTAssertEqual(lifted.balance, 50 * 60)
        XCTAssertEqual(lifted.entries.map(\.kind), [.workout, .lift])
        XCTAssertEqual(lifted.entries.last?.seconds, 30 * 60)
        // The Tonal was still uploading: 2 more minutes under tension earn their 10 in full, and nothing is taken twice.
        let more = EarnedTime.Earning.lift(id: "t", title: "Pull Progression", tensionSeconds: 720, ended: end, started: start)
        XCTAssertEqual(lifted.credit([tonal, more], now: now.addingTimeInterval(60), calendar: central), 10 * 60)
        XCTAssertEqual(lifted.balance, 60 * 60)
    }

    func testWorkoutCrossingBankStartStillMatchesThePreviousDaysRide() {
        var bank = ledger()
        let midnight = bank.since
        let bike = EarnedTime.Earning.ride(ride(miles: 8, ended: midnight.addingTimeInterval(-60)))!
        let copy = workout(minutes: 30, ended: midnight.addingTimeInterval(600))
        let separate = workout("later", minutes: 20, ended: midnight.addingTimeInterval(3600))
        XCTAssertEqual(bank.credit([separate, copy, bike], now: now, calendar: central), 20 * 60)
        XCTAssertFalse(bank.hasCounted(bike.key))
        XCTAssertTrue(bank.hasCounted(copy.key))
        XCTAssertEqual(bank.entries.map(\.key), [separate.key])
        XCTAssertEqual(bank.credit([copy], now: now, calendar: central), 0)
    }

    func testOneSessionMeansSharingHalfTheShorterStretch() {
        let lift = DateInterval(start: now, duration: 3600)
        XCTAssertTrue(EarnedTime.sameSession(DateInterval(start: now.addingTimeInterval(600), duration: 900), lift), "inside it")
        XCTAssertTrue(EarnedTime.sameSession(DateInterval(start: now.addingTimeInterval(3000), duration: 900), lift), "10 of its 15 minutes")
        XCTAssertFalse(EarnedTime.sameSession(DateInterval(start: now.addingTimeInterval(3300), duration: 900), lift), "5 of 15: a workout of its own")
        XCTAssertFalse(EarnedTime.sameSession(DateInterval(start: now.addingTimeInterval(3600), duration: 900), lift), "starts as it ends")
        XCTAssertFalse(EarnedTime.sameSession(DateInterval(start: now.addingTimeInterval(-7200), duration: 900), lift))
        XCTAssertTrue(EarnedTime.sameSession(lift, DateInterval(start: now.addingTimeInterval(-60), duration: 3720)), "the other way round")
    }

    func testAWorkoutLeftRunningEarnsAtMostThreeHours() {
        var bank = ledger(EarnSettings())
        XCTAssertEqual(bank.credit([workout("forgot", minutes: 10 * 60, ended: now.addingTimeInterval(-60))], now: now, calendar: central), 180 * 60)
    }

    func testSettingsSavedBeforeTrackedWorkoutsStillRead() throws {
        let old = #"{"perTensionMinute": 5, "perBikeMile": 1, "perThousandSteps": 25, "capMinutes": 0, "carryOver": false, "emergencyMinutes": 5, "partnerMinutes": 15}"#
        let settings = try JSONDecoder().decode(EarnSettings.self, from: Data(old.utf8))
        XCTAssertEqual(settings.perThousandSteps, 25, "his step rate is kept")
        XCTAssertEqual(settings.perWorkoutMinute, 1)
        XCTAssertEqual(try JSONDecoder().decode(EarnSettings.self, from: JSONEncoder().encode(settings)), settings)
        let record = try JSONDecoder().decode(EarnedTime.Counted.self, from: Data(#"{"amount": 4000, "date": 785000000}"#.utf8))
        XCTAssertNil(record.start)
        XCTAssertNil(record.owed)
    }

    func testTheLockScreenNamesTrackedWorkouts() {
        var bank = ledger(EarnSettings())
        bank.credit([lift(minutes: 5), EarnedTime.Earning.ride(ride(miles: 9))!, workout(minutes: 45), steps(8000)], now: now, calendar: central)
        let screen = LockScreen.make(bank, now: now, calendar: central)
        XCTAssertTrue(screen.subtitle.hasPrefix("Earned today: Tonal 25 min, Peloton 9 min, tracked workouts 45 min, steps 1 h 20 min. "), screen.subtitle)
        XCTAssertEqual(LockDial.make(bank, now: now, calendar: central).parts.map(\.source), [.lift, .ride, .workout, .steps])
        XCTAssertEqual(LockDialPicture.color(.workout, owner: .alex), 0xA98BFF)
    }

    func testTensionIsTheSumOfTheSets() throws {
        // The shape of the server's workout detail. The trainer itself says 66 seconds under tension for it.
        let json = """
        {"id": "a1", "title": "Leg Day", "start": "2026-11-17T13:30:20.133+00:00", "end": "2026-11-17T13:36:10Z",
         "durationSec": 350, "hasSets": true, "movements": [
           {"movementId": "m1", "name": "Goblet Squat", "offMachine": false, "sets": [
              {"durationSec": 21, "reps": 9, "warmUp": true, "dropSet": false, "burnout": false, "spotter": false, "eccentric": false, "chains": false},
              {"durationSec": 20, "reps": 9, "warmUp": false, "dropSet": false, "burnout": false, "spotter": false, "eccentric": false, "chains": false}]},
           {"movementId": "m2", "name": "Plank", "offMachine": true, "sets": [
              {"durationSec": 25, "warmUp": false, "dropSet": false, "burnout": false, "spotter": false, "eccentric": false, "chains": false},
              {"warmUp": false, "dropSet": false, "burnout": false, "spotter": false, "eccentric": false, "chains": false}]}]}
        """
        let detail = try HomeGymDecoding.decoder.decode(GymActivityDetail.self, from: Data(json.utf8))
        XCTAssertEqual(EarnedTime.tensionSeconds(detail), 66)
        var bank = ledger()
        bank.credit([.lift(id: detail.id, title: detail.title, tensionSeconds: EarnedTime.tensionSeconds(detail), ended: now)], now: now)
        XCTAssertEqual(bank.balance, 330, "66 seconds under tension is five and a half app minutes")
    }

    // MARK: Spending

    func testAnUnlockRunsByTheClock() throws {
        var bank = ledger()
        bank.credit([lift(minutes: 10)], now: now)
        let window = try bank.unlock(seconds: 15 * 60, now: now)
        XCTAssertEqual(window.end, now.addingTimeInterval(900))
        XCTAssertEqual(bank.balance, 35 * 60)
        XCTAssertTrue(bank.isOpen(at: now.addingTimeInterval(899)))
        XCTAssertEqual(bank.remaining(at: now.addingTimeInterval(60)), 840)
        XCTAssertFalse(bank.isOpen(at: now.addingTimeInterval(900)), "the clock ran out whether or not the apps were used")
        XCTAssertEqual(bank.remaining(at: now.addingTimeInterval(900)), 0)

        XCTAssertThrowsError(try bank.unlock(seconds: 60 * 60, now: now)) {
            XCTAssertEqual($0 as? EarnedTime.UnlockError, .notEnough(have: 35 * 60))
        }
        XCTAssertEqual(bank.balance, 35 * 60, "a refused unlock takes nothing")
    }

    func testUnlockingAgainWhileOpenAddsTime() throws {
        var bank = ledger()
        bank.credit([lift(minutes: 20)], now: now)
        try bank.unlock(seconds: 900, now: now)
        let longer = try bank.unlock(seconds: 1800, now: now.addingTimeInterval(300))
        XCTAssertEqual(longer.end, now.addingTimeInterval(2700))
        XCTAssertEqual(longer.paid, 2400, "the 5 minutes already gone are spent; the 10 left of the first 15 carry on with the new 30")
        XCTAssertEqual(bank.balance, 55 * 60)
        var locked = bank
        XCTAssertEqual(locked.lockNow(now: now.addingTimeInterval(300)), 2400, "locked at once, all 40 minutes left come back")
        // After it ran out, a new unlock starts from now.
        let later = now.addingTimeInterval(5000)
        XCTAssertEqual(try bank.unlock(seconds: 900, now: later).start, later)
    }

    func testLockNowRefundsWhatIsLeft() throws {
        var bank = ledger()
        bank.credit([lift(minutes: 10)], now: now)
        try bank.unlock(seconds: 30 * 60, now: now)
        XCTAssertEqual(bank.balance, 20 * 60)
        XCTAssertEqual(bank.lockNow(now: now.addingTimeInterval(12 * 60 + 0.4)), 17 * 60 + 59, "whole seconds, rounded in the lock's favour")
        XCTAssertNil(bank.window)
        XCTAssertEqual(bank.balance, 37 * 60 + 59)
        XCTAssertEqual(bank.lockNow(now: now.addingTimeInterval(800)), 0, "already locked")
        XCTAssertEqual(bank.entries.last?.kind, .refund)
        // An unlock that already ran out gives nothing back.
        try bank.unlock(seconds: 900, now: now.addingTimeInterval(1000))
        XCTAssertEqual(bank.lockNow(now: now.addingTimeInterval(2000)), 0)
    }

    func testTheEmergencyPassIsOnceADayAndOnlyWithNothingBanked() throws {
        var bank = ledger()
        XCTAssertTrue(bank.emergencyAvailable(now: now, calendar: central))
        let window = try bank.useEmergencyPass(now: now, calendar: central)
        XCTAssertEqual(window.end, now.addingTimeInterval(300))
        XCTAssertEqual(window.paid, 0)
        XCTAssertFalse(bank.emergencyAvailable(now: now.addingTimeInterval(3600), calendar: central))
        XCTAssertThrowsError(try bank.useEmergencyPass(now: now.addingTimeInterval(3600), calendar: central)) {
            XCTAssertEqual($0 as? EarnedTime.UnlockError, .emergencyUsed)
        }
        XCTAssertEqual(bank.lockNow(now: now.addingTimeInterval(60)), 0, "a pass gives nothing back")

        // 11:59 pm at home is still today; a minute later is tomorrow.
        XCTAssertFalse(bank.emergencyAvailable(now: at("2026-11-24T05:59:00Z"), calendar: central))
        XCTAssertTrue(bank.emergencyAvailable(now: at("2026-11-24T06:00:30Z"), calendar: central))

        // With time in the bank the pass stays shut: spend the bank first.
        let tomorrow = at("2026-11-24T15:00:00Z")
        bank.credit([.lift(id: "t", title: "Lift", tensionSeconds: 60, ended: tomorrow)], now: tomorrow)
        XCTAssertFalse(bank.emergencyAvailable(now: tomorrow, calendar: central))
        XCTAssertThrowsError(try bank.useEmergencyPass(now: tomorrow, calendar: central)) {
            XCTAssertEqual($0 as? EarnedTime.UnlockError, .hasBank)
        }
        try bank.unlock(seconds: 300, now: tomorrow)
        XCTAssertNoThrow(try bank.useEmergencyPass(now: tomorrow.addingTimeInterval(400), calendar: central))

        var off = EarnSettings(); off.emergencyMinutes = 0
        var none = ledger(off)
        XCTAssertFalse(none.emergencyAvailable(now: now, calendar: central))
        XCTAssertThrowsError(try none.useEmergencyPass(now: now, calendar: central)) {
            XCTAssertEqual($0 as? EarnedTime.UnlockError, .emergencyOff)
        }
    }

    func testUnderAMinuteCountsAsNothingBanked() throws {
        var bank = ledger()
        bank.credit([steps(99)], now: now)
        XCTAssertEqual(bank.balance, 59)
        XCTAssertFalse(bank.hasBank)
        XCTAssertTrue(bank.emergencyAvailable(now: now, calendar: central))
        bank.credit([steps(100)], now: now)
        XCTAssertTrue(bank.hasBank)
        XCTAssertFalse(bank.emergencyAvailable(now: now, calendar: central))
    }

    func testAPartnerCodeOpensFifteenMinutesWithoutTouchingTheBank() {
        var bank = ledger()
        bank.credit([lift(minutes: 1)], now: now)
        let window = bank.partnerUnlock(seconds: 15 * 60, now: now)
        XCTAssertEqual(window.end, now.addingTimeInterval(900))
        XCTAssertEqual(bank.balance, 300)
        XCTAssertEqual(bank.lockNow(now: now.addingTimeInterval(60)), 0)
    }

    func testAPassThenBankedTimeRefundsOnlyTheBankedPart() throws {
        var bank = ledger()
        try bank.useEmergencyPass(now: now, calendar: central)                   // 5 free minutes
        bank.credit([lift(minutes: 4)], now: now)                                 // 20 banked
        let window = try bank.unlock(seconds: 900, now: now.addingTimeInterval(60))
        XCTAssertEqual(window.end, now.addingTimeInterval(1200))
        XCTAssertEqual(window.paid, 900)
        XCTAssertEqual(bank.lockNow(now: now.addingTimeInterval(120)), 900, "18 minutes left, 15 of them paid for")
        XCTAssertEqual(bank.balance, 20 * 60)
    }

    func testSettleClosesAnUnlockThatRanOut() throws {
        var bank = ledger()
        bank.credit([lift(minutes: 10)], now: now)
        try bank.unlock(seconds: 900, now: now)
        XCTAssertFalse(bank.settle(now: now.addingTimeInterval(600)))
        XCTAssertNotNil(bank.window)
        XCTAssertFalse(bank.settle(now: now.addingTimeInterval(860), slack: 30))
        XCTAssertTrue(bank.settle(now: now.addingTimeInterval(875), slack: 30), "Apple's warning can come a few seconds early")
        XCTAssertNil(bank.window)
        XCTAssertFalse(bank.settle(now: now.addingTimeInterval(2000)))
        XCTAssertEqual(bank.balance, 35 * 60, "running out refunds nothing")
    }

    // MARK: Settings and upkeep

    func testRatesAreSettings() {
        var settings = EarnSettings()
        settings.perTensionMinute = 2; settings.perBikeMile = 3; settings.perThousandSteps = 5; settings.capMinutes = 60
        var bank = ledger(settings)
        XCTAssertEqual(bank.credit([lift(minutes: 10)], now: now), 20 * 60)
        XCTAssertEqual(bank.credit([EarnedTime.Earning.ride(ride(miles: 4))!], now: now), 12 * 60)
        XCTAssertEqual(bank.credit([steps(2000)], now: now), 10 * 60)
        XCTAssertEqual(bank.credit([steps(9000)], now: now), 18 * 60, "the cap is a setting too")
        XCTAssertEqual(bank.balance, 60 * 60)
    }

    func testANewRatePaysOnlyForWhatComesAfter() {
        var bank = ledger()
        bank.credit([steps(3000)], now: now)
        var doubled = bank.settings; doubled.perThousandSteps = 20
        bank.apply(doubled)
        XCTAssertEqual(bank.credit([steps(3000)], now: now), 0, "the steps already counted aren't paid again at the new rate")
        XCTAssertEqual(bank.credit([steps(4000)], now: now), 20 * 60)

        var off = bank.settings; off.perTensionMinute = 0
        bank.apply(off)
        XCTAssertEqual(bank.credit([lift(minutes: 10)], now: now), 0)
        bank.apply(EarnSettings())
        XCTAssertEqual(bank.credit([lift(minutes: 10)], now: now), 0, "a lift seen while lifting earned nothing stays that way")
    }

    func testALowerCapTrimsTheBank() {
        var bank = ledger()
        bank.credit([lift("a", minutes: 30), lift("b", minutes: 30)], now: now)
        var lower = bank.settings; lower.capMinutes = 60
        bank.apply(lower, now: now, calendar: central)
        XCTAssertEqual(bank.balance, 3600)
        var silly = EarnSettings(); silly.capMinutes = 5; silly.perBikeMile = -4; silly.perThousandSteps = .infinity; silly.emergencyMinutes = 500
        XCTAssertEqual(silly.clamped().capMinutes, 15)
        XCTAssertEqual(EarnSettings().clamped().capMinutes, 0, "no limit stays no limit")
        var limit = EarnSettings()
        XCTAssertEqual(limit.capStepped(up: false), 720, "down from no limit is the biggest limit")
        XCTAssertEqual(limit.capStepped(up: true), 0)
        limit.capMinutes = 180
        XCTAssertEqual(limit.capStepped(up: true), 240)
        XCTAssertEqual(limit.capStepped(up: false), 120)
        limit.capMinutes = 720
        XCTAssertEqual(limit.capStepped(up: true), 0, "up from the biggest limit is none")
        limit.capMinutes = 15
        XCTAssertEqual(limit.capStepped(up: false), 15)
        limit.capMinutes = 100   // not on the ladder
        XCTAssertEqual(limit.capStepped(up: true), 120)
        XCTAssertEqual(limit.capStepped(up: false), 90)
        XCTAssertEqual(silly.clamped().perBikeMile, 0)
        XCTAssertEqual(silly.clamped().perThousandSteps, 0)
        XCTAssertEqual(silly.clamped().emergencyMinutes, 30)
    }

    func testOldEarningsAreForgottenWithoutEverCountingAgain() {
        var bank = ledger()
        bank.credit([lift("a", minutes: 1), steps(1000)], now: now)
        let later = now.addingTimeInterval(45 * 86_400)
        bank.trim(now: later, calendar: central)
        XCTAssertFalse(bank.hasCounted("lift:a"))
        XCTAssertTrue(bank.entries.isEmpty)
        XCTAssertEqual(bank.balance, 900, "the bank keeps what it had")
        XCTAssertEqual(bank.credit([lift("a", minutes: 1), steps(1000)], now: later), 0, "the forgotten lift is before the new start")
        var fresh = ledger()
        fresh.credit([lift("a", minutes: 1)], now: now)
        fresh.trim(now: now.addingTimeInterval(86_400), calendar: central)
        XCTAssertTrue(fresh.hasCounted("lift:a"), "a day later nothing is forgotten")
    }

    func testTheLedgerSurvivesSaving() throws {
        var bank = ledger()
        bank.credit([lift(minutes: 10), steps(4321)], now: now)
        try bank.unlock(seconds: 900, now: now)
        let copy = try JSONDecoder().decode(EarnedTime.self, from: JSONEncoder().encode(bank))
        XCTAssertEqual(copy, bank)
        let state = LockState(enabled: true, ledger: bank)
        XCTAssertEqual(try JSONDecoder().decode(LockState.self, from: JSONEncoder().encode(state)), state)
        XCTAssertFalse(state.shouldShield(at: now.addingTimeInterval(60)), "open")
        XCTAssertTrue(state.shouldShield(at: now.addingTimeInterval(901)), "the unlock ran out")
        XCTAssertFalse(LockState(enabled: false, ledger: bank).shouldShield(at: now.addingTimeInterval(901)), "the lock is off")
    }

    func testWords() {
        XCTAssertEqual(EarnedTime.minutesText(0), "0 min")
        XCTAssertEqual(EarnedTime.minutesText(59), "0 min")
        XCTAssertEqual(EarnedTime.minutesText(45 * 60), "45 min")
        XCTAssertEqual(EarnedTime.minutesText(65 * 60 + 30), "1 h 5 min")
        XCTAssertEqual(EarnedTime.minutesText(180 * 60), "3 h")
        XCTAssertEqual(EarnedTime.clockText(899), "14:59")
        XCTAssertEqual(EarnedTime.clockText(3727), "1:02:07")
        XCTAssertEqual(Rider.alex.partner, .sam)
        XCTAssertEqual(Rider.sam.partner, .alex)
    }

    // MARK: Days (no bank limit, nothing carried over unless it's switched on)

    /// The Tuesday after, 9 am.
    private var tomorrow: Date { at("2026-11-24T15:00:00Z") }

    func testThereIsNoBankLimitUnlessOneIsSet() {
        var bank = ledger(EarnSettings())
        XCTAssertEqual(bank.credit([lift("a", minutes: 30), lift("b", minutes: 30), steps(20_000)], now: now, calendar: central), 500 * 60)
        XCTAssertEqual(bank.balance, 500 * 60, "all of it banks")
        XCTAssertEqual(bank.entries.map(\.capped).reduce(0, +), 0)
        XCTAssertEqual(EarnSettings().room(over: 1_000_000), .max)
        var limited = EarnSettings(); limited.capMinutes = 60
        XCTAssertEqual(limited.room(over: 3000), 600)
        XCTAssertEqual(limited.room(over: 9000), 0)
    }

    func testEachDayStartsAtZero() throws {
        var bank = ledger(EarnSettings())
        bank.credit([lift("mon", minutes: 10), steps(3000)], now: now, calendar: central)   // 80 minutes on Monday
        try bank.unlock(seconds: 900, now: now, calendar: central)
        XCTAssertEqual(bank.balance, 65 * 60)
        // 11:59 pm is still Monday; a minute later it's Tuesday and Monday's 65 minutes are gone.
        XCTAssertEqual(bank.rolled(now: at("2026-11-24T05:59:00Z"), calendar: central).balance, 65 * 60)
        XCTAssertEqual(bank.rolled(now: at("2026-11-24T06:00:30Z"), calendar: central).balance, 0)
        XCTAssertEqual(bank.balance, 65 * 60, "looking doesn't change what's saved")

        // Tuesday's steps bank from zero. Monday's lift and steps, read again, add nothing.
        XCTAssertEqual(bank.credit([lift("mon", minutes: 10), steps(3000), steps(1000, on: tomorrow)], now: tomorrow, calendar: central), 600)
        XCTAssertEqual(bank.balance, 600)
        XCTAssertEqual(bank.day, "2026-11-24")
        let gone = try XCTUnwrap(bank.entries.first { $0.kind == .expired })
        XCTAssertEqual(gone.seconds, -65 * 60)
        XCTAssertEqual(gone.date, at("2026-11-24T06:00:00Z"), "listed at the start of the new day")
        XCTAssertEqual(bank.today(now: tomorrow, calendar: central).map(\.kind), [.steps, .expired])
        XCTAssertEqual(bank.earnedToday(now: tomorrow, calendar: central), 600)
        XCTAssertEqual(bank.credit([], now: tomorrow.addingTimeInterval(3600), calendar: central), 0)
        XCTAssertEqual(bank.entries.filter { $0.kind == .expired }.count, 1, "a day expires once")
    }

    func testAWorkoutFromAnEarlierDayEarnsNothingNow() {
        // Monday's lift, first read on Tuesday (the server was unreachable on Monday): it was Monday's time.
        var bank = ledger(EarnSettings())
        XCTAssertEqual(bank.credit([lift("late", minutes: 10, ended: now)], now: tomorrow, calendar: central), 0)
        XCTAssertTrue(bank.hasCounted("lift:late"), "seen, so its detail isn't fetched again")
        XCTAssertEqual(bank.credit([lift("late", minutes: 10, ended: now)], now: tomorrow, calendar: central), 0)
        XCTAssertEqual(bank.credit([lift("today", minutes: 2, ended: tomorrow.addingTimeInterval(-600))], now: tomorrow, calendar: central), 600)
        XCTAssertEqual(bank.balance, 600)
        // With carry-over on, the late lift still counts.
        var carry = EarnSettings(); carry.carryOver = true
        var keeps = ledger(carry)
        XCTAssertEqual(keeps.credit([lift("late", minutes: 10, ended: now)], now: tomorrow, calendar: central), 50 * 60)
    }

    func testCarryOverKeepsTheBankOvernight() {
        var settings = EarnSettings(); settings.carryOver = true
        var bank = ledger(settings)
        bank.credit([lift(minutes: 10)], now: now, calendar: central)
        XCTAssertEqual(bank.rolled(now: tomorrow, calendar: central).balance, 50 * 60)
        XCTAssertEqual(bank.credit([steps(1000, on: tomorrow)], now: tomorrow, calendar: central), 600)
        XCTAssertEqual(bank.balance, 60 * 60)
        XCTAssertFalse(bank.entries.contains { $0.kind == .expired })
        // Switching carry-over off later: the next new day starts at zero.
        bank.apply(EarnSettings())
        XCTAssertEqual(bank.rolled(now: tomorrow, calendar: central).balance, 60 * 60, "today's is still today's")
        XCTAssertEqual(bank.rolled(now: tomorrow.addingTimeInterval(86_400), calendar: central).balance, 0)
    }

    func testNothingExpiresWhenTheClockGoesBack() {
        var bank = EarnedTime(owner: .alex, now: tomorrow, calendar: central)
        bank.credit([steps(2000, on: tomorrow)], now: tomorrow, calendar: central)
        // A flight west: it's Monday night again on the phone.
        XCTAssertEqual(bank.rolled(now: now, calendar: central).balance, 1200)
        XCTAssertEqual(bank.rollOver(now: now, calendar: central), 0)
        XCTAssertEqual(bank.day, "2026-11-24", "the day never moves back")
    }

    func testLockingAfterMidnightGivesNothingBack() throws {
        let late = at("2026-11-24T05:50:00Z")   // Monday 11:50 pm at home
        var bank = EarnedTime(owner: .alex, settings: byClock, now: late, calendar: central)
        bank.credit([lift(minutes: 10, ended: late.addingTimeInterval(-600))], now: late, calendar: central)
        try bank.unlock(seconds: 30 * 60, now: late, calendar: central)
        XCTAssertTrue(bank.isOpen(at: late.addingTimeInterval(900)), "the unlock itself runs on past midnight")
        // Same night: a refund. After midnight: that was Monday's time.
        var sameNight = bank
        XCTAssertEqual(sameNight.lockNow(now: late.addingTimeInterval(300), calendar: central), 25 * 60)
        XCTAssertEqual(bank.lockNow(now: late.addingTimeInterval(900), calendar: central), 0)
        XCTAssertNil(bank.window)
        XCTAssertEqual(bank.balance, 0, "and Monday's other 20 minutes went at midnight")
        XCTAssertFalse(bank.settle(now: late.addingTimeInterval(2000), calendar: central))
    }

    func testSettlingStartsTheNewDay() throws {
        var bank = ledger(EarnSettings())
        bank.credit([lift(minutes: 10)], now: now, calendar: central)
        XCTAssertFalse(bank.settle(now: now.addingTimeInterval(60), calendar: central))
        XCTAssertEqual(bank.balance, 50 * 60)
        XCTAssertFalse(bank.settle(now: tomorrow, calendar: central), "no unlock ended")
        XCTAssertEqual(bank.balance, 0, "but midnight's wake-up emptied yesterday's bank")
    }

    func testABankSavedBeforeThisChangeTakesTheNewDeal() throws {
        // What the oldest builds saved: a 3-hour cap in the settings, no `carryOver`, no `day`, no `canNotify` or `asked`.
        var old = ledger()
        old.credit([lift(minutes: 20)], now: now)
        try old.unlock(seconds: 900, now: now)
        let data = try JSONEncoder().encode(LockState(enabled: true, ledger: old, paired: true))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var saved = try XCTUnwrap(json["ledger"] as? [String: Any])
        var settings = try XCTUnwrap(saved["settings"] as? [String: Any])
        XCTAssertEqual(settings["capMinutes"] as? Int, 180)
        settings["carryOver"] = nil
        saved["settings"] = settings
        saved["day"] = nil
        json["ledger"] = saved
        json["canNotify"] = nil
        json["asked"] = nil
        json["askFailed"] = nil
        let state = try JSONDecoder().decode(LockState.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(state.enabled)
        XCTAssertEqual(state.ledger.balance, 85 * 60, "the bank is kept")
        XCTAssertEqual(state.ledger.window, old.window)
        XCTAssertEqual(state.ledger.settings.capMinutes, 0, "the old default cap goes")
        XCTAssertFalse(state.ledger.settings.carryOver)
        XCTAssertEqual(state.ledger.settings.perTensionMinute, 5)
        XCTAssertNil(state.ledger.day)
        XCTAssertNil(state.canNotify)
        // The kept bank counts as today's: it's there until midnight, then gone.
        var bank = state.ledger
        XCTAssertEqual(bank.rolled(now: tomorrow, calendar: central).balance, 85 * 60)
        XCTAssertEqual(bank.rollOver(now: tomorrow, calendar: central), 0)
        XCTAssertEqual(bank.day, "2026-11-24")
        XCTAssertEqual(bank.rolled(now: tomorrow.addingTimeInterval(86_400), calendar: central).balance, 0)

        // Settings saved by this build keep a chosen limit.
        var chosen = EarnSettings(); chosen.capMinutes = 120; chosen.carryOver = true
        XCTAssertEqual(try JSONDecoder().decode(EarnSettings.self, from: JSONEncoder().encode(chosen)), chosen)
        XCTAssertEqual(try JSONDecoder().decode(EarnSettings.self, from: JSONEncoder().encode(EarnSettings())), EarnSettings())
    }

    func testARealSavedStateStillLoads() throws {
        // `HOMEGYM_STATE_JSON=<file> swift test --filter testARealSavedStateStillLoads`: a state copied off a phone
        // (the `applock-state-v1` value in the App Group's preferences) must load in this build.
        guard let path = ProcessInfo.processInfo.environment["HOMEGYM_STATE_JSON"] else { throw XCTSkip("no saved state given") }
        let state = try JSONDecoder().decode(LockState.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        print("loaded: \(state.enabled ? "on" : "off"), \(state.ledger.balance)s banked, day \(state.ledger.day ?? "nil"), "
              + "cap \(state.ledger.settings.capMinutes), carry \(state.ledger.settings.carryOver), \(state.ledger.entries.count) entries")
        XCTAssertEqual(try JSONDecoder().decode(LockState.self, from: JSONEncoder().encode(state)), state)
    }

    // MARK: How long (the picker and the notification's buttons)

    func testThePickerMovesAMinuteAtATimeToFiveThenInFiveMinuteSteps() {
        // 1, 2 and 3 minutes too.
        XCTAssertEqual(UnlockChoices.picker(balance: 47 * 60 + 30).map { $0 / 60 }, [1, 2, 3, 4, 5, 10, 15, 20, 25, 30, 35, 40, 45, 47])
        XCTAssertEqual(UnlockChoices.picker(balance: 47 * 60 + 30).last, 47 * 60 + 30, "the last choice is all of it")
        XCTAssertEqual(UnlockChoices.picker(balance: 45 * 60 + 30).last, 45 * 60, "30 seconds more isn't worth a choice of its own")
        XCTAssertEqual(UnlockChoices.picker(balance: 30 * 60), [60, 120, 180, 240, 300, 600, 900, 1200, 1500, 1800])
        XCTAssertEqual(UnlockChoices.picker(balance: 3 * 60), [60, 120, 180])
        XCTAssertEqual(UnlockChoices.picker(balance: 3 * 60 + 30), [60, 120, 180])
        XCTAssertEqual(UnlockChoices.picker(balance: 4 * 60 + 59), [60, 120, 180, 240])
        XCTAssertEqual(UnlockChoices.picker(balance: 7 * 60), [60, 120, 180, 240, 300, 420], "5 minutes, then the 2 more that make all of it")
        XCTAssertEqual(UnlockChoices.picker(balance: 60), [60])
        XCTAssertEqual(UnlockChoices.picker(balance: 119), [60])
        XCTAssertEqual(UnlockChoices.picker(balance: 59), [], "nothing banked")
        XCTAssertEqual(UnlockChoices.picker(balance: 600 * 60).count, 124, "no limit on the bank, so none on the picker")
        for balance in stride(from: 0, through: 400 * 60, by: 37) {
            let offered = UnlockChoices.picker(balance: balance)
            XCTAssertEqual(offered, offered.sorted())
            XCTAssertEqual(Set(offered).count, offered.count)
            XCTAssertTrue(offered.allSatisfy { $0 >= 60 && $0 <= balance }, "never under a minute, never more than is banked")
        }
    }

    func testNoTwoUnlockButtonsSayTheSameTime() {
        // The page, the bar's menu and the widget. "Use 15 min" and "All 15 min" beside each other were 15:30 in the bank.
        typealias Quick = UnlockChoices.Quick
        XCTAssertEqual(UnlockChoices.buttons(balance: 15 * 60, presets: [15, 30]), Quick(minutes: [15], all: false), "the length is the whole bank")
        for seconds in [15 * 60 + 1, 15 * 60 + 30, 15 * 60 + 59] {
            XCTAssertEqual(UnlockChoices.buttons(balance: seconds, presets: [15, 30]), Quick(minutes: [], all: true), "all of it, so that no second is lost")
        }
        XCTAssertEqual(UnlockChoices.buttons(balance: 16 * 60, presets: [15, 30]), Quick(minutes: [15], all: true))
        XCTAssertEqual(UnlockChoices.buttons(balance: 150, presets: [1, 2, 3]), Quick(minutes: [1], all: true))
        XCTAssertEqual(UnlockChoices.buttons(balance: 30 * 60 + 30, presets: [15, 30]), Quick(minutes: [15, 30], all: false), "every length fits: Other has the rest")
        for presets in [[15, 30], [1, 2, 3], [10, 45, 90], [20], [135, 240]] {
            for balance in stride(from: 0, through: 250 * 60, by: 29) {
                let buttons = UnlockChoices.buttons(balance: balance, presets: presets), spent = buttons.seconds(of: balance)
                let said = spent.map(EarnedTime.minutesText)
                XCTAssertEqual(Set(said).count, said.count, "\(said) for \(balance) s")
                XCTAssertEqual(spent, spent.sorted())
                XCTAssertTrue(spent.allSatisfy { $0 <= balance }, "never more than is banked")
                if balance < presets.last! * 60 { XCTAssertEqual(spent.last, balance, "the whole bank stays one of the choices") }
                // Whatever fitted before is still said: a length only gives way to "All" with the same minutes.
                for minutes in UnlockChoices.quick(balance: balance, presets: presets).minutes {
                    XCTAssertTrue(spent.contains { $0 / 60 == minutes })
                }
            }
        }
    }

    func testTheNotificationOffersLengthsThatFitTheBank() {
        // The lengths are the person's own (15 and 30 until changed); the notification's buttons are the ones the
        // bank covers, plus "Use All of It" when it doesn't cover them all.
        let usual = EarnSettings.defaultPresets
        XCTAssertEqual(usual, [15, 30])
        typealias Quick = UnlockChoices.Quick
        XCTAssertEqual(UnlockChoices.quick(balance: 139 * 60, presets: usual), Quick(minutes: [15, 30], all: false))
        XCTAssertEqual(UnlockChoices.quick(balance: 30 * 60, presets: usual), Quick(minutes: [15, 30], all: false))
        XCTAssertEqual(UnlockChoices.quick(balance: 29 * 60 + 59, presets: usual), Quick(minutes: [15], all: true))
        XCTAssertEqual(UnlockChoices.quick(balance: 12 * 60, presets: usual), Quick(minutes: [], all: true), "smaller than every length: the button is all of it")
        XCTAssertEqual(UnlockChoices.quick(balance: 50 * 60, presets: [10, 45, 90]), Quick(minutes: [10, 45], all: true))
        XCTAssertEqual(UnlockChoices.quick(balance: 150, presets: [1, 2, 3]), Quick(minutes: [1, 2], all: true))
        XCTAssertEqual(UnlockChoices.quick(balance: 9 * 60, presets: [1, 2, 3]), Quick(minutes: [1, 2, 3], all: false))
        for presets in [usual, [10, 45, 90], [20], [5, 10, 15], [1, 2, 3], [1], [2, 15]] {
            let sets = UnlockChoices.quickSets(presets: presets)
            XCTAssertEqual(sets.count, presets.count + 1)
            XCTAssertEqual(Set(sets.map(UnlockChoices.category)).count, sets.count, "each set has its own category")
            for balance in stride(from: 0, through: 200 * 60, by: 47) {
                let offered = UnlockChoices.quick(balance: balance, presets: presets)
                XCTAssertTrue(sets.contains(offered), "every set is registered ahead of time")
                XCTAssertTrue(offered.minutes.allSatisfy { $0 * 60 <= balance }, "never more than is banked")
                XCTAssertLessThanOrEqual(offered.minutes.count + (offered.all ? 1 : 0) + 1, 4, "with Other amount, four buttons at most")
            }
        }
        XCTAssertEqual(UnlockChoices.category(balance: 139 * 60, presets: usual), "homegym.unlock.15-30")
        XCTAssertEqual(UnlockChoices.category(balance: 20 * 60, presets: usual), "homegym.unlock.15-all")
        XCTAssertEqual(UnlockChoices.category(balance: 200, presets: usual), "homegym.unlock.all")
        XCTAssertEqual(UnlockChoices.category(balance: 139 * 60, presets: [10, 45, 90]), "homegym.unlock.10-45-90")
        XCTAssertEqual(UnlockChoices.category(balance: 139 * 60, presets: [1, 2, 3]), "homegym.unlock.1-2-3")
        XCTAssertEqual(UnlockChoices.category(balance: 150, presets: [1, 2, 3]), "homegym.unlock.1-2-all")
        XCTAssertEqual(UnlockChoices.seconds(forAction: UnlockChoices.useAction(1), balance: 3000, presets: [1, 2, 3]), 60)
        XCTAssertEqual(UnlockChoices.words(minutes: 1), "1 minute", "the notification's button for a one-minute length")
        XCTAssertEqual(UnlockChoices.words(minutes: 2), "2 minutes")

        XCTAssertEqual(UnlockChoices.seconds(forAction: UnlockChoices.useAction(30), balance: 3000, presets: usual), 1800)
        XCTAssertEqual(UnlockChoices.seconds(forAction: UnlockChoices.useAction(60), balance: 3000, presets: usual), 3000, "the bank shrank since it was sent: what's there")
        XCTAssertEqual(UnlockChoices.seconds(forAction: UnlockChoices.useAllAction, balance: 200, presets: usual), 200)
        XCTAssertEqual(UnlockChoices.seconds(forAction: UnlockChoices.useAllAction, balance: 200 * 60, presets: usual), 30 * 60,
                       "the bank grew since it was sent: all of it is never more than the longest length")
        XCTAssertNil(UnlockChoices.seconds(forAction: UnlockChoices.otherAction, balance: 3000, presets: usual))
        XCTAssertNil(UnlockChoices.seconds(forAction: "com.apple.UNNotificationDefaultActionIdentifier", balance: 3000, presets: usual))
        XCTAssertNil(UnlockChoices.seconds(forAction: "homegym.unlock.use.-5", balance: 3000, presets: usual))

        var bank = ledger(EarnSettings())
        bank.credit([lift(minutes: 5)], now: now, calendar: central)
        XCTAssertEqual(UnlockChoices.noticeBody(bank, now: now, calendar: central), "25 min earned today. Hold this to pick, or tap to choose in Pelotonal.")
        XCTAssertEqual(UnlockChoices.noticeBody(bank, now: tomorrow, calendar: central), "0 min earned today. Hold this to use it, or tap to open Pelotonal.")
    }

    // MARK: The lock screen

    func testTheLockScreenAsksHomeGymToAsk() throws {
        // Without a menu there are no preset lengths on the lock screen: "Use Now" has Pelotonal send a notification that
        // asks. The title is the bank, not "Locked".
        var bank = ledger(EarnSettings())
        bank.credit([lift(minutes: 5)], now: now, calendar: central)   // 25 minutes
        var screen = LockScreen.make(bank, now: now, calendar: central)
        XCTAssertEqual(screen.title, "25 min banked")
        XCTAssertEqual(screen.subtitle, "Earned today: Tonal 25 min. Tap Use Now, then hold the Pelotonal notification to pick how long.")
        XCTAssertEqual(screen.primary, "Stay Locked")
        XCTAssertEqual(screen.secondary, "Use Now")
        XCTAssertEqual(screen.secondaryAction, .ask)

        // Just pressed: it says the notification went, and offers to send it again. Two minutes on, back to normal.
        screen = LockScreen.make(bank, asked: now.addingTimeInterval(-20), now: now, calendar: central)
        XCTAssertEqual(screen.title, "Notification sent")
        XCTAssertEqual(screen.subtitle, "Hold the Pelotonal notification to pick how long, or tap it. Nothing arrived? Open Pelotonal.")
        XCTAssertEqual(screen.secondary, "Send Again")
        XCTAssertEqual(screen.secondaryAction, .ask)
        XCTAssertEqual(screen.dial.banked, 25 * 60, "the picture still shows the bank")
        XCTAssertEqual(LockScreen.make(bank, asked: now.addingTimeInterval(-200), now: now, calendar: central).secondary, "Use Now")
        XCTAssertEqual(LockScreen.make(bank, asked: now.addingTimeInterval(50), now: now, calendar: central).secondary, "Use Now", "a time in the future is ignored")

        // Notifications off: "Use Now" would do nothing, so the screen sends you to the app and offers nothing.
        screen = LockScreen.make(bank, canNotify: false, now: now, calendar: central)
        XCTAssertEqual(screen.title, "25 min banked")
        XCTAssertEqual(screen.subtitle, "Earned today: Tonal 25 min. Open Pelotonal to use it. It can’t send a notification to ask here.")
        XCTAssertEqual(screen.primary, "OK")
        XCTAssertNil(screen.secondary)

        // Every source that earned a whole minute is named, in the gauge's order and by Alex's names for them. Spending
        // changes the title, not what today earned.
        var busy = bank
        busy.credit([EarnedTime.Earning.ride(ride(miles: 9))!, steps(8000)], now: now, calendar: central)
        try busy.unlock(seconds: 30 * 60, now: now, calendar: central)
        screen = LockScreen.make(busy, now: now.addingTimeInterval(1800), calendar: central)
        XCTAssertEqual(screen.title, "1 h 24 min banked")
        XCTAssertEqual(screen.subtitle, "Earned today: Tonal 25 min, Peloton 9 min, steps 1 h 20 min. Tap Use Now, then hold the Pelotonal notification to pick how long.")

        // A bank that carries over isn't "today's": the next day it is still there, with nothing earned today to name.
        var carry = EarnSettings(); carry.carryOver = true
        var kept = ledger(carry)
        kept.credit([lift(minutes: 5)], now: now, calendar: central)
        screen = LockScreen.make(kept, now: tomorrow, calendar: central)
        XCTAssertEqual(screen.title, "25 min banked")
        XCTAssertEqual(screen.subtitle, "Tap Use Now, then hold the Pelotonal notification to pick how long.")

        // The next morning the lock screen can't save, but it still knows yesterday's time is gone.
        screen = LockScreen.make(bank, now: tomorrow, calendar: central)
        XCTAssertEqual(screen.title, "Nothing banked")
        XCTAssertEqual(screen.subtitle, "A lift, a ride or a walk earns app time. Sam’s Pelotonal has a code for up to 4 hours: enter it in Pelotonal.", "Alex's phone names Sam")
        XCTAssertEqual(screen.secondary, "Emergency Pass · 5 min")
        XCTAssertEqual(screen.secondaryAction, .emergency)
        XCTAssertEqual(LockScreen.make(bank, paired: false, now: tomorrow, calendar: central).subtitle, "A lift, a ride or a walk earns app time.", "not paired: no code to mention")

        try bank.useEmergencyPass(now: tomorrow, calendar: central)
        screen = LockScreen.make(bank, now: tomorrow.addingTimeInterval(400), calendar: central)
        XCTAssertEqual(screen.title, "Nothing banked")
        XCTAssertEqual(screen.primary, "Stay Locked")
        XCTAssertEqual(screen.secondary, "Enter Sam’s Code", "pass used: the only way left is Sam's code, and the button takes him to it (2026-11-29)")
        XCTAssertEqual(screen.secondaryAction, .code)
        XCTAssertEqual(screen.subtitle, "Today’s emergency pass is used. A lift, a ride or a walk earns app time. Sam’s Pelotonal shows a code that opens up to 4 hours.")

        // The pass switched off: there is none to have used.
        var strict = EarnSettings(); strict.emergencyMinutes = 0
        screen = LockScreen.make(ledger(strict), paired: false, now: now, calendar: central)
        XCTAssertEqual(screen.subtitle, "A lift, a ride or a walk earns app time.")
        XCTAssertNil(screen.secondary)

        XCTAssertEqual(LockScreen.unreadable.title, "Locked", "no bank to read, so no number to show")
        XCTAssertTrue(LockScreen.unreadable.subtitle.contains("Open Pelotonal"))
        XCTAssertNil(LockScreen.unreadable.secondary, "when the bank can't be read the screen offers nothing that spends")
        XCTAssertEqual(LockScreen.unreadable.dial, .unreadable)
        var state = LockState(enabled: true, ledger: kept, paired: false, canNotify: false)
        XCTAssertEqual(state.lockScreen(now: now, calendar: central).primary, "OK")
        // The app sees notifications allowed: the button is back.
        state.noteNotifications(allowed: true)
        XCTAssertEqual(state.lockScreen(now: now, calendar: central).secondary, "Use Now")
        // The lock screen's own extension couldn't send it: the screen stops offering, and the app saying
        // "allowed" again (it always was) doesn't bring the button back to fail again.
        state.askFailed = true
        XCTAssertFalse(state.canAsk)
        state.noteNotifications(allowed: true)
        XCTAssertNil(state.lockScreen(now: now, calendar: central).secondary)
        // Switched off and on again in Settings: one more try.
        state.noteNotifications(allowed: false)
        state.noteNotifications(allowed: true)
        XCTAssertEqual(state.lockScreen(now: now, calendar: central).secondary, "Use Now")
    }

    func testEveryLockScreenSaysWhatToDo() throws {
        // Whatever the state, the line under the title names the next step: a button on the screen, or Pelotonal.
        var banked = ledger(EarnSettings())
        banked.credit([lift(minutes: 5)], now: now, calendar: central)
        var spent = banked
        try spent.unlock(seconds: spent.balance, now: now, calendar: central)
        try spent.useEmergencyPass(now: now.addingTimeInterval(3000), calendar: central)
        let later = now.addingTimeInterval(4000)
        let screens: [(LockScreen, String)] = [
            (LockScreen.make(banked, now: now, calendar: central), "Tap Use Now"),
            (LockScreen.make(banked, asked: now.addingTimeInterval(-5), now: now, calendar: central), "Hold the Pelotonal notification"),
            (LockScreen.make(banked, canNotify: false, now: now, calendar: central), "Open Pelotonal"),
            (LockScreen.make(ledger(EarnSettings()), now: now, calendar: central), "A lift, a ride or a walk earns app time."),
            (LockScreen.make(spent, now: later, calendar: central), "Sam’s Pelotonal shows a code"),
            (LockScreen.make(spent, opensApp: true, now: later, calendar: central), "Sam’s Pelotonal shows a code"),
            (LockScreen.make(spent, codeAsked: later.addingTimeInterval(-10), now: later, calendar: central), "Tap the Pelotonal notification"),
            (LockScreen.make(spent, canNotify: false, now: later, calendar: central), "enter it in Pelotonal"),
            (LockScreen.unreadable, "Open Pelotonal"),
        ]
        for (screen, words) in screens {
            XCTAssertTrue(screen.subtitle.contains(words), "\(screen.title): \(screen.subtitle)")
            XCTAssertFalse(screen.title.isEmpty)
            // Apple's title is one large line that wraps: keep it short enough to stay on one.
            XCTAssertLessThanOrEqual(screen.title.count, 20, screen.title)
            XCTAssertTrue(["Stay Locked", "OK"].contains(screen.primary), "the big button only ever closes")
            XCTAssertEqual(screen.secondary == nil, screen.secondaryAction == .close)
        }
    }

    func testWithNothingLeftTheSmallButtonTakesHimToSamsCode() throws {
        // A button leads to where the code from the partner is typed.
        var bank = ledger(EarnSettings())
        try bank.useEmergencyPass(now: now, calendar: central)
        let later = now.addingTimeInterval(600)

        // iOS 26.5 and later: the lock screen opens Pelotonal, so the button is there with notifications off too.
        for canNotify in [true, false] {
            let screen = LockScreen.make(bank, canNotify: canNotify, opensApp: true, now: later, calendar: central)
            XCTAssertEqual(screen.title, "Nothing banked")
            XCTAssertEqual(screen.primary, "Stay Locked", "the big button still only closes")
            XCTAssertEqual(screen.secondary, "Enter Sam’s Code")
            XCTAssertEqual(screen.secondaryAction, .code)
            XCTAssertEqual(screen.dial.banked, 0)
            XCTAssertEqual(LockScreen.resolve(.secondary, bank, canNotify: canNotify, opensApp: true, now: later, calendar: central), .code)
            XCTAssertEqual(LockScreen.resolve(.primary, bank, canNotify: canNotify, opensApp: true, now: later, calendar: central), .close)
        }
        // A press already made changes nothing there: Pelotonal opened (or the notification is on its way).
        XCTAssertEqual(LockScreen.make(bank, opensApp: true, codeAsked: later.addingTimeInterval(-10), now: later, calendar: central).secondary,
                       "Enter Sam’s Code")

        // Before 26.5 it works by notification: just pressed, the screen says so and offers to send it again.
        var screen = LockScreen.make(bank, codeAsked: later.addingTimeInterval(-10), now: later, calendar: central)
        XCTAssertEqual(screen.title, "Notification sent")
        XCTAssertEqual(screen.subtitle, "Tap the Pelotonal notification to type Sam’s code. Nothing arrived? Open Pelotonal.")
        XCTAssertEqual(screen.primary, "Stay Locked")
        XCTAssertEqual(screen.secondary, "Send Again")
        XCTAssertEqual(screen.secondaryAction, .code)
        XCTAssertEqual(LockScreen.make(bank, codeAsked: later.addingTimeInterval(-200), now: later, calendar: central).secondary, "Enter Sam’s Code",
                       "two minutes on, back to the plain button")
        XCTAssertEqual(LockScreen.make(bank, codeAsked: later.addingTimeInterval(30), now: later, calendar: central).title, "Nothing banked",
                       "a time in the future is ignored")
        // …and with notifications off there is no way to get there from the lock screen: OK, and the words say where.
        screen = LockScreen.make(bank, canNotify: false, now: later, calendar: central)
        XCTAssertEqual(screen.primary, "OK")
        XCTAssertNil(screen.secondary)
        XCTAssertNil(LockScreen.resolve(.secondary, bank, canNotify: false, now: later, calendar: central))
        XCTAssertTrue(screen.subtitle.hasSuffix("Sam’s Pelotonal has a code for up to 4 hours: enter it in Pelotonal."))

        // No partner phone yet: no code exists, so no button, whatever iOS can do.
        screen = LockScreen.make(bank, paired: false, opensApp: true, now: later, calendar: central)
        XCTAssertEqual(screen.primary, "OK")
        XCTAssertNil(screen.secondary)
        XCTAssertEqual(screen.subtitle, "Today’s emergency pass is used. A lift, a ride or a walk earns app time.")

        // Sam's phone names Alex.
        var hersSettings = EarnSettings(); hersSettings.emergencyMinutes = 0
        let hers = EarnedTime(owner: .sam, settings: hersSettings, now: now, calendar: central)
        screen = LockScreen.make(hers, opensApp: true, now: now, calendar: central)
        XCTAssertEqual(screen.secondary, "Enter Alex’s Code", "the pass switched off: the code is the only way in from the start")
        XCTAssertEqual(screen.subtitle, "A lift, a ride or a walk earns app time. Alex’s Pelotonal shows a code that opens up to 4 hours.")
        XCTAssertEqual(PartnerCodeAsk.noticeTitle(.sam), "Enter Alex’s Code")
        XCTAssertEqual(PartnerCodeAsk.noticeBody(hers), "Tap to type the code showing on Alex’s iPhone. You pick how long it opens your apps, up to 4 hours.")

        // Where there is still another way in, the screen is as it was: the pass, or the bank.
        var fresh = ledger(EarnSettings())
        XCTAssertEqual(LockScreen.make(fresh, opensApp: true, now: now, calendar: central).secondaryAction, .emergency)
        fresh.credit([lift(minutes: 5)], now: now, calendar: central)
        XCTAssertEqual(LockScreen.make(fresh, opensApp: true, now: now, calendar: central).secondaryAction, .ask)
        XCTAssertEqual(LockScreen.make(fresh, picksHere: true, opensApp: true, now: now, calendar: central).menu.count, 3, "the menu is untouched")
    }

    func testHomeGymAnswersACodePressOnce() throws {
        // The press is marked in the shared state (by the lock screen's button extension); Pelotonal, coming forward,
        // opens on the code entry once, and only for a press in the last two minutes.
        var bank = ledger(EarnSettings())
        try bank.useEmergencyPass(now: now, calendar: central)
        var state = LockState(enabled: true, ledger: bank, paired: true, codeAsked: now)
        XCTAssertEqual(state.lockScreen(now: now.addingTimeInterval(5), calendar: central).title, "Notification sent", "the state's mark reaches the screen")
        XCTAssertEqual(state.lockScreen(now: now.addingTimeInterval(5), opensApp: true, calendar: central).secondary, "Enter Sam’s Code")
        XCTAssertTrue(state.takeCodeAsk(now: now.addingTimeInterval(5)))
        XCTAssertNil(state.codeAsked)
        XCTAssertFalse(state.takeCodeAsk(now: now.addingTimeInterval(6)), "answered once")

        state.codeAsked = now
        XCTAssertFalse(state.takeCodeAsk(now: now.addingTimeInterval(PartnerCodeAsk.wantedFor)), "too old: opening Pelotonal later is just opening it")
        XCTAssertNil(state.codeAsked, "and the old mark is cleared")
        state.codeAsked = now.addingTimeInterval(60)
        XCTAssertFalse(state.takeCodeAsk(now: now), "a time in the future is ignored")

        // Files written before the button (no codeAsked) still read, and the mark survives a round trip.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(LockState(enabled: true, ledger: bank))) as? [String: Any])
        XCTAssertNil(json["codeAsked"])
        json["codeAsked"] = nil
        XCTAssertNil(try JSONDecoder().decode(LockState.self, from: JSONSerialization.data(withJSONObject: json)).codeAsked)
        let marked = LockState(enabled: true, ledger: bank, codeAsked: now)
        XCTAssertEqual(try JSONDecoder().decode(LockState.self, from: JSONEncoder().encode(marked)), marked)
    }

    func testTheBigButtonNeverSpends() throws {
        // Apple's plain lock screen shows only "OK". The big button, the only one such a screen has, must close whatever the
        // bank holds.
        var bank = ledger()
        XCTAssertEqual(LockScreen.resolve(.primary, bank, now: now, calendar: central), .close)
        bank.credit([lift(minutes: 30)], now: now)
        XCTAssertEqual(LockScreen.resolve(.primary, bank, now: now, calendar: central), .close, "a full bank changes nothing")
        XCTAssertEqual(LockScreen.resolve(.primary, bank, canNotify: false, now: now, calendar: central), .close)
    }

    func testTheSmallButtonGoesByTheBankAsItIsNow() throws {
        // Nothing records what a lock screen offered (its extension can't write), so a press is judged by the bank now.
        var bank = ledger()
        XCTAssertEqual(LockScreen.resolve(.secondary, bank, now: now, calendar: central), .emergency, "nothing banked: the pass")
        bank.credit([lift(minutes: 5)], now: now)
        XCTAssertEqual(LockScreen.resolve(.secondary, bank, now: now, calendar: central), .ask, "25 banked: ask how long")
        XCTAssertNil(LockScreen.resolve(.secondary, bank, canNotify: false, now: now, calendar: central), "can't ask: redraw to say so")

        // Nothing banked and the pass used: Sam's code. Not paired, nothing at all: the small button on an old
        // screen redraws it, and it comes back with only "OK".
        try bank.unlock(seconds: bank.balance, now: now)
        try bank.useEmergencyPass(now: now.addingTimeInterval(3000), calendar: central)
        XCTAssertEqual(LockScreen.resolve(.secondary, bank, now: now.addingTimeInterval(4000), calendar: central), .code)
        XCTAssertNil(LockScreen.resolve(.secondary, bank, paired: false, now: now.addingTimeInterval(4000), calendar: central))
    }

    // MARK: The lock screen's own menu (iOS 26.4 and later)

    func testTheMenuOffersFifteenThirtyAndOther() {
        // As it comes: 15, 30 and "Other Amount…".
        func labels(_ balance: Int, _ presets: [Int] = EarnSettings.defaultPresets, canAsk: Bool = true) -> [String] {
            UnlockChoices.menu(balance: balance, presets: presets, canAsk: canAsk).map { UnlockChoices.menuLabel($0, balance: balance) }
        }
        XCTAssertEqual(labels(47 * 60), ["15 minutes", "30 minutes", "Other Amount…"])
        XCTAssertEqual(labels(180 * 60), ["15 minutes", "30 minutes", "Other Amount…"])
        XCTAssertEqual(labels(30 * 60), ["15 minutes", "All 30 minutes", "Other Amount…"])
        XCTAssertEqual(labels(22 * 60 + 30), ["15 minutes", "All 22 minutes", "Other Amount…"])
        XCTAssertEqual(labels(15 * 60), ["All 15 minutes"], "nothing else to choose between")
        XCTAssertEqual(labels(12 * 60), ["All 12 minutes"])
        XCTAssertEqual(labels(60), ["All 1 minute"])
        XCTAssertEqual(labels(59), [], "nothing banked")
        XCTAssertEqual(labels(47 * 60, canAsk: false), ["15 minutes", "30 minutes"], "no notifications: nothing for Other amount to send")
        XCTAssertLessThanOrEqual(UnlockChoices.menu(balance: 500 * 60, presets: EarnSettings.defaultPresets, canAsk: true).count, 3, "Apple's menu has three lines")
    }

    func testTheMenuOffersThePersonsOwnLengths() {
        // The lengths are the person's own.
        func labels(_ balance: Int, _ presets: [Int], canAsk: Bool = true) -> [String] {
            UnlockChoices.menu(balance: balance, presets: presets, canAsk: canAsk).map { UnlockChoices.menuLabel($0, balance: balance) }
        }
        XCTAssertEqual(labels(120 * 60, [10, 45]), ["10 minutes", "45 minutes", "Other Amount…"])
        XCTAssertEqual(labels(120 * 60, [20]), ["20 minutes", "Other Amount…"], "one length leaves room for Other amount")
        XCTAssertEqual(labels(120 * 60, [10, 20, 60]), ["10 minutes", "20 minutes", "60 minutes"], "three lengths fill Apple's three lines")
        XCTAssertEqual(labels(25 * 60, [10, 20, 60]), ["10 minutes", "20 minutes", "All 25 minutes"])
        XCTAssertEqual(labels(15 * 60, [10, 20, 60]), ["10 minutes", "All 15 minutes"], "no third line: its place would mean 60 minutes")
        XCTAssertEqual(labels(8 * 60, [10, 20, 60]), ["All 8 minutes"])
        XCTAssertEqual(labels(8 * 60, [20]), ["All 8 minutes"])
        XCTAssertEqual(labels(120 * 60, [20], canAsk: false), ["20 minutes"])
        // 1, 2 and 3 minutes too.
        XCTAssertEqual(labels(120 * 60, [1, 2, 3]), ["1 minute", "2 minutes", "3 minutes"])
        XCTAssertEqual(labels(120 * 60, [1]), ["1 minute", "Other Amount…"])
        XCTAssertEqual(labels(120, [1, 2, 3]), ["1 minute", "All 2 minutes"])
        XCTAssertEqual(labels(60, [1, 2, 3]), ["All 1 minute"])

        var settings = EarnSettings()
        settings.presetMinutes = [10, 20, 60]
        var bank = ledger(settings)
        bank.credit([lift(minutes: 30)], now: now, calendar: central)   // 150 minutes
        let screen = LockScreen.make(bank, picksHere: true, now: now, calendar: central)
        XCTAssertEqual(screen.menu, ["10 minutes", "20 minutes", "60 minutes"])
        XCTAssertEqual(screen.subtitle, "Earned today: Tonal 2 h 30 min. Tap Use Now to pick how long. For another amount, open Pelotonal.")
        XCTAssertEqual(LockScreen.resolve(menuItem: 2, bank, now: now, calendar: central), .unlock(seconds: 3600), "the third line is a length now, not Other amount")
        XCTAssertEqual(UnlockChoices.noticeBody(bank, now: now, calendar: central), "2 h 30 min earned today. Hold this to pick, or tap to choose in Pelotonal.")

        settings.presetMinutes = [1, 2, 3]
        var quick = ledger(settings)
        quick.credit([lift(minutes: 30)], now: now, calendar: central)
        XCTAssertEqual(LockScreen.make(quick, picksHere: true, now: now, calendar: central).menu, ["1 minute", "2 minutes", "3 minutes"])
        XCTAssertEqual(LockScreen.resolve(menuItem: 0, quick, now: now, calendar: central), .unlock(seconds: 60))
        XCTAssertEqual(LockScreen.resolve(menuItem: 2, quick, now: now, calendar: central), .unlock(seconds: 180))
    }

    func testAMenuLineNeverOpensMoreThanItsPlaceAllows() {
        // The bank can change between the menu being drawn and a line being pressed, and nothing records what the
        // menu said. So each place has one meaning: the first length or less, the second or less, and so on, with
        // "Other Amount…" in the place after the last length.
        for presets in [EarnSettings.defaultPresets, [20], [10, 20, 60], [5, 240], [1, 2, 3], [1], [3, 5]] {
            for balance in stride(from: 0, through: 300 * 60, by: 97) {
                let places = (0...2).map { UnlockChoices.menuChoice(at: $0, balance: balance, presets: presets) }
                if balance < EarnedTime.leastBank {
                    XCTAssertEqual(places, [nil, nil, nil])
                } else {
                    for (index, place) in places.enumerated() {
                        if index < presets.count {
                            XCTAssertEqual(place, .unlock(seconds: min(presets[index] * 60, balance)))
                        } else {
                            XCTAssertEqual(place, index == presets.count ? .other : nil)
                        }
                    }
                }
                XCTAssertNil(UnlockChoices.menuChoice(at: 3, balance: balance, presets: presets))
                XCTAssertNil(UnlockChoices.menuChoice(at: -1, balance: balance, presets: presets))
                for canAsk in [true, false] {
                    let menu = UnlockChoices.menu(balance: balance, presets: presets, canAsk: canAsk)
                    XCTAssertLessThanOrEqual(menu.count, 3)
                    for (index, shown) in menu.enumerated() {
                        XCTAssertEqual(UnlockChoices.menuChoice(at: index, balance: balance, presets: presets), shown, "what a line says is what its place means")
                    }
                }
            }
        }
    }

    func testTheLockScreenPicksOnItselfWhereItCan() throws {
        var bank = ledger(EarnSettings())
        bank.credit([lift(minutes: 5)], now: now, calendar: central)   // 25 minutes
        var screen = LockScreen.make(bank, picksHere: true, now: now, calendar: central)
        XCTAssertEqual(screen.title, "25 min banked")
        XCTAssertEqual(screen.subtitle, "Earned today: Tonal 25 min. Tap Use Now to pick how long.")
        XCTAssertEqual(screen.primary, "Stay Locked")
        XCTAssertEqual(screen.secondary, "Use Now")
        XCTAssertEqual(screen.menu, ["15 minutes", "All 25 minutes", "Other Amount…"])
        XCTAssertEqual(screen.secondaryAction, .ask, "a plain press, if one ever comes, still asks by notification")
        XCTAssertEqual(LockScreen.make(bank, now: now, calendar: central).menu, [], "before iOS 26.4 there is no menu: the notification asks")

        // Notifications off: the lengths open the apps here, so the screen still offers them.
        screen = LockScreen.make(bank, canNotify: false, picksHere: true, now: now, calendar: central)
        XCTAssertEqual(screen.secondary, "Use Now")
        XCTAssertEqual(screen.menu, ["15 minutes", "All 25 minutes"])
        XCTAssertEqual(screen.subtitle, "Earned today: Tonal 25 min. Tap Use Now to pick how long. For another amount, open Pelotonal.")

        // After "Other Amount…": the notification went, and the lengths are still there.
        screen = LockScreen.make(bank, asked: now.addingTimeInterval(-10), picksHere: true, now: now, calendar: central)
        XCTAssertEqual(screen.title, "Notification sent")
        XCTAssertEqual(screen.secondary, "Use Now")
        XCTAssertEqual(screen.menu.count, 3)

        // Nothing banked: the emergency pass, and no menu.
        screen = LockScreen.make(ledger(EarnSettings()), picksHere: true, now: now, calendar: central)
        XCTAssertEqual(screen.secondary, "Emergency Pass · 5 min")
        XCTAssertEqual(screen.menu, [])

        // Presses.
        XCTAssertEqual(LockScreen.resolve(menuItem: 0, bank, now: now, calendar: central), .unlock(seconds: 900))
        XCTAssertEqual(LockScreen.resolve(menuItem: 1, bank, now: now, calendar: central), .unlock(seconds: 1500), "all 25 minutes")
        XCTAssertEqual(LockScreen.resolve(menuItem: 2, bank, now: now, calendar: central), .ask)
        XCTAssertNil(LockScreen.resolve(menuItem: 3, bank, now: now, calendar: central))
        XCTAssertNil(LockScreen.resolve(menuItem: 0, bank, now: tomorrow, calendar: central), "yesterday's time is gone: redraw")
        // The bank grew after the menu was drawn ("All 25 minutes"): that place opens 30 at most, and
        // "Other Amount…" never spends.
        bank.credit([steps(9000)], now: now, calendar: central)
        XCTAssertEqual(LockScreen.resolve(menuItem: 1, bank, now: now, calendar: central), .unlock(seconds: 1800))
        XCTAssertEqual(LockScreen.resolve(menuItem: 2, bank, now: now, calendar: central), .ask)
        // The big button still only closes.
        XCTAssertEqual(LockScreen.resolve(.primary, bank, now: now, calendar: central), .close)
        XCTAssertEqual(LockState(enabled: true, ledger: bank).lockScreen(now: now, picksHere: true, calendar: central).menu,
                       ["15 minutes", "30 minutes", "Other Amount…"])
    }
}
