import XCTest
@testable import RideCore

/// The made-up home answers like a server, through the client the app uses.
final class DemoGymTests: HomeTestCase {
    private let now = HomeGymDecoding.parseDate("2026-08-13T18:20:00Z")!
    private func home(race: String? = nil) -> (gym: DemoGym, client: HomeGymClient) {
        let gym = DemoGym(now: now, zone: TimeZone(identifier: "Europe/Berlin")!, race: race.map { Data($0.utf8) })
        return (gym, HomeGymClient(baseURL: DemoGym.address.url, session: gym))
    }

    func testAlexAndSamComeWithoutTheThingsAServerWouldAdd() async throws {
        let client = home().client, me = try await client.me(), directory = try client.directory(for: me)
        XCTAssertEqual(directory.riders.map(\.name), ["Alex", "Sam"])
        XCTAssertNil(directory.suggestedID, "neither of them is you")
        XCTAssertTrue(directory.riders.allSatisfy(\.isDemo))
        XCTAssertFalse(Rider.alex.isDemo)
        XCTAssertTrue(directory.isDemo)
        XCTAssertFalse(directory.isOwn || directory.ridesFromCloud || directory.hasServerCoach)
        XCTAssertTrue(directory.hasRideFeed)
        XCTAssertEqual(directory.timeZone, "Europe/Berlin")
        XCTAssertNil(directory.coachName)
        XCTAssertFalse(me.gym == true || me.friends == true || me.people != nil || me.owner == true)
        XCTAssertTrue(directory.riders.allSatisfy { $0.bikeSlot == nil && $0.tonalSlot == nil }, "no Bluetooth machine is his")
    }

    func testEveryPageOfTheAppHasSomethingToShow() async throws {
        let client = home().client, catalog = try await client.movements()
        XCTAssertEqual(Set(catalog.map(\.id)).count, catalog.count)
        for key in ["alex", "sam"] {
            let summary = try await client.summary(profile: key)
            XCTAssertEqual(summary.dashboard.weeks?.count, 12)
            XCTAssertGreaterThan(summary.streak.currentWeeks ?? 0, 3)
            XCTAssertFalse(summary.dashboard.lifts?.isEmpty ?? true)
            XCTAssertFalse(summary.dashboard.bests?.items.isEmpty ?? true)

            var seen: [GymActivity] = []
            while true {
                let page = try await client.activities(profile: key, limit: 25, offset: seen.count)
                seen += page.items
                if page.items.isEmpty || seen.count >= page.total ?? 0 { break }
            }
            XCTAssertGreaterThan(seen.count, 50)
            XCTAssertEqual(Set(seen.map(\.id)).count, seen.count)
            XCTAssertTrue(seen.allSatisfy { ($0.end ?? .distantFuture) <= now }, "nothing from the future")
            let detail = try await client.activity(profile: key, id: XCTUnwrap(seen.first).id)
            XCTAssertFalse(detail.movements.isEmpty)
            XCTAssertNotNil(detail.pulse?.avg)

            let stats = try await client.movementStats(profile: key)
            for stat in stats {
                XCTAssertNotNil(catalog.first { $0.id == stat.movementId })
                let movement = try await client.movement(profile: key, id: stat.movementId)
                XCTAssertFalse(movement.sessions.isEmpty)
            }
            let plan = try await client.dailyLift(profile: key)
            XCTAssertEqual(plan.items.first?.date, "2026-08-13")
        }
    }

    func testAWorkoutCanBeBuiltAndTakenAway() async throws {
        let client = home().client, before = try await client.customWorkouts(profile: "alex")
        let movement = try await client.movements()[0]
        var draft = GymWorkoutDraft(title: "Mine")
        draft.blocks[0].items = [.init(movementId: movement.id, reps: 8)]
        let made = try await client.create(profile: "alex", draft: draft)
        let after = try await client.customWorkouts(profile: "alex"), sams = try await client.customWorkouts(profile: "sam")
        XCTAssertEqual(after.first?.workoutId, made.workoutId)
        XCTAssertEqual(sams.count, before.count, "Sam doesn't see it")
        let detail = try await client.customWorkout(profile: "alex", id: made.workoutId)
        XCTAssertEqual(detail.blocks.first?.items.first?.name, movement.name)
        try await client.delete(profile: "alex", workoutId: made.workoutId)
        let last = try await client.customWorkouts(profile: "alex")
        XCTAssertEqual(last.map(\.workoutId), before.map(\.workoutId))
    }

    func testRidesHaveAChartAndNoRace() async throws {
        let client = home().client, directory = try client.directory(for: await client.me())
        let feed = try await client.rideFeed(for: directory)
        XCTAssertGreaterThan(feed.rides.count, 60)
        XCTAssertEqual(Set(feed.rides.map(\.rider.name)), ["Alex", "Sam"])
        XCTAssertFalse(feed.settings.race.isOn)
        XCTAssertTrue(feed.rides.allSatisfy { ($0.completedAt ?? .distantFuture) <= now && $0.trace == true })
        let ride = try XCTUnwrap(feed.rides.first)
        let bytes = try await client.trace(ride: ride.id)
        let trace = try TraceCodec.decode(XCTUnwrap(bytes))
        XCTAssertEqual(trace.durationMs, ride.durationMs)
        let none = try await client.trace(ride: "someone-elses")
        XCTAssertNil(none)
    }

    func testARaceCanBeGivenForPictures() async throws {
        let client = home(race: #"{"counts":"distance","challenges":true,"riders":["alex","sam"],"months":[{"from":"2026-03","counts":"distance","challenges":true,"dollars":0,"percent":{}}]}"#).client
        let feed = try await client.rideFeed(for: client.directory(for: await client.me()))
        XCTAssertTrue(feed.settings.race.isOn)
        XCTAssertEqual(feed.settings.racers(on: now).count, 2)
    }

    func testWhatTheDemoHasNotIsMissingNotBroken() async throws {
        let client = home().client
        for attempt in [{ _ = try await client.friends(profile: "alex") }, { _ = try await client.preferences(profile: "alex") }, { _ = try await client.summary(profile: "kim") }] as [() async throws -> Void] {
            do { try await attempt(); XCTFail("answered") } catch { XCTAssertEqual((error as? HomeGymError)?.status, 404) }
        }
    }
}

/// What the app shows while its gym can't be reached.
final class SavedAnswersTests: HomeTestCase {
    private let stub = StubTransport()
    private let place = FileManager.default.temporaryDirectory.appending(path: "answers-" + UUID().uuidString)
    override func tearDown() { try? FileManager.default.removeItem(at: place); super.tearDown() }

    private func home(_ address: String = "https://gym.example.org", access: UUID? = nil) throws -> (saved: SavedAnswers, client: HomeGymClient) {
        let address = try CompanionAddress(address), saved = SavedAnswers(for: address, accessID: access, in: place, over: stub)
        return (saved, HomeGymClient(baseURL: address.url, session: saved))
    }

    func testTheLastGoodAnswerComesBackWithoutANetwork() async throws {
        let (saved, client) = try home(), offline = client.through(saved.offline)
        stub.reply(#"{"items":[{"id":"a","title":"Legs","hasSets":true}],"total":1,"offset":0,"limit":30}"#)
        let page = try await client.activities(profile: "alex", limit: 30)
        stub.fail = URLError(.notConnectedToInternet)
        do { _ = try await client.activities(profile: "alex", limit: 30); XCTFail("a failure stays a failure") } catch {}
        let kept = try await offline.activities(profile: "alex", limit: 30)
        XCTAssertEqual(kept, page)
        // Another page, another person: never asked for, so not there.
        for (key, offset) in [("alex", 30), ("sam", 0)] {
            do { _ = try await offline.activities(profile: key, limit: 30, offset: offset); XCTFail("made up") }
            catch { XCTAssertEqual((error as? HomeGymError)?.isConnectivity, true) }
        }
    }

    func testAWrongAnswerNeverReplacesAGoodOne() async throws {
        let (saved, client) = try home()
        stub.reply(#"{"items":[]}"#)
        _ = try await client.movements()
        stub.reply(#"{"error":"no"}"#, status: 503)
        _ = try? await client.movements()
        let kept = try await client.through(saved.offline).movements()
        XCTAssertEqual(kept.count, 0)
    }

    func testPeopleRidesAndWritesAreNotKept() async throws {
        let (saved, client) = try home(), offline = client.through(saved.offline)
        stub.reply(#"{"version":1,"user":{"profile":"alex"},"profiles":[{"key":"alex","name":"Alex"}]}"#)
        _ = try await client.me()
        stub.reply(#"{"workoutId":"w","title":"Mine","durationSec":60,"sets":3}"#, status: 201)
        _ = try await client.create(profile: "alex", draft: GymWorkoutDraft(title: "Mine"))
        for attempt in [{ _ = try await offline.me() }, { _ = try await offline.customWorkouts(profile: "alex") }] as [() async throws -> Void] {
            do { try await attempt(); XCTFail("kept") } catch {}
        }
    }

    func testEveryLoginHasItsOwnAndForgettingIsForGood() async throws {
        let key = UUID(), (open, client) = try home(), (keyed, other) = try home(access: key)
        stub.reply(#"{"items":[]}"#)
        _ = try await client.movements()
        do { _ = try await other.through(keyed.offline).movements(); XCTFail("another login's") } catch {}
        open.forget()
        _ = try await client.movements()
        do { _ = try await client.through(open.offline).movements(); XCTFail("forgotten") } catch {}
        // The next connection to the same server starts fresh.
        let (again, next) = try home()
        _ = try await next.movements()
        let kept = try await next.through(again.offline).movements()
        XCTAssertEqual(kept.count, 0)
    }
}

final class TypedAddressTests: XCTestCase {
    func testAnAddressIsTakenAsPeopleTypeIt() throws {
        for (typed, meant) in [("gym.example.org", "https://gym.example.org"), (" https://gym.example.org/ \n", "https://gym.example.org"),
                               ("192.0.2.20:8750", "https://192.0.2.20:8750"), ("localhost:8812", "http://localhost:8812"),
                               ("127.0.0.1:8812", "http://127.0.0.1:8812"), ("localhost.example.org", "https://localhost.example.org")] {
            XCTAssertEqual(try CompanionAddress(typed: typed).url.absoluteString, meant)
            XCTAssertEqual(try CompanionAddress(typed: typed), try CompanionAddress(meant))
        }
        for wrong in ["", "  ", "my gym", "http://gym.example.org", "https://", "ftp://gym.example.org", "alex@gym.example.org"] {
            XCTAssertThrowsError(try CompanionAddress(typed: wrong), wrong)
        }
    }

    func testAWatchWithoutAnIPhoneTakesOneOfTwoPlaces() throws {
        let places = HouseholdDirectory.places
        XCTAssertEqual(places.riders.map(\.bikeSlot), [0, 1])
        XCTAssertEqual(places.riders.map(\.tonalSlot), [0, 1])
        XCTAssertFalse(places.isOwn || places.isDemo || places.hasRideFeed || places.ridesFromCloud)
        let copy = try JSONDecoder().decode(HouseholdDirectory.self, from: JSONEncoder().encode(places))
        XCTAssertEqual(copy, places)
        XCTAssertEqual(copy.rider(id: "place.2")?.partner.id, "place.1")
    }
}
