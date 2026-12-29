import XCTest
@testable import RideCore

/// Same fixtures as the bike's HouseholdRulesTest, so phone/watch and bike agree on distance and prizes.
final class HouseholdTests: HomeTestCase {
    private func at(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }
    private func ride(_ id: String, _ rider: Rider, miles: Double, _ when: String) -> HouseholdRide {
        HouseholdRide(id: id, rider: rider, completedAt: at(when), durationMs: 1_800_000, measuredMs: 1_800_000,
                      workJoules: 100_000, distanceMeters: miles * Distance.metersPerMile)
    }
    private var start: Date { Prize.parseStart("2026-10") }
    /// By miles until November 2026, then by heart-zone points.
    private let home = HouseholdSettings([.alex, .sam], RaceRules(rules: [RaceRules.rule(.distance, from: "2026-10"), RaceRules.rule(.points, from: "2026-12")],
                                                                  challengesFrom: Challenges.civilDay(2026, 10, 12)))
    /// The same without its weekly challenges, for what the rides alone are worth.
    private let plain = HouseholdSettings([.alex, .sam], RaceRules(rules: [RaceRules.rule(.distance, from: "2026-10", challenges: false),
                                                                           RaceRules.rule(.points, from: "2026-12", challenges: false)]))
    private func finished(_ rides: [HouseholdRide], now: Date) -> [Prize.Month] { Prize.Standings(rides: rides, settings: plain, now: now).completed }

    func testWatchSyncReplacesDuplicatesAndKeepsTiesStable() {
        let first = RideRecord(rider: .alex, started: start, duration: 600, title: "Ride",
                               activeCalories: nil, averageWatts: nil, healthSaved: false)
        var second = first
        second.id = UUID()
        var edited = first
        edited.healthSaved = true
        var recent = second
        recent.id = UUID()
        recent.started = start.addingTimeInterval(700)
        let merged = RideRecord.merging([first, recent, edited], into: [first, second])
        XCTAssertEqual(merged, [recent, edited, second])
        XCTAssertEqual(RideRecord.merging([second, edited, recent], into: merged), merged)
    }

    func testHistorySearchPreservesMonthBoundariesAndFilteredDistance() {
        // At home the bike ride ends in October and the watch workout finishes in November.
        let bike = ride("oct", .alex, miles: 4, "2026-11-01T04:59:59Z")
        var other = ride("nov", .alex, miles: 8, "2026-11-02T12:00:00Z")
        other.title = "45 Min - Climb Ride w/ Weights [LIVE CLASS] - HILLS"
        var undated = ride("old", .alex, miles: 2, "2026-09-18T00:00:00Z")
        undated.completedAt = nil
        let watch = RideRecord(rider: .alex, started: at("2026-11-01T04:50:00Z"), duration: 600,
                               title: "Indoor cycling", activeCalories: 75, averageWatts: nil, healthSaved: true)
        let sam = ride("sam", .sam, miles: 6, "2026-11-01T06:00:00Z")
        let history = RideHistory(rides: [undated, bike, other, bike, sam], records: [watch], rider: .alex)
        let months = history.groups(matching: " ")
        XCTAssertEqual(months.map(\.start), [Prize.parseStart("2026-11"), start, nil])
        XCTAssertEqual(months.flatMap(\.entries).map(\.title), [other.title, "Indoor cycling", "Free ride", "Free ride"])
        XCTAssertEqual(months[0].meters, other.distanceMeters)
        XCTAssertEqual(history.groups(matching: " apple WATCH ").map(\.meters), [0])
        // Found by the name the bike saved and by the one it shows.
        XCTAssertEqual(history.groups(matching: "live class").map(\.meters), [other.distanceMeters])
        XCTAssertEqual(history.groups(matching: "45 min cLiMb Ride with").map(\.meters), [other.distanceMeters])
        XCTAssertEqual(history.groups(matching: months[1].title).flatMap(\.entries).map(\.id), ["bike-oct"])
        XCTAssertTrue(history.groups(matching: "Sam").isEmpty)
        XCTAssertEqual(history.groups(matching: "").count, 3)
    }

    func testPelotonSpeedCurveMatchesTheBike() {
        XCTAssertEqual(Distance.speedMph(watts: 0), 0)
        XCTAssertEqual(Distance.speedMph(watts: .nan), 0)
        XCTAssertEqual(Distance.speedMph(watts: 100), 16.215, accuracy: 0.001)
        XCTAssertEqual(Distance.speedMph(watts: 1), 0.565, accuracy: 0.001)
        XCTAssertEqual(Distance.miles(12.345 * Distance.metersPerMile), "12.35")
    }
    func testFinishedMonthPaysTheDistanceWinnerAndCurrentMonthIsUnpaid() {
        let now = at("2026-11-15T18:00:00Z")
        let rides = [ride("a", .alex, miles: 9.0, "2026-10-05T12:00:00Z"), ride("b", .sam, miles: 9.5, "2026-10-28T12:00:00Z"),
                     ride("c", .alex, miles: 12, "2026-11-02T12:00:00Z")]
        let months = finished(rides, now: now)
        XCTAssertEqual(months.count, 1)
        XCTAssertEqual(months[0].winners, [.sam])
        XCTAssertEqual(Prize.totals(months)[.sam], 100)
        let november = plain.current(rides, at: now)
        XCTAssertFalse(november.complete)
        XCTAssertEqual(november.winners, [.alex])
        XCTAssertEqual(november.dollars[.alex], 0)
    }
    func testTiesSplitAndEmptyMonthsPayNothing() {
        let months = finished([ride("a", .alex, miles: 8, "2026-11-10T12:00:00Z"), ride("b", .sam, miles: 8.001, "2026-11-11T12:00:00Z")],
                              now: at("2027-01-10T18:00:00Z"))
        XCTAssertEqual(months.count, 3)
        XCTAssertTrue(months[0].winners.isEmpty)
        XCTAssertEqual(months[1].dollars[.alex], 50)
        XCTAssertEqual(months[1].dollars[.sam], 50)
    }
    func testMonthBoundariesTheFirstMonthAndImplausibleDistance() {
        let rides = [ride("a", .alex, miles: 5, "2026-11-01T04:30:00Z"), ride("b", .sam, miles: 12, "2026-09-20T12:00:00Z"),
                     ride("c", .sam, miles: 500, "2026-10-10T12:00:00Z")]
        let months = finished(rides, now: at("2026-12-05T18:00:00Z"))
        XCTAssertTrue(months[0].winners.isEmpty)          // November
        XCTAssertEqual(months[1].winners, [.alex])        // October, despite Sam's impossible 500 mi
        XCTAssertEqual(Prize.totals(months)[.sam], 0)
    }
    // MARK: - Heart-zone points

    private func zoned(_ id: String, _ rider: Rider, miles: Double, _ when: String, _ zones: [Int64]?, minutes: Int64 = 60) -> HouseholdRide {
        HouseholdRide(id: id, rider: rider, completedAt: at(when), durationMs: minutes * 60000, measuredMs: minutes * 60000,
                      workJoules: 100_000, distanceMeters: miles * Distance.metersPerMile, zoneMs: zones)
    }
    func testArchiveAgreesWithIndividualMonthsForUnorderedAndDuplicateIDs() {
        let now = at("2027-04-23T16:45:00Z")
        var missing = ride("missing", .sam, miles: 7, "2027-01-02T13:00:00Z")
        missing.completedAt = nil
        var justBefore = ride("same", .alex, miles: 10, "2026-12-01T06:00:00Z")
        justBefore.completedAt = Prize.parseStart("2026-12").addingTimeInterval(-0.0001)
        let rides = [
            zoned("same", .sam, miles: 6, "2026-12-01T06:00:00Z", [0,0,0,60_000,0]),
            ride("prior", .alex, miles: 3, "2026-09-30T16:45:00Z"),
            zoned("dst", .alex, miles: 5, "2027-04-01T04:59:59Z", [0,0,180_000,0,0]),
            justBefore,
            ride("same", .sam, miles: 1, "2026-11-04T14:00:00Z"),
            missing,
            zoned("same", .alex, miles: 8, "2026-12-02T16:00:00Z", [0,0,0,0,900_000]),
            ride("first", .alex, miles: 2, "2026-10-01T05:00:00Z"),
            ride("current", .sam, miles: 9, "2027-04-01T05:00:00Z")
        ]
        let full = Prize.Standings(rides: rides, settings: home, now: now), archive = full.completed
        XCTAssertEqual(archive.map(\.start), ["2027-03", "2027-02", "2027-01", "2026-12", "2026-11", "2026-10"].map(Prize.parseStart))
        for month in archive {
            XCTAssertEqual(month, Prize.month(month.start, rides: rides, settings: home, now: now))
        }
        XCTAssertEqual(archive[3].points[.sam], 200)
        XCTAssertEqual(archive[3].points[.alex], 0)
        XCTAssertEqual(archive[4].meters[.alex], 10 * Distance.metersPerMile)
        XCTAssertEqual(full.current, home.current(rides, at: now))
        let partial = Prize.Standings(rides: rides, settings: home, now: now, since: Prize.parseStart("2026-12"))
        XCTAssertEqual(partial.current, full.current)
        XCTAssertEqual(partial.completed, archive.filter { $0.start >= Prize.parseStart("2026-12") })
        let unchangedMonth = Prize.Standings(rides: rides, settings: home, now: now, since: full.current.start)
        XCTAssertTrue(unchangedMonth.completed.isEmpty)
    }

    func testSmallPointMarginsStayVisibleWhenRoundedScoresMatch() {
        let now = at("2027-01-01T12:00:00Z")
        let rides = [
            zoned("a", .alex, miles: 1, "2026-12-02T14:00:00Z", [0, 0, 0, 0, 600_200]),
            zoned("b", .sam, miles: 2, "2026-12-03T14:00:00Z", [0, 0, 0, 0, 600_000])
        ]
        let month = plain.month(containing: Prize.parseStart("2026-12"), rides: rides, now: now)
        XCTAssertEqual(month.marginText, "0.01 pts")
        XCTAssertEqual(month.totalText(.alex), "30.01 pts")
        XCTAssertEqual(month.totalText(.sam), "30 pts")
        XCTAssertEqual(month.winners, [.alex])
    }

    func testRideWeekIncludesTheDSTSundayAndResetsAtMidnightAtHome() {
        let first = ride("first", .alex, miles: 5, "2027-03-08T06:00:00Z")
        let last = ride("last", .alex, miles: 7, "2027-03-15T04:59:59Z")
        let next = ride("new", .alex, miles: 2, "2027-03-15T05:00:00Z")
        let prior = ride("past", .alex, miles: 4, "2027-03-08T05:59:59Z")
        let other = ride("someone", .sam, miles: 2, "2027-03-10T18:00:00Z")
        let list = [prior, first, first, other, last, next]
        let week = RideWeek(.alex, rides: list, now: last.completedAt!)
        XCTAssertEqual(week.days, [1, 0, 0, 0, 0, 0, 1])
        XCTAssertEqual(week.minutes, 60)
        XCTAssertEqual(week.start, first.completedAt)
        XCTAssertEqual(RideWeek(.alex, rides: list, now: next.completedAt!).days, [1, 0, 0, 0, 0, 0, 0])
    }

    /// A ride of 29:30 is 30 minutes here, on the bike and at the home's server; two of them are 59, not 60.
    func testTheWeeksMinutesAreAddedUpAndThenRoundedOnce() {
        func week(_ seconds: [Int64]) -> Int {
            let rides = seconds.enumerated().map { index, length in
                HouseholdRide(id: "r\(index)", rider: .alex, completedAt: at("2027-03-10T18:00:0\(index)Z"), durationMs: length * 1000,
                              measuredMs: 0, workJoules: 0, distanceMeters: 0)
            }
            return RideWeek(.alex, rides: rides, now: at("2027-03-10T20:00:00Z")).minutes
        }
        XCTAssertEqual(week([1770]), 30)
        XCTAssertEqual(week([1769]), 29)
        XCTAssertEqual(week([1770, 1770]), 59)
        XCTAssertEqual(week([]), 0)
    }

    func testGymDayCanDifferFromTheBikesGoalWeek() throws {
        let sunday = ride("earlier", .sam, miles: 3, "2027-03-14T17:00:00Z")
        let mondayInLondon = ride("later", .sam, miles: 3, "2027-03-15T01:00:00Z")
        let now = try XCTUnwrap(mondayInLondon.completedAt)
        let riders = [sunday, mondayInLondon]
        let local = RideWeek(.sam, rides: riders, now: now, zone: try XCTUnwrap(TimeZone(identifier: "Europe/London")))
        let competition = RideWeek(.sam, rides: riders, now: now)
        XCTAssertEqual(local.days, [1, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(competition.days, [0, 0, 0, 0, 0, 0, 2])
    }

    func testInvalidZoneTimesNeverReachChallengeOrChartArithmetic() {
        let invalid = zoned("bad", .sam, miles: 3, "2026-12-02T14:00:00Z", [1, 2, 3, 4, Int64.max])
        XCTAssertNil(invalid.usableZones)
        XCTAssertEqual(Challenges.zone3(Challenges.ride(invalid)), -1)
        XCTAssertEqual(ZoneScore.ridePoints(zoneMs: invalid.zoneMs, durationMs: invalid.durationMs), 0)
        XCTAssertFalse(ride("old", .sam, miles: 1, "1969-12-01T00:00:00Z").countable(now: Date()))
    }

    func testZoneWeightsPayHardMinutesMost() {
        let minute: Int64 = 60000
        XCTAssertEqual(ZoneScore.ridePoints(zoneMs: [minute, 0, 0, 0, 0], durationMs: minute), 50)
        XCTAssertEqual(ZoneScore.ridePoints(zoneMs: [0, minute, 0, 0, 0], durationMs: minute), 75)
        XCTAssertEqual(ZoneScore.ridePoints(zoneMs: [0, 0, minute, 0, 0], durationMs: minute), 100)
        XCTAssertEqual(ZoneScore.ridePoints(zoneMs: [0, 0, 0, minute, 0], durationMs: minute), 200)
        XCTAssertEqual(ZoneScore.ridePoints(zoneMs: [0, 0, 0, 0, minute], durationMs: minute), 300)
        // 45 minutes sitting in zone 1 vs 45 minutes in zone 5.
        XCTAssertEqual(ZoneScore.ridePoints(zoneMs: [45 * minute, 0, 0, 0, 0], durationMs: 45 * minute), 2250)
        XCTAssertEqual(ZoneScore.ridePoints(zoneMs: [0, 0, 0, 0, 45 * minute], durationMs: 45 * minute), 13500)
        // Rounds half up in hundredths: 1 s of zone 5 is 0.05 pts.
        XCTAssertEqual(ZoneScore.ridePoints(zoneMs: [0, 0, 0, 0, 1000], durationMs: 1000), 5)
        XCTAssertEqual(ZoneScore.ridePoints(zoneMs: [0, 0, 0, 0, 400], durationMs: 1000), 2)
        XCTAssertEqual(ZoneScore.ridePoints(zoneMs: [0, 400, 300, 0, 0], durationMs: minute), 1)
        XCTAssertEqual(ZoneScore.pointsPerMinute, [0.5, 0.75, 1, 2, 3])
    }
    func testMixedZoneStandingsMatchTheBike() {
        let rides = [
            zoned("mixed", .alex, miles: 1, "2026-12-05T06:00:00Z", Array(repeating: 60_000, count: 5), minutes: 5),
            zoned("tempo", .sam, miles: 2, "2026-12-05T06:00:00Z", [0, 0, 480_000, 0, 0], minutes: 8)
        ]
        let month = plain.current(rides, at: at("2026-12-06T18:00:00Z"))
        XCTAssertEqual(month.points[.alex], 725)
        XCTAssertEqual(month.points[.sam], 800)
        XCTAssertEqual(month.winners, [.sam])
        XCTAssertEqual(month.marginText, "0.75 pts")
    }
    func testShortIntervalsCountInTotalsAndGapsEvenWhenTheRaceIsNotClose() {
        // Three seconds per zone earns 0.3625 points. Round once across all five.
        let short = HouseholdRide(id: "short", rider: .alex, completedAt: at("2026-12-05T06:00:00Z"),
                                  durationMs: 15_000, measuredMs: 0, workJoules: 0, distanceMeters: 0,
                                  zoneMs: Array(repeating: 3_000, count: 5))
        let rides = [
            zoned("earlier", .alex, miles: 1, "2026-12-04T06:00:00Z", [0, 0, 720_000, 0, 0]),
            short,
            zoned("other", .sam, miles: 1, "2026-12-05T06:00:00Z", [0, 30_000, 0, 300_000, 0])
        ]
        let month = plain.current(rides, at: at("2026-12-06T18:00:00Z"))
        XCTAssertEqual(month.totalText(.alex), "12.36 pts")
        XCTAssertEqual(month.totalText(.sam), "10.38 pts")
        XCTAssertEqual(month.marginText, "1.98 pts")
    }
    func testExplicitCreditCountsOnceAndNeverCreatesHeartReadings() throws {
        let now = at("2026-12-24T15:00:00Z")
        let raw = #"{"estimatedRacePointsHundredths":523}"#
        XCTAssertNil(RideHeartSummary(raw))
        var credited = HouseholdRide(id: "no-monitor", rider: .sam, completedAt: at("2026-12-05T15:00:00Z"),
                                     durationMs: 628_000, measuredMs: 620_000, workJoules: 45_000, distanceMeters: 2200,
                                     estimatedPoints: ZoneScore.estimate(from: raw))
        let restored = try JSONDecoder().decode(HouseholdRide.self, from: JSONEncoder().encode(credited))
        XCTAssertEqual(restored.estimatedPoints, 523)
        XCTAssertNil(restored.averageHeart)
        XCTAssertNil(restored.usableZones)
        XCTAssertNil(Challenges.ride(restored).zoneMs)
        let other = zoned("other", .alex, miles: 2, "2026-12-05T15:00:00Z", [600_000,0,0,0,0])
        let month = plain.current([other, credited, restored], at: now)
        XCTAssertEqual(month.totalText(.sam), "5.23 pts")
        XCTAssertEqual(month.marginText, "0.23 pts")
        XCTAssertEqual(month.meters[.sam], 2200)
        credited.zoneMs = [0, 600_000, 0, 0, 0]
        XCTAssertNil(credited.estimatedPoints)
        XCTAssertEqual(credited.racePoints, 750)
    }

    func testNoAutomaticCreditAndNoMixedOrOutOfRangeEstimates() {
        let bare = ride("unmonitored", .alex, miles: 3, "2026-12-05T15:00:00Z")
        XCTAssertEqual(bare.racePoints, 0)
        XCTAssertNil(ZoneScore.estimate(from: #"{"estimatedRacePointsHundredths":20,"avg":120}"#))
        XCTAssertNil(ZoneScore.estimate(from: #"{"estimatedRacePointsHundredths":true}"#))
        XCTAssertNil(ZoneScore.estimate(from: #"{"estimatedRacePointsHundredths":12.5}"#))
        XCTAssertNil(ZoneScore.estimate(from: #"{"estimatedRacePointsHundredths":-1}"#))
        for bad in [-1, 0, 301, Int64.max] {
            let invalid = HouseholdRide(id: "bad", rider: .alex, completedAt: bare.completedAt, durationMs: 60_000,
                                        measuredMs: 0, workJoules: 0, distanceMeters: 0, estimatedPoints: bad)
            XCTAssertEqual(invalid.racePoints, 0)
        }
    }

    func testInvalidZoneRecordsScoreNothing() {
        XCTAssertEqual(ZoneScore.ridePoints(zoneMs: nil, durationMs: 60000), 0)
        XCTAssertEqual(ZoneScore.ridePoints(zoneMs: [60000, 0, 0, 0], durationMs: 60000), 0)
        XCTAssertEqual(ZoneScore.ridePoints(zoneMs: [60000, -1, 0, 0, 0], durationMs: 60000), 0)
        XCTAssertEqual(ZoneScore.ridePoints(zoneMs: [0, 0, 0, 0, 62001], durationMs: 60000), 0, "more zone time than the ride")
        XCTAssertEqual(ZoneScore.ridePoints(zoneMs: [0, 0, 0, 0, 62000], durationMs: 60000), 310)
        XCTAssertEqual(ZoneScore.ridePoints(zoneMs: [Int64.max, 1, 0, 0, 0], durationMs: 60000), 0, "overflow")
        XCTAssertEqual(ZoneScore.ridePoints(zoneMs: [0, 0, 0, 0, Int64.max / 4], durationMs: Int64.max / 2), 0, "overflow")
    }
    func testPointsText() {
        XCTAssertEqual(ZoneScore.text(0), "0"); XCTAssertEqual(ZoneScore.text(450), "4.5"); XCTAssertEqual(ZoneScore.text(994), "9.94")
        XCTAssertEqual(ZoneScore.text(995), "9.95"); XCTAssertEqual(ZoneScore.text(1000), "10"); XCTAssertEqual(ZoneScore.text(1049), "10.49")
        XCTAssertEqual(ZoneScore.text(1050), "10.5"); XCTAssertEqual(ZoneScore.text(123_400), "1,234"); XCTAssertEqual(ZoneScore.text(-5), "0")
        XCTAssertEqual(ZoneScore.text(123_405), "1,234.05")
        XCTAssertEqual(Challenges.bonusPointsText(50), "5"); XCTAssertEqual(Challenges.bonusPointsText(25), "3"); XCTAssertEqual(Challenges.bonusPointsText(100), "10")
    }
    func testNovemberStaysOnMilesAndDecemberIsScoredByZonePoints() {
        // Alex rides farther both months; Sam rides harder.
        let easy: [Int64] = [3_600_000, 0, 0, 0, 0], hard: [Int64] = [0, 0, 600_000, 1_800_000, 1_200_000]
        let rides = [zoned("n1", .alex, miles: 20, "2026-11-10T12:00:00Z", easy), zoned("n2", .sam, miles: 15, "2026-11-11T12:00:00Z", hard),
                     zoned("d1", .alex, miles: 20, "2026-12-10T12:00:00Z", easy), zoned("d2", .sam, miles: 15, "2026-12-11T12:00:00Z", hard),
                     zoned("d2", .sam, miles: 15, "2026-12-11T12:00:00Z", hard)] // a duplicate counts once
        let months = finished(rides, now: at("2027-01-05T18:00:00Z"))
        let december = months[0], november = months[1]
        XCTAssertEqual(november.scoring, .distance); XCTAssertEqual(november.winners, [.alex]); XCTAssertEqual(november.dollars[.alex], 100)
        XCTAssertEqual(december.scoring, .points)
        XCTAssertEqual(december.points[.alex], 3000)              // 60 min × 0.5
        XCTAssertEqual(december.points[.sam], 13000)            // 10 × 1 + 30 × 2 + 20 × 3
        XCTAssertEqual(december.winners, [.sam]); XCTAssertEqual(december.dollars[.sam], 100)
        XCTAssertEqual(december.marginText, "100 pts"); XCTAssertEqual(december.scoreText(.alex), "30 pts")
        XCTAssertEqual(november.marginText, "5.00 mi")
        XCTAssertEqual(home.scoring(for: at("2026-12-01T06:00:00Z")), .points) // midnight at home
        XCTAssertEqual(home.scoring(for: at("2026-12-01T05:59:00Z")), .distance)
    }
    func testZoneMonthWithoutHeartRateHasNoWinnerAndBonusCountsTenfold() {
        let rides = [zoned("a", .alex, miles: 20, "2026-12-03T12:00:00Z", nil), zoned("b", .sam, miles: 5, "2026-12-04T12:00:00Z", nil)]
        var december = plain.current(rides, at: at("2026-12-20T18:00:00Z"))
        XCTAssertTrue(december.winners.isEmpty, "miles alone score nothing in a month by points")
        december.bonus = [.sam: 50]
        XCTAssertEqual(december.total(.sam), 500); XCTAssertEqual(december.total(.alex), 0)
        XCTAssertEqual(december.marginText, "5 pts")
    }
    func testRiderSummaryUsesOnlyMeasuredDistance() {
        var noReadings = ride("x", .alex, miles: 3, "2026-10-02T12:00:00Z"); noReadings.measuredMs = 0
        let s = RiderSummary.of(.alex, rides: [ride("a", .alex, miles: 9, "2026-10-01T12:00:00Z"), noReadings], now: at("2026-10-20T00:00:00Z"))
        XCTAssertEqual(s.rides, 2)
        XCTAssertEqual(s.totalMeters, 9 * Distance.metersPerMile, accuracy: 0.01)
    }
    func testHeartPacketAndCalories() {
        XCTAssertEqual(BikePackets.watchHeart(bpm: 142.4, rider: .sam), Data([1, 1, 142]))
        XCTAssertEqual(BikePackets.watchHeart(bpm: 90, rider: .alex), Data([1, 0, 90]))
        XCTAssertNil(BikePackets.watchHeart(bpm: 400, rider: .alex))
        XCTAssertNil(BikePackets.watchHeart(bpm: .nan, rider: .alex))
        XCTAssertEqual(BikePackets.watchProfile(maxHeart: 186, rider: .alex), Data([4, 0, 186]))
        XCTAssertEqual(BikePackets.watchProfile(maxHeart: 120, rider: .sam), Data([4, 1, 120]))
        XCTAssertNil(BikePackets.watchProfile(maxHeart: 119, rider: .alex))
        XCTAssertNil(BikePackets.watchProfile(maxHeart: 231, rider: .sam))
        XCTAssertEqual(Effort.calories(workJoules: 100_000), 99.6, accuracy: 0.1)
        XCTAssertEqual(Effort.calories(workJoules: -1), 0)
    }
    func testHealthExportSkipsOthersSavedUnmeasuredAndWatchCoveredRides() {
        let now = at("2026-10-20T00:00:00Z")
        let a = ride("a", .alex, miles: 8, "2026-10-10T12:30:00Z")                 // 12:00–12:30
        let b = ride("b", .alex, miles: 6, "2026-10-11T12:30:00Z")                 // covered by a watch workout
        let c = ride("c", .sam, miles: 6, "2026-10-12T12:30:00Z")                // someone else's
        var d = ride("d", .alex, miles: 3, "2026-10-13T12:30:00Z"); d.measuredMs = 0; d.workJoules = 0  // no readings
        let e = ride("e", .alex, miles: 5, "2026-10-14T12:30:00Z")                 // already saved
        let watch = DateInterval(start: at("2026-10-11T11:58:00Z"), end: at("2026-10-11T12:31:00Z"))
        let brief = DateInterval(start: at("2026-10-10T12:25:00Z"), end: at("2026-10-10T12:29:00Z"))  // small overlap doesn't count
        let out = HealthExport.pending([a, b, c, d, e], owner: .alex, saved: ["e"], existingWorkouts: [watch, brief], now: now)
        XCTAssertEqual(out.map(\.id), ["a"])
        XCTAssertEqual(a.interval?.duration ?? 0, 1800, accuracy: 0.5)
    }
}

