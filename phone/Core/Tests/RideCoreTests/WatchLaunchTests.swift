import XCTest
@testable import RideCore

final class WatchLaunchTests: HomeTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func time(_ delta: TimeInterval) -> Date { start.addingTimeInterval(delta) }

    private func profile(_ slot: Int = 1, enabled: Bool = true, host: String = "club.test") throws -> WatchProfile {
        let json = #"{"version":1,"user":{},"profiles":[{"key":"kp","name":"Kai","canWrite":false,"watchSlot":0},{"key":"tc","name":"Taylor","canWrite":false,"watchSlot":1}]}"#
        let account = try JSONDecoder().decode(GymMe.self, from: Data(json.utf8))
        let directory = try HouseholdDirectory(account: account, address: CompanionAddress("https://" + host))
        return WatchProfile(directory: directory, selection: .init(scope: directory.scope, ownerID: directory.riders[slot].id, changed: start), automatic: enabled)
    }

    private func packet(_ phase: UInt8, rider: UInt8 = 1, session: UInt8 = 1) throws -> BikeRideState {
        let roster = EquipmentRoster(try profile().directory.riders)
        return try BikePackets.rideState(Data([2, phase, rider, 3, 4, 0, 0, 0, session, 0, 0, 0]), roster: roster)
    }

    func testStartsOnlyOnAnActualRideForTheWearer() throws {
        let gym = try profile()
        var gate = WatchLaunchGate(profile: gym)
        for invalid in try [packet(0), packet(1), packet(3), packet(4), packet(5), packet(2, session: 0), packet(2, rider: 0)] {
            gate.bike(invalid)
            XCTAssertNil(gate.next(at: start))
        }
        gate.bike(try packet(2))
        let launch = try XCTUnwrap(gate.next(at: start))
        XCTAssertEqual(launch.sport, .cycling)
        XCTAssertEqual(launch.bikeSession, 1)
        XCTAssertTrue(launch.matches(gym, sport: .cycling, at: start))
        XCTAssertFalse(launch.matches(try profile(0), sport: .cycling, at: start))
        XCTAssertFalse(launch.matches(try profile(host: "other.test"), sport: .cycling, at: start))
        XCTAssertFalse(launch.matches(try profile(enabled: false), sport: .cycling, at: start))
        XCTAssertFalse(launch.matches(gym, sport: .strength, at: start))
        XCTAssertFalse(launch.matches(gym, sport: .cycling, at: time(31)))
        XCTAssertNil(gate.next(at: time(6)))
        XCTAssertFalse(gate.answered(launch, started: true))
        for phase in [try packet(2), nil, try packet(2), try packet(3), try packet(2), try packet(4), try packet(2)] {
            gate.bike(phase)
            XCTAssertNil(gate.next(at: time(50)))
        }
        gate.bike(try packet(2, session: 2))
        XCTAssertEqual(gate.next(at: time(51))?.bikeSession, 2)
    }

    func testRecheckPermissionAgainstTheLatestMachineState() throws {
        let profile = try profile()
        let owner = try XCTUnwrap(profile.owner)
        let request = try XCTUnwrap(WatchLaunch(profile: profile, sport: .cycling, bikeSession: 1, at: start))
        let bike = try JSONDecoder().decode(WatchLaunch.self, from: JSONEncoder().encode(request))
        // The Watch radio may still be connecting when the phone wakes it.
        XCTAssertTrue(bike.canBegin(for: profile, bike: nil, tonal: nil, at: time(2)))
        XCTAssertTrue(bike.canBegin(for: profile, bike: try packet(2), tonal: nil, at: time(2)))
        for updated in try [packet(1), packet(2, rider: 0), packet(3), packet(4), packet(5), packet(2, session: 2)] {
            XCTAssertFalse(bike.canBegin(for: profile, bike: updated, tonal: nil, at: time(2)))
        }
        XCTAssertFalse(bike.canBegin(for: profile, bike: nil, tonal: nil, at: time(31)))
        let lift = try XCTUnwrap(WatchLaunch(profile: profile, sport: .strength, at: start))
        XCTAssertFalse(lift.canBegin(for: profile, bike: nil, tonal: .init(phase: .saved, people: [owner]), at: time(1)))
        XCTAssertFalse(lift.canBegin(for: profile, bike: nil, tonal: .init(phase: .lifting, people: [owner.partner]), at: time(1)))
        XCTAssertTrue(lift.canBegin(for: profile, bike: nil, tonal: .init(phase: .lifting, people: [owner, owner.partner]), at: time(1)))
    }

    func testAChangedAccessMethodOrEquipmentSlotInvalidatesAnOutstandingStart() throws {
        let gym = try profile()
        let owner = try XCTUnwrap(gym.owner)
        let ride = try XCTUnwrap(WatchLaunch(profile: gym, sport: .cycling, bikeSession: 1, at: start))
        let lift = try XCTUnwrap(WatchLaunch(profile: gym, sport: .strength, at: start))
        let address = try CompanionAddress("https://club.test")
        func replacement(slot: UInt8?, access: UUID? = nil) throws -> WatchProfile {
            var member = GymProfile(key: owner.profileKey, name: "Renamed")
            member.watchSlot = slot
            var account = GymMe.empty
            account.profiles = [member]
            let directory = try HouseholdDirectory(account: account, address: address, accessID: access)
            return WatchProfile(directory: directory, selection: gym.selection, automatic: true)
        }
        for old in [ride, lift] {
            XCTAssertTrue(old.matches(try replacement(slot: 1), sport: old.sport, at: time(1)))
            XCTAssertFalse(old.matches(try replacement(slot: 0), sport: old.sport, at: time(1)))
            XCTAssertFalse(old.matches(try replacement(slot: 1, access: UUID()), sport: old.sport, at: time(1)))
        }
        let noSlots = try replacement(slot: nil)
        XCTAssertNil(WatchLaunch(profile: noSlots, sport: .cycling, bikeSession: 1, at: start))
        XCTAssertNil(WatchLaunch(profile: gym, sport: .cycling, bikeSession: 0, at: start))
        XCTAssertNil(WatchLaunch(profile: gym, sport: .strength, bikeSession: 1, at: start))
        let serverLift = try XCTUnwrap(WatchLaunch(profile: noSlots, sport: .strength, at: start))
        XCTAssertTrue(serverLift.canBegin(for: noSlots, bike: nil, tonal: nil, at: time(3)))
        XCTAssertFalse(serverLift.matches(gym, sport: .strength, at: time(3)))
    }

    func testTonalPartnerLaunchLinkLossAndARealEnd() throws {
        let gym = try profile()
        let wearer = try XCTUnwrap(gym.owner)
        let roster = EquipmentRoster(gym.directory.riders)
        var gate = WatchLaunchGate(profile: gym)
        func send(_ mask: UInt8, _ date: Date) {
            let state = TonalLinkProtocol.state(Data([2, 1, mask]), roster: roster)
            gate.tonal(open: state?.lifting(for: wearer), at: date)
        }
        send(1, start)
        XCTAssertNil(gate.next(at: start))
        send(3, time(1))
        let request = try XCTUnwrap(gate.next(at: time(1)))
        XCTAssertEqual(request.sport, .strength)
        gate.answered(request, started: true)
        send(2, time(600))
        XCTAssertNil(gate.next(at: time(600)))
        XCTAssertNil(gate.tonal(open: nil, at: time(620)))
        XCTAssertEqual(gate.tonal(open: false, at: time(680)), time(620))
        XCTAssertNil(gate.tonal(open: false, at: time(681)))
        send(2, time(682))
        XCTAssertNotNil(gate.next(at: time(682)))
    }

    func testAQuietLiftCanStartImmediatelyAfterAShortDropBeforeAuthorization() throws {
        var gate = try WatchLaunchGate(profile: profile())
        gate.tonal(open: true, at: start)
        // Health was not yet authorized, so no start was attempted.
        gate.tonal(open: nil, at: time(1))
        gate.tonal(open: true, at: time(2))
        XCTAssertEqual(gate.next(at: time(2))?.sport, .strength)
    }

    /// The Tonal hangs up on the iPhone seconds after it has read "workout open"; the request the watch is just waking up for
    /// stands.
    func testAPhoneTheTonalHangsUpOnStillStartsItsWatch() throws {
        var gate = try WatchLaunchGate(profile: profile())
        gate.tonal(open: true, at: start)
        let request = try XCTUnwrap(gate.next(at: start))
        gate.tonal(open: nil, at: time(3))
        XCTAssertEqual(gate.pending?.id, request.id)
        XCTAssertNil(gate.next(at: time(4)))
        // The watch did not answer: once more, without waiting for the Tonal.
        XCTAssertTrue(gate.answered(request, started: false))
        let again = try XCTUnwrap(gate.next(at: time(8)))
        gate.answered(again, started: true)
        XCTAssertNil(gate.next(at: time(14)))
        // Heard of too long ago, it may be over.
        var late = try WatchLaunchGate(profile: profile())
        late.tonal(open: true, at: start)
        late.tonal(open: nil, at: time(1))
        XCTAssertNotNil(late.next(at: time(20)))
        var later = try WatchLaunchGate(profile: profile())
        later.tonal(open: true, at: start)
        later.tonal(open: nil, at: time(1))
        XCTAssertNil(later.next(at: time(22)))
        // A real end takes it back.
        var ended = try WatchLaunchGate(profile: profile())
        ended.tonal(open: true, at: start)
        XCTAssertNotNil(ended.next(at: start))
        ended.tonal(open: false, at: time(2))
        XCTAssertNil(ended.pending)
        XCTAssertNil(ended.next(at: time(6)))
    }

    func testLostLaunchCallbackAndReconnectDoNotNeedAnotherTonalPacket() throws {
        var gate = try WatchLaunchGate(profile: profile())
        gate.tonal(open: true, at: start)
        let old = try XCTUnwrap(gate.next(at: start))
        gate.tonal(open: nil, at: time(1))
        gate.tonal(open: true, at: time(2))
        XCTAssertNil(gate.next(at: time(2)))
        XCTAssertEqual(gate.recheckAt, time(5))
        let retry = try XCTUnwrap(gate.next(at: time(6)))
        XCTAssertFalse(gate.answered(old, started: true))
        XCTAssertEqual(gate.pending?.id, retry.id)
        // A HealthKit completion that never arrives cannot block a live workout forever.
        XCTAssertNil(gate.next(at: time(7)))
        XCTAssertEqual(gate.recheckAt, time(36))
        XCTAssertNotNil(gate.next(at: time(37)))
        XCTAssertNil(gate.next(at: time(70)))
        XCTAssertNil(gate.recheckAt)
    }

    func testSavingThePreviousWorkoutIsNotEvidenceThatTheNextOneStarted() throws {
        let account = try profile()
        let ending = WatchSnapshot(rider: try XCTUnwrap(account.owner), state: "saving",
                                   elapsed: 150, heartRate: nil, activeCalories: nil,
                                   bike: BikeReading(), timestamp: start, activity: WatchSnapshot.tonalActivity)
        var gate = WatchLaunchGate(profile: account)
        gate.tonal(open: true, at: time(1))
        XCTAssertNil(gate.next(at: time(1), live: ending))
        XCTAssertEqual(gate.recheckAt, time(12))
        XCTAssertEqual(gate.next(at: time(13), live: ending)?.sport, .strength)
    }

    func testNeverCompetesWithTheWatchOrStartsAfterDisable() throws {
        let settings = try profile()
        for state in WatchOwner.activePhases {
            var gate = WatchLaunchGate(profile: settings)
            let live = WatchSnapshot(rider: try XCTUnwrap(settings.owner), state: state, elapsed: 1, heartRate: nil,
                                     activeCalories: nil, bike: BikeReading(), timestamp: start)
            gate.tonal(open: true, at: start)
            XCTAssertNil(gate.next(at: time(1), live: live))
        }
        var off = WatchLaunchGate(profile: try profile(enabled: false))
        off.tonal(open: true, at: start)
        off.bike(try packet(2))
        XCTAssertNil(off.next(at: start))
        var gate = WatchLaunchGate(profile: settings)
        gate.bike(try packet(2))
        let cycle = try XCTUnwrap(gate.next(at: start))
        gate.tonal(open: true, at: time(1))
        XCTAssertNil(gate.next(at: time(1)))
        gate.answered(cycle, started: true)
        XCTAssertNil(gate.next(at: time(2)))
        gate.bike(try packet(4))
        XCTAssertEqual(gate.next(at: time(4))?.sport, .strength)
    }

    func testBoundedRetriesAndDelayedCallbacks() throws {
        var gate = WatchLaunchGate(profile: try profile())
        gate.bike(try packet(2))
        let old = try XCTUnwrap(gate.next(at: start))
        gate.bike(try packet(4))
        XCTAssertFalse(gate.answered(old, started: false))
        gate.tonal(open: true, at: time(1))
        for i in 0..<WatchLaunchGate.attempts {
            let t = Double(i * 6 + 1)
            let pending = try XCTUnwrap(gate.next(at: time(t)))
            XCTAssertFalse(gate.answered(old, started: true))
            XCTAssertEqual(gate.answered(pending, started: false), i < WatchLaunchGate.attempts - 1)
            XCTAssertNil(gate.next(at: time(t + 1)))
        }
        XCTAssertNil(gate.next(at: time(40)))
    }

    func testReconnectsAndResumesDoNotResetTheRideAttemptLimit() throws {
        var gate = try WatchLaunchGate(profile: profile())
        for index in 0..<WatchLaunchGate.attempts {
            gate.bike(try packet(2))
            let launch = try XCTUnwrap(gate.next(at: time(Double(index) * 6)))
            let shouldRetry = gate.answered(launch, started: false)
            XCTAssertEqual(shouldRetry, index < WatchLaunchGate.attempts - 1)
            gate.bike(nil)
            gate.bike(try packet(3))
        }
        gate.bike(try packet(2))
        XCTAssertNil(gate.next(at: time(100)))
        gate.bike(try packet(2, session: 2))
        XCTAssertEqual(gate.next(at: time(101))?.bikeSession, 2)
    }

    func testPausedWearerKeepsTheWorkoutButAnotherRiderDoesNot() throws {
        var gate = try WatchLaunchGate(profile: profile())
        gate.bike(try packet(2))
        let started = try XCTUnwrap(gate.next(at: start))
        gate.answered(started, started: true)
        gate.tonal(open: true, at: time(1))
        for state in try [packet(3), packet(2), packet(3)] {
            gate.bike(state)
            XCTAssertNil(gate.next(at: time(2)))
        }
        gate.bike(try packet(3, rider: 0))
        XCTAssertEqual(gate.next(at: time(3))?.sport, .strength)
    }

    func testRestoredTonalLinkDoesNotLaunchAnOverlappingRide() throws {
        var gate = try WatchLaunchGate(profile: profile())
        gate.tonal(open: true, at: start)
        let launch = try XCTUnwrap(gate.next(at: start))
        gate.answered(launch, started: true)
        gate.tonal(open: nil, at: time(10))
        gate.tonal(open: true, at: time(13))
        gate.bike(try packet(2))
        XCTAssertNil(gate.next(at: time(20)))
        gate.tonal(open: false, at: time(21))
        XCTAssertEqual(gate.next(at: time(21))?.sport, .cycling)
    }

    // Exercise the former Tonal-only launch rules through the same gate
    // that makes decisions for both sports on the phone.
    func testEachWorkoutStartsTheWatchOnce() throws {
        var gate = try WatchLaunchGate(profile: profile())
        gate.tonal(open: false, at: start)
        XCTAssertNil(gate.next(at: start))
        gate.tonal(open: true, at: time(10))
        let first = try XCTUnwrap(gate.next(at: time(10)))
        gate.answered(first, started: true)
        gate.tonal(open: true, at: time(20))
        XCTAssertNil(gate.next(at: time(20)))
        XCTAssertEqual(gate.tonal(open: false, at: time(900)), time(900))
        XCTAssertNil(gate.next(at: time(900)))
        gate.tonal(open: true, at: time(1080))
        XCTAssertEqual(gate.next(at: time(1080))?.sport, .strength)
    }

    func testAWorkoutAfterAWhileWithoutTheTonal() throws {
        var gate = try WatchLaunchGate(profile: profile())
        gate.tonal(open: true, at: start)
        let first = try XCTUnwrap(gate.next(at: start))
        gate.answered(first, started: true)
        gate.tonal(open: nil, at: time(600))
        gate.tonal(open: true, at: time(604))
        XCTAssertNil(gate.next(at: time(604)))
        gate.tonal(open: nil, at: time(1200))
        gate.tonal(open: true, at: time(1500))
        XCTAssertEqual(gate.next(at: time(1500))?.sport, .strength)
    }

    func testAChangeOnAHeldLinkIsTheSameWorkout() throws {
        var gate = try WatchLaunchGate(profile: profile())
        gate.tonal(open: true, at: start)
        let first = try XCTUnwrap(gate.next(at: start))
        gate.answered(first, started: true)
        // A partner leaves after 20 minutes on a continuously connected link.
        gate.tonal(open: true, at: time(1200))
        XCTAssertNil(gate.next(at: time(1200)))
    }

    func testAFailedStartIsTriedAgain() throws {
        var gate = try WatchLaunchGate(profile: profile())
        gate.tonal(open: true, at: start)
        let first = try XCTUnwrap(gate.next(at: start))
        XCTAssertTrue(gate.answered(first, started: false))
        gate.tonal(open: true, at: time(2))
        XCTAssertNil(gate.next(at: time(2)))
        XCTAssertEqual(gate.recheckAt, time(5))
        gate.tonal(open: true, at: time(6))
        let retry = try XCTUnwrap(gate.next(at: time(6)))
        XCTAssertFalse(gate.answered(retry, started: true))
        gate.tonal(open: true, at: time(20))
        XCTAssertNil(gate.next(at: time(20)))
        XCTAssertNil(gate.recheckAt)
    }

    func testAnEarlierRideCannotConfirmTheCurrentSession() throws {
        let account = try profile()
        let previous = WatchSnapshot(rider: try XCTUnwrap(account.owner), state: "running", elapsed: 23,
                                     heartRate: nil, activeCalories: nil, bike: BikeReading(), timestamp: start, bikeSession: 7)
        var gate = WatchLaunchGate(profile: account)
        gate.bike(try packet(2, session: 8))
        XCTAssertNil(gate.next(at: time(1), live: previous))
        XCTAssertEqual(gate.next(at: time(13), live: previous)?.bikeSession, 8)
    }

    // MARK: The phone only hears the Tonal call (no link)

    func testACallOpensTheWatchOnce() throws {
        var gate = try WatchLaunchGate(profile: profile())
        XCTAssertNil(gate.next(at: start))
        gate.called(at: start)
        let launch = try XCTUnwrap(gate.next(at: start))
        XCTAssertEqual(launch.sport, .strength)
        gate.called(at: time(4))                       // while the Watch is on its way up
        XCTAssertNil(gate.next(at: time(4)))
        XCTAssertEqual(gate.pending?.id, launch.id, "the answer still counts")
        gate.answered(launch, started: true)
        for s in stride(from: 20.0, through: 900, by: 25) {   // it goes on calling: another Watch is missing
            gate.called(at: time(s))
            XCTAssertNil(gate.next(at: time(s)))
        }
    }

    func testACallAfterASilenceMayBeANewWorkout() throws {
        var gate = try WatchLaunchGate(profile: profile())
        gate.called(at: start)
        gate.answered(try XCTUnwrap(gate.next(at: start)), started: true)
        XCTAssertNil(gate.next(at: time(1800)), "silence alone opens nothing")
        gate.called(at: time(2400))
        XCTAssertNotNil(gate.next(at: time(2400)))
    }

    func testAWatchThatDoesNotAnswerIsAskedThreeTimesAndThenLeftAlone() throws {
        var gate = try WatchLaunchGate(profile: profile())
        var asked = 0
        for s in stride(from: 0.0, through: 600, by: 5) {
            if Int(s) % 20 == 0 { gate.called(at: time(s)) }
            if let launch = gate.next(at: time(s)) { asked += 1; gate.answered(launch, started: false) }
        }
        XCTAssertEqual(asked, WatchLaunchGate.attempts)
    }

    func testAWatchThatRecordsTheLiftIsNotOpenedAgain() throws {
        let account = try profile()
        let live = WatchSnapshot(rider: try XCTUnwrap(account.owner), state: "running", elapsed: 300, heartRate: nil, activeCalories: nil,
                                 bike: BikeReading(), timestamp: time(300), activity: WatchSnapshot.tonalActivity)
        var gate = WatchLaunchGate(profile: account)
        gate.called(at: time(301))
        XCTAssertNil(gate.next(at: time(301), live: live))
        gate.called(at: time(330))
        XCTAssertNil(gate.next(at: time(330)))
    }
}
