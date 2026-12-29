import XCTest
@testable import RideCore

/// The end-of-workout summary: the iPhone notification's words, when it still notifies, and finding the Tonal's lift or
/// the bike's ride the summary is about.
final class WorkoutSummaryTests: HomeTestCase {
    private let start = Date(timeIntervalSince1970: 1_795_990_000)

    private func summary(_ kind: WorkoutSummary.Kind = .lift, minutes: Double = 42, kcal: Double? = 312.4, avg: Double? = 127.6,
                         max: Double? = 171, watts: Double? = nil, session: UInt32? = nil, rider: Rider = .alex) -> WorkoutSummary {
        WorkoutSummary(id: UUID(), kind: kind, rider: rider, title: kind == .lift ? "Lift on the Tonal" : "Free ride",
                       started: start, ended: start.addingTimeInterval(minutes * 60 + 30), duration: minutes * 60 + 18,
                       activeCalories: kcal, averageHeart: avg, maxHeart: max, averageWatts: watts, bikeSession: session, healthSaved: true)
    }

    private func activity(_ id: String, from offset: Double, minutes: Double) -> GymActivity {
        let begin = start.addingTimeInterval(offset * 60)
        return GymActivity(id: id, workoutId: nil, title: id, start: begin, end: begin.addingTimeInterval(minutes * 60),
                           durationSec: minutes * 60, volumeLb: 1000, reps: 50, workJ: nil, workoutType: nil, targetArea: nil, hasSets: true)
    }

    private func ride(_ id: String, rider: Rider = .alex, endingAt offset: Double, minutes: Int64) -> HouseholdRide {
        HouseholdRide(id: id, rider: rider, completedAt: start.addingTimeInterval(offset * 60), durationMs: minutes * 60_000,
                      measuredMs: minutes * 60_000, workJoules: 300_000, distanceMeters: 10_000)
    }

    func testNotificationWords() {
        let lift = summary()
        XCTAssertEqual(lift.notificationTitle, "Lift done · 42:18")
        XCTAssertEqual(lift.notificationBody, "312 cal · avg 128 bpm · max 171. Tap for every set.")
        let ride = summary(.ride, minutes: 65, kcal: 540, avg: nil, max: nil, watts: 151.6)
        XCTAssertEqual(ride.notificationTitle, "Ride done · 1:05:18")
        XCTAssertEqual(ride.notificationBody, "540 cal · avg 152 W. Tap for the ride’s charts.")
        // Nothing measured: just where a tap goes.
        XCTAssertEqual(summary(kcal: nil, avg: nil, max: nil).notificationBody, "Tap for every set.")
        XCTAssertEqual(WorkoutSummary.clock(59.6), "1:00")
        XCTAssertEqual(WorkoutSummary.clock(-3), "0:00")
    }

    func testNoticeWindow() {
        let s = summary()
        XCTAssertTrue(s.noticeDue(now: s.ended.addingTimeInterval(5)))
        XCTAssertTrue(s.noticeDue(now: s.ended.addingTimeInterval(29 * 60)))
        // A copy that turns up long after (the iPhone was off): kept, but no notification.
        XCTAssertFalse(s.noticeDue(now: s.ended.addingTimeInterval(31 * 60)))
        // A watch clock far ahead of the phone's is not "now".
        XCTAssertFalse(s.noticeDue(now: s.ended.addingTimeInterval(-10 * 60)))
        XCTAssertTrue(s.watchShows(now: s.ended.addingTimeInterval(14 * 60)))
        XCTAssertFalse(s.watchShows(now: s.ended.addingTimeInterval(16 * 60)))
    }

    func testRoundTrip() throws {
        let s = summary(.ride, watts: 140, session: 123)
        XCTAssertEqual(try JSONDecoder().decode(WorkoutSummary.self, from: JSONEncoder().encode(s)), s)
    }

    func testMatchingLiftPicksTheMostOverlap() {
        let s = summary()   // 0 to 42.5 minutes
        let earlier = activity("earlier", from: -120, minutes: 30)      // two hours before: no
        let warmup = activity("warmup", from: -9, minutes: 8)           // ends 1 min before, inside the slack: a little
        let main = activity("main", from: 1, minutes: 40)               // the lift
        XCTAssertEqual(s.matchingLift(in: [earlier, warmup, main])?.id, "main")
        XCTAssertEqual(s.matchingLift(in: [earlier, warmup])?.id, "warmup")
        XCTAssertNil(s.matchingLift(in: [earlier]))
        XCTAssertNil(summary(.ride).matchingLift(in: [main]))
        // An activity with only a start and a duration still matches.
        var open = activity("open", from: 2, minutes: 20); open.end = nil
        XCTAssertEqual(s.matchingLift(in: [open])?.id, "open")
    }

    func testMatchingRideBySessionThenTime() {
        let id = "ride-2026-11-29-alex"
        let s = summary(.ride, session: BikeSession.hash(id))
        let other = ride("other", endingAt: 42, minutes: 42)     // overlaps fully, but the session says it's the other one
        let real = ride(id, endingAt: 300, minutes: 10)
        XCTAssertEqual(s.matchingRide(in: [other, real])?.id, id)
        // No session (no v2 bike): this rider's ride at the same time.
        let noSession = summary(.ride)
        XCTAssertEqual(noSession.matchingRide(in: [real, other])?.id, "other")
        // Sam's ride at the same time is not Alex's.
        XCTAssertNil(noSession.matchingRide(in: [ride("sam", rider: .sam, endingAt: 42, minutes: 42)]))
        XCTAssertNil(noSession.matchingRide(in: []))
    }

    /// Java's String.hashCode, unsigned, 0 kept for "no ride" (the bike's BlePackets.sessionHash).
    func testBikeSessionHashMatchesJava() {
        XCTAssertEqual(BikeSession.hash("hello"), 99_162_322)
        XCTAssertEqual(BikeSession.hash("abc"), 96_354)
        // "polygenelubricants".hashCode() == Integer.MIN_VALUE
        XCTAssertEqual(BikeSession.hash("polygenelubricants"), 2_147_483_648)
        // An id whose Java hash is 0 is 1, so it never reads as "no ride".
        XCTAssertEqual(BikeSession.hash("\u{0}"), 1)
        XCTAssertEqual(BikeSession.hash(""), 0)
        // UTF-16 units, not scalars: an emoji is two units.
        XCTAssertEqual(BikeSession.hash("😀"), UInt32(bitPattern: Int32(truncatingIfNeeded: 0xD83D * 31 + 0xDE00)))
    }
}
