import XCTest
@testable import RideCore

/// The Daily Lift routes: the settings contract (companion 2.1) read and written exactly, read tolerantly when the
/// answer gains or loses fields, and the planned-days list (companion 2.0). Synthetic fixtures only.
final class DailyLiftTests: HomeTestCase {
    private let stub = StubTransport()
    private var client: HomeGymClient!

    override func setUp() {
        super.setUp()
        stub.reset()
        client = HomeGymClient(baseURL: URL(string: "https://gym.example.ts.net")!, session: stub)
    }

    /// The contract's answer, every field filled.
    static let fullAnswer = #"""
    {"profile": "alex",
     "settings": {"split": {"type": "custom", "rotation": ["push", "pull", "legs", "core"]},
                  "goal": "strength",
                  "length": {"source": "custom", "minMinutes": 30, "maxMinutes": 45},
                  "blockSetup": "same_gear"},
     "effective": {"date": "2026-12-10", "goal": "strength", "goalSource": "settings", "tonalGoal": "Build Muscle",
                   "minMinutes": 30, "maxMinutes": 45, "lengthSource": "settings", "blockSetup": "same_gear",
                   "nextDay": {"type": "legs", "label": "Legs", "muscleGroups": ["Quads", "Glutes"], "reason": "Legs is the day you have gone longest without."}},
     "options": {"splits": [{"type": "auto", "label": "Let the model pick", "rotation": []},
                            {"type": "push_pull_legs", "label": "Push · Pull · Legs", "rotation": ["push", "pull", "legs"]},
                            {"type": "custom", "label": "My own rotation", "rotation": []}],
                 "dayTypes": [{"type": "push", "label": "Push", "muscleGroups": ["Chest", "Shoulders", "Triceps"]},
                              {"type": "pull", "label": "Pull", "muscleGroups": ["Back", "Biceps"]},
                              {"type": "legs", "label": "Legs", "muscleGroups": ["Quads", "Glutes"]},
                              {"type": "core", "label": "Core", "muscleGroups": ["Abs", "Obliques"]}],
                 "goals": [{"value": "tonal", "label": "Follow my trainer goal"}, {"value": "strength", "label": "Strength"},
                           {"value": "muscle", "label": "Build muscle"}, {"value": "endurance", "label": "Calorie burn"}],
                 "blockSetups": [{"value": "same", "label": "Same gear and arm position"}, {"value": "same_gear", "label": "Same gear"},
                                 {"value": "any", "label": "No rule"}],
                 "minutes": {"min": 10, "max": 120}},
     "updatedAt": "2026-12-09T19:30:00.250Z"}
    """#

    // MARK: Reading the settings

    func testSettingsAnswerReadsTheWholeContract() async throws {
        stub.reply(Self.fullAnswer)
        let answer = try await client.dailyLiftSettings(profile: "alex")
        XCTAssertEqual(stub.last?.httpMethod, "GET")
        XCTAssertEqual(stub.last?.url?.path, "/v1/profiles/alex/daily-lift/settings")
        XCTAssertNil(stub.last?.url?.query, "no date: the companion's today")
        XCTAssertEqual(answer.profile, "alex")
        XCTAssertEqual(answer.settings, DailyLiftSettings(split: .init(type: "custom", rotation: ["push", "pull", "legs", "core"]),
                                                          goal: "strength",
                                                          length: .init(source: "custom", minMinutes: 30, maxMinutes: 45),
                                                          blockSetup: "same_gear"))
        let effective = try XCTUnwrap(answer.effective)
        XCTAssertEqual(effective.date, "2026-12-10")
        XCTAssertEqual(effective.goal, "strength")
        XCTAssertEqual(effective.goalSource, "settings")
        XCTAssertEqual(effective.tonalGoal, "Build Muscle")
        XCTAssertEqual(effective.minutesText, "30–45 min")
        XCTAssertEqual(effective.lengthSource, "settings")
        XCTAssertEqual(effective.blockSetup, "same_gear")
        XCTAssertEqual(effective.nextDay, .init(type: "legs", label: "Legs", muscleGroups: ["Quads", "Glutes"],
                                                reason: "Legs is the day you have gone longest without."))
        XCTAssertEqual(answer.options.splits.map(\.type), ["auto", "push_pull_legs", "custom"])
        XCTAssertEqual(answer.options.dayTypes.map(\.type), ["push", "pull", "legs", "core"])
        XCTAssertEqual(answer.options.goals.map(\.value), ["tonal", "strength", "muscle", "endurance"])
        XCTAssertEqual(answer.options.blockSetups.map(\.value), ["same", "same_gear", "any"])
        XCTAssertEqual(answer.options.minutes, .init(min: 10, max: 120))
        XCTAssertEqual(answer.updated, HomeGymDecoding.parseDate("2026-12-09T19:30:00.250Z"))
    }

    func testSettingsForADate() async throws {
        stub.reply(Self.fullAnswer)
        _ = try await client.dailyLiftSettings(profile: "sam", date: "2026-12-11")
        XCTAssertEqual(stub.last?.url?.path, "/v1/profiles/sam/daily-lift/settings")
        XCTAssertEqual(stub.last?.url?.query, "date=2026-12-11")
    }

    func testBadDatesAndProfilesAreNeverSent() async {
        for bad in ["2026-12-9", "12/10/2026", "2026-12-10&x=1", "", "２０２６-12-10"] {
            do { _ = try await client.dailyLiftSettings(profile: "alex", date: bad); XCTFail(bad) } catch let error as HomeGymError {
                XCTAssertEqual(error, .invalidIdentifier, bad)
            } catch { XCTFail("\(error)") }
        }
        do { _ = try await client.dailyLift(profile: "../me"); XCTFail("profile") } catch let error as HomeGymError {
            XCTAssertEqual(error, .invalidIdentifier)
        } catch { XCTFail("\(error)") }
        XCTAssertNil(stub.last, "nothing was sent")
    }

    /// Nothing stored yet, and an answer that leaves out whole parts: the companion's defaults, the app's own options.
    func testAnswerWithMissingPartsTakesTheDefaults() async throws {
        stub.reply(#"{"profile": "alex", "settings": {}, "effective": {"nextDay": null}, "updatedAt": null}"#)
        let answer = try await client.dailyLiftSettings(profile: "alex")
        XCTAssertEqual(answer.settings, .defaults)
        XCTAssertEqual(answer.settings.split.type, "auto")
        XCTAssertEqual(answer.settings.goal, "tonal")
        XCTAssertEqual(answer.settings.length.source, "tonal")
        XCTAssertEqual(answer.settings.blockSetup, "same")
        XCTAssertNil(answer.effective?.nextDay)
        XCTAssertNil(answer.updated)
        XCTAssertEqual(answer.options, DailyLiftOptions(), "no options sent")
        XCTAssertEqual(answer.options.shownGoals.map(\.label), ["Follow my trainer goal", "Strength", "Build muscle", "Calorie burn"])
        XCTAssertEqual(answer.options.shownBlockSetups.map(\.label), ["Same gear and arm position", "Same gear", "No rule"])
        XCTAssertEqual(answer.options.shownSplits.map(\.type), ["auto", "push_pull_legs", "upper_lower", "full_body", "body_part", "custom"])
        XCTAssertEqual(answer.options.minutes, .init(min: 10, max: 120))

        stub.reply(#"{"options": {"minutes": {"min": 15}}}"#)
        let bare = try await client.dailyLiftSettings(profile: "alex")
        XCTAssertEqual(bare.settings, .defaults)
        XCTAssertNil(bare.effective)
        XCTAssertEqual(bare.options.minutes, .init(min: 15, max: 120))
    }

    /// The answer may gain fields and values later: new keys are ignored, unknown values are kept as they came, a
    /// field of the wrong type reads as missing, and a list entry that doesn't read is skipped.
    func testAnswerIsReadTolerantly() async throws {
        stub.reply(#"""
        {"profile": "alex", "apiLevel": 3,
         "settings": {"split": {"type": "bro_split", "rotation": ["push", 7, null, "arms"], "startsOn": "monday"},
                      "goal": "power", "length": {"source": "custom", "minMinutes": 40.0, "maxMinutes": "long"},
                      "blockSetup": 3, "restDays": [6]},
         "effective": {"goal": "muscle", "minMinutes": 45, "maxMinutes": 60.4, "nextDay": {"type": "arms", "muscleGroups": "Biceps", "extra": true}},
         "options": {"splits": [{"label": "no type"}, {"type": "bro_split", "label": "Bro split"}],
                     "goals": "oops",
                     "dayTypes": [{"type": "arms"}],
                     "blockSetups": [{"value": "any", "label": "   "}],
                     "minutes": {"min": 120, "max": 20}},
         "updatedAt": 12}
        """#)
        let answer = try await client.dailyLiftSettings(profile: "alex")
        XCTAssertEqual(answer.settings.split, .init(type: "bro_split", rotation: ["push", "arms"]))
        XCTAssertEqual(answer.settings.goal, "power")
        XCTAssertEqual(answer.settings.length, .init(source: "custom", minMinutes: 40, maxMinutes: 60), "a bad figure takes the default")
        XCTAssertEqual(answer.settings.blockSetup, "same", "a number isn't a setup: the default")
        XCTAssertEqual(answer.effective?.maxMinutes, 60)
        XCTAssertEqual(answer.effective?.nextDay?.type, "arms")
        XCTAssertEqual(answer.effective?.nextDay?.muscleGroups, [])
        XCTAssertNil(answer.effective?.nextDay?.label)
        XCTAssertEqual(answer.options.splits.map(\.type), ["bro_split"], "the entry without a type is skipped")
        XCTAssertEqual(answer.options.goals, [])
        XCTAssertEqual(answer.options.minutes, .init(min: 20, max: 120), "ends put in order")
        XCTAssertNil(answer.updatedAt)
        // Labels: the companion's, else the app's, else the value in words.
        XCTAssertEqual(answer.options.splitLabel("bro_split"), "Bro split")
        XCTAssertEqual(answer.options.splitLabel("upper_lower"), "Upper and lower body")
        XCTAssertEqual(answer.options.splitLabel("five_day_wave"), "Five day wave")
        XCTAssertEqual(answer.options.dayLabel("arms"), "Arms")
        XCTAssertEqual(answer.options.goalLabel("power"), "Power")
        XCTAssertEqual(answer.options.goalLabel("endurance"), "Calorie burn")
        XCTAssertEqual(answer.options.blockSetupLabel("any"), "No rule", "a blank label falls back")
        XCTAssertEqual(answer.options.muscleGroups("push"), ["Chest", "Shoulders", "Triceps"], "fallback muscle groups")
        XCTAssertEqual(answer.options.rotation(of: "push_pull_legs"), ["push", "pull", "legs"])
    }

    func testAnswerThatIsNotAnObjectIsADecodingError() async {
        stub.reply(#"["settings"]"#)
        do { _ = try await client.dailyLiftSettings(profile: "alex"); XCTFail("expected an error") } catch let error as HomeGymError {
            guard case .decoding = error else { return XCTFail("\(error)") }
        } catch { XCTFail("\(error)") }
    }

    // MARK: Writing the settings

    func testSaveSendsExactlyTheContract() async throws {
        stub.reply(Self.fullAnswer)
        let settings = DailyLiftSettings(split: .init(type: "custom", rotation: ["push", "pull", "legs", "core"]), goal: "strength",
                                         length: .init(source: "custom", minMinutes: 30, maxMinutes: 45), blockSetup: "same_gear")
        let answer = try await client.saveDailyLiftSettings(profile: "alex", settings: settings)
        XCTAssertEqual(answer.settings, settings)
        let request = try XCTUnwrap(stub.last)
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.url?.path, "/v1/profiles/alex/daily-lift/settings")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: stub.lastBody ?? Data()) as? [String: Any])
        XCTAssertEqual(Set(body.keys), ["settings"])
        let sent = try XCTUnwrap(body["settings"] as? [String: Any])
        XCTAssertEqual(Set(sent.keys), ["split", "goal", "length", "blockSetup"])
        let split = try XCTUnwrap(sent["split"] as? [String: Any])
        XCTAssertEqual(Set(split.keys), ["type", "rotation"])
        XCTAssertEqual(split["type"] as? String, "custom")
        XCTAssertEqual(split["rotation"] as? [String], ["push", "pull", "legs", "core"])
        XCTAssertEqual(sent["goal"] as? String, "strength")
        let length = try XCTUnwrap(sent["length"] as? [String: Any])
        XCTAssertEqual(Set(length.keys), ["source", "minMinutes", "maxMinutes"])
        XCTAssertEqual(length["source"] as? String, "custom")
        XCTAssertEqual(length["minMinutes"] as? Int, 30)
        XCTAssertEqual(length["maxMinutes"] as? Int, 45)
        XCTAssertEqual(sent["blockSetup"] as? String, "same_gear")
    }

    /// What was read is what is written back: a round trip through the app's types changes nothing.
    func testSettingsRoundTrip() throws {
        let data = Data(Self.fullAnswer.utf8)
        let answer = try HomeGymDecoding.decoder.decode(DailyLiftSettingsAnswer.self, from: data)
        let again = try JSONDecoder().decode(DailyLiftSettings.self, from: JSONEncoder().encode(answer.settings))
        XCTAssertEqual(again, answer.settings)
        let defaults = try JSONSerialization.jsonObject(with: JSONEncoder().encode(DailyLiftSettingsRequest(settings: .defaults))) as? [String: Any]
        let sent = try XCTUnwrap(defaults?["settings"] as? [String: Any])
        XCTAssertEqual(sent["split"] as? [String: String], ["type": "auto"], "a preset split sends no days")
        XCTAssertEqual(sent["goal"] as? String, "tonal")
        XCTAssertEqual((sent["length"] as? [String: Any])?["source"] as? String, "tonal")
        XCTAssertEqual(sent["blockSetup"] as? String, "same")
    }

    func testSaveErrors() async {
        let settings = DailyLiftSettings.defaults
        stub.reply(#"{"error": "rotation: use 1 to 7 day types"}"#, status: 400)
        do { _ = try await client.saveDailyLiftSettings(profile: "alex", settings: settings); XCTFail("400") } catch let error as HomeGymError {
            XCTAssertEqual(error, .server(status: 400, message: "rotation: use 1 to 7 day types"))
            XCTAssertEqual(error.errorDescription, "rotation: use 1 to 7 day types", "the companion's own words")
            XCTAssertFalse(error.isMissingRoute)
        } catch { XCTFail("\(error)") }

        stub.reply(#"{"error": "This login may not change alex"}"#, status: 403)
        do { _ = try await client.saveDailyLiftSettings(profile: "alex", settings: settings); XCTFail("403") } catch let error as HomeGymError {
            XCTAssertEqual(error, .server(status: 403, message: "This login may not change alex"))
            XCTAssertEqual(error.title, "Not allowed")
        } catch { XCTFail("\(error)") }

        // Companion 2.0 (live on the server until 2.1): every settings route is "Unknown path".
        stub.reply(#"{"error": "Unknown path"}"#, status: 404)
        do { _ = try await client.dailyLiftSettings(profile: "alex"); XCTFail("404") } catch let error as HomeGymError {
            XCTAssertTrue(error.isMissingRoute)
        } catch { XCTFail("\(error)") }
        do { _ = try await client.saveDailyLiftSettings(profile: "alex", settings: settings); XCTFail("404") } catch let error as HomeGymError {
            XCTAssertTrue(error.isMissingRoute)
        } catch { XCTFail("\(error)") }
        XCTAssertFalse(HomeGymError.unreachable("x").isMissingRoute)
    }

    func testProblemsBeforeSaving() {
        let minutes = DailyLiftOptions.Minutes(min: 10, max: 120)
        XCTAssertNil(DailyLiftSettings.defaults.problem(minutes: minutes))
        var settings = DailyLiftSettings.defaults
        settings.split = .init(type: "custom", rotation: [])
        XCTAssertEqual(settings.problem(minutes: minutes), "Add a day to your rotation")
        settings.split.rotation = Array(repeating: "push", count: 8)
        XCTAssertEqual(settings.problem(minutes: minutes), "A rotation has at most 7 days")
        settings.split.rotation = ["push"]
        XCTAssertNil(settings.problem(minutes: minutes))
        // A rotation left from an earlier custom split doesn't matter to the others.
        settings.split = .init(type: "upper_lower", rotation: [])
        XCTAssertNil(settings.problem(minutes: minutes))
        settings.length = .init(source: "custom", minMinutes: 50, maxMinutes: 40)
        XCTAssertEqual(settings.problem(minutes: minutes), "The shortest can’t be longer than the longest")
        settings.length = .init(source: "custom", minMinutes: 5, maxMinutes: 40)
        XCTAssertEqual(settings.problem(minutes: minutes), "Pick a length from 10 to 120 minutes")
        settings.length = .init(source: "tonal", minMinutes: 5, maxMinutes: 400)
        XCTAssertNil(settings.problem(minutes: minutes), "the trainer's length ignores the stored figures")
    }

    // MARK: The planned days

    func testDailyLiftListFindsToday() async throws {
        stub.reply(#"""
        {"from": "2026-12-08", "to": "2026-12-23", "today": "2026-12-09", "timeZone": "America/Winnipeg", "calendarSource": "backend",
         "items": [{"date": "2026-12-08", "workoutId": "w1", "title": "Pull Day", "durationSec": 2460, "live": true, "modelMade": true,
                    "assignedAt": "2026-12-08T11:00:00Z", "requestedBy": "planner", "provenance": {"model": "m"}, "status": "completed", "activityId": "a1"},
                   {"date": "2026-12-09", "workoutId": "w2", "title": "Chest & Shoulders Push", "durationSec": 1740.0, "live": true,
                    "modelMade": true, "assignedAt": null, "requestedBy": null, "provenance": null, "status": "planned", "activityId": null},
                   {"workoutId": "w3", "title": "no date"},
                   {"date": "2026-12-10", "workoutId": "w4", "title": null, "durationSec": null, "live": null, "modelMade": null}],
         "provenance": {}}
        """#)
        let list = try await client.dailyLift(profile: "alex")
        XCTAssertEqual(stub.last?.url?.path, "/v1/profiles/alex/daily-lift")
        XCTAssertNil(stub.last?.url?.query, "the companion's window holds its today")
        XCTAssertEqual(list.today, "2026-12-09")
        XCTAssertEqual(list.items.map(\.date), ["2026-12-08", "2026-12-09", "2026-12-10"], "the row without a date is skipped")
        XCTAssertTrue(list.items[0].completed)
        let today = try XCTUnwrap(list.todayItem)
        XCTAssertEqual(today.title, "Chest & Shoulders Push")
        XCTAssertEqual(today.durationSec, 1740)
        XCTAssertEqual(today.modelMade, true)
        XCTAssertEqual(today.live, true)
        XCTAssertFalse(today.completed)
        XCTAssertNil(list.items[2].title)
        XCTAssertNil(list.items[2].modelMade)

        stub.reply(#"{"today": "2026-12-09", "items": []}"#)
        _ = try await client.dailyLift(profile: "alex", from: "2026-12-09", to: "2026-12-09")
        let query = URLComponents(url: stub.last!.url!, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value) }), ["from": "2026-12-09", "to": "2026-12-09"])
    }

    func testNothingPlannedToday() throws {
        let list = try HomeGymDecoding.decoder.decode(DailyLiftList.self, from: Data(#"{"today": "2026-12-09", "items": [{"date": "2026-12-10", "workoutId": "w"}]}"#.utf8))
        XCTAssertNil(list.todayItem)
        let empty = try HomeGymDecoding.decoder.decode(DailyLiftList.self, from: Data("{}".utf8))
        XCTAssertNil(empty.todayItem)
        XCTAssertEqual(empty.items, [])
    }

    func testPreferences() async throws {
        stub.reply(#"{"level": "advanced", "primaryGoal": {"goalId": "g1", "name": "Build Muscle"}, "goals": [], "workoutsPerWeek": 7, "durationMinSec": 2700, "durationMaxSec": 3600, "provenance": {}}"#)
        let preferences = try await client.preferences(profile: "alex")
        XCTAssertEqual(stub.last?.url?.path, "/v1/profiles/alex/preferences")
        XCTAssertEqual(preferences.primaryGoal, "Build Muscle")
        XCTAssertEqual(preferences.minutes, 45...60)
        let none = try HomeGymDecoding.decoder.decode(GymPreferences.self, from: Data(#"{"primaryGoal": null, "durationMinSec": null}"#.utf8))
        XCTAssertNil(none.minutes)
        XCTAssertNil(none.primaryGoal)
    }

    func testMinutesText() {
        XCTAssertEqual(DailyLiftOptions.minutesText(45, 60), "45–60 min")
        XCTAssertEqual(DailyLiftOptions.minutesText(30, 30), "30 min")
        XCTAssertNil(DailyLiftEffective(minMinutes: 45).minutesText)
    }

    // MARK: Companion 2.1's own answer and rules

    /// Made by the companion's own functions (dailysettings.py: merge, next_day, effective, shown, options), for a custom
    /// Push, Pull, Legs, Core rotation; synthetic history.
    static let companion21Answer = #"""
        {"profile": "alex",
         "settings": {"split": {"type": "custom", "rotation": ["push", "pull", "legs", "core"]}, "goal": "strength", "length": {"source": "custom", "minMinutes": 30, "maxMinutes": 45}, "blockSetup": "same_gear"},
         "effective": {"date": "2026-12-09", "goal": "strength", "goalSource": "settings", "tonalGoal": "Build Muscle", "minMinutes": 30, "maxMinutes": 45, "lengthSource": "settings", "blockSetup": "same_gear", "nextDay": {"type": "core", "label": "Core", "muscleGroups": ["Abs", "Obliques"], "reason": "Core is next: it has no workout in the last 14 days.", "lastDone": {"push": "2026-12-06", "pull": "2026-12-08", "legs": "2026-12-07", "core": null}}},
         "options": {"splits": [{"type": "auto", "label": "No split: the planner balances the week", "rotation": []}, {"type": "push_pull_legs", "label": "Push, pull, legs", "rotation": ["push", "pull", "legs"]}, {"type": "upper_lower", "label": "Upper and lower body", "rotation": ["upper", "lower"]}, {"type": "full_body", "label": "Full body", "rotation": ["full"]}, {"type": "body_part", "label": "One body part a day", "rotation": ["chest", "back", "legs", "shoulders", "arms"]}, {"type": "custom", "label": "Custom", "rotation": []}],
                     "dayTypes": [{"type": "push", "label": "Push", "muscleGroups": ["Chest", "Shoulders", "Triceps"]}, {"type": "pull", "label": "Pull", "muscleGroups": ["Back", "Biceps", "Forearms"]}, {"type": "legs", "label": "Legs", "muscleGroups": ["Quads", "Glutes", "Hamstrings", "Calves"]}, {"type": "upper", "label": "Upper body", "muscleGroups": ["Chest", "Shoulders", "Triceps", "Back", "Biceps", "Forearms"]}, {"type": "lower", "label": "Lower body", "muscleGroups": ["Quads", "Glutes", "Hamstrings", "Calves"]}, {"type": "full", "label": "Full body", "muscleGroups": ["Chest", "Shoulders", "Triceps", "Back", "Biceps", "Forearms", "Quads", "Glutes", "Hamstrings", "Calves", "Abs", "Obliques"]}, {"type": "chest", "label": "Chest", "muscleGroups": ["Chest"]}, {"type": "back", "label": "Back", "muscleGroups": ["Back"]}, {"type": "shoulders", "label": "Shoulders", "muscleGroups": ["Shoulders"]}, {"type": "arms", "label": "Arms", "muscleGroups": ["Biceps", "Triceps", "Forearms"]}, {"type": "core", "label": "Core", "muscleGroups": ["Abs", "Obliques"]}],
                     "goals": [{"value": "tonal", "label": "Follow my trainer goal"}, {"value": "strength", "label": "Strength"}, {"value": "muscle", "label": "Build muscle"}, {"value": "endurance", "label": "Calorie burn"}],
                     "blockSetups": [{"value": "same", "label": "Same gear and arm position"}, {"value": "same_gear", "label": "Same gear"}, {"value": "any", "label": "No rule"}],
                     "minutes": {"min": 10, "max": 120}},
         "updatedAt": "2026-12-09T19:40:00Z"}
    """#

    func testReadsCompanion21Answer() throws {
        let answer = try HomeGymDecoding.decoder.decode(DailyLiftSettingsAnswer.self, from: Data(Self.companion21Answer.utf8))
        XCTAssertEqual(answer.settings, DailyLiftSettings(split: .init(type: "custom", rotation: ["push", "pull", "legs", "core"]),
                                                          goal: "strength", length: .init(source: "custom", minMinutes: 30, maxMinutes: 45),
                                                          blockSetup: "same_gear"))
        XCTAssertEqual(answer.effective?.nextDay?.type, "core")
        XCTAssertEqual(answer.effective?.nextDay?.muscleGroups, ["Abs", "Obliques"])
        XCTAssertEqual(answer.effective?.tonalGoal, "Build Muscle")
        XCTAssertEqual(answer.effective?.minutesText, "30–45 min")
        XCTAssertNotNil(answer.updated)
        // The app's fallback is the companion's own list, so a fallback never sends a value 2.1 refuses.
        XCTAssertEqual(answer.options.dayTypes, DailyLiftOptions.fallback.dayTypes)
        XCTAssertEqual(answer.options.splits, DailyLiftOptions.fallback.splits)
        XCTAssertEqual(answer.options.goals, DailyLiftOptions.fallback.goals)
        XCTAssertEqual(answer.options.blockSetups, DailyLiftOptions.fallback.blockSetups)
        XCTAssertEqual(answer.options.rotation(of: "full_body"), ["full"])
        XCTAssertEqual(answer.options.musclesText(answer.options.muscleGroups("full")), "Every muscle group")
        XCTAssertTrue(answer.options.worksEveryGroup(answer.options.muscleGroups("full")))
        XCTAssertEqual(answer.options.musclesText(answer.options.muscleGroups("push")), "Chest · Shoulders · Triceps")
        XCTAssertFalse(answer.options.worksEveryGroup(answer.options.muscleGroups("upper")))
    }

    /// 2.1 refuses a preset split with days other than its own (an empty list included), so only Custom sends them.
    func testOnlyACustomSplitSendsItsDays() throws {
        func split(_ settings: DailyLiftSettings) throws -> [String: Any] {
            let body = try JSONSerialization.jsonObject(with: JSONEncoder().encode(DailyLiftSettingsRequest(settings: settings))) as? [String: Any]
            return try XCTUnwrap((body?["settings"] as? [String: Any])?["split"] as? [String: Any])
        }
        var settings = DailyLiftSettings.defaults
        for type in ["auto", "push_pull_legs", "upper_lower", "full_body", "body_part"] {
            settings.split = .init(type: type, rotation: ["push", "pull", "legs", "core"])
            XCTAssertEqual(try split(settings) as? [String: String], ["type": type])
        }
        settings.split = .init(type: "custom", rotation: ["pull", "push"])
        XCTAssertEqual(try split(settings)["rotation"] as? [String], ["pull", "push"])
        XCTAssertEqual(try split(settings)["type"] as? String, "custom")
    }

    /// 2.1 refuses a rotation that lists a kind of day twice; the app says so before Save.
    func testRepeatedDayIsAProblem() {
        var settings = DailyLiftSettings.defaults
        settings.split = .init(type: "custom", rotation: ["push", "legs", "push"])
        XCTAssertEqual(settings.problem(minutes: .init(min: 10, max: 120)), "Each kind of day can be in the rotation once")
        settings.split.rotation = ["push", "legs", "pull"]
        XCTAssertNil(settings.problem(minutes: .init(min: 10, max: 120)))
    }
}
