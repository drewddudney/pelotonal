import XCTest
@testable import RideCore

/// The coach's service (COACH_API.md v1): every route's path, method and body, the contract's answers read exactly, read
/// tolerantly when fields are null, missing, of another type or new, and errors in plain words. Synthetic fixtures only.
final class CoachTests: HomeTestCase {
    private let stub = StubTransport()
    private var client: CoachClient!

    override func setUp() {
        super.setUp()
        stub.reset()
        client = CoachClient(baseURL: URL(string: "https://coach.example.ts.net/coach")!, session: stub)
    }

    /// The contract's `today`, every field filled.
    static let fullToday = #"""
    {
      "date": "2026-12-11",
      "profile": {"key": "alex", "name": "Alex"},
      "plan": {
        "status": "planned", "workoutId": "6b1d-0001", "title": "Daily Lift: Legs — Squat & Hinge",
        "minutes": 66, "trainerMinutes": 70, "sets": 23,
        "blocks": [
          {"rounds": 4, "items": [
            {"name": "Goblet Squat", "reps": 10, "modes": ["Warm-up", "Chains", "Spotter"]},
            {"name": "Romanian Deadlift", "reps": 10, "modes": ["Eccentric", "Spotter"]}]}
        ]
      },
      "tier": {"current": "higher", "recommended": "higher", "reason": "Readiness 80 and sleep 75, so the full plan.",
               "canSwitch": true, "alternate": {"tier": "lower", "minutes": 44, "sets": 15}},
      "oura": {"connected": true, "day": "2026-12-11", "readiness": 80, "sleep": 75, "hrv": 50, "restingHr": 55,
               "resilience": "solid", "temperature": -0.1},
      "brief": {"text": "Legs today, the full version.\n- Squat first.", "at": "2026-12-11T13:05:00Z"},
      "briefPending": false,
      "lastWorkout": {
        "activityId": "f3e-0002", "title": "Daily Lift: Push — Chest, Shoulders & Triceps", "date": "2026-12-10",
        "minutes": 60, "volumeLb": 18450, "sets": 21,
        "report": {"text": "A strong push day.", "at": "2026-12-10T21:50:00Z"}, "reportPending": false
      }
    }
    """#

    // MARK: Today

    func testGymPlanHasNoTrainerIDAndUsesTheTravelersOwnProfile() async throws {
        stub.reply(#"""
        {"date":"2026-12-12","profile":{"name":"Sam","key":"sam"},
         "away":{"from":"2026-12-12","back":"2026-12-15","away":true,"days":3},
         "plan":{"kind":"gym","equipment":"Dumbbells only","minutes":20,"sets":3,
                 "blocks":[{"rounds":3,"items":[{"name":"Dumbbell floor press","reps":10}]}]}}
        """#)
        let view = try await client.today(profile: "sam")
        XCTAssertTrue(view.plan?.isGym == true)
        XCTAssertEqual(view.plan?.equipment, "Dumbbells only")
        XCTAssertEqual(view.plan?.blocks.first?.rounds, 3)
        XCTAssertEqual(view.plan?.blocks.first?.items.first?.reps, 10)
        XCTAssertNil(view.plan?.workoutId)
        XCTAssertNil(view.tier)
        XCTAssertTrue(view.away?.away == true)
    }

    func testTodayReadsTheWholeContract() async throws {
        stub.reply(Self.fullToday)
        let today = try await client.today(profile: "alex")
        XCTAssertEqual(stub.last?.httpMethod, "GET")
        XCTAssertEqual(stub.last?.url?.path, "/coach/v1/profiles/alex/today", "the base URL's prefix stays")
        XCTAssertNil(stub.last?.value(forHTTPHeaderField: "Authorization"), "tailnet identity: no credentials")
        XCTAssertEqual(today.date, "2026-12-11")
        XCTAssertEqual(today.profile, CoachProfile(key: "alex", name: "Alex"))
        let plan = try XCTUnwrap(today.plan)
        XCTAssertEqual(plan.status, CoachPlan.Status.planned)
        XCTAssertEqual(plan.workoutId, "6b1d-0001")
        XCTAssertEqual(plan.title, "Daily Lift: Legs — Squat & Hinge")
        XCTAssertEqual(plan.minutes, 66)
        XCTAssertEqual(plan.trainerMinutes, 70)
        XCTAssertEqual(plan.sets, 23)
        XCTAssertEqual(plan.blocks, [CoachPlan.Block(rounds: 4, items: [
            .init(name: "Goblet Squat", reps: 10, modes: ["Warm-up", "Chains", "Spotter"]),
            .init(name: "Romanian Deadlift", reps: 10, modes: ["Eccentric", "Spotter"])])])
        XCTAssertEqual(today.tier, CoachTier(current: "higher", recommended: "higher", reason: "Readiness 80 and sleep 75, so the full plan.",
                                             canSwitch: true, alternate: .init(tier: "lower", minutes: 44, sets: 15)))
        XCTAssertEqual(today.oura, CoachOura(connected: true, day: "2026-12-11", readiness: 80, sleep: 75, hrv: 50, restingHr: 55,
                                             resilience: "solid", temperature: -0.1))
        XCTAssertEqual(today.brief, CoachNote(text: "Legs today, the full version.\n- Squat first.", at: HomeGymDecoding.parseDate("2026-12-11T13:05:00Z")))
        XCTAssertFalse(today.briefPending)
        let last = try XCTUnwrap(today.lastWorkout)
        XCTAssertEqual(last, CoachLastWorkout(activityId: "f3e-0002", title: "Daily Lift: Push — Chest, Shoulders & Triceps", date: "2026-12-10",
                                              minutes: 60, volumeLb: 18450, sets: 21,
                                              report: CoachNote(text: "A strong push day.", at: HomeGymDecoding.parseDate("2026-12-10T21:50:00Z")),
                                              reportPending: false))
        XCTAssertFalse(today.pending)
        XCTAssertEqual(today.newestWriting, HomeGymDecoding.parseDate("2026-12-11T13:05:00Z"), "the brief is newer than the report")
        XCTAssertEqual(today.tier?.switchTarget, "lower")
        XCTAssertFalse(today.tier?.recommendsSwitch ?? true)
    }

    /// Nulls, missing fields, wrong types and fields this build doesn't know: each takes its default.
    func testTodayReadsTolerantly() async throws {
        stub.reply(#"""
        {"date": "2026-12-11", "profile": {"key": "sam", "name": null, "color": "#FF9A3D"},
         "plan": {"status": "in_progress", "title": "Hand-made", "minutes": 41.6, "sets": "lots",
                  "blocks": [{"rounds": null, "items": [{"name": "Bench Press", "reps": null}, {"reps": 8}, 7]},
                             {"rounds": 2, "items": []}, "not a block"]},
         "tier": null, "oura": {"connected": false}, "brief": null, "briefPending": true,
         "lastWorkout": {"title": "Pull Day", "report": null, "reportPending": true, "volumeLb": "heavy"},
         "somethingNew": {"nested": [1, 2, 3]}}
        """#)
        let today = try await client.today(profile: "sam")
        XCTAssertEqual(today.profile, CoachProfile(key: "sam", name: nil))
        let plan = try XCTUnwrap(today.plan)
        XCTAssertEqual(plan.status, CoachPlan.Status.inProgress)
        XCTAssertEqual(plan.minutes, 42, "a whole number, also from 41.6")
        XCTAssertNil(plan.sets, "a wrong type reads as missing")
        XCTAssertNil(plan.trainerMinutes)
        XCTAssertEqual(plan.blocks, [CoachPlan.Block(rounds: nil, items: [.init(name: "Bench Press")])],
                       "an item without a name, a non-item and an empty or unreadable block are skipped")
        XCTAssertNil(today.tier)
        XCTAssertEqual(today.oura, CoachOura(connected: false))
        XCTAssertFalse(today.oura?.hasScores ?? true)
        XCTAssertNil(today.brief)
        XCTAssertTrue(today.briefPending)
        XCTAssertEqual(today.lastWorkout?.title, "Pull Day")
        XCTAssertNil(today.lastWorkout?.volumeLb)
        XCTAssertTrue(today.pending)
        XCTAssertNil(today.newestWriting)
    }

    /// The brief and report in short pieces, the workout's figures, the last one like it, and the movements worth a look.
    /// Old notes (text only) still read.
    func testShortWordsFiguresAndStandouts() async throws {
        stub.reply(#"""
        {"brief": {"text": "Legs, full plan today\n\nRecovered, so go full.\n- Brace on the squats", "at": "2026-12-11T13:05:00Z",
                   "headline": " Legs, full plan today ", "line": "Recovered, so go full.", "tips": ["Brace on the squats", "", 4]},
         "lastWorkout": {"activityId": "a1", "title": "Push", "date": "2026-12-10", "minutes": 58, "volumeLb": 18000, "sets": 20,
           "report": {"text": "Strong session", "headline": "Strong session", "line": "Bench went up.", "next": "Keep rests short."},
           "stats": {"minutes": 60, "volumeLb": 18450, "sets": 21, "reps": 210},
           "compare": {"minutes": 55, "volumeLb": 17100, "sets": 21, "reps": null, "date": "2026-12-04", "title": "Push"},
           "standouts": [{"name": "Bench Press", "kind": "up", "text": "54 lb, up from 50"},
                         {"name": "Fly", "kind": "sideways", "text": "30 lb"}, {"name": "", "kind": "up", "text": "x"},
                         {"name": "Dip", "kind": "faded", "text": "29 to 25 lb across the sets"}]}}
        """#)
        let today = try await client.today(profile: "alex")
        let brief = try XCTUnwrap(today.brief)
        XCTAssertEqual(brief.headline, "Legs, full plan today")
        XCTAssertEqual(brief.line, "Recovered, so go full.")
        XCTAssertEqual(brief.tips, ["Brace on the squats"], "an empty tip and a non-string are skipped")
        XCTAssertTrue(brief.isShort)
        let last = try XCTUnwrap(today.lastWorkout)
        XCTAssertEqual(last.report?.next, "Keep rests short.")
        XCTAssertEqual(last.stats, CoachWorkoutFigures(minutes: 60, volumeLb: 18450, sets: 21, reps: 210))
        XCTAssertEqual(last.compare, CoachWorkoutFigures(minutes: 55, volumeLb: 17100, sets: 21, date: "2026-12-04", title: "Push"))
        XCTAssertEqual(last.figures, CoachWorkoutFigures(minutes: 60, volumeLb: 18450, sets: 21, reps: 210), "the report's figures win")
        XCTAssertEqual(last.standouts, [CoachStandout(name: "Bench Press", kind: .up, text: "54 lb, up from 50"),
                                        CoachStandout(name: "Fly", kind: nil, text: "30 lb"),
                                        CoachStandout(name: "Dip", kind: .faded, text: "29 to 25 lb across the sets")],
                       "an unknown kind reads plainly; one without a name is skipped")

        stub.reply(#"{"brief": {"text": "An older, longer brief."}, "lastWorkout": {"minutes": 40, "sets": 12, "report": {"text": "Old."}}}"#)
        let older = try await client.today(profile: "alex")
        XCTAssertEqual(older.brief, CoachNote(text: "An older, longer brief."))
        XCTAssertFalse(older.brief?.isShort ?? true)
        XCTAssertEqual(older.lastWorkout?.standouts, [])
        XCTAssertNil(older.lastWorkout?.compare)
        XCTAssertEqual(older.lastWorkout?.figures, CoachWorkoutFigures(minutes: 40, sets: 12), "the list's figures without a report's")
    }

    func testAnEmptyTodayStillReads() async throws {
        stub.reply("{}")
        let today = try await client.today(profile: "alex")
        XCTAssertEqual(today, CoachToday())
    }

    func testOuraConnectedBeforeTheDaysScores() async throws {
        stub.reply(#"{"oura": {"connected": true, "day": null}, "brief": {"text": "  ", "at": "soon"}}"#)
        let today = try await client.today(profile: "alex")
        XCTAssertEqual(today.oura, CoachOura(connected: true))
        XCTAssertFalse(today.oura?.hasScores ?? true, "no numbers yet: the ring syncs after waking")
        XCTAssertNil(today.brief, "a brief with no words is no brief")
    }

    // MARK: Versions

    func testSwitchingTheVersionPostsItAndReadsTheNewToday() async throws {
        stub.reply(#"{"date": "2026-12-11", "tier": {"current": "lower", "recommended": "lower", "canSwitch": true,"#
                           + #" "alternate": {"tier": "higher", "minutes": 66, "sets": 23}}}"#)
        let today = try await client.switchTier(profile: "alex", to: "lower")
        XCTAssertEqual(stub.last?.httpMethod, "POST")
        XCTAssertEqual(stub.last?.url?.path, "/coach/v1/profiles/alex/today/tier")
        XCTAssertEqual(stub.last?.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(try JSONSerialization.jsonObject(with: XCTUnwrap(stub.lastBody)) as? [String: String], ["tier": "lower"])
        XCTAssertEqual(today.tier?.current, "lower")
        XCTAssertEqual(today.tier?.switchTarget, "higher")
    }

    func testOnlyHigherAndLowerAreSent() async {
        do {
            _ = try await client.switchTier(profile: "alex", to: "medium")
            XCTFail("sent")
        } catch {
            XCTAssertEqual(error as? CoachError, .invalidIdentifier)
        }
        XCTAssertNil(stub.last)
    }

    func testTierWords() {
        XCTAssertEqual(CoachTier.name("higher"), "Full version")
        XCTAssertEqual(CoachTier.name("lower"), "Lighter version")
        XCTAssertEqual(CoachTier.switchLabel(to: "lower", minutes: 44), "Switch to the lighter version · 44 min")
        XCTAssertEqual(CoachTier.switchLabel(to: "higher", minutes: nil), "Switch to the full version")
        // No alternate, or it can't switch: no target.
        XCTAssertNil(CoachTier(current: "higher", canSwitch: true).switchTarget)
        XCTAssertNil(CoachTier(current: "higher", canSwitch: false, alternate: .init(tier: "lower", minutes: 44)).switchTarget)
        // An alternate that doesn't name its version is the other one.
        XCTAssertEqual(CoachTier(current: "lower", canSwitch: true, alternate: .init(minutes: 66)).switchTarget, "higher")
        XCTAssertTrue(CoachTier(current: "higher", recommended: "lower").recommendsSwitch)
        XCTAssertFalse(CoachTier(current: "higher", recommended: nil).recommendsSwitch, "no Oura numbers: no recommendation")
    }

    // MARK: The conversation

    static let thread = #"""
    {"messages": [
      {"id": "m_01", "role": "user", "text": "Is today too much after yesterday?", "at": "2026-12-11T13:10:00Z", "action": null},
      {"id": "m_02", "role": "coach", "text": "Your readiness is 62, so I'd take the lighter version.\n- Sleep was short.",
       "at": "2026-12-11T13:10:06Z", "action": {"type": "switch_tier", "tier": "lower", "label": "Switch to the lighter version"}},
      {"id": "m_03", "role": "coach", "text": "Later.", "action": {"type": "open_settings"}},
      {"role": "coach", "text": "No id."},
      {"id": "m_05", "role": "user", "text": ""},
      42
    ]}
    """#

    func testChatReadsTheThreadOldestFirst() async throws {
        stub.reply(Self.thread)
        let messages = try await client.chat(profile: "alex")
        XCTAssertEqual(stub.last?.httpMethod, "GET")
        XCTAssertEqual(stub.last?.url?.path, "/coach/v1/profiles/alex/chat")
        XCTAssertEqual(stub.last?.url?.query, "limit=50")
        XCTAssertEqual(messages.count, 4, "an empty message and a non-message are skipped")
        XCTAssertEqual(messages[0], CoachMessage(id: "m_01", role: "user", text: "Is today too much after yesterday?",
                                                 at: HomeGymDecoding.parseDate("2026-12-11T13:10:00Z")))
        XCTAssertFalse(messages[0].fromCoach)
        XCTAssertTrue(messages[1].fromCoach)
        XCTAssertEqual(messages[1].action, CoachAction(type: "switch_tier", tier: "lower", label: "Switch to the lighter version"))
        XCTAssertTrue(messages[1].action?.isKnown ?? false)
        XCTAssertEqual(messages[1].action?.title, "Switch to the lighter version")
        XCTAssertEqual(messages[2].action?.type, "open_settings", "an unknown action is kept…")
        XCTAssertFalse(messages[2].action?.isKnown ?? true, "…and not shown")
        XCTAssertFalse(messages[3].id.isEmpty, "a message without an id gets one")
    }

    func testChatLimitIsKeptInRange() async throws {
        stub.reply(#"{"messages": []}"#)
        _ = try await client.chat(profile: "alex", limit: 500)
        XCTAssertEqual(stub.last?.url?.query, "limit=200")
        _ = try await client.chat(profile: "alex", limit: 0)
        XCTAssertEqual(stub.last?.url?.query, "limit=1")
    }

    func testWorkoutCardAndExplicitAdd() async throws {
        stub.reply(#"{"messages":[{"id":"a","text":"Preview","workout":{"id":"m_123","day":"2026-12-14","plan":{"kind":"gym","restSec":60,"blocks":[{"rounds":3,"items":[{"name":"Row","loadHint":"Try 10 lb per hand","imageAssetId":"abc","reps":10}]}]}}}]}"#)
        let messages = try await client.chat(profile: "alex")
        let preview = try XCTUnwrap(messages.first?.workout)
        XCTAssertEqual(preview.plan.blocks.first?.items.first?.loadHint, "Try 10 lb per hand")
        XCTAssertEqual(preview.plan.blocks.first?.items.first?.imageAssetId, "abc")
        stub.reply(#"{"date":"2026-12-14","profile":{"key":"alex","name":"Alex"},"plan":{"cardId":"m_123","kind":"gym"}}"#)
        let today = try await client.addWorkout(profile: "alex", id: preview.id)
        XCTAssertEqual(today.plan?.cardId, preview.id)
        XCTAssertEqual(stub.last?.url?.path, "/coach/v1/profiles/alex/today/add")
        XCTAssertEqual(try JSONSerialization.jsonObject(with: XCTUnwrap(stub.lastBody)) as? [String:String], ["id":"m_123"])
    }

    func testCustomCardIsSavedOnItsOwn() async throws {
        stub.reply(#"{"messages":[{"id":"a","text":"Preview","workout":{"id":"m_9","day":"2026-12-17","custom":true,"plan":{"kind":"tonal","title":"Garage Legs"}}},{"id":"b","text":"Preview","workout":{"id":"m_8","day":"2026-12-17","savedWorkoutId":"w1","plan":{"kind":"tonal"}}}]}"#)
        let cards = try await client.chat(profile: "alex").compactMap(\.workout)
        XCTAssertEqual(cards.map(\.custom), [true, false])
        XCTAssertEqual(cards.map(\.savedWorkoutId), [nil, "w1"])
        stub.reply(#"{"id":"m_9","workoutId":"w2","title":"Garage Legs"}"#)
        let saved = try await client.saveCustom(profile: "alex", id: "m_9")
        XCTAssertEqual(saved.workoutId, "w2")
        XCTAssertEqual(stub.last?.url?.path, "/coach/v1/profiles/alex/custom/add")
        XCTAssertEqual(try JSONSerialization.jsonObject(with: XCTUnwrap(stub.lastBody)) as? [String:String], ["id":"m_9"])
    }

    func testSendingAMessage() async throws {
        stub.reply(#"{"reply": {"id": "m_02", "role": "coach", "text": "Yes."}, "messages": [{"id": "m_01", "role": "user", "text": "Ok?"}, {"id": "m_02", "role": "coach", "text": "Yes."}]}"#)
        let answer = try await client.send(profile: "sam", text: "  Ok?\n")
        XCTAssertEqual(stub.last?.httpMethod, "POST")
        XCTAssertEqual(stub.last?.url?.path, "/coach/v1/profiles/sam/chat")
        XCTAssertEqual(try JSONSerialization.jsonObject(with: XCTUnwrap(stub.lastBody)) as? [String: String], ["text": "Ok?", "cards": "2"])
        XCTAssertGreaterThanOrEqual(stub.last?.timeoutInterval ?? 0, 60, "an answer can take about 30 seconds")
        XCTAssertEqual(answer.reply?.text, "Yes.")
        XCTAssertEqual(answer.messages.map(\.id), ["m_01", "m_02"])
    }

    func testMessagesOutsideOneToAThousandCharactersAreNeverSent() async {
        for text in ["", "   \n", String(repeating: "a", count: 1001)] {
            do {
                _ = try await client.send(profile: "alex", text: text)
                XCTFail("sent \(text.count) characters")
            } catch {
                XCTAssertEqual(error as? CoachError, .invalidMessage)
            }
        }
        XCTAssertNil(stub.last)
        stub.reply(#"{"messages": []}"#)
        let thousand = String(repeating: "é", count: 1000)
        _ = try? await client.send(profile: "alex", text: thousand)
        XCTAssertNotNil(stub.last, "1000 is allowed")
    }

    func testClearingTheConversation() async throws {
        stub.reply("", status: 204)
        try await client.clearChat(profile: "alex")
        XCTAssertEqual(stub.last?.httpMethod, "DELETE")
        XCTAssertEqual(stub.last?.url?.path, "/coach/v1/profiles/alex/chat")
    }

    // MARK: Planning notes

    /// The contract's note, every field filled.
    static let note = #"{"id": "n_3f9a1c", "text": "Knees sore after lunges; keep knee-heavy work light.", "avoid": ["lunges"], "prefer": [], "from": "2026-12-11", "until": "2026-12-17", "at": "2026-12-10T23:05:00Z"}"#
    static let knees = CoachPlanningNote(id: "n_3f9a1c", text: "Knees sore after lunges; keep knee-heavy work light.", avoid: ["lunges"],
                                         from: "2026-12-11", until: "2026-12-17", at: HomeGymDecoding.parseDate("2026-12-10T23:05:00Z"))

    func testAMessageCarriesWhatCoachNotedAndForgot() async throws {
        stub.reply(#"""
        {"messages": [
          {"id": "m_01", "role": "user", "text": "My knees were sore after the lunges."},
          {"id": "m_02", "role": "coach", "text": "Noted.", "noted": \#(Self.note),
           "forgot": [{"id": "n_old", "text": " Wants more lunges. "}, {"text": "no id"}, {"id": "n_blank", "text": ""}, 3]},
          {"id": "m_03", "role": "coach", "text": "Null.", "noted": null, "forgot": null},
          {"id": "m_04", "role": "coach", "text": "Missing."},
          {"id": "m_05", "role": "coach", "text": "Unreadable.", "noted": {"text": "no id", "avoid": ["x"]}, "forgot": "n_old"}
        ]}
        """#)
        let messages = try await client.chat(profile: "alex")
        XCTAssertEqual(messages.map(\.id), ["m_01", "m_02", "m_03", "m_04", "m_05"])
        XCTAssertEqual(messages[1].noted, Self.knees)
        XCTAssertEqual(messages[1].forgot, [CoachPlanningNote(id: "n_old", text: "Wants more lunges.")],
                       "a removed note may carry only its id and text; one without either, and a non-note, are skipped")
        XCTAssertTrue(messages[1].changesNotes)
        for message in [messages[0], messages[2], messages[3], messages[4]] {
            XCTAssertNil(message.noted, "\(message.id): null, missing or unreadable is no note")
            XCTAssertEqual(message.forgot, [], "\(message.id): null, missing or not a list is none")
            XCTAssertFalse(message.changesNotes)
        }
        // A sent message's answer carries them the same way.
        stub.reply(#"{"reply": {"id": "m_07", "role": "coach", "text": "Taken out.", "forgot": [{"id": "n_3f9a1c", "text": "Knees sore."}]}, "messages": []}"#)
        let answer = try await client.send(profile: "alex", text: "Forget the knee note")
        XCTAssertEqual(answer.reply?.forgot.map(\.id), ["n_3f9a1c"])
        XCTAssertNil(answer.reply?.noted)
    }

    func testTodayListsTheNotesThatStillCount() async throws {
        stub.reply(#"""
        {"date": "2026-12-11", "notes": [\#(Self.note),
          {"id": "n_2", "text": " More pulling this week. ", "avoid": null, "prefer": ["rows", "", 4, " pull-ups"], "from": null, "until": "2026-12-14", "at": "soon"},
          {"id": "n_3"}, "not a note"]}
        """#)
        let today = try await client.today(profile: "alex")
        XCTAssertEqual(today.notes, [Self.knees, CoachPlanningNote(id: "n_2", text: "More pulling this week.", prefer: ["rows", "pull-ups"], until: "2026-12-14")],
                       "newest first, as sent; an entry without text and a non-note are skipped")
        for body in [#"{"date": "2026-12-11"}"#, #"{"notes": null}"#, #"{"notes": {"n_1": "x"}}"#] {
            stub.reply(body)
            let older = try await client.today(profile: "alex")
            XCTAssertNil(older.notes, "\(body): a service without notes")
        }
        stub.reply(#"{"notes": []}"#)
        let none = try await client.today(profile: "alex")
        XCTAssertEqual(none.notes, [], "a service with notes, and none for this person")
    }

    func testListingAndRemovingNotes() async throws {
        stub.reply(#"{"notes": [\#(Self.note), {"id": "n_x"}]}"#)
        let notes = try await client.notes(profile: "sam")
        XCTAssertEqual(stub.last?.httpMethod, "GET")
        XCTAssertEqual(stub.last?.url?.path, "/coach/v1/profiles/sam/notes")
        XCTAssertEqual(notes, [Self.knees])
        stub.reply("{}")
        let empty = try await client.notes(profile: "sam")
        XCTAssertEqual(empty, [])

        stub.reply("", status: 204)
        try await client.removeNote(profile: "sam", id: "n_3f9a1c")
        XCTAssertEqual(stub.last?.httpMethod, "DELETE")
        XCTAssertEqual(stub.last?.url?.path, "/coach/v1/profiles/sam/notes/n_3f9a1c")
        stub.reply(#"{"error": "No such note."}"#, status: 404)
        do {
            try await client.removeNote(profile: "sam", id: "n_gone")
            XCTFail("removed")
        } catch {
            XCTAssertEqual(error as? CoachError, .server(status: 404, message: "No such note.", retryAfter: nil))
        }
        stub.reset()
        for id in ["", "../chat", "n 1"] {
            do {
                try await client.removeNote(profile: "sam", id: id)
                XCTFail("sent \(id)")
            } catch {
                XCTAssertEqual(error as? CoachError, .invalidIdentifier)
            }
        }
        XCTAssertNil(stub.last, "an id a path can't carry is never sent")
    }

    // MARK: Away

    func testTodayCarriesTheTimeAway() async throws {
        stub.reply(#"{"date": "2026-12-11", "away": {"from": "2026-12-11", "back": "2026-12-18", "away": true, "days": 7}}"#)
        let away = try await client.today(profile: "alex")
        XCTAssertEqual(away.away, CoachAway(from: "2026-12-11", back: "2026-12-18", away: true, days: 7))
        XCTAssertTrue(away.awayKnown)
        stub.reply(#"{"date": "2026-12-11", "away": null}"#)
        let none = try await client.today(profile: "alex")
        XCTAssertNil(none.away)
        XCTAssertTrue(none.awayKnown, "null: known, not away")
        stub.reply(#"{"date": "2026-12-11"}"#)
        let older = try await client.today(profile: "alex")
        XCTAssertFalse(older.awayKnown, "a service older than away")
        stub.reply(#"{"away": {"from": "soon", "back": "2026-12-18"}}"#)
        let bad = try await client.today(profile: "alex")
        XCTAssertNil(bad.away)
        XCTAssertTrue(bad.awayKnown)
    }

    func testSettingAndEndingATimeAway() async throws {
        stub.reply(#"{"away": {"from": "2026-12-11", "back": "2026-12-20", "away": true, "days": 9}}"#)
        let saved = try await client.setAway(profile: "sam", back: "2026-12-20")
        XCTAssertEqual(stub.last?.httpMethod, "PUT")
        XCTAssertEqual(stub.last?.url?.path, "/coach/v1/profiles/sam/away")
        XCTAssertEqual(try JSONSerialization.jsonObject(with: XCTUnwrap(stub.lastBody)) as? [String: String], ["back": "2026-12-20"])
        XCTAssertEqual(saved?.back, "2026-12-20")
        XCTAssertEqual(saved?.days, 9)

        stub.reply(#"{"away": null}"#)
        let none = try await client.away(profile: "sam")
        XCTAssertEqual(stub.last?.httpMethod, "GET")
        XCTAssertNil(none)

        stub.reply("", status: 204)
        try await client.clearAway(profile: "sam")
        XCTAssertEqual(stub.last?.httpMethod, "DELETE")
        XCTAssertEqual(stub.last?.url?.path, "/coach/v1/profiles/sam/away")

        stub.reply(#"{"error": "The day you're back must be after the day you leave"}"#, status: 400)
        do {
            _ = try await client.setAway(profile: "sam", back: "2026-12-11")
            XCTFail("saved")
        } catch {
            XCTAssertEqual((error as? CoachError)?.status, 400)
        }
        stub.reset()
        for back in ["", "next week", "2026-13-01", "2026-12-1"] {
            do {
                _ = try await client.setAway(profile: "sam", back: back)
                XCTFail("sent \(back)")
            } catch {
                XCTAssertEqual(error as? CoachError, .invalidIdentifier)
            }
        }
        XCTAssertNil(stub.last, "a day that isn't a date is never sent")
    }

    func testAwayDays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Winnipeg")!
        let day = CoachAway.day("2026-12-18", calendar: calendar)
        XCTAssertNotNil(day)
        XCTAssertEqual(CoachAway.text(day!, calendar: calendar), "2026-12-18")
        XCTAssertNil(CoachAway.day("2026-02-30", calendar: calendar))
    }

    // MARK: Oura and the service

    func testOuraStatus() async throws {
        stub.reply(#"{"configured": true, "connected": false, "connectURL": "https://coach.example.ts.net/coach/v1/oura/connect?profile=sam", "latest": null}"#)
        let oura = try await client.oura(profile: "sam")
        XCTAssertEqual(stub.last?.url?.path, "/coach/v1/profiles/sam/oura")
        XCTAssertEqual(oura, CoachOuraStatus(configured: true, connected: false,
                                             connectURL: URL(string: "https://coach.example.ts.net/coach/v1/oura/connect?profile=sam")))
        stub.reply(#"{"configured": false, "connected": false, "connectURL": null}"#)
        let unset = try await client.oura(profile: "sam")
        XCTAssertFalse(unset.configured)
        XCTAssertNil(unset.connectURL)
        stub.reply(#"{"configured": true, "connected": true, "connectURL": "javascript:alert(1)", "latest": {"connected": true, "day": "2026-12-11", "readiness": 80}}"#)
        let connected = try await client.oura(profile: "alex")
        XCTAssertNil(connected.connectURL, "only web pages open")
        XCTAssertEqual(connected.latest?.readiness, 80)
    }

    func testDisconnectingOura() async throws {
        stub.reply("", status: 204)
        try await client.disconnectOura(profile: "sam")
        XCTAssertEqual(stub.last?.httpMethod, "POST")
        XCTAssertEqual(stub.last?.url?.path, "/coach/v1/profiles/sam/oura/disconnect")
    }

    func testServiceStatus() async throws {
        stub.reply(#"{"ok": true, "version": "1.0.0", "model": {"reachable": false}, "oura": {"configured": true},"#
                           + #" "profiles": [{"key": "alex", "name": "Alex"}, {"key": "sam", "name": "Sam"}]}"#)
        let status = try await client.status()
        XCTAssertEqual(stub.last?.url?.path, "/coach/v1/status")
        XCTAssertEqual(status, CoachServiceStatus(ok: true, version: "1.0.0", modelReachable: false, ouraConfigured: true,
                                                  profiles: [CoachProfile(key: "alex", name: "Alex"), CoachProfile(key: "sam", name: "Sam")]))
    }

    func testAddresses() {
        XCTAssertEqual(CoachClient.make(" https://coach.example.ts.net/coach ")?.baseURL.path, "/coach")
        XCTAssertNotNil(CoachClient.make("http://127.0.0.1:8748/coach"))
        XCTAssertNil(CoachClient.make("coach.example.ts.net"), "no scheme")
        XCTAssertNil(CoachClient.make("ftp://coach/coach"))
        XCTAssertNil(CoachClient.make(""))
        XCTAssertNil(CoachClient.make("http://coach.example"))
        XCTAssertNil(CoachClient.make("https://person@coach.example"))
        XCTAssertNil(CoachClient.make("https://coach.example?session=abc"))
    }

    func testAPrefixWithATrailingSlash() async throws {
        let slash = CoachClient(baseURL: URL(string: "http://127.0.0.1:8748/coach/")!, session: stub)
        stub.reply("{}")
        _ = try await slash.today(profile: "alex")
        XCTAssertEqual(stub.last?.url?.absoluteString, "http://127.0.0.1:8748/coach/v1/profiles/alex/today")
    }

    // MARK: Errors

    func testErrorsCarryCoachsOwnWords() async {
        let cases: [(String, Int, CoachError)] = [
            (#"{"error": "The model is not reachable right now.", "retryAfter": 30}"#, 503,
             .server(status: 503, message: "The model is not reachable right now.", retryAfter: 30)),
            (#"{"error": "The workout started, so today's plan stays."}"#, 409,
             .server(status: 409, message: "The workout started, so today's plan stays.", retryAfter: nil)),
            (#"{"error": "Unknown profile"}"#, 404, .server(status: 404, message: "Unknown profile", retryAfter: nil)),
            ("<html>Bad gateway</html>", 502, .server(status: 502, message: nil, retryAfter: nil)),
            (#"{"error": "", "retryAfter": "12"}"#, 503, .server(status: 503, message: nil, retryAfter: 12)),
        ]
        for (body, status, expected) in cases {
            stub.reply(body, status: status)
            do {
                _ = try await client.today(profile: "alex")
                XCTFail("no error for \(status)")
            } catch {
                XCTAssertEqual(error as? CoachError, expected)
            }
        }
        let down = CoachError.server(status: 503, message: "The model is not reachable right now.", retryAfter: 30)
        XCTAssertTrue(down.isUnavailable)
        XCTAssertEqual(down.errorDescription, "The model is not reachable right now. Try again in 30 s.")
        XCTAssertEqual(CoachError.server(status: 403, message: nil, retryAfter: nil).errorDescription, "This account doesn’t have access to \(Coach.name).")
    }

    func testCoachUnavailableAndPhoneOfflineAreDistinct() async {
        stub.fail = URLError(.cannotFindHost)
        do {
            _ = try await client.today(profile: "alex")
            XCTFail("no error")
        } catch let error as CoachError {
            XCTAssertTrue(error.isUnreachable)
            XCTAssertEqual(error.title, "Can’t reach \(Coach.name)")
        } catch {
            XCTFail("\(error)")
        }
        stub.fail = URLError(.notConnectedToInternet)
        do {
            _ = try await client.chat(profile: "alex")
            XCTFail("no error")
        } catch {
            XCTAssertEqual(error as? CoachError, .offline)
        }
    }

    func testProfilesAPathCantCarryAreNeverSent() async {
        for profile in ["", "../status", "dr ew", "alex?x=1"] {
            do {
                _ = try await client.today(profile: profile)
                XCTFail("sent \(profile)")
            } catch {
                XCTAssertEqual(error as? CoachError, .invalidIdentifier)
            }
        }
        XCTAssertNil(stub.last)
    }

    // MARK: The coach's words

    func testALeadThenPoints() {
        let text = "Legs today, the full version. Your readiness is 80.\n- Squat first, while you're fresh.\n- Keep the deadlift eccentric slow.\n  Three seconds down.\n\nEnjoy it."
        XCTAssertEqual(CoachWords.blocks(text), [
            .paragraph("Legs today, the full version. Your readiness is 80."),
            .point(marker: "•", text: "Squat first, while you're fresh."),
            .point(marker: "•", text: "Keep the deadlift eccentric slow. Three seconds down."),
            .paragraph("Enjoy it."),
        ])
    }

    func testOtherMarkersAndLines() {
        XCTAssertEqual(CoachWords.blocks("One.\nTwo.\n* a\n• b\n1. c\n12) d\n- \nplain"), [
            .paragraph("One.\nTwo."),
            .point(marker: "•", text: "a"),
            .point(marker: "•", text: "b"),
            .point(marker: "1.", text: "c"),
            .point(marker: "12.", text: "d"),
            .paragraph("plain"),
        ])
        XCTAssertEqual(CoachWords.blocks(""), [])
        XCTAssertEqual(CoachWords.blocks("\r\nJust this.\r\n"), [.paragraph("Just this.")])
    }
}
