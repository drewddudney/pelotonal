import XCTest
@testable import RideCore

final class RideIdleTests: HomeTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    func testARideWhoseBikeWentQuietEndsAtItsLastPedaling() {
        var idle = RideIdle(began: start)
        XCTAssertNil(idle.leftBehind(onBike: true, cadence: 80, bikeRecording: true, now: at(40)))
        XCTAssertNil(idle.leftBehind(onBike: true, cadence: nil, bikeRecording: false, now: at(69)))
        XCTAssertEqual(idle.leftBehind(onBike: true, cadence: nil, bikeRecording: false, now: at(70)), at(40))
    }
    func testComingBackToThePedalsKeepsTheRide() {
        var idle = RideIdle(began: start)
        XCTAssertNil(idle.leftBehind(onBike: true, cadence: 80, bikeRecording: true, now: at(10)))
        XCTAssertNil(idle.leftBehind(onBike: true, cadence: 0, bikeRecording: false, now: at(35)))
        XCTAssertNil(idle.leftBehind(onBike: true, cadence: 70, bikeRecording: true, now: at(39)))
        XCTAssertNil(idle.leftBehind(onBike: true, cadence: nil, bikeRecording: false, now: at(68)))
    }
    func testAClassOffThePedalsGoesOnWhileTheBikeRecords() {
        var idle = RideIdle(began: start)
        XCTAssertNil(idle.leftBehind(onBike: true, cadence: 80, bikeRecording: true, now: at(5)))
        for minute in 6..<135 { XCTAssertNil(idle.leftBehind(onBike: true, cadence: 0, bikeRecording: true, now: at(Double(minute)))) }
        XCTAssertEqual(idle.leftBehind(onBike: true, cadence: 0, bikeRecording: true, now: at(135)), at(5))
    }
    func testAWorkoutThePhoneStartedForARideThatNeverCame() {
        var idle = RideIdle(began: start)
        XCTAssertNil(idle.leftBehind(onBike: true, cadence: nil, bikeRecording: false, now: at(29)))
        XCTAssertEqual(idle.leftBehind(onBike: true, cadence: nil, bikeRecording: false, now: at(30)), start)
    }
    func testAWorkoutWithoutTheBikeOnlyHasTheLongLimit() {
        var idle = RideIdle(began: start)
        XCTAssertNil(idle.leftBehind(onBike: false, cadence: nil, bikeRecording: false, now: at(239)))
        XCTAssertEqual(idle.leftBehind(onBike: false, cadence: nil, bikeRecording: false, now: at(240)), at(240))
    }
}
