import XCTest
@testable import RideCore

/// New Code, and the time a code gives. Written for any pair of phones: `owner` is the phone being opened, and its
/// partner's phone shows the codes for it.
final class PartnerCodeTimeTests: HomeTestCase {
    private let key = PartnerKey(bytes: Data(1...10))!
    /// The phone being opened. Its partner's phone shows the codes for it.
    private let owner = Rider.allCases[0]
    /// 2026-11-24 00:00:00 UTC, the start of a step.
    private let start = Date(timeIntervalSince1970: 1_795_478_400)
    private let central: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Winnipeg")!
        return calendar
    }()
    private var step0: Int64 { PartnerCode.stepIndex(at: start) }
    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }
    private func code(_ step: Int64) -> String { PartnerCode.code(key: key, for: owner, step: step) }
    private func shown(_ showing: PartnerCodeShowing, at seconds: TimeInterval) -> String { showing.code(key: key, for: owner, at: at(seconds)) }
    private func lockState(_ settings: EarnSettings = EarnSettings()) -> LockState {
        LockState(enabled: true, ledger: EarnedTime(owner: owner, settings: settings, now: start, calendar: central), paired: true)
    }

    // MARK: New Code, on the phone showing the code

    func testTheCodeFollowsTheClockUntilNewCodeIsPressed() {
        var showing = PartnerCodeShowing()
        XCTAssertEqual(shown(showing, at: 20), PartnerCode.code(key: key, for: owner, at: at(20)), "the clock's code, as before")
        XCTAssertFalse(showing.isAhead(at: at(20)))
        XCTAssertEqual(showing.secondsLeft(at: at(20)), 160)
        XCTAssertEqual(showing.fraction(at: at(20)), 160.0 / 180, accuracy: 0.001)

        XCTAssertTrue(showing.makeNew(at: at(20)))
        XCTAssertEqual(shown(showing, at: 20), code(step0 + 1), "the next code, at once")
        XCTAssertTrue(showing.isAhead(at: at(20)))
        // It shows until the clock passes it: the rest of this step and the whole of the next.
        XCTAssertEqual(showing.secondsLeft(at: at(20)), 340)
        XCTAssertEqual(showing.fraction(at: at(20)), 1, accuracy: 0.001, "a full ring when it's made")
        XCTAssertEqual(shown(showing, at: 200), code(step0 + 1))
        XCTAssertFalse(showing.isAhead(at: at(200)), "the clock has caught up with it")
        XCTAssertEqual(showing.fraction(at: at(190)), 0.5, accuracy: 0.001, "halfway through its 340 seconds")
        XCTAssertEqual(shown(showing, at: 360), code(step0 + 2), "then the clock's code again")
        XCTAssertEqual(showing.secondsLeft(at: at(370)), 170)
        XCTAssertEqual(showing.fraction(at: at(370)), 170.0 / 180, accuracy: 0.001)
    }

    func testNewCodeGoesNoFurtherThanTheOtherPhoneLooks() {
        var showing = PartnerCodeShowing()
        for ahead in 1...PartnerCode.mostAhead {
            XCTAssertTrue(showing.canMakeNew(at: at(30)))
            XCTAssertTrue(showing.makeNew(at: at(30)))
            XCTAssertEqual(showing.step(at: at(30)), step0 + ahead)
        }
        XCTAssertFalse(showing.canMakeNew(at: at(31)))
        XCTAssertFalse(showing.makeNew(at: at(31)), "one more would be refused by the other phone")
        XCTAssertEqual(showing.step(at: at(31)), step0 + PartnerCode.mostAhead, "and nothing changed")
        XCTAssertEqual(showing.secondsUntilNew(at: at(31)), 149, "another when the clock moves on a step")
        XCTAssertEqual(showing.secondsUntilNew(at: at(180)), 0)
        XCTAssertTrue(showing.makeNew(at: at(180)))
        XCTAssertEqual(showing.step(at: at(180)), step0 + PartnerCode.mostAhead + 1)
        XCTAssertEqual(PartnerCodeGate.window(at: at(180)).upperBound, step0 + PartnerCode.mostAhead + 1, "which the other phone now takes")
    }

    func testEachNewCodeOpensTheOtherPhoneRightAway() {
        var showing = PartnerCodeShowing()
        var gate = PartnerCodeGate()
        let first = shown(showing, at: 10)
        XCTAssertEqual(gate.check(first, key: key, owner: owner, now: at(10)), .accepted)
        XCTAssertEqual(gate.check(first, key: key, owner: owner, now: at(15)), .used, "a code works once")
        // Without New Code the next one would be nearly three minutes away. With it: now, and again, and again.
        for press in 1...PartnerCode.mostAhead {
            XCTAssertTrue(showing.makeNew(at: at(20 + Double(press))))
            XCTAssertEqual(gate.check(shown(showing, at: 21 + Double(press)), key: key, owner: owner, now: at(22 + Double(press))), .accepted)
        }
        XCTAssertEqual(gate.failures, 0)
    }

    func testTheCodeShowingBeforeNewCodeWorksUntilANewerOneIsUsed() {
        var showing = PartnerCodeShowing()
        let old = shown(showing, at: 10)
        showing.makeNew(at: at(12))
        let new = shown(showing, at: 12)
        XCTAssertNotEqual(old, new)
        // The phones don't talk, so New Code can't take the old code back.
        var oldFirst = PartnerCodeGate()
        XCTAssertEqual(oldFirst.check(old, key: key, owner: owner, now: at(14)), .accepted, "the old code still works")
        XCTAssertEqual(oldFirst.check(new, key: key, owner: owner, now: at(15)), .accepted, "and the new one after it")
        // Once the new one is used, the old one is spent.
        var newFirst = PartnerCodeGate()
        XCTAssertEqual(newFirst.check(new, key: key, owner: owner, now: at(14)), .accepted)
        XCTAssertEqual(newFirst.check(old, key: key, owner: owner, now: at(15)), .used)
        // Left alone, the old one runs out with the step after its own, as every code does.
        var late = PartnerCodeGate()
        XCTAssertEqual(late.check(old, key: key, owner: owner, now: at(359)), .accepted)
        var later = PartnerCodeGate()
        XCTAssertEqual(later.check(old, key: key, owner: owner, now: at(360)), .wrong(triesLeft: PartnerCodeGate.tries - 1))
    }

    func testThePhoneBeingOpenedTakesCodesOnlyAFewStepsAhead() {
        XCTAssertEqual(PartnerCodeGate.window(at: at(10)), (step0 - 1)...(step0 + PartnerCode.mostAhead))
        var gate = PartnerCodeGate()
        XCTAssertEqual(gate.check(code(step0 + PartnerCode.mostAhead), key: key, owner: owner, now: at(10)), .accepted)
        var tooFar = PartnerCodeGate()
        XCTAssertEqual(tooFar.check(code(step0 + PartnerCode.mostAhead + 1), key: key, owner: owner, now: at(10)),
                       .wrong(triesLeft: PartnerCodeGate.tries - 1))
        var behind = PartnerCodeGate()
        XCTAssertEqual(behind.check(code(step0 - 2), key: key, owner: owner, now: at(10)), .wrong(triesLeft: PartnerCodeGate.tries - 1))
    }

    func testAfterACodeAheadOfTheClockIsUsedNewCodeStillGivesTheNextOne() {
        // New Code twice, and that code used straight away.
        var showing = PartnerCodeShowing()
        showing.makeNew(at: at(5))
        showing.makeNew(at: at(6))
        var gate = PartnerCodeGate()
        XCTAssertEqual(gate.check(shown(showing, at: 7), key: key, owner: owner, now: at(8)), .accepted)
        // The clock's codes up to it are spent now.
        XCTAssertEqual(gate.check(code(step0), key: key, owner: owner, now: at(9)), .used)
        XCTAssertEqual(gate.check(code(step0 + 1), key: key, owner: owner, now: at(200)), .used)
        // Three minutes on, the showing phone still shows the used one (it can't know)…
        XCTAssertEqual(shown(showing, at: 200), code(step0 + 2))
        XCTAssertEqual(gate.check(shown(showing, at: 200), key: key, owner: owner, now: at(201)), .used)
        // …and New Code gives the one after it, which works.
        XCTAssertTrue(showing.makeNew(at: at(202)))
        XCTAssertEqual(gate.check(shown(showing, at: 203), key: key, owner: owner, now: at(204)), .accepted)
    }

    func testWhatNewCodeShowsSurvivesARestart() throws {
        var showing = PartnerCodeShowing()
        showing.makeNew(at: at(20))
        let copy = try JSONDecoder().decode(PartnerCodeShowing.self, from: JSONEncoder().encode(showing))
        XCTAssertEqual(copy, showing)
        XCTAssertEqual(shown(copy, at: 25), code(step0 + 1), "it keeps showing the code New Code made")
        XCTAssertEqual(try JSONDecoder().decode(PartnerCodeShowing.self, from: Data("{}".utf8)), PartnerCodeShowing())
    }

    // MARK: The time a code gives, on the phone being opened

    func testAnAcceptedCodeOpensExactlyTheLengthPicked() {
        var state = lockState()
        XCTAssertFalse(state.hasCodeGrant(now: at(10)))
        XCTAssertEqual(state.enterCode(code(step0), key: key, owner: owner, now: at(10)), .accepted)
        XCTAssertTrue(state.hasCodeGrant(now: at(11)))
        XCTAssertNil(state.ledger.window, "nothing opens until a length is picked")

        let window = state.openWithCode(seconds: 10 * 60, now: at(20), calendar: central)
        XCTAssertEqual(window?.meter?.allowance, 600, "ten minutes of use: what was picked")
        XCTAssertEqual(window?.paid, 0, "a code costs the bank nothing")
        XCTAssertEqual(state.ledger.window, window)
        XCTAssertTrue(state.ledger.isOpen(at: at(21)))
        XCTAssertEqual(state.ledger.balance, 0)
        let entry = state.ledger.entries.last
        XCTAssertEqual(entry?.kind, .partner)
        XCTAssertEqual(entry?.amount, 600)
        XCTAssertEqual(entry?.seconds, 0)

        XCTAssertFalse(state.hasCodeGrant(now: at(21)))
        XCTAssertNil(state.openWithCode(seconds: 600, now: at(22), calendar: central), "one code, one opening")
        XCTAssertEqual(state.ledger.window, window)
    }

    func testByTheClockThePickIsTheTimeOpen() {
        var settings = EarnSettings()
        settings.countsUse = false
        var state = lockState(settings)
        XCTAssertEqual(state.enterCode(code(step0), key: key, owner: owner, now: at(10)), .accepted)
        let window = state.openWithCode(seconds: 7 * 60, now: at(30), calendar: central)
        XCTAssertNil(window?.meter)
        XCTAssertEqual(window?.end, at(30 + 7 * 60))
        XCTAssertTrue(state.ledger.settle(now: at(30 + 7 * 60), calendar: central), "and it locks again then")
    }

    func testOneCodeOpensAMinuteToFourHours() {
        XCTAssertEqual(PartnerCode.longest, 4 * 3600, "asked: \"Up to 4 hours\"")
        XCTAssertEqual(PartnerCode.longestWords, "4 hours")
        XCTAssertEqual(PartnerCode.length(5 * 60), 300)
        XCTAssertEqual(PartnerCode.length(4 * 3600), 4 * 3600)
        XCTAssertEqual(PartnerCode.length(5 * 3600), 4 * 3600, "never more than 4 hours")
        XCTAssertEqual(PartnerCode.length(10), 60, "a minute at least")
        XCTAssertEqual(PartnerCode.length(-60), 60)

        // The ledger and the lock keep to it whatever they are asked for.
        var bank = EarnedTime(owner: owner, now: start, calendar: central)
        XCTAssertEqual(bank.partnerUnlock(seconds: 3 * 3600, now: at(0), calendar: central).meter?.allowance, 3 * 3600)
        var tooMuch = lockState()
        _ = tooMuch.enterCode(code(step0), key: key, owner: owner, now: at(10))
        XCTAssertEqual(tooMuch.openWithCode(seconds: 6 * 3600, now: at(20), calendar: central)?.meter?.allowance, 4 * 3600)
    }

    func testThePickerGoesByQuarterHoursAfterTheFirstHour() {
        let steps = UnlockChoices.code(presets: [])
        XCTAssertEqual(steps.prefix(5), [60, 120, 180, 240, 300], "a minute at a time to 5")
        XCTAssertEqual(Array(steps.prefix(16).suffix(11)), Array(stride(from: 600, through: 3600, by: 300)), "5-minute steps to an hour")
        XCTAssertEqual(Array(steps.suffix(12)), Array(stride(from: 4500, through: 4 * 3600, by: 900)), "quarter hours to 4 hours")
        XCTAssertEqual(steps.count, 28)
        XCTAssertEqual(UnlockChoices.code(), steps, "15 and 30 minutes are steps already")
        let odd = UnlockChoices.code(presets: [65, 200])
        XCTAssertEqual(odd.count, 30, "a Use Now length between two steps is a step too, so its quick pick lands")
        XCTAssertTrue(odd.contains(65 * 60) && odd.contains(200 * 60))
        XCTAssertEqual(odd, odd.sorted())
        // A shorter most, for the picker's own sake: the same steps up to it, and the most itself.
        XCTAssertEqual(UnlockChoices.code(most: 30 * 60, presets: []), [60, 120, 180, 240, 300, 600, 900, 1200, 1500, 1800])
        XCTAssertEqual(UnlockChoices.code(most: 100 * 60, presets: []).suffix(3), [4500, 5400, 6000])
        XCTAssertEqual(UnlockChoices.code(most: 30, presets: []), [])
    }

    func testAnAcceptedCodeWaitsTenMinutesForItsLength() {
        var state = lockState()
        XCTAssertEqual(state.enterCode(code(step0), key: key, owner: owner, now: at(10)), .accepted)
        XCTAssertEqual(PartnerCode.grantLife, 600)
        XCTAssertTrue(state.hasCodeGrant(now: at(10 + PartnerCode.grantLife - 1)), "the picker was closed: it's still there")
        XCTAssertFalse(state.hasCodeGrant(now: at(10 + PartnerCode.grantLife)))
        XCTAssertNil(state.openWithCode(seconds: 300, now: at(10 + PartnerCode.grantLife), calendar: central), "too late: it needs a new code")
        XCTAssertNil(state.ledger.window)
        XCTAssertNil(state.codeGrant)
        // A clock that went back doesn't stretch it.
        var back = lockState()
        _ = back.enterCode(code(step0), key: key, owner: owner, now: at(100))
        XCTAssertFalse(back.hasCodeGrant(now: at(99)))
    }

    func testOnlyAnAcceptedCodeGivesTime() {
        var state = lockState()
        let wrong = (0..<1_000_000).lazy.map { String(format: "%06d", $0) }
            .first { guess in PartnerCodeGate.window(at: self.at(10)).allSatisfy { self.code($0) != guess } }!
        XCTAssertEqual(state.enterCode(wrong, key: key, owner: owner, now: at(10)), .wrong(triesLeft: PartnerCodeGate.tries - 1))
        XCTAssertNil(state.codeGrant)
        XCTAssertNil(state.openWithCode(seconds: 300, now: at(11), calendar: central))
        XCTAssertNil(state.ledger.window)

        XCTAssertEqual(state.enterCode(code(step0), key: key, owner: owner, now: at(12)), .accepted)
        XCTAssertNotNil(state.openWithCode(seconds: 300, now: at(13), calendar: central))
        XCTAssertEqual(state.enterCode(code(step0), key: key, owner: owner, now: at(14)), .used, "the same code typed again")
        XCTAssertNil(state.openWithCode(seconds: 300, now: at(15), calendar: central), "gives nothing more")

        // A code that approves a change to the lock is checked by the gate alone and gives no time.
        var approving = lockState()
        XCTAssertEqual(approving.gate.check(code(step0), key: key, owner: owner, now: at(10)), .accepted)
        XCTAssertNil(approving.codeGrant)
        XCTAssertNil(approving.openWithCode(seconds: 300, now: at(11), calendar: central))
    }

    func testTimeFromACodeAddsToAnUnlockThatIsRunning() throws {
        var settings = EarnSettings()
        settings.countsUse = false
        var state = lockState(settings)
        state.ledger.credit([.lift(id: "a", title: "Lift", tensionSeconds: 600, ended: at(-600))], now: at(0), calendar: central)
        XCTAssertEqual(state.ledger.balance, 50 * 60)
        try state.ledger.unlock(seconds: 600, now: at(0), calendar: central)
        XCTAssertEqual(state.enterCode(code(step0), key: key, owner: owner, now: at(60)), .accepted)
        let longer = state.openWithCode(seconds: 300, now: at(120), calendar: central)
        XCTAssertEqual(longer?.end, at(600 + 300), "five more minutes on top of the ten")
        XCTAssertEqual(state.ledger.lockNow(now: at(130), calendar: central), 480,
                       "the code's minutes go first, so the bank's eight left come back whole")
    }

    func testAStateSavedBeforeTheChangeStillReads() throws {
        let state = lockState()
        let saved = try JSONEncoder().encode(state)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        XCTAssertNil(fields["codeGrant"], "no grant: nothing written, as in a state saved by an older build")
        let old = try JSONDecoder().decode(LockState.self, from: saved)
        XCTAssertNil(old.codeGrant)
        XCTAssertEqual(old, state)

        var granted = state
        _ = granted.enterCode(code(step0), key: key, owner: owner, now: at(10))
        let copy = try JSONDecoder().decode(LockState.self, from: JSONEncoder().encode(granted))
        XCTAssertEqual(copy, granted)
        XCTAssertTrue(copy.hasCodeGrant(now: at(20)), "an app restart doesn't lose the accepted code")
    }

    // MARK: What the lock screen says

    func testTheLockScreenSaysACodeOpensUpToFourHours() {
        var settings = EarnSettings()
        settings.emergencyMinutes = 0
        let bank = EarnedTime(owner: owner, settings: settings, now: start, calendar: central)
        let partner = owner.partner.rawValue
        XCTAssertEqual(PartnerCodeAsk.noticeBody(bank),
                       "Tap to type the code showing on \(partner)’s iPhone. You pick how long it opens your apps, up to 4 hours.")
        let screen = LockScreen.make(bank, paired: true, canNotify: true, opensApp: true, now: at(10), calendar: central)
        XCTAssertEqual(screen.secondaryAction, .code)
        XCTAssertTrue(screen.subtitle.hasSuffix("\(partner)’s Pelotonal shows a code that opens up to 4 hours."), screen.subtitle)
    }

    func testTheOldMostACodeOpensIsReadNoMore() throws {
        let old = #"{"emergencyMinutes": 5, "partnerMinutes": 60}"#
        let settings = try JSONDecoder().decode(EarnSettings.self, from: Data(old.utf8))
        XCTAssertEqual(settings.emergencyMinutes, 5)
        let saved = String(decoding: try JSONEncoder().encode(settings), as: UTF8.self)
        XCTAssertFalse(saved.contains("partnerMinutes"), saved)
    }
}
