import XCTest
@testable import GymCore

/// Answers the requests of one test from a list, and remembers what was asked. Nothing here reaches a network.
final class Script: GymTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [(String, Int)]
    private var failure: Error?
    private(set) var asked: [URLRequest] = []

    init(_ answers: String..., status: Int = 200) { self.answers = answers.map { ($0, status) } }
    init(failing error: Error) { answers = []; failure = error }

    func answer(to request: URLRequest) async throws -> (data: Data, status: Int) {
        try lock.withLock {
            asked.append(request)
            if let failure { throw failure }
            guard !answers.isEmpty else { return (Data(), 404) }
            let next = answers.removeFirst()
            return (Data(next.0.utf8), next.1)
        }
    }
}

final class ClientTests: XCTestCase {
    private let key = "hgc_" + String(repeating: "aB3-_", count: 8) + "xyz"
    private func client(_ transport: Script, at address: String = "gym.example.org/ours") throws -> GymClient {
        try GymClient(address: ServerAddress(address), key: PhoneKey(key), transport: transport)
    }
    private func error(_ work: () async throws -> some Any) async -> GymError? {
        do { _ = try await work(); return nil } catch { return error as? GymError }
    }

    // MARK: Address and key

    func testAddressesAsPeopleTypeThem() throws {
        XCTAssertEqual(try ServerAddress(" gym.example.org ").url.absoluteString, "https://gym.example.org")
        XCTAssertEqual(try ServerAddress("https://Gym.Example.org:8443/ours/").url.absoluteString, "https://gym.example.org:8443/ours")
        XCTAssertEqual(try ServerAddress("gym.example.org:8443").text, "gym.example.org:8443")
        XCTAssertEqual(try ServerAddress("127.0.0.1:8825").url.absoluteString, "http://127.0.0.1:8825")
        XCTAssertEqual(try ServerAddress("http://localhost:8825").text, "http://localhost:8825")
    }

    func testAddressesThatCannotBeRight() {
        for text in ["", "   ", "my gym", "https://", "https://me:secret@localhost", "gym.example.org?x=1", "gym.example.org/#top"] {
            XCTAssertThrowsError(try ServerAddress(text), text) { XCTAssertEqual($0 as? GymError, .badAddress, text) }
        }
        for text in ["http://gym.example.org", "ftp://gym.example.org"] {
            XCTAssertThrowsError(try ServerAddress(text), text) { XCTAssertEqual($0 as? GymError, .notSecure, text) }
        }
    }

    func testKeys() throws {
        XCTAssertEqual(key.count, 47)
        XCTAssertEqual(try PhoneKey(" \(key)\n").text, key)
        for text in ["", String(key.dropLast()), key + "a", "xyz_" + key.dropFirst(4), String(key.dropLast()) + "é"] {
            XCTAssertThrowsError(try PhoneKey(text), text) { XCTAssertEqual($0 as? GymError, .badKey) }
        }
    }

    func testEverySavedFolderBelongsToOneAddress() throws {
        XCTAssertNotEqual(try ServerAddress("gym.example.org").folderName, try ServerAddress("gym.example.org/ours").folderName)
        XCTAssertEqual(try ServerAddress("gym.example.org").folderName.count, 24)
    }

    // MARK: The household

    private let me = ##"""
        {"user": {"name": "Alex phone", "profile": "alex", "via": "token"}, "version": 1, "apiVersion": 2, "rideFeed": true,
         "profiles": [{"key": "sam", "name": "Sam", "color": null, "canWrite": false},
                      {"key": "alex", "name": "Alex", "color": "#22634D", "canWrite": true, "bikeSlot": 0}]}
        """##

    func testHousehold() async throws {
        let script = Script(me, #"{"calendar": {"date": "2031-02-03", "timeZone": "Asia/Tokyo"}, "profiles": []}"#)
        let household = try await client(script).household()
        XCTAssertEqual(household.people.map(\.name), ["Sam", "Alex"])
        XCTAssertEqual(household.owner.key, "alex")
        XCTAssertTrue(household.owner.canWrite)
        XCTAssertEqual(household.calendar.zone.identifier, "Asia/Tokyo")
        XCTAssertGreaterThan(household.owner.color & 0xFF, 0x4D, "a dark color gets lighter")
        XCTAssertEqual(script.asked.map { $0.url?.path }, ["/ours/v1/me", "/ours/v1/status"])
        XCTAssertEqual(script.asked[0].value(forHTTPHeaderField: "Authorization"), "Bearer " + key)
    }

    func testPeopleWithTheSameNameCanBeToldApart() throws {
        let twice = GymMe(user: .init(name: nil, profile: "a", via: "token"),
                          profiles: [.init(key: "a", name: "Alex"), .init(key: "b", name: "Alex")], version: 1)
        XCTAssertEqual(try Household(twice, zone: nil).people.map(\.name), ["Alex (a)", "Alex (b)"])
    }

    func testAKeyIsOnlyKeptWhenTheServerLookedAtIt() async throws {
        let open = me.replacingOccurrences(of: #""token""#, with: #""tailscale-serve""#)
        let found = await error { try await client(Script(open)).household() }
        XCTAssertEqual(found, .notAGymServer)
    }

    // MARK: Errors in words

    func testAnswersThatAreNotAGym() async throws {
        for script in [Script("<html>Router</html>"), Script("{}"), Script("not here", status: 404), Script("moved", status: 302)] {
            let found = await error { try await client(script).household() }
            XCTAssertEqual(found, .notAGymServer)
        }
    }

    func testRefusals() async throws {
        let cases: [(Int, GymError)] = [(401, .wrongKey), (403, .notAllowed), (421, .otherName), (502, .notReady), (503, .notReady)]
        for (status, expected) in cases {
            let found = await error { try await client(Script(#"{"error": "Unknown or revoked token"}"#, status: status)).household() }
            XCTAssertEqual(found, expected)
        }
        let builder = await error { try await client(Script(#"{"error": "Block 1 needs a movement"}"#, status: 400)).create("alex", WorkoutDraft()) }
        XCTAssertEqual(builder?.localizedDescription, "Block 1 needs a movement")
    }

    func testNoConnection() async throws {
        let cases: [(URLError.Code, GymError)] = [(.notConnectedToInternet, .offline), (.cannotFindHost, .unknownName), (.cannotConnectToHost, .refused),
                                                  (.timedOut, .timedOut), (.serverCertificateUntrusted, .untrusted)]
        for (code, expected) in cases {
            let found = await error { try await client(Script(failing: URLError(code))).household() }
            XCTAssertEqual(found, expected)
            XCTAssertNotNil(expected.errorDescription)
        }
        XCTAssertTrue(GymError.refused.passes)
        XCTAssertFalse(GymError.wrongKey.passes)
    }

    func testNamesFromTheServerCannotLeaveTheirPlaceInAnAddress() async throws {
        let script = Script("{}")
        for name in ["", "../v1/me", "a/b", "a?b", "é", String(repeating: "a", count: 129)] {
            let found = await error { try await client(script).summary(name) }
            XCTAssertEqual(found, .unreadable("name"), name)
        }
        XCTAssertTrue(script.asked.isEmpty)
    }

    // MARK: Workouts

    func testAFinishedWorkout() async throws {
        let detail = try await client(Script(#"""
            {"id": "w1", "title": "Tuesday", "start": "2031-02-03T18:00:00.123456Z", "end": "2031-02-03T18:30:00+00:00", "durationSec": 1800,
             "volumeLb": 900, "reps": 10, "calories": null, "heartRateSummary": {"avgBpm": 121, "maxBpm": 150, "samples": 300},
             "movements": [{"movementId": "m1", "name": "Bar Deadlift", "block": 1, "volumeLb": 900, "reps": 10, "offMachine": false, "sets": [
               {"round": 1, "reps": 10, "repGoal": 12, "weightLb": 45, "volumeLb": 900, "warmUp": false, "burnout": true, "dropSet": false,
                "units": {"displayedLb": 90, "perMotorLb": 45}}]}]}
            """#)).activity("alex", id: "w1")
        XCTAssertEqual(detail.heartRateSummary?.avgBpm, 121)
        XCTAssertEqual(detail.movements[0].sets[0].shownWeight, 90, "the whole bar, as the trainer shows it")
        XCTAssertEqual(detail.movements[0].sets[0].modes, ["Burnout"])
        XCTAssertEqual(detail.end!.timeIntervalSince(detail.start!), 1799.876544, accuracy: 0.001)
    }

    func testAChartTheServerCannotFillIsLeftOut() async throws {
        let summary = try await client(Script(#"""
            {"dashboard": {"weeks": [], "days": [{"date": "2031-02-03", "volume": 120, "workouts": 1}], "trend": {"state": "none"}, "lifts": null},
             "streak": {"currentWeeks": 0, "maxWeeks": 0}, "totals": {"volumeLb": 0, "workouts": 0}}
            """#)).summary("alex")
        XCTAssertNil(summary.dashboard.trend)
        XCTAssertEqual(summary.dashboard.days?.count, 1)
    }

    func testTheBarIsShownWhole() {
        let bar = GymMovement(id: "bar", name: "Bar Row", muscleGroups: [], onMachine: true, countReps: true, accessory: "StraightBar")
        let handles = GymMovement(id: "handles", name: "Row", muscleGroups: [], onMachine: true, countReps: true, accessory: "Handles")
        let charts = GymDashboard(lifts: [GymLift(movementId: "bar", name: "Bar Row", current: 40, best: 50, series: [30, 40]),
                                          GymLift(movementId: "handles", name: "Row", current: 40, best: 50, series: [30, 40])],
                                  bests: GymBests(days: 60, count: 1, items: [GymBest(movementId: "bar", name: "Bar Row", before: 40, after: 50, gain: 10)]))
        let shown = charts.showingWholeBar([bar, handles])
        XCTAssertEqual(shown.lifts?.map(\.best), [100, 50])
        XCTAssertEqual(shown.lifts?.first?.series, [60, 80])
        XCTAssertEqual(shown.bests?.items.first?.gain, 20)
    }

    func testDaysWithoutATimeStayTheSameDay() async throws {
        let answer = #"{"items": [{"movementId": "m", "name": "Row", "muscleGroups": [], "totalSets": 3, "lastPerformed": "2031-02-03"}]}"#
        let stat = try await client(Script(answer)).movementStats("alex")[0]
        XCTAssertTrue(Calendar(identifier: .gregorian).date(stat.lastPerformed!, matchesComponents: DateComponents(year: 2031, month: 2, day: 3)))
        let wrong = answer.replacingOccurrences(of: "02-03", with: "02-30")
        let found = await error { try await client(Script(wrong)).movementStats("alex") }
        XCTAssertNotNil(found)
    }

    func testAServerWithoutPlansIsNotAnError() async throws {
        let none = try await client(Script(#"{"error": "Daily Lift routes are turned off"}"#, status: 404)).plan("alex")
        XCTAssertNil(none)
        let plan = try await client(Script(#"{"today": "2031-02-03", "items": [{"date": "2031-02-03", "workoutId": "w", "status": "planned"}]}"#)).plan("alex")
        XCTAssertEqual(plan?.openToday, "w")
    }

    // MARK: The builder

    func testDraftProblems() {
        var draft = WorkoutDraft()
        XCTAssertEqual(draft.problem, "Give the workout a name")
        draft.title = "Tuesday"
        XCTAssertEqual(draft.problem, "Add a movement to block 1")
        draft.blocks[0].items = [.init(movementId: "a"), .init(movementId: "b", amount: .seconds(45))]
        XCTAssertNil(draft.problem)
        XCTAssertEqual(draft.setCount, 6)
        draft.blocks[0].rounds = 1
        draft.blocks[0].items[0].set(.warmUp, true)
        XCTAssertEqual(draft.problem, "Block 1 needs 2 rounds for a warm-up set")
    }

    func testModesThatDoNotGoTogetherReplaceEachOther() {
        var item = WorkoutDraft.Item(movementId: "a")
        item.set(.eccentric, true); item.set(.burnout, true); item.set(.chains, true); item.set(.dropSet, true)
        XCTAssertEqual(item.modes, [.chains, .dropSet])
        item.set(.chains, false)
        XCTAssertEqual(item.modes, [.dropSet])
    }

    func testADraftNeverCarriesAWeight() async throws {
        var item = WorkoutDraft.Item(movementId: "a")
        item.set(.warmUp, true); item.set(.burnout, true)
        let draft = WorkoutDraft(title: " Tuesday ", blocks: [.init(rounds: 3, restSec: 45, items: [item, .init(movementId: "b", amount: .seconds(40))])])
        let script = Script(#"{"workoutId": "w", "title": "Tuesday", "durationSec": 600, "sets": 11}"#, status: 201)
        let made = try await client(script).create("alex", draft)
        XCTAssertEqual(made.workoutId, "w")
        XCTAssertEqual(script.asked[0].httpMethod, "POST")
        let body = try JSONSerialization.jsonObject(with: script.asked[0].httpBody!) as! NSDictionary
        XCTAssertEqual(body, ["title": "Tuesday", "blocks": [["rounds": 3, "restSec": 45, "items": [
            ["movementId": "a", "reps": 10, "warmUpSet": true, "lastSet": "burnout"], ["movementId": "b", "seconds": 40]]]]])
    }

    func testModesAMovementDoesNotAllow() {
        let press = GymMovement(id: "a", name: "Press", muscleGroups: [], onMachine: true, countReps: true, disabledModes: ["eccentric", "chains", "dropSets"])
        XCTAssertEqual(LiftMode.allCases.filter(press.allows), [.warmUp, .burnout, .spotter])
        let floor = GymMovement(id: "b", name: "Plank", muscleGroups: [], onMachine: false, countReps: false)
        XCTAssertTrue(LiftMode.allCases.filter(floor.allows).isEmpty)
    }

    // MARK: Saved answers

    func testSavedAnswersServeWithoutAConnection() async throws {
        let saved = SavedAnswers(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { saved.forget() }
        let live = try client(Script(me, #"{"calendar": {"timeZone": "Asia/Tokyo"}}"#))
        let network = Script(me, #"{"calendar": {"timeZone": "Asia/Tokyo"}}"#)
        let household = try await live.through(KeepingTransport(network, saved: saved)).household()
        let again = try await live.through(saved).household()
        XCTAssertEqual(again, household)
        let missing = await error { try await live.through(saved).summary("alex") }
        XCTAssertEqual(missing, .nothingSaved)
        saved.forget()
        let gone = await error { try await live.through(saved).household() }
        XCTAssertNotNil(gone)
    }
}
