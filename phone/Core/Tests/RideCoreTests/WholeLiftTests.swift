import XCTest
@testable import RideCore

/// A watch that reached the Tonal for the last 17 of 66 minutes.
final class WholeLiftTests: HomeTestCase {
    private let start = Date(timeIntervalSince1970: 1_798_382_263)        // 08:37:43
    private func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }
    private func lift(_ from: Double = 0, _ to: Double = 66.3) -> WholeLift { .init(id: "L", rider: .alex, start: at(from), end: at(to)) }
    private func part(_ from: Double, _ to: Double, _ kcal: Double?, whole: Bool = false) -> WholeLift.Part {
        .init(id: UUID(), start: at(from), end: at(to), seconds: (to - from) * 60, kcal: kcal, whole: whole)
    }

    func testTheLiftOfTheDayBecomesWhole() {
        let part = part(49.3, 66.3, 129)
        guard case .replace(let from, let to, let kcal, let ids) = lift().step([part], usual: nil) else { return XCTFail("not replaced") }
        XCTAssertEqual(from, at(0)); XCTAssertEqual(to, at(66.3)); XCTAssertEqual(ids, [part.id])
        XCTAssertEqual(kcal ?? 0, 129 / 17 * 66.3, accuracy: 0.5)          // 503, the day before with the watch in all along: 493 in 67
    }
    func testAWatchThatWasInFromTheStartIsLeftAlone() {
        XCTAssertEqual(lift().step([part(0.4, 66.2, 490)], usual: nil), .nothing)
        XCTAssertEqual(lift().step([], usual: 7), .nothing)
    }
    func testTwoPartsWithAGapBecomeOne() {
        let a = part(0.2, 20, 140), b = part(40, 66.3, 184)
        guard case .replace(_, _, let kcal, let ids) = lift().step([a, b], usual: nil) else { return XCTFail("not replaced") }
        XCTAssertEqual(ids, [a.id, b.id])
        XCTAssertEqual(kcal ?? 0, 324 + 324 / 46.1 * 20.2, accuracy: 1)
    }
    func testAnotherWorkoutIsNotAPart() {
        XCTAssertEqual(lift().step([part(-60, 5, 300)], usual: nil), .nothing)       // the lift before, saved late
        XCTAssertEqual(lift().step([part(-300, 200, 900)], usual: nil), .nothing)
    }
    func testNothingMeasuredIsLost() {
        guard case .replace(let from, let to, _, _) = lift().step([part(50, 67, 129)], usual: nil) else { return XCTFail("not replaced") }
        XCTAssertEqual(from, at(0)); XCTAssertEqual(to, at(67))
    }
    func testAShortPartGoesByTheUsualRate() {
        guard case .replace(_, _, let kcal, _) = lift().step([part(64, 66.3, 3)], usual: 7) else { return XCTFail("not replaced") }
        XCTAssertEqual(kcal ?? 0, 3 + 64 * 7, accuracy: 0.5)
        guard case .replace(_, _, let bare, _) = lift().step([part(64, 66.3, 3)], usual: nil) else { return XCTFail("not replaced") }
        XCTAssertEqual(bare, 3)
        guard case .replace(_, _, let none, _) = lift().step([part(40, 66.3, nil)], usual: nil) else { return XCTFail("not replaced") }
        XCTAssertNil(none)
    }
    func testDoneTwiceItStaysOne() {
        let whole = part(0, 66.3, 503, whole: true)
        XCTAssertEqual(lift().step([whole], usual: 7), .nothing)
        let left = part(49.3, 66.3, 129)                                    // the app was stopped between saving and deleting
        XCTAssertEqual(lift().step([whole, left], usual: 7), .delete([left.id]))
    }
    func testTheTonalSaysSinceWhen() {
        let now = at(49.3)
        XCTAssertEqual(WholeLift.missedStart(began: at(0), now: now), at(0))
        XCTAssertNil(WholeLift.missedStart(began: at(49), now: now))         // just now
        XCTAssertNil(WholeLift.missedStart(began: at(60), now: now))         // a clock that is off
        XCTAssertNil(WholeLift.missedStart(began: at(-600), now: now))       // nobody closed it
        XCTAssertNil(WholeLift.missedStart(began: nil, now: now))
        XCTAssertEqual(WholeLift.kcal(measured: 40, over: 300, missed: 3000, usual: nil) ?? 0, 440, accuracy: 0.01)
        XCTAssertEqual(WholeLift.kcal(measured: 5, over: 60, missed: 3000, usual: nil), 5)
        XCTAssertEqual(WholeLift.kcal(measured: 40, over: 300, missed: 0, usual: 9), 40)
    }
    func testTheStatePacketCarriesTheStart() {
        let t = UInt32(1_798_382_263), u = t + 1800
        func le(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8(v >> (8 * $0) & 255) } }
        let both = TonalLinkProtocol.state(Data([2, 1, 3] + le(t) + le(u)), roster: .seeded)
        XCTAssertEqual(both?.began, [.alex: start, .sam: start.addingTimeInterval(1800)])
        let one = TonalLinkProtocol.state(Data([2, 1, 1] + le(t) + le(0)), roster: .seeded)
        XCTAssertEqual(one?.began, [.alex: start]); XCTAssertEqual(one?.lifting(for: .alex), true)
        XCTAssertEqual(TonalLinkProtocol.state(Data([2, 1, 3]), roster: .seeded)?.began, [:])
        XCTAssertEqual(TonalLinkProtocol.state(Data([2, 1, 3, 9]), roster: .seeded)?.people, [.alex, .sam])
    }
    func testThePhoneLeavesAPartOfTheWatchToTheWatch() throws {
        let json = """
        {"id":"L","title":"Push","start":"2026-12-27T14:37:43.327Z","end":"2026-12-27T15:44:03.444Z","durationSec":3975,"hasSets":true}
        """
        let activity = try HomeGymDecoding.decoder.decode(GymActivity.self, from: Data(json.utf8))
        let part = DateInterval(start: at(49.3), end: at(66.3)), now = at(600)
        XCTAssertEqual(TonalHealthExport.pending([activity], saved: [], existingWorkouts: [part], now: now).count, 1)
        XCTAssertEqual(TonalHealthExport.pending([activity], saved: [], existingWorkouts: [part], watch: [part], now: now).count, 0)
        XCTAssertEqual(TonalHealthExport.pending([activity], saved: [], existingWorkouts: [], now: now).count, 1)
    }
    func testAPartnerWhoJoinedLaterCountsFromThere() throws {
        func sets(_ first: String) throws -> GymActivityDetail {
            try HomeGymDecoding.decoder.decode(GymActivityDetail.self, from: Data("""
            {"id":"L","title":"Push","movements":[{"movementId":"m","name":"Press","offMachine":false,"sets":[{"warmUp":false,"dropSet":false,"burnout":false,"spotter":false,"eccentric":false,"chains":false,"start":"\(first)"}]}]}
            """.utf8))
        }
        let activity = try HomeGymDecoding.decoder.decode(GymActivity.self, from: Data("""
        {"id":"L","title":"Push","start":"2026-12-27T14:37:43.327Z","end":"2026-12-27T15:44:03.444Z","hasSets":true}
        """.utf8))
        let owner = WholeLift.from(activity, detail: try sets("2026-12-27T14:38:48.469Z"), rider: .alex, now: at(600))
        XCTAssertEqual(owner?.start.timeIntervalSince(start) ?? 99, 0.327, accuracy: 0.01)
        let joined = WholeLift.from(activity, detail: try sets("2026-12-27T15:10:00.000Z"), rider: .sam, now: at(600))
        XCTAssertEqual(joined?.start.timeIntervalSince(start) ?? 0, 31 * 60 + 17, accuracy: 1)
    }
}
