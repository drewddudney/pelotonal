import XCTest
@testable import RideCore

/// A race on Apple's active calories. The bike's CalorieRaceTest has the same cases.
final class MoveMonthsTests: HomeTestCase {
    private let alex = Rider.alex, sam = Rider.sam
    private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    private func total(_ rider: Rider, _ calories: Int64, _ month: String = "2027-01", read: String) -> MoveMonths.Total {
        MoveMonths.Total(rider: rider, month: month, calories: calories, read: at(read))!
    }
    private let race = RaceRules(rules: [RaceRules.rule(.distance, from: "2026-10"), RaceRules.rule(.move, from: "2026-12", percent: ["alex": 80])],
                                 challengesFrom: Challenges.civilDay(2026, 10, 12))
    private func settings(_ totals: [MoveMonths.Total]) -> HouseholdSettings { HouseholdSettings([alex, sam], race, move: totals) }
    private func ride(_ rider: Rider, _ when: String) -> HouseholdRide {
        let hour: Int64 = 3_600_000
        return HouseholdRide(id: rider.id + when, rider: rider, completedAt: at(when), durationMs: hour, measuredMs: hour,
                             workJoules: 500_000, distanceMeters: 16_093.44, averageHeart: 150, zoneMs: [0, 0, hour, 0, 0], zoneMax: 190)
    }

    func testSomebodysCaloriesCanCountByAPercentage() {
        let rule = race.rule(on: at("2027-01-10T18:00:00Z"))
        XCTAssertEqual(rule.share(10_125, for: alex), 8_100)
        XCTAssertEqual(rule.share(10_125, for: sam), 10_125)
        // Half up, in whole numbers.
        XCTAssertEqual(RaceRules.rule(.move, percent: ["alex": 90]).share(5, for: alex), 5)
        XCTAssertEqual(rule.share(50, for: alex), 40)
        XCTAssertEqual(rule.share(49, for: alex), 39)
        XCTAssertEqual(rule.share(1, for: alex), 1)
        XCTAssertEqual(rule.share(10_049, for: alex), 8_039)
        XCTAssertEqual(rule.share(-5, for: sam), 0)
        XCTAssertEqual(rule.multiplier(alex), "0.80")
        XCTAssertNil(rule.multiplier(sam))
        XCTAssertEqual(MoveMonths.text(8_039), "8,039")
    }

    func testAMonthKeepsTheRuleItWasRacedBy() {
        let rides = [ride(alex, "2026-11-10T18:00:00Z"), ride(sam, "2026-12-04T18:00:00Z"), ride(sam, "2026-12-05T18:00:00Z")]
        let household = settings([total(alex, 10_049, "2026-12", read: "2026-12-29T18:00:00Z"), total(sam, 7_619, "2026-12", read: "2026-12-29T17:00:00Z"),
                                  total(sam, 9_999, "2026-11", read: "2026-11-30T17:00:00Z")])
        let now = at("2026-12-29T18:30:00Z")
        XCTAssertEqual(household.scoring(for: at("2026-12-01T05:59:00Z")), .distance)
        XCTAssertEqual(household.scoring(for: at("2026-12-01T06:00:00Z")), .move) // midnight at home
        let standings = Prize.Standings(rides: rides, settings: household, now: now)
        let month = standings.current
        XCTAssertEqual(month.scoring, .move)
        XCTAssertEqual(month.totalText(alex), "8,039 cal")
        XCTAssertEqual(month.totalText(sam), "7,619 cal")
        XCTAssertEqual(month.winners, [alex])
        XCTAssertEqual(month.ranked, [alex, sam])
        XCTAssertEqual(month.marginText, "420 cal")
        XCTAssertEqual(month.gap(for: sam), 420)
        XCTAssertFalse(month.complete)
        // The rides are still there; they just don't score by themselves.
        XCTAssertEqual(month.meters[sam] ?? 0, 2 * 16_093.44, accuracy: 0.01)
        let november = standings.completed.first
        XCTAssertEqual(november?.scoring, .distance)
        XCTAssertEqual(november?.winners, [alex])
        XCTAssertEqual(november?.dollars[alex], 100)
    }

    func testWeeklyChallengesAddNothingToARaceOnTheMoveRing() {
        // A week of Sam's riding that earns challenge bonuses in a month by miles and in one by the Move ring.
        let rides = (0..<6).map { ride(sam, "2026-11-\(16 + $0)T18:00:00Z") } + (0..<6).map { ride(sam, "2027-01-\(11 + $0)T18:00:00Z") }
        let household = settings([total(alex, 1_000, read: "2027-01-20T18:00:00Z"), total(sam, 700, read: "2027-01-20T18:00:00Z")])
        let now = at("2027-01-20T18:30:00Z")
        XCTAssertTrue(household.month(containing: at("2026-11-22T18:00:00Z"), rides: rides, now: now).hasBonus)
        let january = household.current(rides, at: now)
        XCTAssertFalse(january.hasBonus)
        XCTAssertEqual(january.total(sam), 700)
        XCTAssertEqual(january.winners, [alex])
    }

    func testAChallengeSaysWhatItPaysOnlyWhileABonusCounts() throws {
        // The week of November 30 to December 6 lies across the change.
        let household = settings([]), last = Challenges.Week(monday: Challenges.civilDay(2026, 11, 30)), before = Challenges.Week(monday: last.monday - 7)
        let names = [alex.rawValue, sam.rawValue]
        let challenges = Challenges.generate(monday: last.monday, rides: [], riders: names, includeSamples: false, race: race).challenges
        let coop = Challenges.Progress(try XCTUnwrap(challenges.first { $0.kind == Challenges.coop }))
        let versus = Challenges.Progress(try XCTUnwrap(challenges.first { $0.kind != Challenges.coop }))
        let november = at("2026-11-30T18:00:00Z"), december = at("2026-12-02T18:00:00Z")
        // A head-to-head pays when its week ends.
        XCTAssertTrue(household.pays(versus, in: before, now: november))
        XCTAssertFalse(household.pays(versus, in: last, now: november))
        // A co-op pays the moment it's done.
        XCTAssertTrue(household.pays(coop, in: last, now: november))
        XCTAssertFalse(household.pays(coop, in: last, now: december))
        var done = coop
        done.doneAt = Challenges.ms(november)
        XCTAssertTrue(household.pays(done, in: last, now: december))
        // Where December goes by points, it goes on paying.
        XCTAssertTrue(HouseholdSettings([alex, sam], .changing).pays(versus, in: last, now: december))
    }

    func testNothingIsPaidUntilBothPhonesHaveCountedAfterTheMonthEnded() {
        let end = "2027-02-01T06:00:00Z" // midnight at home
        func january(_ alexRead: String, _ samRead: String?, now: String) -> Prize.Month {
            var totals = [total(alex, 20_250, read: alexRead)]
            if let samRead { totals.append(total(sam, 16_000, read: samRead)) }
            return Prize.Standings(rides: [], settings: settings(totals), now: at(now)).completed[0]
        }
        // Sam's phone last read on the 31st: their last evening may be missing.
        var month = january("2027-02-01T12:30:00Z", "2027-02-01T03:00:00Z", now: "2027-02-01T15:00:00Z")
        XCTAssertFalse(month.complete)
        XCTAssertEqual(month.dollars[alex], 0)
        XCTAssertEqual(month.waiting(at: at("2027-02-01T15:00:00Z")), [sam])
        // Too soon after midnight: the Watch may still owe the evening.
        month = january("2027-02-01T12:30:00Z", "2027-02-01T11:59:59Z", now: "2027-02-01T15:00:00Z")
        XCTAssertFalse(month.complete)
        // Nothing shared at all: never paid by default.
        month = january("2027-02-01T12:30:00Z", nil, now: "2027-02-20T15:00:00Z")
        XCTAssertFalse(month.complete)
        XCTAssertEqual(month.waiting(at: at("2027-02-20T15:00:00Z")), [sam])
        XCTAssertEqual(Prize.totals([month])[alex], 0)
        // Six hours after the end on both phones.
        month = january("2027-02-01T12:30:00Z", "2027-02-01T12:00:00Z", now: "2027-02-01T15:00:00Z")
        XCTAssertTrue(month.complete)
        XCTAssertEqual(month.winners, [alex])
        XCTAssertEqual(month.dollars[alex], 100)
        XCTAssertTrue(month.waiting(at: at("2027-02-01T15:00:00Z")).isEmpty)
        XCTAssertEqual(month.end, at(end))
    }

    func testFastPhoneCannotSettleTheMonthBeforeItsReading() {
        let counted = "2027-02-01T12:00:00Z" // 6 a.m. at home
        let last = "2027-02-01T12:00:01Z"
        let household = settings([total(alex, 50, read: counted), total(sam, 40, read: last)])
        func january(_ time: String) -> Prize.Month {
            Prize.Standings(rides: [], settings: household, now: at(time)).completed[0]
        }
        for time in ["2027-02-01T11:59:59Z", counted] {
            let pending = january(time)
            XCTAssertFalse(pending.complete)
            XCTAssertTrue(pending.winners.isEmpty)
            XCTAssertTrue(pending.dollars.values.allSatisfy { $0 == 0 })
            XCTAssertTrue(pending.waiting(at: at(time)).contains(sam))
        }
        let settled = january(last)
        XCTAssertTrue(settled.complete)
        XCTAssertEqual(settled.dollars, [alex: 50, sam: 50])
    }

    func testAMissingScoreIsNeitherZeroNorAWin() {
        let first = total(alex, 340, read: "2027-01-02T16:00:00Z")
        let current = settings([first]).current([], at: at("2027-01-02T16:00:00Z"))
        XCTAssertEqual(current.totalText(sam), "—")
        XCTAssertTrue(current.winners.isEmpty)
        let partial = total(sam, 210, read: "2027-01-31T23:00:00Z")
        let open = settings([first, partial]).current([], at: at("2027-01-31T23:30:00Z"))
        XCTAssertEqual(open.winners, [alex], "two readings can be compared while a month is open")
        let pending = Prize.Standings(rides: [], settings: settings([first, partial]), now: at("2027-02-01T07:00:00Z"))
        XCTAssertTrue(pending.completed[0].winners.isEmpty, "no winner before both final readings")
        XCTAssertTrue(pending.completed[0].dollars.values.allSatisfy { $0 == 0 })
    }

    func testIncrementalStandingsRevisitOnlyUnpaidMonthsAfterARefresh() {
        let february = at("2027-02-01T06:00:00Z"), march = at("2027-03-01T06:00:00Z")
        let early = at("2027-02-01T07:00:00Z"), now = at("2027-03-02T18:00:00Z")
        let first = total(alex, 1_500, read: "2027-01-31T19:00:00Z")
        let pending = Prize.Standings(rides: [], settings: settings([first]), now: early, since: Prize.parseStart("2027-01"))
        XCTAssertEqual(pending.pendingMoveMonths, [Prize.parseStart("2027-01")])
        let second = [total(alex, 100, "2027-02", read: "2027-03-02T12:00:00Z"),
                      total(sam, 500, "2027-02", read: "2027-03-02T12:00:00Z")]
        let firstPayment = Prize.Standings(rides: [], settings: settings([first] + second), now: now, since: february,
                                           pendingMoveMonths: pending.pendingMoveMonths)
        XCTAssertEqual(firstPayment.pendingMoveMonths, pending.pendingMoveMonths)
        XCTAssertEqual(Prize.totals(firstPayment.completed)[sam], 100)
        let final = settings(second + [total(alex, 1_600, read: "2027-03-02T13:00:00Z"),
                                       total(sam, 300, read: "2027-03-02T13:00:00Z")])
        let late = Prize.Standings(rides: [], settings: final, now: now, since: march,
                                   pendingMoveMonths: firstPayment.pendingMoveMonths)
        XCTAssertEqual(late.completed.map(\.start), [Prize.parseStart("2027-01")])
        XCTAssertEqual(Prize.totals(late.completed)[alex], 100)
        XCTAssertTrue(late.pendingMoveMonths.isEmpty)
        let replay = Prize.Standings(rides: [], settings: final, now: now, since: march, pendingMoveMonths: late.pendingMoveMonths)
        XCTAssertTrue(replay.completed.isEmpty)
    }

    func testTiesAreOnTheRoundedScore() {
        // 10,125 × 0.80 = 8,100
        let month = settings([total(alex, 10_125, read: "2027-01-20T18:00:00Z"), total(sam, 8_100, read: "2027-01-20T18:00:00Z")])
            .current([], at: at("2027-01-20T19:00:00Z"))
        XCTAssertEqual(month.winners, [alex, sam])
        XCTAssertEqual(month.marginText, "0 cal")
        XCTAssertTrue(month.waiting(at: at("2027-01-20T19:00:00Z")).isEmpty)
        let empty = settings([]).current([], at: at("2027-01-20T19:00:00Z"))
        XCTAssertTrue(empty.winners.isEmpty)
        XCTAssertEqual(empty.waiting(at: at("2027-01-20T19:00:00Z")), [alex, sam])
    }

    func testTheNewestReadingOfAMonthWins() {
        var race = MoveMonths([total(alex, 500, read: "2027-01-02T18:00:00Z"), total(alex, 900, read: "2027-01-03T18:00:00Z"),
                                        total(alex, 700, read: "2027-01-02T23:00:00Z"), total(sam, 300, read: "2027-01-01T18:00:00Z")])
        XCTAssertEqual(race.totals.count, 2)
        XCTAssertEqual(race.total(alex, in: "2027-01")?.calories, 900)
        // A corrected, lower number read later replaces it.
        race.merge([total(alex, 850, read: "2027-01-04T18:00:00Z")])
        XCTAssertEqual(race.total(alex, in: "2027-01")?.calories, 850)
        XCTAssertNil(race.total(alex, in: "2027-02"))
    }

    func testSharedRecordsAreChecked() {
        let when = at("2027-01-03T18:00:00Z")
        XCTAssertEqual(MoveMonths.Total(rider: "Sam", title: "2027-01", body: "8039", at: when),
                       MoveMonths.Total(rider: sam, month: "2027-01", calories: 8_039, read: when))
        for (rider, title, body) in [("Someone", "2027-01", "10"), ("Alex", "2027-13", "10"), ("Alex", "2027-1", "10"), ("Alex", "January", "10"),
                                     ("Alex", "2027-01", "0"), ("Alex", "2027-01", "-4"), ("Alex", "2027-01", "8,039"),
                                     ("Alex", "2027-01", "12.5"), ("Alex", "2027-01", "9000000000"), ("Alex", "2027-01", "")] {
            XCTAssertNil(MoveMonths.Total(rider: rider, title: title, body: body, at: when), "\(rider) \(title) \(body)")
        }
        XCTAssertNil(MoveMonths.Total(rider: "Alex", title: "2027-01", body: "10", at: nil))
        XCTAssertNil(MoveMonths.Total(rider: nil, title: "2027-01", body: "10", at: when))
    }

    func testRaceRejectsMissingTimestampsLikeTheBike() {
        for seconds in [0.0, -1, Double.infinity, Double.nan] {
            let date = Date(timeIntervalSince1970: seconds)
            XCTAssertNil(MoveMonths.Total(rider: "Alex", title: "2027-01", body: "500", at: date))
        }
    }

    func testBadSavedReadingCannotAwardTheRaceOrEraseTheRestOfTheHousehold() throws {
        let valid = total(alex, 500, read: "2027-02-01T12:00:00Z")
        let other = total(sam, 450, read: "2027-02-01T12:01:00Z")
        var original = settings([valid, other])
        original.goalMinutes[alex] = 90
        let encoded = try JSONEncoder().encode(original)
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var race = try XCTUnwrap(saved["move"] as? [String: Any])
        let rows = try XCTUnwrap(race["totals"] as? [[String: Any]])
        let broken: [Any] = [rows[1].merging(["calories": Int64.max]) { _, new in new },
                             rows[1].merging(["calories": 0]) { _, new in new },
                             rows[1].merging(["month": "2027-13"]) { _, new in new }, NSNull()]
        for bad in broken {
            race["totals"] = [bad, rows[0]]
            saved["move"] = race
            let data = try JSONSerialization.data(withJSONObject: saved)
            let restored = try JSONDecoder().decode(HouseholdSettings.self, from: data)
            XCTAssertEqual(restored.goalMinutes[alex], 90)
            guard restored.move.totals == [valid] else { XCTFail("Invalid monthly reading survived"); continue }
            let month = restored.month(containing: at("2027-01-15T18:00:00Z"), rides: [], now: at("2027-02-02T18:00:00Z"))
            XCTAssertFalse(month.complete)
            XCTAssertTrue(month.winners.isEmpty)
            XCTAssertEqual(month.dollars[sam], 0)
        }
    }

    /// An older version kept the readings under another name, beside rules that this one gets from the server or its seed.
    func testAnOlderVersionsCopyStillLoads() throws {
        let readings = settings([total(alex, 10_049, read: "2027-01-20T18:00:00Z")])
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(readings)) as? [String: Any])
        let old = try XCTUnwrap(saved.removeValue(forKey: "move") as? [String: Any])
        saved.removeValue(forKey: "race")
        saved.merge(["calorieRace": old.merging(["from": "2026-12"]) { $1 }, "prizeStart": "2026-10", "monthlyPrize": 100]) { $1 }
        let restored = try JSONDecoder().decode(HouseholdSettings.self, from: JSONSerialization.data(withJSONObject: saved))
        XCTAssertEqual(restored.move, readings.move)
        XCTAssertEqual(restored.race, .off)
        XCTAssertEqual(restored.participants, readings.participants)
        XCTAssertEqual(try JSONDecoder().decode(HouseholdSettings.self, from: JSONEncoder().encode(readings)), readings)
    }

    // MARK: The lead alert

    func testOvertakingAlert() {
        let shared = MoveMonths([total(alex, 10_125, read: "2027-01-12T18:00:00Z"), total(sam, 8_050, read: "2027-01-12T15:00:00Z")])
        // Alex leads 8,100 to 8,050. Sam's next reading passes that.
        let alert = shared.overtaking(total(sam, 8_420, read: "2027-01-12T19:00:00Z"), riders: [alex, sam], race: race)
        XCTAssertEqual(alert?.title, "Sam takes the lead")
        XCTAssertEqual(alert?.body, "Up 320 cal on Alex in January · 19 days left · $100 on the line")
        XCTAssertEqual(alert?.id, "event-lead-2027-01-12-Sam")
        // Still behind, level, or already ahead: silent.
        XCTAssertNil(shared.overtaking(total(sam, 8_090, read: "2027-01-12T19:00:00Z"), riders: [alex, sam], race: race))
        XCTAssertNil(shared.overtaking(total(sam, 8_100, read: "2027-01-12T19:00:00Z"), riders: [alex, sam], race: race))
        XCTAssertNil(shared.overtaking(total(alex, 11_000, read: "2027-01-12T19:00:00Z"), riders: [alex, sam], race: race))
        // Without a prize the line ends with the days.
        XCTAssertEqual(shared.overtaking(total(sam, 8_420, read: "2027-01-31T19:00:00Z"), riders: [alex, sam], race: RaceRules(rules: [RaceRules.rule(.move, dollars: 0, percent: ["alex": 80])]))?.body,
                       "Up 320 cal on Alex in January · last day")
    }

    func testNoAlertWithoutBothNumbersOnTheFirstDayOrInAMonthByMiles() {
        let first = MoveMonths([total(alex, 100, read: "2027-01-01T15:00:00Z"), total(sam, 50, read: "2027-01-01T15:00:00Z")])
        XCTAssertNil(first.overtaking(total(sam, 200, read: "2027-01-01T18:00:00Z"), riders: [alex, sam], race: race))
        XCTAssertNotNil(first.overtaking(total(sam, 200, read: "2027-01-02T18:00:00Z"), riders: [alex, sam], race: race))
        let alone = MoveMonths([total(sam, 50, read: "2027-01-05T15:00:00Z")])
        XCTAssertNil(alone.overtaking(total(sam, 200, read: "2027-01-05T18:00:00Z"), riders: [alex, sam], race: race))
        XCTAssertNil(alone.overtaking(total(alex, 200, read: "2027-01-05T18:00:00Z"), riders: [alex, sam], race: race), "my first number")
        let november = MoveMonths([total(alex, 100, "2026-11", read: "2026-11-29T15:00:00Z"), total(sam, 50, "2026-11", read: "2026-11-29T15:00:00Z")])
        XCTAssertNil(november.overtaking(total(sam, 200, "2026-11", read: "2026-11-29T18:00:00Z"), riders: [alex, sam], race: race))
        // Last month's final reading, taken on the 1st, never alerts.
        let late = MoveMonths([total(alex, 100, read: "2027-01-31T15:00:00Z"), total(sam, 50, read: "2027-01-31T15:00:00Z")])
        XCTAssertNil(late.overtaking(total(sam, 200, read: "2027-02-02T18:00:00Z"), riders: [alex, sam], race: race))
    }
}
