import XCTest
@testable import RideCore

final class TonalHealthTests: HomeTestCase {
    private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    private func lift(_ id: String, _ start: String, minutes: Double, title: String = "Lift") -> GymActivity {
        let begin = at(start)
        return GymActivity(id: id, workoutId: nil, title: title, start: begin, end: begin.addingTimeInterval(minutes * 60),
                           durationSec: minutes * 60, volumeLb: 5000, reps: 120, workJ: nil, workoutType: "Custom",
                           targetArea: nil, hasSets: true)
    }

    func testPendingSkipsSavedWatchCoveredDuplicatesAndBrokenRows() {
        let now = at("2026-11-22T00:00:00Z")
        let a = lift("a", "2026-11-10T12:00:00Z", minutes: 40)
        let b = lift("b", "2026-11-11T12:00:00Z", minutes: 40)              // a watch "Lift on the Tonal" workout covers it
        let c = lift("c", "2026-11-12T12:00:00Z", minutes: 40)              // already saved
        let d = lift("d", "2026-11-13T12:00:00Z", minutes: 40)
        let dCopy = lift("d2", "2026-11-13T12:01:00Z", minutes: 39)         // the same lift twice in the history
        let short = lift("e", "2026-11-14T12:00:00Z", minutes: 0.5)        // under a minute
        let unclosed = lift("f", "2026-11-15T12:00:00Z", minutes: 60 * 9) // never closed properly
        let future = lift("g", "2026-11-21T23:50:00Z", minutes: 40)        // not finished yet
        var noEnd = lift("h", "2026-11-16T12:00:00Z", minutes: 40); noEnd.end = nil
        let brief = lift("i", "2026-11-17T12:00:00Z", minutes: 40)         // a small overlap doesn't count
        let watch = DateInterval(start: at("2026-11-11T11:55:00Z"), end: at("2026-11-11T12:38:00Z"))
        let walk = DateInterval(start: at("2026-11-17T12:30:00Z"), end: at("2026-11-17T13:30:00Z"))
        let out = TonalHealthExport.pending([d, dCopy, b, a, c, short, unclosed, future, noEnd, brief, a],
                                            saved: ["c"], existingWorkouts: [watch, walk], now: now)
        XCTAssertEqual(out.map(\.id), ["a", "d", "i"])
    }

    /// Only lifts recorded at home (they carry their sets) go in; an imported history never does, even when nothing else
    /// would skip it.
    func testOnlyLiftsRecordedAtHomeAreSaved() {
        let now = at("2026-12-08T23:00:00Z")
        var cloudOld = lift("cloud-old", "2026-10-01T18:00:00Z", minutes: 40); cloudOld.hasSets = false
        var cloudLate = lift("cloud-late", "2026-11-18T23:20:00Z", minutes: 40); cloudLate.hasSets = false
        let homeFirst = lift("home-first", "2026-11-17T13:32:00Z", minutes: 45)
        let homeToday = lift("home-today", "2026-12-08T21:09:00Z", minutes: 50)
        XCTAssertFalse(TonalHealthExport.recordedAtHome(cloudOld))
        XCTAssertTrue(TonalHealthExport.recordedAtHome(homeToday))
        let out = TonalHealthExport.pending([homeToday, cloudLate, cloudOld, homeFirst], saved: [], existingWorkouts: [], now: now)
        XCTAssertEqual(out.map(\.id), ["home-first", "home-today"])
    }

    /// A new server has the sets of the imported history too. What was left out of Health before stays out of it.
    func testAnOldHistoryThatGetsItsSetsLaterStaysOut() {
        let now = at("2026-12-08T23:00:00Z")
        let old = lift("cloud", "2026-11-18T23:20:00Z", minutes: 40), first = lift("first", "2026-11-19T13:00:00Z", minutes: 45)
        let late = lift("late", "2026-12-03T21:00:00Z", minutes: 50), today = lift("today", "2026-12-08T21:00:00Z", minutes: 50)
        let all = [today, late, first, old]
        func pending(horizon: Date?, saved: Set<String>) -> [String] {
            TonalHealthExport.pending(all, saved: saved, existingWorkouts: [],
                                      since: TonalHealthExport.since(horizon: horizon, saved: saved, in: all), now: now).map(\.id)
        }
        XCTAssertEqual(pending(horizon: at("2026-12-01T21:00:00Z"), saved: ["first"]), ["late", "today"])
        XCTAssertEqual(pending(horizon: nil, saved: ["first"]), ["late", "today"], "a first pass that isn't through yet goes on where it was")
        XCTAssertEqual(pending(horizon: nil, saved: []), ["cloud", "first", "late", "today"], "nothing was ever left out")
        // One that says which they are needs no guessing.
        var said = old; said.source = "imported"
        XCTAssertFalse(TonalHealthExport.recordedAtHome(said))
        said.source = "home"
        XCTAssertTrue(TonalHealthExport.recordedAtHome(said))
    }

    /// The older lifts an earlier version saved: only Pelotonal's own saves that the server lists as cloud history.
    func testSavedFromCloudHistoryListsOnlyOwnSavesOfCloudLifts() {
        let out = TonalHealthExport.savedFromCloudHistory(ownSaved: ["home-a", "cloud-1", "cloud-2", "cloud-1", "", "gone"],
                                                          cloudLifts: ["cloud-1", "cloud-2", "cloud-3"])
        XCTAssertEqual(out, ["cloud-1", "cloud-2"])  // never a home lift, an empty id or an id the server doesn't list
        XCTAssertEqual(TonalHealthExport.savedFromCloudHistory(ownSaved: [], cloudLifts: ["cloud-1"]), [])
        XCTAssertEqual(TonalHealthExport.savedFromCloudHistory(ownSaved: ["home-a"], cloudLifts: ["cloud-1"]), [])
        // Found once, they are still offered when the server no longer tells them apart, as long as they are in Health.
        XCTAssertEqual(TonalHealthExport.savedFromCloudHistory(ownSaved: ["home-a", "cloud-2"], cloudLifts: [], known: ["cloud-1", "cloud-2"]), ["cloud-2"])
    }

    func testRecordKeepsOnlyPlausibleValues() {
        let now = at("2026-11-22T00:00:00Z")
        let l = lift("x", "2026-11-20T18:00:00Z", minutes: 45, title: "  Alex Pull Progression  ")
        var detail = GymActivityDetail(id: "x", workoutId: nil, title: "Alex Pull Progression", start: l.start, end: l.end,
                                       durationSec: 2700, volumeLb: 2500, reps: 48, workJ: nil, workoutType: "Custom",
                                       targetArea: nil, calories: 54.6, heartRate: .init(avg: 118, max: 151), movements: [])
        let record = TonalHealthExport.record(l, detail: detail, now: now)
        XCTAssertEqual(record?.syncIdentifier, "homegym-tonal-x")
        XCTAssertEqual(record?.title, "Alex Pull Progression")
        XCTAssertEqual(record?.start, l.start)
        XCTAssertEqual(record?.end, l.end)
        XCTAssertEqual(record?.activeKcal ?? 0, 54.6, accuracy: 0.001)
        XCTAssertEqual(record?.averageHeartRate, 118)
        XCTAssertEqual(record?.maxHeartRate, 151)
        XCTAssertEqual(record?.volumeLb, 2500)
        XCTAssertEqual(record?.reps, 48)

        detail.calories = 0
        detail.heartRate = .init(avg: 300, max: 12)
        let odd = TonalHealthExport.record(l, detail: detail, now: now)
        XCTAssertNil(odd?.activeKcal)
        XCTAssertNil(odd?.averageHeartRate)
        XCTAssertNil(odd?.maxHeartRate)

        detail.heartRate = .init(avg: 150, max: 120)  // a max under the average is a bad reading
        XCTAssertNil(TonalHealthExport.record(l, detail: detail, now: now)?.averageHeartRate)

        // Measured by the Tonal itself, the heart rate stands in the other field.
        detail.heartRate = nil
        detail.heartRateSummary = .init(avgBpm: 107, maxBpm: 157)
        XCTAssertEqual(detail.pulse, .init(avg: 107, max: 157))
        XCTAssertEqual(TonalHealthExport.record(l, detail: detail, now: now)?.maxHeartRate, 157)

        // Without detail it still has the lift's own volume and reps, and a title.
        var untitled = l; untitled.title = " "
        let bare = TonalHealthExport.record(untitled, detail: nil, now: now)
        XCTAssertEqual(bare?.title, "Tonal workout")
        XCTAssertEqual(bare?.volumeLb, 5000)
        XCTAssertNil(bare?.activeKcal)
        XCTAssertNil(TonalHealthExport.record(lift("y", "2026-11-20T18:00:00Z", minutes: 0.2), detail: nil, now: now))
    }

    func testPagingReadsEverythingFirstThenOnlyBackToTheHorizon() {
        let page = (0..<100).map { lift("p\($0)", "2026-11-20T18:00:00Z", minutes: 40) }
        XCTAssertTrue(TonalHealthExport.needsOlderPage(page, limit: 100, horizon: nil))
        XCTAssertFalse(TonalHealthExport.needsOlderPage(Array(page.prefix(40)), limit: 100, horizon: nil))  // the last page
        XCTAssertTrue(TonalHealthExport.needsOlderPage(page, limit: 100, horizon: at("2026-11-19T00:00:00Z")))
        XCTAssertFalse(TonalHealthExport.needsOlderPage(page + [lift("old", "2026-11-01T18:00:00Z", minutes: 40)],
                                                        limit: 100, horizon: at("2026-11-19T00:00:00Z")))
        // Newest first: once a whole page is imported cloud history, everything older is too, so paging stops.
        let mixed = (0..<100).map { i -> GymActivity in var l = lift("m\(i)", "2026-11-20T18:00:00Z", minutes: 40); l.hasSets = i < 24; return l }
        XCTAssertTrue(TonalHealthExport.needsOlderPage(mixed, limit: 100, horizon: nil))
        let cloudPage = mixed.map { l -> GymActivity in var c = l; c.hasSets = false; return c }
        XCTAssertFalse(TonalHealthExport.needsOlderPage(cloudPage, limit: 100, horizon: nil))
        XCTAssertFalse(TonalHealthExport.needsOlderPage(cloudPage, limit: 100, horizon: at("2026-11-19T00:00:00Z")))
        let next = TonalHealthExport.nextHorizon(after: [lift("a", "2026-11-20T18:00:00Z", minutes: 40), lift("b", "2026-10-01T18:00:00Z", minutes: 40)])
        XCTAssertEqual(next, at("2026-11-13T18:00:00Z"))
        XCTAssertNil(TonalHealthExport.nextHorizon(after: []))
    }

    func testErrorsSayWhatToDoInPlainWords() {
        let tailscale = HomeGymError.transport(URLError(.cannotFindHost))
        XCTAssertEqual(tailscale.title, "Can’t reach your gym")
        XCTAssertFalse(tailscale.localizedDescription.contains("Tailscale"))
        XCTAssertTrue(tailscale.needsTailscale)
        XCTAssertTrue(tailscale.isConnectivity)
        XCTAssertTrue(HomeGymError.transport(URLError(.timedOut)).needsTailscale)
        XCTAssertEqual(HomeGymError.transport(URLError(.notConnectedToInternet)), .offline)
        XCTAssertFalse(HomeGymError.offline.needsTailscale)
        XCTAssertTrue(HomeGymError.offline.isConnectivity)

        let gateway = HomeGymError.server(status: 502, message: "Bad Gateway")
        XCTAssertTrue(gateway.isConnectivity)
        XCTAssertFalse(gateway.localizedDescription.contains("Bad Gateway"))
        let crash = HomeGymError.server(status: 500, message: "Traceback (most recent call last)")
        XCTAssertFalse(crash.isConnectivity)
        XCTAssertFalse(crash.localizedDescription.contains("Traceback"))
        XCTAssertEqual(HomeGymError.server(status: 400, message: "Add a movement to block 1").localizedDescription, "Add a movement to block 1")
        for error in [tailscale, .offline, gateway, crash, .decoding("x"), .badAddress, .notAllowed("Sam"),
                      .server(status: 403, message: "Forbidden"), .server(status: 404, message: "Unknown path")] {
            let text = error.localizedDescription.lowercased()
            XCTAssertFalse(text.contains("server"), text)
            XCTAssertFalse(text.contains("http"), text)
        }
        // A page is loaded again by itself. A change isn't sent again, so nothing may promise that.
        for error in [tailscale, .offline, gateway, .server(status: 503, message: ""), .server(status: 504, message: "")] {
            XCTAssertEqual(error.changeWords, "Your gym didn’t answer. Try again.")
        }
        for error in [crash, .badToken, .server(status: 409, message: "More machines than that do not fit in one gym")] {
            XCTAssertEqual(error.changeWords, error.localizedDescription)
            XCTAssertFalse(error.changeWords.contains("will retry"))
        }
    }
}
