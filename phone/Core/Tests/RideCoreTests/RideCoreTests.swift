import XCTest
@testable import RideCore

final class RideCoreTests: HomeTestCase {
    func testGrupettoPowerWithWheelAndCrank() throws {
        // CPS flags 0x30, 200 W, wheel pair, 10 crank revs at 1024 ticks.
        let data = Data([0x30,0,200,0, 1,0,0,0,0,0, 10,0,0,4])
        let packet = try BikePackets.cyclingPower(data)
        XCTAssertEqual(packet.watts, 200)
        XCTAssertEqual(packet.crank, CrankEvent(revolutions: 10, ticks: 1024))
        for length in 0..<data.count {
            XCTAssertThrowsError(try BikePackets.cyclingPower(data.prefix(length)))
        }
    }
    func testOptionalFieldsBeforeCrankAndSignedPower() throws {
        let data = Data([0x25,0,0xFF,0xFF, 80, 1,0, 11,0,0,8])
        let packet = try BikePackets.cyclingPower(data)
        XCTAssertEqual(packet.watts, 0)
        XCTAssertEqual(packet.crank?.revolutions, 11)
    }
    func testCadenceRolloverAndStoppedCrank() {
        var tracker = CadenceTracker()
        let t = Date(timeIntervalSince1970: 100)
        XCTAssertNil(tracker.update(CrankEvent(revolutions: 65535, ticks: 65024), at: t))
        XCTAssertEqual(tracker.update(CrankEvent(revolutions: 0, ticks: 512), at: t.addingTimeInterval(1)), 60)
        XCTAssertNil(tracker.update(CrankEvent(revolutions: 0, ticks: 512), at: t.addingTimeInterval(2)))
        XCTAssertEqual(tracker.update(CrankEvent(revolutions: 0, ticks: 512), at: t.addingTimeInterval(3)), 0)
    }
    func testCounterResetIsNotAnRPMSpike() {
        var tracker = CadenceTracker()
        let t = Date()
        _ = tracker.update(CrankEvent(revolutions: 100, ticks: 1000), at: t)
        XCTAssertNil(tracker.update(CrankEvent(revolutions: 0, ticks: 0), at: t.addingTimeInterval(1)))
    }
    func testCadenceWheelOffset() throws {
        let packet = Data([3, 1,0,0,0,0,0, 12,0,0,4])
        XCTAssertEqual(try BikePackets.cyclingCadence(packet)?.revolutions, 12)
        XCTAssertThrowsError(try BikePackets.cyclingCadence(packet.dropLast()))
    }
    func testFTMSCadenceUnitsAndGrupettoResistance() throws {
        let bytes = Data([0x64,0, 0,0, 180,0, 45,0, 250,0])
        let bridge = try BikePackets.indoorBike(bytes, grupettoLevels: true)
        XCTAssertEqual(bridge.cadence, 90)
        XCTAssertEqual(bridge.watts, 250)
        XCTAssertEqual(bridge.resistance, 45)
        XCTAssertEqual(try BikePackets.indoorBike(bytes, grupettoLevels: false).resistance, 4.5)
        XCTAssertThrowsError(try BikePackets.indoorBike(bytes.dropLast(), grupettoLevels: true))
    }
    func testFTMSMoreDataAndAbsentFields() throws {
        let bytes = Data([0x41,0, 150,0])
        let packet = try BikePackets.indoorBike(bytes, grupettoLevels: true)
        XCTAssertEqual(packet.watts, 150)
        XCTAssertNil(packet.cadence)
        XCTAssertNil(packet.resistance)
    }
    func testMetricFreshness() {
        let t = Date()
        let sample = TimedMetric(100, at: t)
        XCTAssertEqual(sample.fresh(at: t.addingTimeInterval(4)), 100)
        XCTAssertNil(sample.fresh(at: t.addingTimeInterval(6)))
        XCTAssertNil(sample.fresh(at: t.addingTimeInterval(-10)))
    }
    func testScheduleBoundariesValidationAndRoundTrip() throws {
        let plan = try RidePlan.practice.validated()
        XCTAssertNil(plan.cue(at: -1))
        XCTAssertEqual(plan.cue(at: 119)?.resistance, 25)
        XCTAssertEqual(plan.cue(at: 120)?.resistance, 35)
        XCTAssertNil(plan.cue(at: 480))
        XCTAssertEqual(try JSONDecoder().decode(RidePlan.self, from: JSONEncoder().encode(plan)), plan)
        var invalid = plan
        invalid.cues.append(RideCue(second: 120, resistance: 80))
        XCTAssertThrowsError(try invalid.validated())
        invalid = plan; invalid.cues[0].resistance = 101
        XCTAssertThrowsError(try invalid.validated())
        for link in ["http://studio.example/class", "https://me@studio.example/class", "https:///class", "javascript:alert(1)"] {
            invalid = plan; invalid.classURL = link
            XCTAssertThrowsError(try invalid.validated())
        }
        var linked = plan; linked.classURL = "https://studio.example/class"
        XCTAssertEqual(try linked.validated().classURL, linked.classURL)
    }
    func testShortClassAddsCuesWithoutReplacingTheLastEffort() throws {
        var plan = RidePlan(title: "Imported", duration: 30, cues: [
            RideCue(second: 0, resistance: 25), RideCue(second: 29, resistance: 40)
        ])
        for _ in 0..<28 {
            let next = try XCTUnwrap(plan.suggestedCue)
            XCTAssertEqual(next.resistance, 25)
            plan.cues.append(RideCue(second: next.second, resistance: next.resistance))
        }
        XCTAssertNil(plan.suggestedCue)
        XCTAssertEqual(plan.validDurations.lowerBound, 30, "an imported length stays")
        let saved = try plan.validated()
        XCTAssertEqual(saved.cue(at: 28)?.resistance, 25)
        XCTAssertEqual(saved.cue(at: 29)?.resistance, 40)
    }

    func testScheduleEditsRespectDurationAndCueLimits() throws {
        var plan = RidePlan.practice
        let next = try XCTUnwrap(plan.suggestedCue)
        XCTAssertEqual(next.second, 420)
        XCTAssertEqual(next.resistance, 20)
        XCTAssertEqual(plan.validDurations, 420...10_800, "the last cue is at 6:00")
        plan.duration = plan.validDurations.lowerBound
        XCTAssertNoThrow(try plan.validated())
        plan.duration = 1_200
        plan.cues = (0..<500).map { RideCue(second: $0, resistance: 25) }
        XCTAssertNoThrow(try plan.validated())
        XCTAssertNil(plan.suggestedCue)
        plan.cues.removeFirst()
        XCTAssertEqual(plan.suggestedCue?.second, 0)
    }

    func testClockPausesResumesAndSeeks() {
        let t = Date(timeIntervalSince1970: 100)
        var clock = RideClock()
        clock.resume(at: t); clock.pause(at: t.addingTimeInterval(10))
        XCTAssertEqual(clock.elapsed(at: t.addingTimeInterval(40)), 10)
        clock.resume(at: t.addingTimeInterval(40))
        XCTAssertEqual(clock.elapsed(at: t.addingTimeInterval(45)), 15)
        clock.seek(to: 120, at: t.addingTimeInterval(45))
        XCTAssertEqual(clock.elapsed(at: t.addingTimeInterval(50)), 125)
    }
    func testRideTogetherNativeBroadcastFixtures() throws {
        let power = try BikePackets.cyclingPower(Data([0,0,123,0]))
        XCTAssertEqual(power.watts, 123)
        XCTAssertNil(power.crank)
        let indoor = try BikePackets.indoorBike(Data([0x65,0,0xB4,0,0xDC,0,123,0]), grupettoLevels: false)
        XCTAssertEqual(indoor.watts, 123)
        XCTAssertEqual(indoor.cadence, 90)
        XCTAssertEqual(indoor.resistance, 22)
    }
}

private extension RidePlan {
    static var practice: RidePlan {
        RidePlan(id: UUID(uuidString: "60E5A500-5DE2-4A04-A045-000000000001")!,
                 title: "Practice schedule — not a Well class", duration: 480,
                 cues: [RideCue(second: 0, resistance: 25, note: "Practice the timer"),
                        RideCue(second: 120, resistance: 35, note: "Example cue"),
                        RideCue(second: 240, resistance: 30, note: "Example cue"),
                        RideCue(second: 360, resistance: 20, note: "Example cue")])
    }
}
