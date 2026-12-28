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

final class FriendsTests: XCTestCase {
    private static let code = "npub180cvv07tjdrrgpa0j7j7tmnyl2yr6yr7l8j4s3evf6u64th6gkwsyjh6w6"          // the example of NIP-19
    private func client(_ transport: any GymTransport = DemoGym()) -> GymClient { GymClient(address: DemoGym.address, key: nil, transport: transport) }

    func testACodeIsFoundInAMessage() {
        let code = Self.code
        for text in [code, " \(code)\n", "nostr:\(code)", code.uppercased(), "My friend code: \(code). See you!", "npub1short \(code)"] {
            XCTAssertEqual(FriendCode.find(in: text), code, text)
        }
        for text in ["", "npub1", String(code.dropLast()), code + "q", "nsec1" + code.dropFirst(5), "https://example.org"] {
            XCTAssertNil(FriendCode.find(in: text), text)
        }
        XCTAssertEqual(code.count, FriendCode.length)
    }

    func testAPostNobodyKnowsCostsOnlyItself() throws {
        let posts = #"""
        {"id": "a", "name": "Robin", "mine": false, "waiting": false, "app": "Swonal", "at": "2030-03-14T12:00:00Z", "kind": "workout", "title": "Push",
         "seconds": 2520, "pounds": 9240, "sets": 20, "reps": 168, "bests": ["Bench Press"], "reactions": [{"emoji": "🔥", "count": 2, "mine": true, "names": ["Casey"]}]},
        {"id": "b", "kind": "dance"}, 7
        """#
        let page: GymFriends = try GymClient.read(Data(#"""
        {"on": true, "nickname": "Otter", "workouts": true, "rides": false, "canRide": true, "code": "\#(Self.code)", "qr": ["1"], "nearby": [], "unseen": 1,
         "friends": [{"code": "\#(Self.code)", "name": "Robin", "lastAt": null}], "checking": false, "problem": "", "posts": [\#(posts)]}
        """#.utf8))
        XCTAssertEqual(page.posts.map(\.title), ["Push"])
        XCTAssertEqual(page.latest?.cheers, ["Casey"])
        let off: GymFriends = try GymClient.read(Data(#"{"on": false, "nickname": "", "canRide": false, "leftovers": true}"#.utf8))
        XCTAssertTrue(!off.on && off.leftovers && !off.canRide && off.posts.isEmpty)
    }

    func testWhatIsAsked() async throws {
        let off = #"{"on": false, "nickname": "", "canRide": true, "leftovers": false}"#
        let script = Script(off, off, off, off, off, "{}"), asking = client(script)
        _ = try await asking.friends("alex")
        _ = try await asking.share("alex", FriendsSettings(workouts: true))
        _ = try await asking.unfollow("alex", code: Self.code)
        _ = try await asking.takeBack("alex", post: nil)
        _ = try await asking.takeBack("alex", post: "ab12")
        try await asking.seenFriends("alex")
        XCTAssertEqual(script.asked.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" }, [
            "GET /v1/profiles/alex/friends", "PUT /v1/profiles/alex/friends", "DELETE /v1/profiles/alex/friends/follow/\(Self.code)",
            "DELETE /v1/profiles/alex/friends/posts", "DELETE /v1/profiles/alex/friends/posts/ab12", "POST /v1/profiles/alex/friends/seen"])
        XCTAssertEqual(script.asked.map { $0.httpBody.map { String(decoding: $0, as: UTF8.self) } }, [nil, #"{"workouts":true}"#, nil, nil, nil, "{}"])
        do { _ = try await asking.unfollow("alex", code: "../me"); XCTFail("a path in a code") } catch {}
    }

    func testTheDemoCanDoEverything() async throws {
        let demo = client(), household = try await demo.household()
        XCTAssertTrue(household.hasFriends)
        var page = try await demo.friends("alex")
        XCTAssertEqual(page.friends.map(\.name), ["Robin", "Casey"])
        XCTAssertEqual(Set(page.posts.map(\.kind)), [.workout, .ride, .plan])
        page = try await demo.react("alex", post: "demo-post-1", emoji: "🔥", on: true)
        XCTAssertEqual(page.posts.first { $0.id == "demo-post-1" }?.reactions[1], .init(emoji: "🔥", count: 2, mine: true, names: ["Casey"]))
        let saved = try await demo.save("alex", post: "demo-post-2")
        let own = try await demo.customWorkouts("alex")
        XCTAssertEqual(own.first?.workoutId, saved.workoutId)
        page = try await demo.share("alex", workout: saved.workoutId)
        XCTAssertEqual(page.posts.first?.title, "Quick Full Body (from Casey)")
        page = try await demo.takeBack("alex", post: nil)
        XCTAssertFalse(page.posts.contains(where: \.mine))
        let sam = try await demo.friends("sam")
        XCTAssertFalse(sam.on)
        let on = try await demo.share("sam", FriendsSettings(on: true, nickname: "Sam", workouts: true, rides: false))
        XCTAssertTrue(on.on && on.workouts && !on.rides)
        XCTAssertEqual(on.nearby.map(\.name), ["Alex"])
        page = try await demo.follow("sam", code: on.nearby[0].code)
        XCTAssertEqual(page.friends.map(\.name), ["Alex"])
        do { _ = try await demo.follow("sam", code: "hello"); XCTFail("no code") } catch let error as GymError {
            XCTAssertEqual(error, .server(status: 400, message: "This is not a friend code. It begins with npub1"))
        }
        page = try await demo.unfollow("alex", code: try await demo.friends("alex").friends[0].code)
        XCTAssertEqual(page.friends.map(\.name), ["Casey"])
    }
}
