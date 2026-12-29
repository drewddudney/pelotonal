import XCTest
@testable import RideCore

final class WatchOwnerTests: HomeTestCase {
    func testBetweenWorkoutsItAlwaysChanges() {
        for phase in ["idle", "finished", "error"] {
            XCTAssertTrue(WatchOwner.changeable(phase: phase, lift: false), phase)
            XCTAssertTrue(WatchOwner.changeable(phase: phase, lift: true), phase)
        }
    }

    /// A lift takes a new owner while it waits on Health, runs or is paused.
    func testALiftTakesANewOwner() {
        for phase in ["starting", "running", "paused"] {
            XCTAssertTrue(WatchOwner.changeable(phase: phase, lift: true), phase)
        }
    }

    func testARideAndASavingOrRecoveringWorkoutDont() {
        for phase in ["starting", "running", "paused", "saving", "recovering"] {
            XCTAssertFalse(WatchOwner.changeable(phase: phase, lift: false), phase)
        }
        XCTAssertFalse(WatchOwner.changeable(phase: "saving", lift: true))
        XCTAssertFalse(WatchOwner.changeable(phase: "recovering", lift: true))
    }
}
