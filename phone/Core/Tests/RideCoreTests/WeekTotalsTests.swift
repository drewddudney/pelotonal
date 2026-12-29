import XCTest
@testable import RideCore

final class WeekTotalsTests: HomeTestCase {
    private let central = LiftWeek.calendar(TimeZone(identifier: "America/Winnipeg")!)
    private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    private func workout(_ kind: WeekTotals.Kind, _ start: String, minutes: Double, kcal: Double?) -> WeekTotals.Workout {
        let begin = at(start)
        return .init(kind: kind, start: begin, end: begin.addingTimeInterval(minutes * 60), kcal: kcal)
    }

    func testCountsThisWeeksLiftsAndRides() {
        let now = at("2026-11-25T18:00:00Z")  // Wednesday noon at home
        let totals = WeekTotals.make([
            workout(.lift, "2026-11-23T14:00:00Z", minutes: 58, kcal: 310),
            workout(.ride, "2026-11-24T01:00:00Z", minutes: 30, kcal: 240.4),
            workout(.lift, "2026-11-25T13:00:00Z", minutes: 41, kcal: nil),
            // Sunday evening at home: last week.
            workout(.lift, "2026-11-23T02:00:00Z", minutes: 45, kcal: 500),
        ], rider: .alex, now: now, calendar: central)
        XCTAssertEqual(totals.weekStart, "2026-11-23")
        XCTAssertEqual(totals.lifts, 2)
        XCTAssertEqual(totals.rides, 1)
        XCTAssertEqual(totals.liftMinutes, 99)
        XCTAssertEqual(totals.rideMinutes, 30)
        XCTAssertEqual(totals.kcal, 550)
        XCTAssertEqual(totals.rider, .alex)
    }

    func testTheSameWorkoutTwiceCountsOnce() {
        // The watch recorded the lift and the iPhone also exported it from the Tonal, a minute apart.
        let totals = WeekTotals.make([
            workout(.lift, "2026-11-23T14:00:00Z", minutes: 60, kcal: 330),
            workout(.lift, "2026-11-23T14:01:00Z", minutes: 58, kcal: 310),
            // A ride at the same time is a different workout.
            workout(.ride, "2026-11-23T14:05:00Z", minutes: 20, kcal: 100),
            // Back-to-back lifts that only touch are two workouts.
            workout(.lift, "2026-11-23T15:00:00Z", minutes: 20, kcal: 90),
        ], rider: .alex, now: at("2026-11-24T18:00:00Z"), calendar: central)
        XCTAssertEqual(totals.lifts, 2)
        XCTAssertEqual(totals.liftMinutes, 80)
        XCTAssertEqual(totals.rides, 1)
        XCTAssertEqual(totals.kcal, 330 + 100 + 90)
    }

    func testANewWeekStartsEmpty() {
        let totals = WeekTotals.make([workout(.lift, "2026-11-23T14:00:00Z", minutes: 58, kcal: 310)],
                                     rider: .alex, now: at("2026-11-24T18:00:00Z"), calendar: central)
        XCTAssertEqual(totals.at(at("2026-11-29T23:00:00Z"), calendar: central), totals)  // Sunday evening
        let monday = totals.at(at("2026-11-30T12:00:00Z"), calendar: central)
        XCTAssertEqual(monday.weekStart, "2026-11-30")
        XCTAssertEqual([monday.lifts, monday.rides, monday.liftMinutes, monday.rideMinutes, monday.kcal], [0, 0, 0, 0, 0])
    }

    func testSaveReportsOnlyChangesTheFaceWouldShow() {
        let defaults = UserDefaults(suiteName: "WeekTotalsTests-\(UUID().uuidString)")!
        let now = at("2026-11-24T18:00:00Z")
        let first = WeekTotals.make([workout(.ride, "2026-11-24T01:00:00Z", minutes: 30, kcal: 240)], rider: .alex,
                                    now: now, calendar: central)
        XCTAssertTrue(first.save(to: defaults))
        var later = first; later.updated = now.addingTimeInterval(3600)
        XCTAssertFalse(later.save(to: defaults))
        later.kcal += 1
        XCTAssertTrue(later.save(to: defaults))
        XCTAssertEqual(WeekTotals.load(from: defaults), later)
    }

    func testSummaryTakesTheFullerSourceAndOnlyTheWearer() {
        let totals = WeekTotals(rider: .alex, weekStart: "2026-11-23", lifts: 1, rides: 1, liftMinutes: 60,
                                rideMinutes: 30, kcal: 640, updated: .now)
        let lift = LiftWeek(rider: .alex, weekStart: "2026-11-23", days: [1, 0, 1, 0, 0, 0, 0], workouts: 2,
                            volume: 25_000, minutes: 99, updated: .now)
        let summary = WeekSummary.make(totals: totals, lift: lift, rides: 2, rideMinutes: 45, rider: .alex)
        XCTAssertEqual(summary, WeekSummary(lifts: 2, rides: 2, minutes: 99 + 45, kcal: 640))

        // Sam's week on the phone never shows on Alex's watch, and no Health read yet means no calories.
        var hers = lift; hers.rider = .sam
        XCTAssertEqual(WeekSummary.make(totals: nil, lift: hers, rider: .alex), WeekSummary(lifts: 0, rides: 0, minutes: 0, kcal: nil))
        XCTAssertEqual(WeekSummary.make(totals: nil, lift: lift, rider: .alex), WeekSummary(lifts: 2, rides: 0, minutes: 99, kcal: nil))
    }

    func testFigures() {
        XCTAssertEqual(WeekSummary.figure(0), "0")
        XCTAssertEqual(WeekSummary.figure(840), "840")
        XCTAssertEqual(WeekSummary.figure(1_249), "1.2k")
        XCTAssertEqual(WeekSummary.figure(9_999), "9.9k")
        XCTAssertEqual(WeekSummary.figure(16_400), "16k")
    }
}
