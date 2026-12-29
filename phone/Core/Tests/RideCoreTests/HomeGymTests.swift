import XCTest
@testable import RideCore

/// The HOMEGYM client: decoding of every companion shape (synthetic fixtures in the companion's real shapes; no
/// household data in the repo), the requests it builds, and how it reports errors.
final class HomeGymTests: HomeTestCase {
    private let stub = StubTransport()
    private var client: HomeGymClient!

    override func setUp() {
        super.setUp()
        stub.reset()
        client = HomeGymClient(baseURL: URL(string: "https://gym.example.ts.net")!, session: stub)
    }

    // MARK: Decoding

    func testUnavailableOptionalChartsDoNotBlockTheRestOfTheProfile() async throws {
        stub.reply(#"""
          {"dashboard":{"weeks":[1],"trend":{},"bests":[],"days":[{"date":"2026-12-20","volume":120,"workouts":1}]},
           "streak":{"currentWeeks":2},"totals":{"workouts":8}}
          """#)
        let result = try await client.summary(profile: "alpha")
        XCTAssertNil(result.dashboard.weeks)
        XCTAssertNil(result.dashboard.trend)
        XCTAssertNil(result.dashboard.bests)
        XCTAssertEqual(result.dashboard.days?.first?.volume, 120)
        XCTAssertEqual(result.streak.currentWeeks, 2)
        XCTAssertEqual(result.totals.workouts, 8)
    }

    func testDateOnlyMovementRecordsStayOnTheirOwnCalendarDay() async throws {
        let body = #"""
            {"items":[{"movementId":"m1","name":"Press","muscleGroups":[],"onMachine":true,"totalSets":5,
                       "lastPerformed":"2026-01-20","best1RMDate":"2026-01-10T12:00:00Z"}]}
            """#
        stub.reply(body)
        let stats = try await client.movementStats(profile: "alpha")
        let latest = try XCTUnwrap(stats.first?.lastPerformed)
        let calendar = Calendar(identifier: .gregorian)
        XCTAssertTrue(calendar.date(latest, matchesComponents: DateComponents(year: 2026, month: 1, day: 20)))
        XCTAssertEqual(stats.first?.best1RMDate, HomeGymDecoding.parseDate("2026-01-10T12:00:00Z"))
        stub.reply(body.replacingOccurrences(of: "2026-01-20", with: "2026-02-30"))
        do {
            _ = try await client.movementStats(profile: "alpha")
            XCTFail("A nonexistent date must not roll into March.")
        } catch let error as HomeGymError {
            guard case .decoding = error else { return XCTFail("Unexpected failure") }
        }
    }

    func testPhoneWorkoutsLeadWithoutReorderingOtherWorkouts() async throws {
        stub.reply(#"""
          {"items":[{"workoutId":"d","title":"D","completed":false,"madeHere":false},
                    {"workoutId":"c","title":"C","completed":false,"madeHere":true},
                    {"workoutId":"a","title":"A","completed":true,"madeHere":false},
                    {"workoutId":"b","title":"B","completed":false,"madeHere":true}]}
          """#)
        let items = try await client.customWorkouts(profile: "training")
        XCTAssertEqual(items.map(\.id), ["c", "b", "d", "a"])
    }

    func testMeAndProfiles() async throws {
        stub.reply(##"{"user":{"name":"Alex","profile":"alex"},"profiles":[{"key":"alex","name":"Alex","nativeUserId":"00000000-aaaa-0000-0000-000000000001","color":"#FFC83D","canWrite":true},{"key":"sam","name":"Sam","nativeUserId":"00000000-aaaa-0000-0000-000000000002","color":null,"canWrite":false}],"version":1}"##)
        let me = try await client.me()
        XCTAssertEqual(me.user.profile, "alex")
        XCTAssertEqual(me.profiles.map(\.key), ["alex", "sam"])
        XCTAssertEqual(me.profiles[0].color, "#FFC83D")
        XCTAssertNil(me.profiles[1].color)
        XCTAssertFalse(me.profiles[1].canWrite)
        XCTAssertEqual(stub.last?.url?.path, "/v1/me")
    }

    func testSummary() async throws {
        stub.reply(#"""
        {"dashboard":{"weeks":[{"start":"2026-11-09","volume":62000,"workouts":12,"minutes":485}],
          "days":[{"date":"2026-11-21","volume":0,"workouts":0,"future":false}],
          "trend":[{"start":"2026-11-09","volume":62000,"workouts":12,"power":48}],
          "lifts":[{"movementId":"m1","name":"Bench Press","current":116,"best":136,"sessions":46,"series":[95,97.5,113]}],
          "bests":{"days":60,"count":1,"items":[{"movementId":"m1","name":"Bench Press","before":148,"after":170,"gain":22,"date":"2026-11-10"}]},
          "mix":[{"label":"Upper body","workouts":59,"volume":700000}],
          "recent":[{"name":"Leg Day","date":"2026-11-17","minutes":6,"volume":1300,"reps":26,"area":"Lower body"}],
          "summary":{"thisWeekVolume":1300,"lastWeekVolume":60000,"bestWeekVolume":110000,"avgWorkoutsPerWeek":8.0,"activeDays30":24,"totalWorkouts":640,"totalVolume":6400000,"avgWeekVolume12":80000}},
         "streak":{"currentWeeks":12,"maxWeeks":20},
         "totals":{"volumeLb":6400000,"workouts":640,"durationSec":2400000,"avgWorkoutsPerWeek":8.0,"movements":200}}
        """#)
        let summary = try await client.summary(profile: "alex")
        XCTAssertEqual(summary.streak.currentWeeks, 12)
        XCTAssertEqual(summary.totals.workouts, 640)
        XCTAssertEqual(summary.dashboard.lifts?.first?.series, [95, 97.5, 113])
        XCTAssertEqual(summary.dashboard.bests?.items.first?.gain, 22)
        XCTAssertEqual(summary.dashboard.summary?.activeDays30, 24)
        XCTAssertEqual(stub.last?.url?.path, "/v1/profiles/alex/summary")
    }

    func testSummaryToleratesAnEmptyProfile() async throws {
        stub.reply(#"{"dashboard":{"weeks":[],"days":null,"lifts":[],"bests":null},"streak":{"currentWeeks":null,"maxWeeks":null},"totals":{"volumeLb":0,"workouts":0}}"#)
        let summary = try await client.summary(profile: "sam")
        XCTAssertEqual(summary.dashboard.weeks, [])
        XCTAssertNil(summary.dashboard.bests)
        XCTAssertNil(summary.streak.currentWeeks)
    }

    func testActivityPageBothRowShapesAndPaging() async throws {
        stub.reply(#"""
        {"total":640,"offset":30,"limit":2,"items":[
          {"id":"a1","workoutId":"w1","title":"Leg Day","start":"2026-11-17T13:30:20.133+00:00","end":"2026-11-17T13:36:14.500+00:00","durationSec":350,"volumeLb":1300,"reps":26,"workJ":3000,"workoutType":"Custom","targetArea":"LOWER BODY","hasSets":true},
          {"id":"a2","workoutId":null,"title":"Workout","start":"2025-06-12T17:00:40.46588Z","end":null,"durationSec":null,"volumeLb":null,"reps":null,"workJ":null,"workoutType":null,"targetArea":null,"hasSets":false}]}
        """#)
        let page = try await client.activities(profile: "alex", limit: 2, offset: 30)
        XCTAssertEqual(page.total, 640)
        XCTAssertEqual(page.items.count, 2)
        XCTAssertEqual(page.items[0].start, HomeGymDecoding.parseDate("2026-11-17T13:30:20.133Z"))
        XCTAssertFalse(page.items[1].hasSets)
        XCTAssertNil(page.items[1].volumeLb)
        let query = URLComponents(url: stub.last!.url!, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value) }), ["limit": "2", "offset": "30"])
    }

    /// Two motors pull on a bar: the server sends the load on one of them and, beside it, what the dial says.
    func testABarShowsWhatTheDialSays() throws {
        let set = #"{"round":1,"rounds":4,"reps":10,"weightLb":69,"warmUp":false,"dropSet":false,"burnout":false,"spotter":false,"eccentric":false,"chains":false"#
        let bar = try HomeGymDecoding.decoder.decode(GymSet.self, from: Data((set + #","units":{"perMotorLb":69,"displayedLb":138}}"#).utf8))
        let older = try HomeGymDecoding.decoder.decode(GymSet.self, from: Data((set + "}").utf8))
        XCTAssertEqual([bar.dialLb, older.dialLb], [138, 69])
        let session = #"{"date":"2030-02-11T10:00:00.000Z","topWeightLb":69,"reps":10,"volumeLb":1380,"sets":[]"#
        let whole = try HomeGymDecoding.decoder.decode(GymMovementSession.self, from: Data((session + #","units":{"topDisplayedLb":138}}"#).utf8))
        let before = try HomeGymDecoding.decoder.decode(GymMovementSession.self, from: Data((session + "}").utf8))
        XCTAssertEqual([whole.topDialLb, before.topDialLb], [138, 69])
    }

    func testActivityDetailSetsAndModes() async throws {
        stub.reply(#"""
        {"id":"a1","workoutId":"w1","title":"Leg Day","start":"2026-11-17T13:30:20Z","end":null,"durationSec":350,"volumeLb":1300,"reps":26,"workJ":3000,
         "workoutType":"Custom","targetArea":"LOWER BODY","hasSets":true,"calories":23.1,"heartRate":null,
         "movements":[{"movementId":"m1","name":"Goblet Squat","block":1,"volumeLb":900,"reps":18,"avgWeightLb":50.125,"topWeightLb":70,"offMachine":false,
           "sets":[{"round":1,"rounds":3,"reps":9,"repGoal":9,"weightLb":27,"volumeLb":243,"durationSec":21,"oneRepMaxLb":null,"warmUp":true,"dropSet":false,"burnout":false,"spotter":true,"eccentric":false,"chains":true,"start":"2026-11-17T13:30:30.500+00:00"},
                   {"round":2,"rounds":3,"reps":9,"repGoal":9,"weightLb":70.5,"volumeLb":650,"durationSec":20,"oneRepMaxLb":95,"warmUp":false,"dropSet":true,"burnout":true,"spotter":true,"eccentric":true,"chains":false,"start":null}]}]}
        """#)
        let detail = try await client.activity(profile: "alex", id: "a1")
        XCTAssertEqual(detail.movements.count, 1)
        XCTAssertEqual(detail.movements[0].sets[1].weightLb, 70.5)
        XCTAssertEqual(detail.movements[0].sets[0].modes, ["Warm-up", "Chains", "Spotter"])
        XCTAssertEqual(detail.movements[0].sets[1].modes, ["Eccentric", "Burnout", "Spotter", "Drop set"])
        XCTAssertNil(detail.heartRate)
        XCTAssertEqual(stub.last?.url?.path, "/v1/profiles/alex/activities/a1")
    }

    func testMovementStatsAndDetail() async throws {
        stub.reply(#"{"items":[{"movementId":"m1","name":"Goblet Squat","muscleGroups":["Glutes","Quads"],"bodyRegion":"LOWER BODY","onMachine":true,"imageAssetId":"img1","totalSets":250,"lastPerformed":"2026-11-17T13:36:01.500Z","best1RMLb":120,"best1RMDate":"2026-06-12T17:31:19.000Z","latest1RMLb":85,"bestBlockVolumeLb":4000,"bestPowerW":8000.25},{"movementId":"m2","name":"Movement","muscleGroups":[],"bodyRegion":null,"onMachine":true,"imageAssetId":null,"totalSets":3,"lastPerformed":null,"best1RMLb":null,"best1RMDate":null,"latest1RMLb":null,"bestBlockVolumeLb":null,"bestPowerW":null}]}"#)
        let stats = try await client.movementStats(profile: "alex")
        XCTAssertEqual(stats.map(\.totalSets), [250, 3])
        XCTAssertEqual(stats[0].best1RMLb, 120)
        XCTAssertNil(stats[1].lastPerformed)

        stub.reply(#"{"stat":{"movementId":"m1","name":"Goblet Squat","muscleGroups":[],"bodyRegion":null,"onMachine":true,"imageAssetId":null,"totalSets":250,"lastPerformed":null,"best1RMLb":120,"best1RMDate":null,"latest1RMLb":85,"bestBlockVolumeLb":null,"bestPowerW":null},"movement":{"id":"m1","name":"Goblet Squat","shortName":"Goblet Squat","muscleGroups":["Glutes"],"bodyRegion":"LOWER BODY","family":"SQUAT","onMachine":true,"countReps":true,"twoSided":false,"imageAssetId":"img1","accessory":"Handles"},"sessions":[{"date":"2026-11-17T13:30:30.500+00:00","topWeightLb":70,"reps":18,"volumeLb":900,"sets":[]}]}"#)
        let detail = try await client.movement(profile: "alex", id: "m1", sessions: 500)
        XCTAssertEqual(detail.movement?.accessory, "Handles")
        XCTAssertEqual(detail.sessions.first?.topWeightLb, 70)
        XCTAssertEqual(stub.last?.url?.query, "limit=100")   // clamped to the companion's maximum
    }

    func testCatalogAndCustomWorkouts() async throws {
        stub.reply(#"{"items":[{"id":"m1","name":"Goblet Squat","shortName":null,"muscleGroups":["Glutes"],"bodyRegion":"LOWER BODY","family":"SQUAT","onMachine":true,"countReps":true,"twoSided":false,"imageAssetId":"img1","accessory":null}]}"#)
        let catalog = try await client.movements()
        XCTAssertEqual(catalog.first?.name, "Goblet Squat")

        stub.reply(#"{"items":[{"workoutId":"w1","title":"Leg Day","durationSec":2330,"targetArea":"LOWER BODY","completed":true,"lastCompletedAt":"2026-10-18T18:57:08.844Z","assetId":null,"madeHere":false}]}"#)
        let customs = try await client.customWorkouts(profile: "sam")
        XCTAssertEqual(customs.first?.durationSec, 2330)
        XCTAssertNotNil(customs.first?.lastCompletedAt)

        stub.reply(#"{"workoutId":"w1","title":"Leg Day","description":"","durationSec":2330,"targetArea":"LOWER BODY","madeHere":true,"blocks":[{"number":1,"rounds":3,"items":[{"movementId":"m1","name":"Goblet Squat","reps":9,"seconds":null,"restSec":30,"warmUp":true,"eccentric":false,"chains":true,"burnout":false,"spotter":false,"dropSet":false}]}]}"#)
        let detail = try await client.customWorkout(profile: "alex", id: "w1")
        XCTAssertEqual(detail.blocks.first?.items.first?.restSec, 30)
        XCTAssertTrue(detail.madeHere)
    }

    // MARK: Writes

    func testCreateSendsTheBuilderRequest() async throws {
        stub.reply(#"{"workoutId":"w9","title":"Push Day","durationSec":1500,"sets":11}"#, status: 201)
        var item = GymWorkoutDraft.Item(movementId: "m1", reps: 10)
        item.eccentric = true
        let timed = GymWorkoutDraft.Item(movementId: "m2", reps: nil, seconds: 45)
        let draft = GymWorkoutDraft(title: "Push Day", blocks: [GymWorkoutDraft.Block(rounds: 3, restSec: 30, items: [item, timed])])
        let created = try await client.create(profile: "alex", draft: draft)
        XCTAssertEqual(created.workoutId, "w9")
        let request = try XCTUnwrap(stub.last)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/v1/profiles/alex/custom-workouts")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: stub.lastBody ?? Data()) as? [String: Any])
        XCTAssertEqual(body["title"] as? String, "Push Day")
        XCTAssertNil(body["description"], "nil fields are left out, not sent as null")
        let block = try XCTUnwrap((body["blocks"] as? [[String: Any]])?.first)
        XCTAssertEqual(block["rounds"] as? Int, 3)
        XCTAssertNil(block["id"], "local identities never leave the phone")
        let items = try XCTUnwrap(block["items"] as? [[String: Any]])
        XCTAssertEqual(items[0]["reps"] as? Int, 10)
        XCTAssertEqual(items[0]["eccentric"] as? Bool, true)
        XCTAssertNil(items[0]["seconds"])
        XCTAssertEqual(items[1]["seconds"] as? Int, 45)
        XCTAssertNil(items[1]["reps"])
    }

    func testDeleteAcceptsAnEmptyReply() async throws {
        stub.reply("", status: 204)
        try await client.delete(profile: "alex", workoutId: "w9")
        XCTAssertEqual(stub.last?.httpMethod, "DELETE")
        XCTAssertEqual(stub.last?.url?.path, "/v1/profiles/alex/custom-workouts/w9")
    }

    func testDraftChecks() {
        var draft = GymWorkoutDraft()
        XCTAssertEqual(draft.problem, "Name the workout")
        draft.title = "Pull"
        XCTAssertEqual(draft.problem, "Add a movement to block 1")
        draft.blocks[0].items = [GymWorkoutDraft.Item(movementId: "m1"), GymWorkoutDraft.Item(movementId: "m2")]
        XCTAssertNil(draft.problem)
        XCTAssertEqual(draft.setCount, 11)   // 3 rounds × (2 movements + 2 rests), no rest after the last
    }

    // MARK: Errors and plumbing

    func testServerErrorsCarryTheCompanionsMessage() async {
        stub.reply(#"{"error": "Live workout data is not available yet"}"#, status: 501)
        do {
            _ = try await client.summary(profile: "alex")
            XCTFail("expected an error")
        } catch let error as HomeGymError {
            XCTAssertEqual(error, .server(status: 501, message: "Live workout data is not available yet"))
            XCTAssertEqual(error.errorDescription, "Live workout data is not available yet")
        } catch { XCTFail("\(error)") }
    }

    func testNonJSONErrorFallsBackToTheStatus() async {
        stub.reply("<html>bad gateway</html>", status: 502)
        do { _ = try await client.me(); XCTFail("expected an error") } catch let error as HomeGymError {
            XCTAssertEqual(error, .server(status: 502, message: "HTTP 502"))
        } catch { XCTFail("\(error)") }
    }

    func testDecodingErrorNamesTheField() async {
        stub.reply(#"{"total":1,"offset":0,"limit":1,"items":[{"id":"a1","hasSets":true}]}"#)
        do { _ = try await client.activities(profile: "alex"); XCTFail("expected an error") } catch let error as HomeGymError {
            guard case .decoding(let detail) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(detail.contains("title"), detail)
        } catch { XCTFail("\(error)") }
    }

    func testUnreachable() async {
        stub.fail = URLError(.cannotConnectToHost)
        do { _ = try await client.health(); XCTFail("expected an error") } catch let error as HomeGymError {
            guard case .unreachable = error else { return XCTFail("\(error)") }
        } catch { XCTFail("\(error)") }
    }

    func testIdentifiersCannotEscapeThePath() async {
        for bad in ["../v1/me", "alex/../../x", "a b", "", "alex?x=1", "dréw"] {
            do { _ = try await client.summary(profile: bad); XCTFail(bad) } catch let error as HomeGymError {
                XCTAssertEqual(error, .invalidIdentifier, bad)
            } catch { XCTFail("\(error)") }
        }
        XCTAssertNil(stub.last, "nothing was sent")
        XCTAssertNil(client.assetURL("../x"))
    }

    func testBaseURLWithAPathAndAssetURL() throws {
        let nested = HomeGymClient(baseURL: URL(string: "http://127.0.0.1:8745/gym/")!)
        XCTAssertEqual(try nested.request("/v1/me").url?.absoluteString, "http://127.0.0.1:8745/gym/v1/me")
        XCTAssertEqual(client.assetURL("img1", size: 80)?.absoluteString, "https://gym.example.ts.net/v1/assets/img1?w=160&h=160")
    }

    func testDates() {
        let reference = HomeGymDecoding.parseDate("2026-11-17T13:30:20Z")!
        XCTAssertEqual(HomeGymDecoding.parseDate("2026-11-17T13:30:20+00:00"), reference)
        XCTAssertEqual(HomeGymDecoding.parseDate("2026-11-17T13:30:20.5Z")!.timeIntervalSince(reference), 0.5, accuracy: 0.0001)
        XCTAssertEqual(HomeGymDecoding.parseDate("2026-11-17T13:30:20.46588Z")!.timeIntervalSince(reference), 0.46588, accuracy: 0.0001)
        XCTAssertEqual(HomeGymDecoding.parseDate("2026-11-17T15:30:20.133+02:00")!.timeIntervalSince(reference), 0.133, accuracy: 0.0001)
        XCTAssertEqual(HomeGymDecoding.parseDate("2026-11-17T13:30:20"), reference)
        let precise = reference.addingTimeInterval(0.123456)
        XCTAssertEqual(HomeGymDecoding.parseDate("2026-11-17T13:30:20.123456"), precise)
        XCTAssertEqual(HomeGymDecoding.parseDate("2026-11-17T08:00:20.123456-05:30"), precise)
        XCTAssertNil(HomeGymDecoding.parseDate("2026-11-17"))
        XCTAssertNil(HomeGymDecoding.parseDate("yesterday"))
    }
}
