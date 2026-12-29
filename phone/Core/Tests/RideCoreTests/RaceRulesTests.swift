import XCTest
@testable import RideCore

/// The race as a setting of a home: off until its server says otherwise, and the same scores as on the bike.
final class RaceRulesTests: HomeTestCase {
    private static func rider(_ id: String, _ key: String) -> Rider { // only a gym's account makes riders; this is one as a phone saved it
        try! JSONDecoder().decode(Rider.self, from: Data(#"{"member":{"id":"\#(id)","key":"\#(key)","name":"\#(id.capitalized)","color":255}}"#.utf8))
    }
    private let alex = rider("alex", "a1"), sam = rider("sam", "b2"), jo = rider("jo", "c3")

    private func at(_ time: String) -> Date { ISO8601DateFormatter().date(from: time)! }
    /// At a steady 120 watts, all of it in one heart zone (0: no sensor).
    private func ride(_ id: String, _ rider: Rider, _ time: String, minutes: Int64, miles: Double, zone: Int = 0) -> HouseholdRide {
        let ms = minutes * 60_000
        return HouseholdRide(id: id, rider: rider, completedAt: at(time), durationMs: ms, measuredMs: ms, workJoules: Double(minutes) * 60 * 120,
                             distanceMeters: miles * Distance.metersPerMile, zoneMs: zone > 0 ? (1...5).map { $0 == zone ? ms : 0 } : nil)
    }
    private func home(_ riders: [Rider], _ race: RaceRules) -> HouseholdSettings {
        HouseholdSettings(riders, race)
    }
    private func race(_ counts: RaceRules.Counts, challenges: Bool = false, _ riders: [Rider]) -> RaceRules {
        RaceRules(counts: counts, challenges: challenges, riders: riders.map(\.profileKey))
    }

    func testThereIsNoRaceUntilTheServerHasOne() {
        let off = home([alex, sam], .off), now = at("2030-04-10T18:00:00Z")
        XCTAssertTrue(off.racers(on: now).isEmpty)
        XCTAssertFalse(off.races(alex, on: now))
        XCTAssertTrue(off.pair(on: now).isEmpty)
        XCTAssertEqual(off.scoring(for: now), .distance)
        let rides = [ride("a", alex, "2030-04-10T13:00:00Z", minutes: 60, miles: 9, zone: 5), ride("b", sam, "2030-03-10T13:00:00Z", minutes: 60, miles: 9)]
        let standings = Prize.Standings(rides: rides, settings: off, now: now)
        XCTAssertEqual(standings.current.totalText(alex), "9.00 mi")
        XCTAssertTrue(standings.current.winners.isEmpty)
        XCTAssertTrue(standings.completed.isEmpty)
        XCTAssertTrue(standings.current.bonus.isEmpty)
        XCTAssertEqual(off.prize(for: now), 0)
    }

    func testARaceNeedsEverybodyInIt() {
        let now = at("2030-04-10T18:00:00Z")
        XCTAssertTrue(home([alex], race(.time, [alex])).racers(on: now).isEmpty)
        XCTAssertEqual(home([alex, sam, jo], race(.time, [alex, sam])).racers(on: now), [alex, sam])
        XCTAssertFalse(home([alex, sam, jo], race(.time, [alex, sam])).races(jo, on: now))
        XCTAssertTrue(home([alex, sam], race(.time, [alex, sam, jo])).racers(on: now).isEmpty, "this phone may not see one of them")
        let two = race(.time, challenges: true, [alex, sam])
        XCTAssertEqual(home([alex, sam, jo], two).pair(on: now), [alex, sam])
        XCTAssertTrue(home([alex, sam, jo], race(.time, challenges: true, [alex, sam, jo])).pair(on: now).isEmpty, "challenges are for two")
        XCTAssertTrue(home([alex, sam], race(.time, [alex, sam])).pair(on: now).isEmpty)
        XCTAssertEqual(home([alex, sam], two).prize(for: now), 0, "no prize, no word about one")
        let month = home([alex, sam, jo], two).current([ride("a", jo, "2030-04-10T13:00:00Z", minutes: 60, miles: 9)], at: now)
        XCTAssertEqual(Set(month.ranked), [alex, sam])
        XCTAssertTrue(month.winners.isEmpty)
    }

    /// The bike has the same rides and the same expectations, in RaceTest.whatARaceCounts.
    func testWhatARaceCounts() {
        let day = "2030-04-10T13:00:00Z", now = at("2030-04-10T13:00:01Z")
        let rides = [ride("a", alex, day, minutes: 30, miles: 9.004, zone: 3), ride("b", sam, day, minutes: 25, miles: 4.004, zone: 1),
                     ride("c", sam, day, minutes: 20, miles: 4.004, zone: 1)]
        let expected: [(RaceRules.Counts, Int64, Int64, String)] = [
            (.distance, 900, 801, "0.99 mi"), (.calories, 215, 322, "107 cal"), (.time, 1800, 2700, "15 min"),
            (.rides, 1, 2, "1 ride"), (.points, 3000, 2250, "7.5 pts"), (.move, 0, 0, "0 cal")]
        XCTAssertEqual(expected.map(\.0), RaceRules.Counts.allCases)
        for (counts, first, second, lead) in expected {
            let month = home([alex, sam], race(counts, [alex, sam])).current(rides, at: now)
            XCTAssertEqual(month.total(alex), first, counts.rawValue)
            XCTAssertEqual(month.total(sam), second, counts.rawValue)
            XCTAssertEqual(month.winners, first == second ? [] : [first > second ? alex : sam])
            XCTAssertEqual(month.marginText, lead)
            XCTAssertEqual(month.gapText(for: first >= second ? sam : alex), lead)
        }
    }

    func testRideTimeIsSaidAsOnTheBike() {
        XCTAssertEqual([40, 45 * 60, 3 * 3600, 43_685, 3_600_060].map { RideTime.text(seconds: $0) }, ["40 s", "45 min", "3 h", "12 h 8 min", "1,000 h 1 min"])
        XCTAssertEqual(RideTime.lead(3 * 3600 + 10, 2 * 3600 + 59 * 60 + 50), 60, "3 h and 2 h 59 min stand there")
        XCTAssertEqual(RideTime.lead(13_967, 13_920), 47)
        XCTAssertEqual(RideTime.lead(90, 40), 50)
    }

    func testFinishedMonthsBackToTheFirstRide() {
        let rides = [ride("a", alex, "2030-02-04T13:00:00Z", minutes: 20, miles: 5, zone: 3), ride("b", sam, "2030-02-05T13:00:00Z", minutes: 20, miles: 5),
                     ride("c", alex, "2030-04-04T12:00:00Z", minutes: 20, miles: 5, zone: 3), ride("d", sam, "2030-05-01T04:59:00Z", minutes: 20, miles: 7),
                     ride("f", alex, "2030-05-01T05:00:00Z", minutes: 20, miles: 5, zone: 3)]
        let now = at("2030-05-02T13:00:00Z")
        let months = Prize.Standings(rides: rides, settings: home([alex, sam], race(.distance, [alex, sam])), now: now).completed
        XCTAssertEqual(months.map(\.start), ["2030-04", "2030-03", "2030-02"].map(Prize.parseStart))
        XCTAssertEqual(months.map(\.winners), [[sam], [], [alex, sam]])
        XCTAssertTrue(months.allSatisfy { $0.complete && $0.dollars.values.allSatisfy { $0 == 0 } })
        let points = Prize.Standings(rides: rides, settings: home([alex, sam], race(.points, [alex, sam])), now: now).completed
        XCTAssertEqual(points[0].winners, [alex], "with points the sensor decides")
    }

    /// A month raced by one rule stays as it was when the next month has another one.
    func testEveryMonthHasItsOwnRule() {
        let race = RaceRules(rules: [RaceRules.rule(.points, from: "2030-04", challenges: false, dollars: 0), RaceRules.rule(.distance, from: "2030-02", dollars: 90),
                                     RaceRules.rule(nil, from: "2030-05"), RaceRules.rule(.rides, from: "2030-07", percent: ["a1": 50])], riders: ["a1", "b2"])
        XCTAssertEqual(race.rules.map { $0.from?.description }, ["2030-02", "2030-04", "2030-05", "2030-07"])
        let rides = ["01", "02", "03", "04", "05", "06", "07"].flatMap { month in
            [ride("a" + month, alex, "2030-\(month)-04T13:00:00Z", minutes: 20, miles: 9, zone: 1), ride("b" + month, sam, "2030-\(month)-05T13:00:00Z", minutes: 20, miles: 5, zone: 5)]
        }
        let settings = home([alex, sam], race), now = at("2030-08-02T13:00:00Z")
        let months = Prize.Standings(rides: rides, settings: settings, now: now).completed
        XCTAssertEqual(months.map(\.start), ["2030-07", "2030-04", "2030-03", "2030-02"].map(Prize.parseStart), "nobody raced in January, May or June")
        XCTAssertEqual(months.map(\.scoring), [.rides, .points, .distance, .distance])
        XCTAssertEqual(months.map(\.winners), [[alex, sam], [sam], [alex], [alex]], "half of one ride is one, half up")
        XCTAssertEqual(Prize.totals(months), [alex: 50 + 0 + 180, sam: 50])
        XCTAssertTrue(settings.racers(on: at("2030-01-15T13:00:00Z")).isEmpty)
        XCTAssertTrue(settings.racers(on: at("2030-06-15T13:00:00Z")).isEmpty)
        XCTAssertEqual(settings.racers(on: now), [alex, sam])
        XCTAssertEqual(settings.prize(for: at("2030-03-15T13:00:00Z")), 90)
        XCTAssertEqual(settings.prize(for: at("2030-04-15T13:00:00Z")), 0)
        XCTAssertEqual(race.first(.rides, from: .init("2030-03")!)?.description, "2030-07")
        XCTAssertNil(race.first(.move, from: .init("2030-03")!))
    }

    func testAPercentageCountsBeforeTheBonus() {
        var month = home([alex, sam], RaceRules(rules: [RaceRules.rule(.distance, percent: ["a1": 95])])).current([
            ride("a", alex, "2030-04-10T13:00:00Z", minutes: 60, miles: 10.01), ride("b", sam, "2030-04-10T13:00:00Z", minutes: 60, miles: 9.5)], at: at("2030-04-10T18:00:00Z"))
        XCTAssertEqual(month.total(alex), 951, "1001 × 0.95 = 950.95")
        XCTAssertEqual(month.scoreText(alex), "9.51 mi")
        XCTAssertEqual(month.winners, [alex])
        XCTAssertEqual(month.margin, 16.09344, accuracy: 0.0001)
        month.bonus = [alex: 100]
        XCTAssertEqual(month.total(alex), 1051)
    }

    /// A week goes by its Monday's month, also when a new month begins in it.
    func testWeeksHaveChallengesByTheMonthOfTheirMonday() {
        let race = RaceRules(rules: [RaceRules.rule(.distance, from: "2030-02"), RaceRules.rule(.time, from: "2030-04", challenges: false),
                                     RaceRules.rule(.points, from: "2030-05")], challengesFrom: Challenges.civilDay(2030, 2, 11))
        func has(_ month: Int, _ day: Int) -> Bool { race.hasChallenges(Challenges.civilDay(2030, month, day)) }
        XCTAssertEqual([has(1, 28), has(2, 4), has(2, 11), has(3, 25), has(4, 1), has(4, 29), has(5, 6)], [false, false, true, true, false, false, true])
        let settings = home([alex, sam], race)
        XCTAssertEqual(settings.pair(on: at("2030-04-03T13:00:00Z")), [])
        XCTAssertEqual(settings.pair(on: at("2030-05-07T13:00:00Z")), [alex, sam])
        XCTAssertTrue(settings.pair(on: at("2030-05-02T13:00:00Z")).isEmpty, "that week began in April")
        // The archive passes over the weeks without any.
        let rides = [ride("a", alex, "2030-02-01T13:00:00Z", minutes: 20, miles: 9)]
        let past = Challenges.past(rides: rides, now: at("2030-05-14T13:00:00Z"), race: race, members: [alex, sam])
        XCTAssertEqual(past.first?.week.monday, Challenges.civilDay(2030, 5, 6))
        XCTAssertEqual(past[1].week.monday, Challenges.civilDay(2030, 3, 25))
        XCTAssertEqual(past.last?.week.monday, Challenges.civilDay(2030, 2, 11))
        // Without a first week of their own they begin with the first ride.
        let free = Challenges.past(rides: rides, now: at("2030-02-20T13:00:00Z"), race: .init(counts: .time, challenges: true), members: [alex, sam])
        XCTAssertEqual(free.map(\.week.monday), [Challenges.civilDay(2030, 2, 11), Challenges.civilDay(2030, 2, 4), Challenges.civilDay(2030, 1, 28)])
    }

    func testChallengesPayInARaceForMilesOrPoints() {
        // Both ride every day of a week, so that a co-op of any kind is done.
        let days = (8...14).flatMap { day in [alex, sam].map { ride("\($0.id)\(day)", $0, String(format: "2030-04-%02dT13:00:00Z", day), minutes: 90, miles: 30, zone: 4) } }
        let before = (1...28).flatMap { day in [alex, sam].map { ride("\($0.id)m\(day)", $0, String(format: "2030-03-%02dT13:00:00Z", day), minutes: 20, miles: 5, zone: 3) } }
        let now = at("2030-04-20T13:00:00Z")
        func bonus(_ rules: RaceRules) -> [Rider: Int64] { home([alex, sam], rules).current(days + before, at: now).bonus }
        XCTAssertFalse(bonus(race(.points, challenges: true, [alex, sam])).isEmpty)
        XCTAssertTrue(bonus(race(.points, [alex, sam])).isEmpty)
        XCTAssertFalse(bonus(race(.distance, challenges: true, [alex, sam])).isEmpty)
        for none in [RaceRules.Counts.time, .calories, .rides, .move] { XCTAssertTrue(bonus(race(none, challenges: true, [alex, sam])).isEmpty, none.rawValue) }
    }

    func testWhatAServerMaySend() throws {
        func settings(_ json: String) throws -> HouseholdSettings {
            try JSONDecoder().decode(CompanionRides.Page.Settings.self, from: Data(json.utf8)).resolve(for: [alex, sam])
        }
        // Without months one rule goes back to the first ride.
        XCTAssertEqual(try settings(#"{"race":{"counts":"calories","challenges":true,"riders":["a1","b2"]}}"#).race, race(.calories, challenges: true, [alex, sam]))
        XCTAssertEqual(try settings(#"{"race":{"counts":"rides","riders":["a1","b2"]}}"#).race, race(.rides, [alex, sam]))
        for nothing in [#"{}"#, #"{"race":null}"#, #"{"race":"distance"}"#, #"{"race":{"counts":7,"riders":["a1","b2"]}}"#, #"{"race":{"counts":"distance","months":[]}}"#,
                        #"{"race":{"counts":"socks","challenges":true,"riders":["a1","b2"]}}"#, #"{"race":{"months":[{"from":"2030-02","counts":"socks"}]}}"#] {
            XCTAssertEqual(try settings(nothing).race, .off, nothing)
        }
        let full = try settings(#"""
        {"goalMinutes": {"a1": 120, "b2": "many", "zz": 5},
         "race": {"counts": "move", "challenges": false, "riders": ["a1", "b2"], "challengesFrom": "2030-02-11",
                  "months": [{"from": "2030-04", "counts": "move", "challenges": false, "dollars": 100, "percent": {"b2": 90, "a1": 100, "zz": 0}},
                             {"from": "2030-02", "counts": "distance", "challenges": true, "dollars": 100, "percent": {}},
                             {"from": "soon", "counts": "rides"}, 7, {"from": "2030-06", "counts": "socks", "dollars": 100}]},
         "move": [{"rider": "a1", "month": "2030-04", "calories": 8039, "at": 1902700800123}, {"rider": "zz", "month": "2030-04", "calories": 5, "at": 1},
                  {"rider": "b2", "month": "2030-04", "calories": 0, "at": 1902700800123}, {"rider": "b2"}],
         "funds": {"a1": {"name": "New shoes", "target": 200}, "b2": {"name": "", "target": 0}, "zz": 4},
         "club": {"name": "Example Cycle Club", "url": "https://club.example.org"}}
        """#)
        XCTAssertEqual(full.goalMinutes, [alex: 120])
        XCTAssertEqual(full.race, RaceRules(rules: [RaceRules.rule(.distance, from: "2030-02"), RaceRules.rule(.move, from: "2030-04", challenges: false, percent: ["b2": 90]),
                                                    RaceRules.rule(nil, from: "2030-06", challenges: false)], riders: ["a1", "b2"], challengesFrom: Challenges.civilDay(2030, 2, 11)))
        XCTAssertEqual(full.move.totals, [MoveMonths.Total(rider: alex, month: "2030-04", calories: 8_039, read: Date(timeIntervalSince1970: 1_902_700_800.123))!])
        XCTAssertEqual(full.fundName, [alex: "New shoes"])
        XCTAssertEqual(full.fundTarget, [alex: 200])
        XCTAssertEqual(full.club, HouseholdClub(name: "Example Cycle Club", url: "https://club.example.org"))
        XCTAssertEqual(try JSONDecoder().decode(HouseholdSettings.self, from: JSONEncoder().encode(full)), full, "and from this phone's own copy")
        // Nobody saves for a prize that isn't there, and a page that isn't a web page isn't a club.
        let plain = try settings(#"{"race":{"counts":"distance","riders":["a1","b2"]},"funds":{"a1":{"name":"New shoes","target":200}},"club":{"name":"X","url":"javascript:1"}}"#)
        XCTAssertTrue(plain.fundName.isEmpty)
        XCTAssertNil(plain.club)
    }

    /// A build with a household of its own races by the rules it came with until its server sends some.
    func testASeedSuppliesTheRules() throws {
        let me = try JSONDecoder().decode(GymMe.self, from: Data(#"{"user":{},"version":1,"profiles":[{"key":"alex","name":"Alex"},{"key":"sam","name":"Sam"}]}"#.utf8))
        let directory = try HouseholdDirectory(account: me, address: CompanionAddress(TestHome.server))
        XCTAssertTrue(directory.isOwn && directory.ridesFromCloud)
        XCTAssertEqual(directory.ownRace, TestHome.seed.race)
        let household = HouseholdSettings(directory.riders, directory.ownRace)
        XCTAssertEqual(household.racers(on: at("2026-12-15T12:00:00Z")), [.alex, .sam])
        XCTAssertEqual(household.pair(on: at("2027-02-15T12:00:00Z")), [.alex, .sam])
        XCTAssertEqual(household.scoring(for: at("2026-04-15T12:00:00Z")), .distance)
        XCTAssertEqual(household.scoring(for: at("2027-02-15T12:00:00Z")), .move)
        XCTAssertEqual(household.prize(for: at("2027-02-15T12:00:00Z")), 50)
        XCTAssertEqual(household.prize(for: at("2026-02-15T12:00:00Z")), 0, "before it began")
        // Another server, or the same people signed in with a key, are another household.
        XCTAssertEqual(try HouseholdDirectory(account: me, address: CompanionAddress("https://other.example.org")).ownRace, .off)
        XCTAssertFalse(try HouseholdDirectory(account: me, address: CompanionAddress(TestHome.server), accessID: UUID()).isOwn)
        HouseholdSeed.use(nil)
        let clean = try HouseholdDirectory(account: me, address: CompanionAddress(TestHome.server))
        XCTAssertFalse(clean.isOwn || clean.ridesFromCloud)
        XCTAssertNil(clean.coachAddress)
        XCTAssertNil(Rider(rawValue: "Alex"))
    }

    func testARaceCanBeginInAnotherMonth() {
        let race = RaceRules(rules: [RaceRules.rule(.distance, from: "2030-02"), RaceRules.rule(.points, from: "2030-04")])
        XCTAssertEqual(race.starting(in: .init("2030-03")!).rules.map { $0.from?.description }, ["2030-03", "2030-04"])
        XCTAssertEqual(race.starting(in: .init("2030-05")!).rules, [RaceRules.rule(.points, from: "2030-05")])
        XCTAssertEqual(race.starting(in: .init("2029-12")!).rules.map(\.counts), [.distance, .points])
        XCTAssertEqual(race.starting(in: .init("2030-02")!), race)
    }
}
