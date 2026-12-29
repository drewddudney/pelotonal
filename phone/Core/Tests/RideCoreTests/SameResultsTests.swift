import XCTest
@testable import RideCore

/// The race used to be written into the app: miles, then heart-zone points, then the red Move ring with one rider's
/// percentage, a prize every month and challenges from a given Monday. Fixtures/race.txt is what that version answered for
/// the made-up rides below. The same rules, read from a home's settings, have to give every number and word of it.
final class SameResultsTests: HomeTestCase {
    func testTheRulesFromSettingsGiveWhatTheFixedOnesGave() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/race.txt")
        let expected = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
        let race = RaceRules(rules: [RaceRules.rule(.distance, from: "2026-10"), RaceRules.rule(.points, from: "2026-12"),
                                     RaceRules.rule(.move, from: "2027-02", percent: ["alex": 90])],
                             challengesFrom: Challenges.civilDay(2026, 10, 12))
        let lines = (1...2).flatMap { GeneratedRides(seed: $0, riders: [.alex, .sam]).report(race) }
        XCTAssertGreaterThan(lines.count, 400)
        for (line, wanted) in zip(lines, expected) where line != wanted { return XCTFail("\n\(line)\nused to be\n\(wanted)") }
        XCTAssertEqual(lines.count, expected.count)
    }
}

/// Seven months of made-up rides with everything that can go wrong with one, and the calories two iPhones sent for them.
private struct GeneratedRides {
    let seed: UInt64, riders: [Rider]
    var rides: [HouseholdRide] = []
    var totals: [MoveMonths.Total] = []

    init(seed: Int, riders: [Rider]) {
        self.seed = UInt64(seed)
        self.riders = riders
        var random = Challenges.Rng(UInt64(seed) &* 7_919)
        let start = Challenges.startMs(Challenges.civilDay(2026, 9, 20))
        for n in 0..<260 {
            let rider = riders[random.pick(2)], minutes = 4 + random.pick(70), odd = random.pick(20)
            let at = start + Int64(random.pick(218 * 24 * 60)) * 60_000 + Int64(random.pick(60_000))
            let ms = Int64(minutes) * 60_000 + Int64(random.pick(60_000)), watts = Double(60 + random.pick(160))
            var zones: [Int64]?
            if random.pick(5) > 0 {
                let part = ms / 10
                zones = [part, part * Int64(1 + random.pick(2)), part * Int64(1 + random.pick(3)), part * Int64(random.pick(2)), Int64(random.pick(40_000))]
            }
            if odd == 1 { zones = [ms, ms, 0, 0, 0] }          // more than the ride was long
            let meters = Double(ms) / 1000 * Distance.speedMph(watts: watts) * 0.44704
            rides.append(HouseholdRide(
                id: odd == 2 ? "ride-\(max(0, n - 3))" : "ride-\(n)", rider: rider, mode: odd == 3 ? "class" : "free",
                completedAt: Date(timeIntervalSince1970: Double(at) / 1000), durationMs: ms, measuredMs: odd == 4 ? 0 : ms,
                workJoules: watts * Double(ms) / 1000, distanceMeters: odd == 5 ? meters * 90 : meters, zoneMs: zones,
                estimatedPoints: zones == nil && odd > 12 ? Int64(100 + random.pick(4_000)) : nil))
        }
        for month in ["2027-02", "2027-03", "2027-04"] {
            let first = Challenges.YearMonth(month)!, end = Challenges.startMs(first.plusMonths(1).firstDay)
            for rider in riders {
                var calories = Int64(2_000 + random.pick(6_000))
                for day in stride(from: 1, through: 34, by: 3) {
                    // Now and then a phone stays away for the rest of the month.
                    if random.pick(40) == 0 { break }
                    calories += Int64(random.pick(2_000))
                    let read = Swift.min(Challenges.startMs(first.firstDay + day), end + Int64(4 + random.pick(20)) * 3_600_000) + Int64(random.pick(3_600_000))
                    if let total = MoveMonths.Total(rider: rider, month: month, calories: calories, read: Date(timeIntervalSince1970: Double(read) / 1000)) {
                        totals.append(total)
                    }
                }
            }
        }
    }

    func report(_ race: RaceRules) -> [String] {
        var lines: [String] = []
        for (month, day) in [(10, 1), (10, 14), (11, 1), (11, 23), (12, 2), (12, 31), (13, 8), (14, 1), (14, 17), (15, 1), (15, 19), (16, 2), (16, 20)] {
            let now = Challenges.date(Challenges.startMs(Challenges.civilDay(2026 + (month - 1) / 12, (month - 1) % 12 + 1, day)) + Int64(seed) * 7 * 3_600_000)
            let seen = totals.filter { $0.read <= now }, known = rides.filter { $0.completedAt! <= now }
            let settings = HouseholdSettings(riders, race, move: seen)
            lines.append("== \(seed) \(Challenges.ms(now)) \(known.count)")
            let all = Prize.Standings(rides: known, settings: settings, now: now)
            lines.append("current " + describe(all.current, now))
            for month in all.completed { lines.append("month " + describe(month, now)) }
            let since = Challenges.date(Challenges.ms(now) - 50 * 86_400_000)
            let later = Prize.Standings(rides: known, settings: settings, now: now, since: since, pendingMoveMonths: all.pendingMoveMonths)
            lines.append("since " + (later.completed.map { "\(Challenges.ms($0.start)) \($0.complete) \(names($0.winners))" }).joined(separator: ", "))
            let totals = Prize.totals(all.completed)
            lines.append("won " + riders.map { "\(totals[$0] ?? 0)" }.joined(separator: " ") + ", \(Prize.daysLeft(now: now)) days left")

            let weeks = Challenges.overview(rides: known, now: now, race: race, members: riders)
            lines.append("bonus " + riders.map { "\(weeks.bonus[$0] ?? 0)" }.joined(separator: " "))
            for result in [weeks.current] + weeks.past { lines.append("week " + describe(result, settings, now)) }
            lines += Challenges.notes(monday: Challenges.mondayOf(Challenges.ms(now)), rides: Challenges.rides(known), riders: riders.map(\.id),
                                      now: Challenges.ms(now), includeSamples: false, race: race).map { "note \($0)" }
        }
        var heard = MoveMonths()
        for total in totals.sorted(by: { $0.read < $1.read }) {
            if let alert = heard.overtaking(total, riders: riders, race: race) { lines.append("alert \(alert.id): \(alert.title). \(alert.body)") }
            heard.merge([total])
        }
        return lines.map { $0.replacingOccurrences(of: "\n", with: " ") }
    }

    private func names(_ list: [Rider]) -> String { list.map(\.name).joined(separator: "+") }

    private func describe(_ month: Prize.Month, _ now: Date) -> String {
        let people = riders.map { rider in
            "\(rider.name) \(month.total(rider)) \(month.bonusScore(rider)) \(month.gap(for: rider)) \(month.dollars[rider] ?? 0) "
                + "\"\(month.totalText(rider))\" \"\(month.scoreText(rider))\" \"\(month.gapText(for: rider))\" "
                + "\(month.points[rider] ?? 0) \(month.burned[rider] ?? 0) \(month.duration[rider] ?? 0) \(month.rides[rider] ?? 0)"
        }
        return "\(Challenges.ms(month.start)) \(month.scoring) \(month.complete) won \(names(month.winners)) by \"\(month.marginText)\" "
            + "waiting \(names(month.waiting(at: now))) " + people.joined(separator: " | ")
    }

    private func describe(_ result: Challenges.Result, _ settings: HouseholdSettings, _ now: Date) -> String {
        let scores = result.progress.map { score in
            "\(score.challenge.type) \(score.challenge.title): \(score.challenge.detail) \(score.challenge.target) \(score.status) \(score.leader) \(score.winner) "
                + "\(score.doneAt) \(score.percent) \(riders.map { "\(score.values[$0.id] ?? 0)" }.joined(separator: " ")) \(score.line) \(score.state) "
                + "\(settings.pays(score, in: result.week, now: now))"
        }
        let paid = result.rewards.map { "\($0.rider) \($0.bonus) \($0.at)" }
        return ([result.id] + scores + paid).joined(separator: " | ")
    }
}
