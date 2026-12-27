import XCTest
@testable import GymCore

final class RideTests: XCTestCase {
    private let alex = Person(key: "alex", name: "Alex", color: 0x59D7AE), sam = Person(key: "sam", name: "Sam", color: 0xFCA65B)
    private var people: [Person] { [alex, sam] }
    private let calendar = HouseholdCalendar(zone: TimeZone(identifier: "Europe/London")!)

    private func at(_ text: String) -> Date { GymDates.moment(text)! }
    /// A ride of whole minutes at a sensible speed. `hard` of them are in zone 3 and the rest in zone 1.
    private func ride(_ id: String, _ rider: Person, _ minutes: Int64, _ end: String, miles: Double = 5, hard: Int64? = nil) -> Ride {
        Ride(id: id, rider: rider.key, completedAt: at(end), durationMs: minutes * 60_000, measuredMs: minutes * 60_000,
             workJoules: Double(minutes) * 60 * 120, distanceMeters: miles * Distance.metersPerMile,
             zoneMs: hard.map { [(minutes - $0) * 60_000, 0, $0 * 60_000, 0, 0] })
    }
    private func book(_ rides: [Ride], dollars: Int? = nil, from month: String? = nil) -> RideBook {
        RideBook(rides: rides.sorted { $0.completedAt > $1.completedAt }, calendar: calendar, monthlyDollars: dollars,
                 firstPrizeMonth: month.flatMap(calendar.month))
    }

    // MARK: One ride

    func testFiguresComeFromReadingsOnly() {
        let good = ride("a", alex, 30, "2031-02-03T18:00:00Z")
        XCTAssertEqual(good.averageWatts!, 120, accuracy: 0.001)
        XCTAssertEqual(good.calories!, 215.1, accuracy: 0.1)
        XCTAssertEqual(good.start, at("2031-02-03T17:30:00Z"))
        var wrong = good
        wrong.measuredMs = nil
        XCTAssertNil(wrong.meters); XCTAssertNil(wrong.calories)
        wrong = good
        wrong.distanceMeters = 200_000
        XCTAssertNil(wrong.meters)
        wrong.workJoules = 9_000_000
        XCTAssertNil(wrong.work)
    }

    func testZonePoints() {
        // 30 seconds in zone 2 and 15 in zone 4 are 0.875 points, rounded once.
        XCTAssertEqual(ZonePoints.of([0, 30_000, 0, 15_000, 0], durationMs: 45_000), 88)
        XCTAssertEqual(ZonePoints.of([60_000, 60_000, 60_000, 60_000, 60_000], durationMs: 300_000), 725)
        XCTAssertEqual(ZonePoints.of([60_000, 0, 0, 0, 0], durationMs: 50_000), 0, "more time in zones than the ride had")
        XCTAssertEqual(ZonePoints.of([-1, 0, 0, 0, 0], durationMs: 50_000), 0)
        XCTAssertEqual(ZonePoints.of([1, 2], durationMs: 50_000), 0)
        XCTAssertEqual(ZonePoints.of(nil, durationMs: 50_000), 0)
    }

    func testMilesAsText() {
        XCTAssertEqual(Distance.text(hundredths: 5), "0.05")
        XCTAssertEqual(Distance.text(hundredths: 4120), "41.20")
        XCTAssertEqual(Distance.text(hundredths: 12_345), "123.5")
    }

    // MARK: The list from the server

    private struct Pages: GymTransport {
        let pages: [String]
        func answer(to request: URLRequest) async throws -> (data: Data, status: Int) {
            let offset = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "offset" }!.value!
            return (Data(pages[offset == "0" ? 0 : 1].utf8), 200)
        }
    }
    private func item(_ id: String, _ rider: String) -> String {
        #"{"id": "\#(id)", "rider": "\#(rider)", "completedAt": "2031-02-03T18:00:00.000Z", "durationMs": 600000}"#
    }
    private func read(_ pages: String...) async throws -> RideBook {
        let client = GymClient(address: try ServerAddress("gym.example.org"), key: nil, transport: Pages(pages: pages))
        return try await client.rides(for: Household(people: people, owner: alex, zone: calendar.zone), now: at("2031-02-10T00:00:00Z"))
    }

    func testEveryPageIsRead() async throws {
        let settings = #""settings": {"monthlyDollars": 25, "prizeStartMonth": "2031-02", "goalMinutes": {"alex": 90, "sam": 0}, "fundName": {}, "fundTarget": {}}"#
        let book = try await read(#"{"total": 3, "offset": 0, \#(settings), "items": [\#(item("a", "alex")), \#(item("b", "stranger"))]}"#,
                                  #"{"total": 3, "offset": 2, "items": [\#(item("c", "sam"))]}"#)
        XCTAssertEqual(Set(book.rides.map(\.id)), ["a", "c"])
        XCTAssertEqual(book.goalMinutes, ["alex": 90])
        XCTAssertEqual(book.prize(for: calendar.month("2031-01")!), 0)
        XCTAssertEqual(book.prize(for: calendar.month("2031-02")!), 25)
    }

    func testAListThatChangesWhileItIsReadIsRefused() async {
        for second in [#"{"total": 4, "offset": 1, "items": [\#(item("b", "sam"))]}"#, #"{"total": 3, "offset": 1, "items": []}"#] {
            do {
                _ = try await read(#"{"total": 3, "offset": 0, "items": [\#(item("a", "alex"))]}"#, second)
                XCTFail("Half a list looked like a whole one")
            } catch { XCTAssertEqual(error as? GymError, .unreadable("ride list")) }
        }
    }

    func testAnEmptyList() async throws {
        let book = try await read(#"{"total": 0, "offset": 0, "items": []}"#)
        XCTAssertTrue(book.rides.isEmpty)
        XCTAssertNil(book.monthlyDollars)
        let race = Race(book, people: people, now: at("2031-02-10T00:00:00Z"))
        XCTAssertTrue(race.past.isEmpty)
        XCTAssertTrue(race.current.leaders.isEmpty)
        XCTAssertNil(Challenges(book, people: people))
    }

    // MARK: Months

    func testMonthsFollowTheHouseholdsClock() {
        // 23:30 UTC on the last day of June is already July in London.
        let race = Race(book([ride("a", alex, 20, "2031-06-30T23:30:00Z", hard: 10), ride("b", sam, 20, "2031-06-30T22:30:00Z", hard: 10)]),
                        people: people, now: at("2031-07-10T12:00:00Z"))
        XCTAssertEqual(race.current.score("alex")?.riding, 1500)
        XCTAssertEqual(race.current.score("sam")?.riding, 0)
        XCTAssertEqual(race.past.count, 1)
        XCTAssertEqual(race.past[0].leaders, [sam])
        XCTAssertTrue(race.past[0].isOver)
        XCTAssertEqual(calendar.daysLeft(until: calendar.month(of: at("2031-07-10T12:00:00Z")).end, from: at("2031-07-10T12:00:00Z")), 21)
    }

    func testAPrizeIsSplitAndOnlyComesFromTheServer() {
        let rides = [ride("a", alex, 20, "2031-02-03T18:00:00Z", hard: 10), ride("b", sam, 20, "2031-02-03T19:00:00Z", hard: 10)]
        let later = at("2031-03-20T12:00:00Z")
        XCTAssertEqual(Race(book(rides), people: people, now: later).won("alex"), 0)
        XCTAssertEqual(Race(book(rides, dollars: 25, from: "2031-03"), people: people, now: later).won("alex"), 0, "the prize began later")
        let race = Race(book(rides, dollars: 25, from: "2031-01"), people: people, now: later)
        XCTAssertEqual(race.past[0].leaders.count, 2)
        XCTAssertEqual(race.won("alex"), 12)
        XCTAssertEqual(race.current.won("alex"), 0, "nobody wins a month that isn't over")
    }

    func testStandingInWords() {
        let rides = [ride("a", alex, 20, "2031-02-03T18:00:00Z", hard: 10), ride("b", sam, 20, "2031-02-04T18:00:00Z", hard: 20)]
        let month = Race(book(rides), people: people, now: at("2031-02-05T12:00:00Z")).current
        XCTAssertEqual(month.scores.map(\.person), [sam, alex])
        XCTAssertEqual(month.standing(of: "sam"), "You lead by 5 points.")
        XCTAssertEqual(month.standing(of: "alex"), "You’re 5 points behind Sam.")
    }

    // MARK: Challenges

    /// Four weeks of the same riding, then the week that is asked about.
    private func usual(_ extra: [Ride]) -> Challenges {
        let weeks = ["2031-01-06", "2031-01-13", "2031-01-20", "2031-01-27"]
        let rides = weeks.flatMap { [ride("a" + $0, alex, 120, $0 + "T18:00:00Z", miles: 30), ride("s" + $0, sam, 60, $0 + "T19:00:00Z", miles: 15)] }
        return Challenges(book(rides + extra), people: people)!
    }
    private let monday = "2031-02-03T12:00:00Z"

    func testTheSameThreeForEverybody() {
        XCTAssertEqual(calendar.weekName(calendar.week(of: at(monday)).start), "2031-W06")
        XCTAssertEqual(Challenges.seed("2031-W06"), Challenges.seed("2031-W06"))
        XCTAssertNotEqual(Challenges.seed("2031-W06"), Challenges.seed("2031-W07"))
        let week = usual([]).week(of: at(monday), now: at(monday))
        XCTAssertEqual(week.progress.map(\.challenge.kind), [.together, .against, .together])
        let more = usual([ride("x", alex, 90, "2031-02-04T18:00:00Z")]).week(of: at(monday), now: at("2031-02-05T12:00:00Z"))
        XCTAssertEqual(week.progress.map(\.challenge), more.progress.map(\.challenge), "riding this week doesn't move this week's targets")
        var drawn = Set<String>()
        for number in 1...52 { drawn.formUnion(Challenges.draw("2031-W\(number)", hearts: true)) }
        XCTAssertEqual(drawn, Set(Challenges.togetherTypes + Challenges.againstTypes + ["wild-zone", "wild-streak"]))
        for number in 1...52 { XCTAssertEqual(Challenges.draw("2031-W\(number)", hearts: false)[2], "wild-streak") }
    }

    func testWhoeverRidesLessCanStillWin() {
        let challenges = usual([ride("x", alex, 130, "2031-02-04T18:00:00Z"), ride("y", sam, 90, "2031-02-05T18:00:00Z")])
        let types = ["coop-minutes", "h2h-minutes", "wild-streak"]
        let open = challenges.week(of: at(monday), now: at("2031-02-06T12:00:00Z"), types: types)
        XCTAssertEqual(open.progress[0].challenge.title, "Ride 200 minutes together")     // 180 minutes and a tenth more, in fives
        XCTAssertEqual(open.progress[0].outcome, .done)
        XCTAssertEqual(open.progress[1].line, "Alex 108% · Sam 150%")
        XCTAssertEqual(open.progress[1].state, "Sam leads")
        XCTAssertEqual(open.progress[2].line, "Alex 1/2 · Sam 1/2")
        XCTAssertEqual(open.rewards, [Challenges.Reward(person: "alex", points: 500, at: at("2031-02-05T18:00:00Z")),
                                      Challenges.Reward(person: "sam", points: 500, at: at("2031-02-05T18:00:00Z"))])
        let over = challenges.week(of: at(monday), now: at("2031-02-10T00:00:00Z"), types: types)
        XCTAssertEqual(over.progress[1].outcome, .won("sam"))
        XCTAssertEqual(over.progress[2].outcome, .missed)
        XCTAssertEqual(over.rewards.last?.points, 1000)
        XCTAssertEqual(Challenges.record([over]), .init(wins: ["sam": 1], ties: 0, done: 1, together: 2))
    }

    func testShortRidesAddUpToOneDay() {
        let rides = [ride("a", alex, 6, "2031-02-03T08:00:00Z", miles: 1), ride("b", alex, 5, "2031-02-03T18:00:00Z", miles: 1), ride("c", alex, 9, "2031-02-04T18:00:00Z", miles: 1),
                     ride("d", alex, 10, "2031-02-05T18:00:00Z", miles: 1), ride("e", alex, 10, "2031-02-06T18:00:00Z", miles: 1)]
        let week = Challenges(book(rides), people: people)!.week(of: at(monday), now: at("2031-02-07T12:00:00Z"), types: ["coop-days", "h2h-days", "wild-streak"])
        XCTAssertEqual(week.progress[1].line, "Alex 3 · Sam 0")
        XCTAssertEqual(week.progress[2].figures["alex"], "2 in a row")
    }

    func testBonusesCountInTheRaceOnceAndOnlyForTwo() {
        let rides = [ride("a", alex, 60, "2031-02-04T18:00:00Z"), ride("b", sam, 80, "2031-02-05T18:00:00Z")]
        let now = at("2031-02-28T12:00:00Z")
        let two = Race(book(rides), people: people, now: now).current
        let paid = Challenges(book(rides), people: people)!.rewards(until: now)
        XCTAssertFalse(paid.isEmpty)
        XCTAssertEqual(two.scores.reduce(0) { $0 + $1.bonus }, paid.reduce(0) { $0 + $1.points })
        let three = Race(book(rides), people: people + [Person(key: "kai", name: "Kai", color: 0)], now: now).current
        XCTAssertEqual(three.scores.reduce(0) { $0 + $1.bonus }, 0)
    }

    // MARK: Weeks and groups

    func testAWeekOfBoth() {
        let summary = GymSummary(dashboard: GymDashboard(days: [GymDay(date: "2031-02-03", volume: 900, workouts: 1), GymDay(date: "2031-02-02", volume: 500, workouts: 1)]),
                                 streak: GymStreak(currentWeeks: 4), totals: GymTotals())
        let rides = [ride("a", alex, 30, "2031-02-05T18:00:00Z"), ride("b", alex, 30, "2031-02-02T18:00:00Z"), ride("c", sam, 30, "2031-02-05T18:00:00Z")]
        let week = ActiveWeek("alex", summary: summary, book: book(rides), calendar: calendar, now: at("2031-02-06T12:00:00Z"))
        XCTAssertEqual(week.lifts, [1, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(week.rides, [0, 0, 1, 0, 0, 0, 0])
        XCTAssertEqual(week.pounds, 900)
        XCTAssertEqual(week.rideMinutes, 30)
        XCTAssertEqual(week.activeDays, 2)
    }

    func testGroupsByMonth() {
        let rides = book([ride("a", alex, 30, "2031-03-01T00:00:00Z"), ride("b", alex, 30, "2031-02-28T23:59:59Z"), ride("c", alex, 30, "2031-02-01T00:00:00Z")]).rides
        let groups = DatedGroup.by(calendar.month(of:), rides, date: \.completedAt)
        XCTAssertEqual(groups.map { $0.items.map(\.id) }, [["a"], ["b", "c"]])
    }
}
