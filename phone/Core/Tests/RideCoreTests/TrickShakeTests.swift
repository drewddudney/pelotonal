import XCTest
@testable import RideCore

final class TrickShakeTests: HomeTestCase {
    func testSteeringAndPedalVibrationDoNotTrick() {
        var shake = TrickShake()
        for i in 0..<120 { XCTAssertFalse(shake.sample(x: sin(Double(i))*0.3,y: 0.2,z: 0.1,at: Double(i)/60)) }
    }
    func testSingleBumpDoesNotTrick() {
        var shake = TrickShake()
        XCTAssertFalse(shake.sample(x: 0,y: 1.8,z: 0,at: 1))
        XCTAssertFalse(shake.sample(x: 0,y: 0,z: 0,at: 1.5))
        XCTAssertFalse(shake.sample(x: 0,y: -1.8,z: 0,at: 1.6))
    }
    func testShakeTriggersOnceAndRearms() {
        var shake = TrickShake()
        XCTAssertFalse(shake.sample(x: 1.8,y: 0,z: 0,at: 1))
        XCTAssertTrue(shake.sample(x: -1.8,y: 0,z: 0,at: 1.12))
        XCTAssertFalse(shake.sample(x: 1.8,y: 0,z: 0,at: 1.22))
        XCTAssertFalse(shake.sample(x: -1.8,y: 0,z: 0,at: 1.32))
        XCTAssertFalse(shake.sample(x: 0,y: 0,z: 1.8,at: 2))
        XCTAssertTrue(shake.sample(x: 0,y: 0,z: -1.8,at: 2.12))
    }
    func testBadMotionAndPausedResetDoNotReplayImpulse() {
        var shake = TrickShake()
        XCTAssertFalse(shake.sample(x: 1.8,y: 0,z: 0,at: 1))
        shake.reset()
        XCTAssertFalse(shake.sample(x: -1.8,y: 0,z: 0,at: 1.12))
        XCTAssertFalse(shake.sample(x: .nan,y: 0,z: 0,at: 1.2))
        XCTAssertFalse(shake.sample(x: 1.8,y: 0,z: 0,at: 1.3))
    }
}
