import XCTest
@testable import RideCore

final class PartnerCodeTests: HomeTestCase {
    /// Bytes 1…10, with values worked out separately (Python hmac/hashlib) so the two phones' maths is pinned.
    private let key = PartnerKey(bytes: Data(1...10))!
    /// 2026-11-24 00:00:00 UTC, the start of step 9,974,880.
    private let start = Date(timeIntervalSince1970: 1_795_478_400)

    // MARK: Pairing

    func testAnInviteReadsBackFromItsText() {
        let invite = PartnerInvite(key: key, from: .alex)
        XCTAssertEqual(invite.text, "04106-1050R-3GG28-ATDW8")
        XCTAssertEqual(PartnerInvite(text: invite.text, members: Rider.allCases), invite)
        XCTAssertEqual(PartnerInvite(text: " 04106 1050r 3gg28 atdw8 ", members: Rider.allCases), invite, "case, spaces and dashes don't matter")
        XCTAssertEqual(PartnerInvite(text: "o4Lo6-lO5OR-3GG28-ATDW8", members: Rider.allCases), invite, "O reads as 0, I and L as 1")
        XCTAssertEqual(PartnerInvite(qrPayload: "homegym-pair:04106-1050R-3GG28-ATDW8", members: Rider.allCases), invite)
        XCTAssertEqual(key.check, "2503")
    }

    func testTheTextSaysWhosePhoneMadeIt() throws {
        // The same key from Sam's phone reads differently, and the phone that types it knows it's the other one.
        let fromSam = PartnerInvite(key: key, from: .sam)
        XCTAssertEqual(fromSam.text, "04106-1050R-3GG28-AQFNJ")
        XCTAssertEqual(PartnerInvite(text: fromSam.text, members: Rider.allCases)?.from, .sam)
        XCTAssertEqual(PartnerInvite(text: "04106-1050R-3GG28-ATDW8", members: Rider.allCases)?.from, .alex)
        for rider in Rider.allCases {
            for _ in 0..<50 {
                let invite = try XCTUnwrap(PartnerInvite.make(from: rider))
                XCTAssertEqual(invite.text.count, 23)
                XCTAssertEqual(PartnerInvite(text: invite.text, members: Rider.allCases), invite)
                XCTAssertEqual(PartnerInvite(qrPayload: invite.qrPayload, members: Rider.allCases), invite)
            }
        }
        XCTAssertNotEqual(try XCTUnwrap(PartnerInvite.make(from: .alex)).key, try XCTUnwrap(PartnerInvite.make(from: .alex)).key)
    }

    func testAMistypedInviteIsRefused() {
        XCTAssertNil(PartnerInvite(text: "04106-1050R-3GG28-ATDW9", members: Rider.allCases), "one wrong character")
        XCTAssertNil(PartnerInvite(text: "14106-1050R-3GG28-ATDW8", members: Rider.allCases))
        XCTAssertNil(PartnerInvite(text: "04106-1050R-3GG28", members: Rider.allCases), "too short")
        XCTAssertNil(PartnerInvite(text: "04106-1050R-3GG28-ATDW8-0", members: Rider.allCases), "too long")
        XCTAssertNil(PartnerInvite(text: "04106-1050R-3GG28-ATDWU", members: Rider.allCases), "U isn't in the alphabet")
        XCTAssertNil(PartnerInvite(text: "", members: Rider.allCases))
        XCTAssertNil(PartnerInvite(qrPayload: "04106-1050R-3GG28-ATDW8", members: Rider.allCases), "a QR code that isn't a Pelotonal pairing")
        XCTAssertNil(PartnerInvite(qrPayload: "ridearcade://pair?code=123456", members: Rider.allCases))
        XCTAssertNil(PartnerKey(bytes: Data(1...9)))
    }

    // MARK: Codes

    func testCodesMatchTheReferenceValues() {
        XCTAssertEqual(PartnerCode.stepIndex(at: start), 9_974_880)
        XCTAssertEqual(PartnerCode.code(key: key, for: .alex, at: start), "131974")
        XCTAssertEqual(PartnerCode.code(key: key, for: .alex, at: start.addingTimeInterval(179)), "131974", "the same for three minutes")
        XCTAssertEqual(PartnerCode.code(key: key, for: .alex, at: start.addingTimeInterval(180)), "730650", "then a fresh one")
        XCTAssertEqual(PartnerCode.code(key: key, for: .alex, step: 9_974_887), "060950", "zeros kept")
        XCTAssertEqual(PartnerCode.code(key: key, for: .sam, at: start), "827075", "Sam's phone opens with a different code")
        XCTAssertEqual(PartnerCode.code(key: key, for: .sam, step: 9_974_881), "907553")
        XCTAssertEqual(PartnerCode.spaced("060950"), "060 950")
        XCTAssertEqual(PartnerCode.secondsLeft(at: start), 180)
        XCTAssertEqual(PartnerCode.secondsLeft(at: start.addingTimeInterval(100.5)), 80)
        XCTAssertEqual(PartnerCode.secondsLeft(at: start.addingTimeInterval(179.9)), 1)
    }

    func testAnotherKeyGivesOtherCodes() {
        let other = PartnerKey(bytes: Data(2...11))!
        XCTAssertNotEqual(PartnerCode.code(key: other, for: .alex, at: start), "131974")
    }

    // MARK: Using a code

    func testACodeWorksOnce() {
        var gate = PartnerCodeGate()
        let now = start.addingTimeInterval(20)
        let code = PartnerCode.code(key: key, for: .alex, at: now)   // what Sam's phone shows for Alex
        XCTAssertEqual(gate.check(code, key: key, owner: .alex, now: now), .accepted)
        XCTAssertEqual(gate.check(code, key: key, owner: .alex, now: now.addingTimeInterval(30)), .used)
        XCTAssertEqual(gate.check(" 131 974 ", key: key, owner: .alex, now: now.addingTimeInterval(40)), .used)
        // Still refused after its three minutes, when it would otherwise count as "the one before".
        XCTAssertEqual(gate.check(code, key: key, owner: .alex, now: start.addingTimeInterval(200)), .used)
        // The next code on Sam's phone works.
        let next = PartnerCode.code(key: key, for: .alex, at: start.addingTimeInterval(200))
        XCTAssertEqual(gate.check(next, key: key, owner: .alex, now: start.addingTimeInterval(200)), .accepted)
        XCTAssertEqual(gate.failures, 0, "a used code isn't a wrong guess")
    }

    func testTheCodeFromAMomentAgoStillWorks() {
        var gate = PartnerCodeGate()
        let read = PartnerCode.code(key: key, for: .alex, at: start.addingTimeInterval(170))
        XCTAssertEqual(gate.check(read, key: key, owner: .alex, now: start.addingTimeInterval(190)), .accepted, "read at 2:50, typed at 3:10")
        var late = PartnerCodeGate()
        XCTAssertEqual(late.check(read, key: key, owner: .alex, now: start.addingTimeInterval(370)), .wrong(triesLeft: 4), "two codes later it's gone")
        // A clock a little ahead on the other phone: the next step's code is taken, and spends this step's too.
        var ahead = PartnerCodeGate()
        let early = PartnerCode.code(key: key, for: .alex, step: 9_974_881)
        XCTAssertEqual(ahead.check(early, key: key, owner: .alex, now: start.addingTimeInterval(175)), .accepted)
        XCTAssertEqual(ahead.check("131974", key: key, owner: .alex, now: start.addingTimeInterval(176)), .used)
    }

    func testYourOwnPhoneNeverAcceptsTheCodeItShows() {
        // Alex's phone shows the code for Sam's phone. Typed into his own, it's just a wrong code.
        var alexsPhone = PartnerCodeGate()
        let shownOnAlexs = PartnerCode.code(key: key, for: Rider.alex.partner, at: start)
        XCTAssertEqual(alexsPhone.check(shownOnAlexs, key: key, owner: .alex, now: start), .wrong(triesLeft: 4))
        var samsPhone = PartnerCodeGate()
        XCTAssertEqual(samsPhone.check(shownOnAlexs, key: key, owner: .sam, now: start), .accepted)
    }

    func testWrongGuessesRunOut() {
        var gate = PartnerCodeGate()
        for left in [4, 3, 2, 1] {
            XCTAssertEqual(gate.check("000000", key: key, owner: .alex, now: start), .wrong(triesLeft: left))
        }
        XCTAssertEqual(gate.check("12", key: key, owner: .alex, now: start), .malformed, "not a code: not counted")
        XCTAssertEqual(gate.check("abcdef", key: key, owner: .alex, now: start), .malformed)
        XCTAssertEqual(gate.check("1234567", key: key, owner: .alex, now: start), .malformed)
        let until = start.addingTimeInterval(300)
        XCTAssertEqual(gate.check("000001", key: key, owner: .alex, now: start), .blocked(until: until), "the fifth wrong one")
        XCTAssertEqual(gate.check("131974", key: key, owner: .alex, now: start.addingTimeInterval(60)), .blocked(until: until),
                       "even the right code waits out the five minutes")
        let after = start.addingTimeInterval(301)
        XCTAssertEqual(gate.check(PartnerCode.code(key: key, for: .alex, at: after), key: key, owner: .alex, now: after), .accepted)

        // A right code clears the count.
        var again = PartnerCodeGate()
        _ = again.check("000000", key: key, owner: .alex, now: start)
        _ = again.check("000000", key: key, owner: .alex, now: start)
        XCTAssertEqual(again.check("131974", key: key, owner: .alex, now: start), .accepted)
        XCTAssertEqual(again.check("000000", key: key, owner: .alex, now: start), .wrong(triesLeft: 4))
    }

    func testTheGateSurvivesSaving() throws {
        var gate = PartnerCodeGate()
        _ = gate.check("131974", key: key, owner: .alex, now: start)
        _ = gate.check("000000", key: key, owner: .alex, now: start)
        let copy = try JSONDecoder().decode(PartnerCodeGate.self, from: JSONEncoder().encode(gate))
        XCTAssertEqual(copy, gate)
        var restored = copy
        XCTAssertEqual(restored.check("131974", key: key, owner: .alex, now: start), .used, "restarting the app doesn't make a code new again")
    }
}
