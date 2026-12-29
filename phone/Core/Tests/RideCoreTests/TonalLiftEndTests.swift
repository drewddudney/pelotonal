import XCTest
@testable import RideCore

final class TonalLiftEndTests: HomeTestCase {
    private let idle = TonalLinkState(phase: .idle, people: [])
    private let saved = TonalLinkState(phase: .saved, people: [.alex])
    private let alexs = TonalLinkState(phase: .lifting, people: [.alex])
    private let sams = TonalLinkState(phase: .lifting, people: [.sam])
    private let partner = TonalLinkState(phase: .lifting, people: [.alex, .sam])
    private let guest = TonalLinkState(phase: .lifting, people: [])

    /// A lift started by hand before the watch's link was ready, then the link's first state (the workout open), drops and
    /// reconnects all lift long, and the Tonal's close 4 s after a reconnect: it ends the lift.
    func testAlexsLiftStartedByHandEndsWhenTheTonalCloses() {
        var end = TonalLiftEnd()                       // started by hand, the Tonal not read yet
        XCTAssertFalse(end.sawOpen)
        var step = end.follow(alexs, wearer: .alex)    // the link ready: his workout open
        XCTAssertFalse(step.over); XCTAssertTrue(step.opened)
        for _ in 0..<30 {                              // each reconnect reads the state again
            step = end.follow(alexs, wearer: .alex)
            XCTAssertFalse(step.over); XCTAssertFalse(step.opened)
        }
        XCTAssertTrue(end.follow(idle, wearer: .alex).over)   // Finish and Save
    }

    func testSavedEndsItToo() {
        var end = TonalLiftEnd(sawOpen: true)
        XCTAssertTrue(end.follow(saved, wearer: .alex).over)
    }

    /// Lifting off the Tonal: no workout of the wearer's is ever open, so the Tonal never ends the lift, whatever
    /// else it does.
    func testALiftOffTheTonalIsNeverEndedByIt() {
        var end = TonalLiftEnd()
        for state in [idle, saved, sams, guest, idle, sams, idle] {
            XCTAssertFalse(end.follow(state, wearer: .alex).over)
        }
        XCTAssertFalse(end.sawOpen)
    }

    /// Someone else's workout alone changes nothing, but once the wearer's has been open, the Tonal moving on to
    /// someone else's means the wearer's is over (its close may have come while the link was down).
    func testSomeoneElsesWorkout() {
        var end = TonalLiftEnd()
        XCTAssertFalse(end.follow(sams, wearer: .alex).over)
        XCTAssertFalse(end.follow(alexs, wearer: .alex).over)
        XCTAssertTrue(end.follow(sams, wearer: .alex).over)

        var guestAfter = TonalLiftEnd(sawOpen: true)
        XCTAssertTrue(guestAfter.follow(guest, wearer: .alex).over)
    }

    func testAPartnerWorkoutCountsForBoth() {
        for wearer in [Rider.alex, .sam] {
            var end = TonalLiftEnd()
            let step = end.follow(partner, wearer: wearer)
            XCTAssertTrue(step.opened, "\(wearer)"); XCTAssertFalse(step.over)
            XCTAssertTrue(end.follow(idle, wearer: wearer).over, "\(wearer)")
        }
        // Alex's solo workout open says nothing about Sam's lift.
        var sam = TonalLiftEnd()
        XCTAssertFalse(sam.follow(alexs, wearer: .sam).opened)
        XCTAssertFalse(sam.follow(idle, wearer: .sam).over)
    }

    /// The watch relaunched mid-lift: what it saved comes back, and the first state read decides.
    func testARelaunchKeepsWhatTheLiftSaw() {
        var seen = TonalLiftEnd(sawOpen: true)
        XCTAssertFalse(seen.follow(alexs, wearer: .alex).over)
        XCTAssertTrue(seen.follow(idle, wearer: .alex).over)

        var notSeen = TonalLiftEnd(sawOpen: false)
        XCTAssertFalse(notSeen.follow(idle, wearer: .alex).over)
    }

    // MARK: The iPhone's message

    private let start = Date(timeIntervalSince1970: 1_000_000)

    func testThePhoneEndsALiftThatOverlappedTheWorkout() {
        let closed = start.addingTimeInterval(58 * 60)
        XCTAssertTrue(TonalLiftEnd.phoneSaysOver(sent: closed, openUntil: closed, phoneRider: .alex, liftStarted: start,
                                                 wearer: .alex, now: closed.addingTimeInterval(2)))
        // The phone's link was down at the close: it knew the workout open until the drop, which is after the start.
        XCTAssertTrue(TonalLiftEnd.phoneSaysOver(sent: closed, openUntil: start.addingTimeInterval(40 * 60), phoneRider: .alex,
                                                 liftStarted: start, wearer: .alex, now: closed))
    }

    /// Started 1 s after the Tonal opened the workout: the phone saw it open before the start and after it, so its last
    /// "open" is after the start.
    func testAStartJustAfterTheTonalOpenedCounts() {
        let closed = start.addingTimeInterval(3600)
        XCTAssertTrue(TonalLiftEnd.phoneSaysOver(sent: closed, openUntil: closed, phoneRider: .alex,
                                                 liftStarted: start, wearer: .alex, now: closed))
    }

    func testALateMessageChangesNothing() {
        let closed = start.addingTimeInterval(60)
        XCTAssertFalse(TonalLiftEnd.phoneSaysOver(sent: closed, openUntil: closed, phoneRider: .alex, liftStarted: start,
                                                  wearer: .alex, now: closed.addingTimeInterval(TonalLiftEnd.phoneMessageLimit)))
        XCTAssertTrue(TonalLiftEnd.phoneSaysOver(sent: closed, openUntil: closed, phoneRider: .alex, liftStarted: start,
                                                 wearer: .alex, now: closed.addingTimeInterval(TonalLiftEnd.phoneMessageLimit - 1)))
    }

    func testAnotherProfilesWorkoutChangesNothing() {
        let closed = start.addingTimeInterval(600)
        XCTAssertFalse(TonalLiftEnd.phoneSaysOver(sent: closed, openUntil: closed, phoneRider: .sam, liftStarted: start,
                                                  wearer: .alex, now: closed))
    }

    /// The phone's link was down when the workout closed; it came back after the wearer had started a lift off the
    /// Tonal. That lift began after the last moment the workout was known open, so it isn't ended.
    func testALiftStartedAfterTheWorkoutWasLastKnownOpenIsLeftAlone() {
        let dropped = start.addingTimeInterval(-300)
        let reconnected = start.addingTimeInterval(300)
        XCTAssertFalse(TonalLiftEnd.phoneSaysOver(sent: reconnected, openUntil: dropped, phoneRider: .alex, liftStarted: start,
                                                  wearer: .alex, now: reconnected))
        XCTAssertFalse(TonalLiftEnd.phoneSaysOver(sent: reconnected, openUntil: start, phoneRider: .alex, liftStarted: start,
                                                  wearer: .alex, now: reconnected))
    }

    /// An older phone sends only the time.
    func testAnOlderPhonesMessage() {
        let sent = start.addingTimeInterval(600)
        XCTAssertTrue(TonalLiftEnd.phoneSaysOver(sent: sent, openUntil: nil, phoneRider: nil, liftStarted: start,
                                                 wearer: .alex, now: sent))
        XCTAssertFalse(TonalLiftEnd.phoneSaysOver(sent: start.addingTimeInterval(-1), openUntil: nil, phoneRider: nil,
                                                  liftStarted: start, wearer: .alex, now: sent))
    }

    func testAWorkoutLeftBeforeTheWatchWasThereIsNotSaved() {
        XCTAssertTrue(TonalLiftEnd.neverHappened(fromPhone: true, heardOpen: false, lasted: 40))
        XCTAssertFalse(TonalLiftEnd.neverHappened(fromPhone: true, heardOpen: true, lasted: 40), "the Tonal had it open")
        XCTAssertFalse(TonalLiftEnd.neverHappened(fromPhone: true, heardOpen: false, lasted: 900), "a lift whose link came late")
        XCTAssertFalse(TonalLiftEnd.neverHappened(fromPhone: false, heardOpen: false, lasted: 40), "started by hand")
    }
}
