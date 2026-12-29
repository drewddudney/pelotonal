import XCTest
@testable import RideCore

final class LiftWeekTests: HomeTestCase {
    private let central = LiftWeek.calendar(TimeZone(identifier: "America/Winnipeg")!)
    private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    /// The server's summary, trimmed to what the week reads.
    private func summary(thisWeek: Int = 2) -> GymSummary {
        let json = """
        {"dashboard": {
           "weeks": [{"start": "2026-11-16", "volume": 99600, "workouts": 9, "minutes": 500},
                     {"start": "2026-11-23", "volume": \(thisWeek == 0 ? 0 : 25000), "workouts": \(thisWeek), "minutes": \(thisWeek * 40)}],
           "days": [{"date": "2026-11-22", "volume": 9100, "workouts": 1},
                    {"date": "2026-11-23", "volume": \(thisWeek == 0 ? 0 : 16000), "workouts": \(thisWeek == 0 ? 0 : 1)},
                    {"date": "2026-11-25", "volume": \(thisWeek == 0 ? 0 : 9000), "workouts": \(thisWeek == 0 ? 0 : thisWeek - 1)},
                    {"date": "2026-11-26", "volume": 0, "workouts": 0, "future": true}],
           "recent": [{"name": "Push Day", "date": "2026-11-22", "minutes": 41, "volume": 9100}],
           "summary": {"thisWeekVolume": 0, "lastWeekVolume": 99600}},
         "streak": {"currentWeeks": 12, "maxWeeks": 20},
         "totals": {"workouts": 640}}
        """
        return try! JSONDecoder().decode(GymSummary.self, from: Data(json.utf8))
    }

    func testMakeReadsThisWeekMondayFirst() {
        let now = at("2026-11-25T18:00:00Z")  // Wednesday noon at home
        let week = LiftWeek.make(summary(), rider: .alex, now: now, calendar: central)
        XCTAssertEqual(week.weekStart, "2026-11-23")
        XCTAssertEqual(week.days, [1, 0, 1, 0, 0, 0, 0])
        XCTAssertEqual(week.workouts, 2)
        XCTAssertEqual(week.volume, 25000)
        XCTAssertEqual(week.minutes, 80)
        XCTAssertEqual(week.lastWeekWorkouts, 9)
        XCTAssertEqual(week.lastWeekVolume, 99600)
        XCTAssertEqual(week.streakWeeks, 12)
        XCTAssertEqual(week.last?.name, "Push Day")
        XCTAssertEqual(week.liftedDays, 2)
        XCTAssertEqual(week.dayIndex(of: now, calendar: central), 2)
        // Sunday night at home is still the same week, though it's Monday in UTC.
        XCTAssertEqual(LiftWeek.make(summary(), rider: .alex, now: at("2026-11-30T03:00:00Z"), calendar: central).weekStart, "2026-11-23")
    }

    func testReopeningACachedDashboardAfterMondayMatchesTheWatch() {
        let sunday = at("2026-11-30T05:59:59Z")
        for count in [2, 0] {
            var cached = summary(thisWeek: count)
            cached.dashboard.summary?.thisWeekVolume = cached.dashboard.weeks?.last?.volume
            let sent = LiftWeek.make(cached, rider: .alex, now: sunday, calendar: central)
            for date in [at("2026-11-30T06:00:00Z"), at("2026-12-07T17:00:00Z")] {
                let reopened = LiftWeek.make(cached, rider: .alex, now: date, calendar: central)
                let rolled = sent.at(date, calendar: central)
                XCTAssertEqual(reopened.volume, rolled.volume)
                XCTAssertEqual(reopened.lastWeekVolume, rolled.lastWeekVolume)
                XCTAssertEqual(reopened.streakWeeks, rolled.streakWeeks)
                XCTAssertTrue(reopened.sameContent(as: rolled))
            }
        }
    }

    func testAWeekWithoutDatedTotalsUsesTheDayGridWhenAvailable() {
        var dashboard = summary().dashboard
        dashboard.weeks = nil
        let monday = at("2026-11-30T06:00:00Z")
        XCTAssertTrue(dashboard.coversWeek(of: monday.addingTimeInterval(-1), calendar: central))
        XCTAssertFalse(dashboard.coversWeek(of: monday, calendar: central))
        dashboard.days = nil
        XCTAssertTrue(dashboard.coversWeek(of: monday, calendar: central), "keep older, undated dashboards working")
    }

    func testDayGridAloneCarriesBothTotalsAcrossMonday() {
        var cached = summary()
        cached.dashboard.weeks = nil
        cached.dashboard.summary = nil
        let monday = at("2026-11-30T06:00:00Z")
        let sent = LiftWeek.make(cached, rider: .alex, now: monday.addingTimeInterval(-1), calendar: central)
        XCTAssertEqual(sent.volume, 25000)
        XCTAssertEqual(sent.lastWeekVolume, 9100)
        let reopened = LiftWeek.make(cached, rider: .alex, now: monday, calendar: central)
        XCTAssertTrue(reopened.sameContent(as: sent.at(monday, calendar: central)))
        XCTAssertEqual(reopened.lastWeekVolume, 25000)
        XCTAssertEqual(reopened.lastWeekWorkouts, 2)
        XCTAssertNil(LiftWeek.make(cached, rider: .alex, now: at("2026-12-07T06:00:00Z"), calendar: central).lastWeekVolume)
    }

    func testMissingDayChartDoesNotLoseTheDatedWeek() {
        var cached = summary()
        cached.dashboard.days = nil
        let now = at("2026-11-25T18:00:00Z")
        let week = LiftWeek.make(cached, rider: .sam, now: now, calendar: central)
        XCTAssertEqual(week.volume, 25000)
        XCTAssertEqual(week.workouts, 2)
        XCTAssertEqual(week.liftedDays, 0, "Never invent a workout date")
        let next = LiftWeek.make(cached, rider: .sam, now: at("2026-11-30T06:00:00Z"), calendar: central)
        XCTAssertEqual(next.lastWeekVolume, 25000)
        XCTAssertEqual(next.volume, 0)
    }

    func testVolumeOrAWorkoutCanStandAloneWithoutDayBars() {
        let now = at("2026-11-25T18:00:00Z")
        var cached = summary()
        cached.dashboard.days = nil
        cached.dashboard.weeks?[1].volume = 0
        XCTAssertTrue(LiftWeek.make(cached, rider: .alex, now: now, calendar: central).hasLifts)
        cached.dashboard.weeks = nil
        XCTAssertFalse(LiftWeek.make(cached, rider: .alex, now: now, calendar: central).hasLifts)
        cached.dashboard.summary?.thisWeekVolume = 26000
        XCTAssertTrue(LiftWeek.make(cached, rider: .alex, now: now, calendar: central).hasLifts)
    }

    func testWeeksRollOverOnTheWatch() {
        let week = LiftWeek.make(summary(), rider: .sam, now: at("2026-11-25T18:00:00Z"), calendar: central)
        XCTAssertEqual(week.at(at("2026-11-29T20:00:00Z"), calendar: central), week)   // Sunday: same week

        let next = week.at(at("2026-12-01T15:00:00Z"), calendar: central)
        XCTAssertEqual(next.weekStart, "2026-11-30")
        XCTAssertEqual(next.days, [0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(next.workouts, 0)
        XCTAssertEqual(next.lastWeekWorkouts, 2)
        XCTAssertEqual(next.lastWeekVolume, 25000)
        XCTAssertEqual(next.streakWeeks, 12, "a week with a workout keeps the streak")
        XCTAssertEqual(next.last, week.last)

        let empty = LiftWeek.make(summary(thisWeek: 0), rider: .alex, now: at("2026-11-23T18:00:00Z"), calendar: central)
        XCTAssertNil(empty.at(at("2026-12-01T15:00:00Z"), calendar: central).streakWeeks, "a week without one ends it")

        let later = week.at(at("2026-12-10T15:00:00Z"), calendar: central)
        XCTAssertEqual(later.weekStart, "2026-12-07")
        XCTAssertNil(later.lastWeekWorkouts)
        XCTAssertNil(later.streakWeeks)
        XCTAssertEqual(later.last, week.last)
        XCTAssertEqual(week.at(at("2026-11-10T15:00:00Z"), calendar: central), week, "an older date leaves it alone")
    }

    func testWordsAndStorage() {
        XCTAssertEqual(LiftWeek.lifts(0), "No lifts")
        XCTAssertEqual(LiftWeek.lifts(1), "1 lift")
        XCTAssertEqual(LiftWeek.lifts(9), "9 lifts")
        XCTAssertEqual(LiftWeek.pounds(9100), "9,100")
        XCTAssertEqual(LiftWeek.pounds(16900), "16.9k")
        XCTAssertEqual(LiftWeek.pounds(99600), "99.6k")
        XCTAssertEqual(LiftWeek.pounds(108200), "108k")
        XCTAssertEqual(LiftWeek.pounds(-4), "0")

        let defaults = UserDefaults(suiteName: "LiftWeekTests-\(UUID().uuidString)")!
        let week = LiftWeek.make(summary(), rider: .alex, now: at("2026-11-25T18:00:00Z"), calendar: central)
        XCTAssertEqual(week.streakText, "12-wk streak")
        XCTAssertTrue(week.save(to: defaults))
        XCTAssertEqual(LiftWeek.load(from: defaults), week)
        var same = week; same.updated = week.updated.addingTimeInterval(600)
        XCTAssertFalse(same.save(to: defaults), "nothing new to show")
        var older = week; older.workouts = 1; older.updated = week.updated.addingTimeInterval(-600)
        XCTAssertFalse(older.save(to: defaults), "an older week never replaces a newer one")
        var newer = week; newer.workouts = 3; newer.updated = week.updated.addingTimeInterval(600)
        XCTAssertTrue(newer.save(to: defaults))
        XCTAssertEqual(LiftWeek.load(from: defaults)?.workouts, 3)
        XCTAssertEqual(LiftWeek(rider: .alex, weekStart: "2026-11-23", days: [1, 2], workouts: 3, volume: .nan, minutes: 1,
                                updated: Date()).days, [1, 2, 0, 0, 0, 0, 0])
    }
}
