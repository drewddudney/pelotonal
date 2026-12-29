import XCTest
@testable import RideCore

final class LiftLinkTests: HomeTestCase {
    /// A lift that loses the Tonal must never switch to the bike's pages.
    func testALiftNeverShowsTheRidePages() {
        XCTAssertEqual(WorkoutPages.choose(lift: true, tonalControls: true), .lift)
        XCTAssertEqual(WorkoutPages.choose(lift: true, tonalControls: false), .liftWithoutTonal)
        for controls in [true, false] {
            XCTAssertTrue(WorkoutPages.choose(lift: true, tonalControls: controls).isLift)
        }
    }

    /// And the other way: a Tonal within reach changes nothing about a ride.
    func testARideIsTheRidePagesWhateverTheTonalDoes() {
        for controls in [true, false] {
            XCTAssertEqual(WorkoutPages.choose(lift: false, tonalControls: controls), .ride)
            XCTAssertFalse(WorkoutPages.choose(lift: false, tonalControls: controls).isLift)
        }
    }

    func testTheNoticeNamesTheTonalAndNeverTheBike() {
        for link in LiftLinkNotice.Link.allCases {
            let notice = LiftLinkNotice.make(link)
            XCTAssertFalse(notice.title.isEmpty); XCTAssertFalse(notice.detail.isEmpty)
            for text in [notice.title, notice.detail] {
                XCTAssertFalse(text.localizedCaseInsensitiveContains("bike"), "\(link): \(text)")
                XCTAssertFalse(text.localizedCaseInsensitiveContains("ride"), "\(link): \(text)")
            }
        }
        XCTAssertEqual(LiftLinkNotice.button, "Reconnect to Tonal")
    }

    func testTryingAndRetry() {
        XCTAssertFalse(LiftLinkNotice.make(.notConnected).trying)
        XCTAssertTrue(LiftLinkNotice.make(.looking).trying)
        XCTAssertTrue(LiftLinkNotice.make(.connecting).trying)
        XCTAssertFalse(LiftLinkNotice.make(.withoutControls).trying)
        // Reconnect starts over in every state Bluetooth allows, a link that came up without its controls included.
        for link in [LiftLinkNotice.Link.notConnected, .looking, .connecting, .withoutControls] {
            XCTAssertTrue(LiftLinkNotice.make(link).canRetry, "\(link)")
        }
        // Bluetooth off or refused is fixed in Settings, and the page says where.
        for link in [LiftLinkNotice.Link.bluetoothOff, .bluetoothNotAllowed] {
            let notice = LiftLinkNotice.make(link)
            XCTAssertFalse(notice.canRetry); XCTAssertFalse(notice.trying)
            XCTAssertTrue(notice.detail.contains("Settings"))
        }
    }
}
