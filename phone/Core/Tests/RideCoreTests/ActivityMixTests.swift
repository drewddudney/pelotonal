import XCTest
@testable import RideCore

final class ActivityMixTests: XCTestCase {
    private let calendar = LiftWeek.calendar(TimeZone(identifier: "America/Winnipeg")!)
    private let now = ISO8601DateFormatter().date(from: "2020-03-10T17:00:00Z")!

    private func workout(_ id: String, _ kind: String, _ start: Date, _ minutes: Double,
                         watts: Double? = nil, calories: Double? = nil, exportedID: String? = nil) -> ActivityMix.Workout {
        .init(id: id, kind: kind, source: "", title: "", start: start, end: start.addingTimeInterval(minutes * 60),
              seconds: minutes * 60, watts: watts, calories: calories, exportedID: exportedID)
    }

    func testExportsRequireOwnerOrConfirmedLegacySession() {
        XCTAssertEqual(ActivityMix.machineID(from: "member/abc", scopedOwner: "member"), "abc")
        XCTAssertNil(ActivityMix.machineID(from: "memberExtra/abc", scopedOwner: "member"))
        XCTAssertNil(ActivityMix.machineID(from: "abc", scopedOwner: "member"))
        XCTAssertNil(ActivityMix.machineID(from: "member/abc", scopedOwner: nil))
        XCTAssertEqual(ActivityMix.machineID(from: "abc", scopedOwner: nil), "abc")

        let start = now.addingTimeInterval(-3600)
        let mix = ActivityMix(machines: [workout("mine", "Strength", start, 25)], health: [
            workout("other", "Strength", start, 25, calories: 400, exportedID: "unknown"),
            workout("copy", "Strength", start, 25, calories: 150, exportedID: "mine"),
            workout("otherSession", "Cycling", start, 30, exportedID: "elsewhere"),
            workout("watch", "Walking", start, 15)
        ], now: now, count: 7, calendar: calendar, unscopedExports: true)
        XCTAssertEqual(mix.workouts.map(\.id), ["mine", "watch"])
        XCTAssertEqual(mix.workouts.first?.calories, 150)
    }

    func testWorkoutDayAndEmptyDaysAcrossSpringClockChange() {
        let midnight = ISO8601DateFormatter().date(from: "2020-03-04T06:00:00Z")!
        let mix = ActivityMix(machines: [], health: [
            workout("before", "Hiking", midnight.addingTimeInterval(-1), 35),
            workout("first", "Hiking", midnight, 30),
            workout("last", "Hiking", now.addingTimeInterval(-4200), 60),
            workout("same", "Yoga", now.addingTimeInterval(-600), 10),
            workout("future", "Yoga", now.addingTimeInterval(5), 10)
        ], now: now, count: 7, calendar: calendar)
        XCTAssertEqual(mix.days.first, midnight)
        XCTAssertEqual(mix.activeDays, 2)
        XCTAssertEqual(mix.activities.map(\.id), ["Hiking", "Yoga"])
        XCTAssertEqual(mix.activities.first?.dailySeconds, [1800, 0, 0, 0, 0, 0, 3600])
        XCTAssertEqual(mix.seconds, 6000)
    }

    func testMachineWinsButKeepsHealthMeasurementsAndAdjacentWorkouts() {
        let first = now.addingTimeInterval(-3600)
        let second = first.addingTimeInterval(1800)
        let mix = ActivityMix(machines: [
            workout("ride1", "Cycling", first, 30, watts: 150),
            workout("ride2", "Cycling", second, 15, watts: 180)
        ], health: [
            workout("watch", "Cycling", first.addingTimeInterval(60), 28, watts: 120, calories: 300),
            workout("export", "Cycling", first, 20, calories: 140, exportedID: "ride2"),
            workout("walk", "Walking", first, 12),
            workout("app", "Walking", first.addingTimeInterval(60), 10),
            workout("walk2", "Walking", first.addingTimeInterval(720), 5)
        ], now: now, count: 7, calendar: calendar)
        XCTAssertEqual(mix.workouts.count, 4)
        XCTAssertEqual(mix.activities.first?.watts, 160)
        XCTAssertEqual(mix.activities.first?.workouts.map(\.id), ["ride2", "ride1"])
        XCTAssertEqual(mix.activities.first?.calories, 440)
        XCTAssertEqual(mix.activities.last?.seconds, 1020)
    }
}
