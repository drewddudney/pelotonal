import XCTest
@testable import GymCore

final class DemoTests: XCTestCase {
    /// The demo must read like a real server on any day of the week, also early on a Monday.
    private func demo(_ now: String) -> (GymClient, Date) {
        let date = GymDates.moment(now)!
        return (GymClient(address: DemoGym.address, key: nil, transport: DemoGym(now: date, zone: TimeZone(identifier: "Europe/London")!)), date)
    }

    func testEveryPageHasSomethingToShow() async throws {
        for moment in ["2031-02-03T07:00:00Z", "2031-02-08T20:00:00Z", "2031-07-09T12:00:00Z"] {
            let (client, now) = demo(moment)
            let household = try await client.household()
            XCTAssertEqual(household.people.map(\.name), ["Alex", "Sam"])
            let movements = Set(try await client.movements().map(\.id))
            for person in household.people {
                let summary = try await client.summary(person.key)
                XCTAssertEqual(summary.dashboard.days?.count, 182)
                XCTAssertFalse(summary.dashboard.lifts?.isEmpty ?? true)
                XCTAssertFalse(summary.dashboard.bests?.items.isEmpty ?? true)
                let page = try await client.activities(person.key)
                XCTAssertEqual(page.items.count, 50)
                XCTAssertEqual(page.total, summary.totals.workouts)
                XCTAssertTrue(page.items.allSatisfy { $0.end! <= now })
                let detail = try await client.activity(person.key, id: page.items[0].id)
                XCTAssertEqual(detail.volumeLb, detail.movements.compactMap(\.volumeLb).reduce(0, +))
                XCTAssertTrue(detail.movements.allSatisfy { movements.contains($0.movementId) })
                let stats = try await client.movementStats(person.key)
                let one = try await client.movement(person.key, id: stats[0].movementId)
                XCTAssertGreaterThan(one.sessions.count, 5)
                let custom = try await client.customWorkouts(person.key)
                let blocks = try await client.customWorkout(person.key, id: custom[0].workoutId).blocks
                XCTAssertFalse(blocks.isEmpty)
                let plan = try await client.plan(person.key)
                XCTAssertNotNil(plan)
            }
            let book = try await client.rides(for: household, now: now)
            XCTAssertGreaterThan(book.rides.count, 60)
            XCTAssertTrue(book.rides.allSatisfy { $0.points > 0 && $0.meters != nil && $0.calories != nil })
            let race = Race(book, people: household.people, now: now)
            XCTAssertGreaterThanOrEqual(race.past.count, 4)
            XCTAssertEqual(Challenges(book, people: household.people)?.week(of: now, now: now).progress.count, 3)
        }
    }

    func testAWorkoutBuiltInTheDemoStaysUntilItIsRemoved() async throws {
        let (client, _) = demo("2031-02-08T20:00:00Z")
        let draft = WorkoutDraft(title: "Mine", blocks: [.init(items: [.init(try await client.movements()[0])])])
        let made = try await client.create("alex", draft)
        let first = try await client.customWorkouts("alex")[0]
        XCTAssertEqual(first.workoutId, made.workoutId)
        XCTAssertEqual(first.madeHere, true)
        let others = try await client.customWorkouts("sam")
        XCTAssertFalse(others.contains { $0.workoutId == made.workoutId })
        try await client.delete("alex", workout: made.workoutId)
        let left = try await client.customWorkouts("alex")
        XCTAssertFalse(left.contains { $0.madeHere == true })
    }
}

final class HealthExportTests: XCTestCase {
    private let start = GymDates.moment("2031-02-03T18:00:00Z")!
    private func lift(_ id: String, _ from: Double, _ to: Double, hasSets: Bool = true) -> GymActivity {
        GymActivity(id: id, title: "Lift", start: start.addingTimeInterval(from * 60), end: start.addingTimeInterval(to * 60), hasSets: hasSets)
    }
    private func waiting(_ lifts: [GymActivity], saved: Set<String> = [], existing: [(Double, Double)] = []) -> [String] {
        HealthExport.waiting(lifts, span: HealthExport.span, isSaved: { saved.contains($0.id) }, existing: existing.map {
            DateInterval(start: start.addingTimeInterval($0.0 * 60), end: start.addingTimeInterval($0.1 * 60))
        }, now: start.addingTimeInterval(86_400)).map(\.id)
    }

    func testOldestFirstAndEachOnce() {
        XCTAssertEqual(waiting([lift("b", 100, 130), lift("a", 0, 30)]), ["a", "b"])
        XCTAssertEqual(waiting([lift("b", 100, 130), lift("a", 0, 30)], saved: ["a"]), ["b"])
        XCTAssertEqual(waiting([lift("a", 0, 30), lift("same", 1, 30)]), ["a"], "two records of one workout")
    }

    func testWhatAWatchRecordedIsNotSavedAgain() {
        XCTAssertEqual(waiting([lift("a", 0, 30)], existing: [(10, 40)]), [])
        XCTAssertEqual(waiting([lift("a", 0, 30)], existing: [(20, 40)]), ["a"])
        XCTAssertEqual(waiting([lift("a", 0, 30)], existing: [(0, 8), (20, 30)]), [], "two short ones cover half together")
    }

    func testWhatIsNoWorkout() {
        XCTAssertEqual(waiting([lift("short", 0, 0.5), lift("endless", 0, 400), lift("empty", 0, 30, hasSets: false), lift("tomorrow", 1430, 1460)]), [])
    }

    func testItems() {
        let detail = GymActivityDetail(id: "x", title: "Lift", start: start, end: start.addingTimeInterval(1800), volumeLb: 900, calories: 9000,
                                       heartRateSummary: .init(avgBpm: 120, maxBpm: 400), movements: [])
        let item = HealthExport.item(detail, of: "alex")
        XCTAssertEqual(item?.id, "org.homegym.lift.alex.x")
        XCTAssertNil(item?.calories, "nobody burns 9000")
        XCTAssertEqual(item?.averageHeart, 120)
        XCTAssertNil(item?.maxHeart)
        let ride = Ride(id: "r", rider: "sam", completedAt: start, durationMs: 1_800_000, measuredMs: 1_800_000, workJoules: 200_000, distanceMeters: 9000)
        XCTAssertEqual(HealthExport.item(ride)?.span.start, start.addingTimeInterval(-1800))
        XCTAssertNil(HealthExport.item(Ride(id: "r", rider: "sam", completedAt: start, durationMs: 1_800_000)), "no readings, no calories, nothing to save")
    }
}
