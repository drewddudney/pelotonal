import XCTest
@testable import RideCore

/// The v2 bike ↔ watch link (WATCH-LINK.md): ride state, now playing, commands, and the rules that tie a watch workout
/// to one bike ride. Fixtures are byte-for-byte what the bike's BlePackets writes.
final class BikeLinkTests: HomeTestCase {
    // MARK: Ride state (C0DE0003)

    func testRideStateDecodesTheSpecLayout() throws {
        // Recording, Sam, game mode, 754 s (0x02F2), session 0xC0DE5A17.
        let packet = Data([2, 2, 1, 3, 0xF2, 0x02, 0, 0, 0x17, 0x5A, 0xDE, 0xC0])
        let state = try BikePackets.rideState(packet, roster: .seeded)
        XCTAssertEqual(state.phase, .recording)
        XCTAssertEqual(state.rider, .sam)
        XCTAssertEqual(state.mode, .game)
        XCTAssertEqual(state.elapsed, 754)
        XCTAssertEqual(state.session, 0xC0DE5A17)
        XCTAssertTrue(state.inProgress)
        XCTAssertEqual(BikePackets.rideStatePacket(state), packet)
    }

    func testBluetoothFramesCanBeSlices() throws {
        let frames = Data([99, 2, 2, 1, 3, 0xF2, 0x02, 0, 0, 0x17, 0x5A, 0xDE, 0xC0, 2, 12, 0, 0, 4])
        let state = try BikePackets.rideState(frames[1..<13], roster: .seeded)
        XCTAssertEqual(state.session, 0xC0DE5A17)
        XCTAssertEqual(state.elapsed, 754)
        XCTAssertEqual(try BikePackets.cyclingCadence(frames[13...]), CrankEvent(revolutions: 12, ticks: 1024))
        XCTAssertThrowsError(try BikePackets.cyclingCadence(frames[13..<17]))
    }

    func testEveryRideStateRoundTrips() throws {
        for raw in UInt8(0)...5 {
            let phase = try XCTUnwrap(BikeRideState.Phase(rawValue: raw))
            for rider in Rider.allCases {
                let state = BikeRideState(phase: phase, rider: rider, mode: .classRide, elapsed: UInt32.max, session: 1)
                XCTAssertEqual(try BikePackets.rideState(BikePackets.rideStatePacket(state), roster: .seeded), state)
            }
        }
        XCTAssertFalse(BikeRideState(phase: .saved, rider: .alex, session: 9).inProgress)
        XCTAssertTrue(BikeRideState(phase: .paused, rider: .alex, session: 9).inProgress)
    }

    func testRideStateRejectsShortUnknownAndForeignPackets() {
        let good: [UInt8] = [2, 3, 0, 0, 10, 0, 0, 0, 1, 0, 0, 0]
        for length in 0..<12 {
            XCTAssertThrowsError(try BikePackets.rideState(Data(good.prefix(length)), roster: .seeded)) { error in
                XCTAssertEqual(error as? PacketError, .truncated)
            }
        }
        var wrongType = good; wrongType[0] = 1
        var unknownState = good; unknownState[1] = 6
        var unknownRider = good; unknownRider[2] = 2
        for bytes in [wrongType, unknownState, unknownRider] {
            XCTAssertThrowsError(try BikePackets.rideState(Data(bytes), roster: .seeded)) { error in
                XCTAssertEqual(error as? PacketError, .unexpected)
            }
        }
    }

    func testRideStateToleratesANewModeAndTrailingBytes() throws {
        let state = try BikePackets.rideState(Data([2, 1, 0, 9, 0, 0, 0, 0, 0, 0, 0, 0, 0xAA, 0xBB]), roster: .seeded)
        XCTAssertEqual(state.phase, .armed)
        XCTAssertNil(state.mode)
        XCTAssertEqual(state.session, 0)
    }

    // MARK: Now playing (C0DE0004)

    func testNowPlayingParsesFieldsAndEmptyMeansNothingLoaded() {
        XCTAssertNil(BikePackets.nowPlaying(Data()))
        let song = BikePackets.nowPlaying(Data("1|Midnight City|M83|Spotify".utf8))
        XCTAssertEqual(song, BikeNowPlaying(playing: true, title: "Midnight City", artist: "M83", service: "Spotify"))
        let paused = BikePackets.nowPlaying(Data("0|Señorita|Shawn Mendes, Camila Cabello|Apple Music".utf8))
        XCTAssertEqual(paused?.playing, false)
        XCTAssertEqual(paused?.title, "Señorita")
        XCTAssertEqual(paused?.service, "Apple Music")
        // A loaded service with nothing chosen yet, and a value with missing fields.
        XCTAssertEqual(BikePackets.nowPlaying(Data("0|||YouTube Music".utf8)),
                       BikeNowPlaying(playing: false, title: "", artist: "", service: "YouTube Music"))
        XCTAssertEqual(BikePackets.nowPlaying(Data("1|Only a title".utf8))?.artist, "")
        XCTAssertNil(BikePackets.nowPlaying(Data("garbage".utf8)))
    }

    func testNowPlayingDropsACharacterCutInHalfAndRoundTrips() {
        // "é" is two bytes; cut after its first byte.
        var bytes = Array("1|Café|Artist|Spotify".utf8)
        bytes = Array(bytes.prefix(6))
        XCTAssertEqual(BikePackets.nowPlaying(Data(bytes))?.title, "Caf")
        let song = BikeNowPlaying(playing: true, title: "A|B", artist: "C", service: "Spotify")
        XCTAssertEqual(BikePackets.nowPlaying(BikePackets.nowPlayingPacket(song))?.title, "AB")
        XCTAssertEqual(BikePackets.nowPlayingPacket(nil), Data())
        let long = BikeNowPlaying(playing: true, title: String(repeating: "x", count: 400), artist: "a", service: "s")
        XCTAssertEqual(BikePackets.nowPlayingPacket(long).count, BikePackets.nowPlayingLimit)
    }

    // MARK: Commands (C0DE0005)

    func testCommandsMatchTheSpec() {
        XCTAssertEqual(BikePackets.command(.pause, wearer: .alex), Data([3, 1, 0]))
        XCTAssertEqual(BikePackets.command(.resume, wearer: .alex), Data([3, 2, 0]))
        XCTAssertEqual(BikePackets.command(.endAndSave, wearer: .alex), Data([3, 3, 0]))
        XCTAssertEqual(BikePackets.command(.endAndSave, wearer: .sam), Data([3, 3, 1]))
        XCTAssertEqual(BikePackets.command(.endAndDiscard, wearer: .alex), Data([3, 4, 0]))
        XCTAssertTrue(BikeCommand.endAndDiscard.isRide)
        XCTAssertTrue(BikeCommand.endAndDiscard.settled(by: .discarded))
        XCTAssertFalse(BikeCommand.endAndDiscard.settled(by: .paused))
        XCTAssertEqual(BikePackets.command(.playPause, wearer: .sam), Data([3, 10, 1]))
        XCTAssertEqual(BikePackets.command(.nextTrack, wearer: .alex), Data([3, 11, 0]))
        XCTAssertEqual(BikePackets.command(.previousTrack, wearer: .sam), Data([3, 12, 1]))
        XCTAssertTrue(BikeCommand.endAndSave.isRide)
        XCTAssertFalse(BikeCommand.nextTrack.isRide)
    }

    func testRideCommandsSettleOnlyWhenTheBikeSaysSo() {
        XCTAssertFalse(BikeCommand.pause.settled(by: .recording))
        XCTAssertTrue(BikeCommand.pause.settled(by: .paused))
        XCTAssertFalse(BikeCommand.resume.settled(by: .paused))
        XCTAssertTrue(BikeCommand.resume.settled(by: .recording))
        XCTAssertFalse(BikeCommand.endAndSave.settled(by: .recording))
        XCTAssertFalse(BikeCommand.endAndSave.settled(by: .paused))
        XCTAssertTrue(BikeCommand.endAndSave.settled(by: .saved))
        XCTAssertTrue(BikeCommand.endAndSave.settled(by: .discarded))
    }

    // MARK: The workout follows the bike

    private func state(_ phase: BikeRideState.Phase, _ session: UInt32 = 77) -> BikeRideState {
        BikeRideState(phase: phase, rider: .alex, session: session)
    }
    private func act(_ phase: BikeRideState.Phase, _ session: UInt32 = 77, local: BikeWorkoutRules.Local,
                     tied: UInt32? = nil, finished: Set<UInt32> = [], attempted: Set<UInt32> = []) -> [BikeWorkoutAction] {
        BikeWorkoutRules.actions(for: state(phase, session), local: local, tied: tied, finished: finished, attempted: attempted)
    }

    func testRecordingStartsOneWorkoutPerRide() {
        XCTAssertEqual(act(.recording, local: .idle), [.start(session: 77)])
        // Reconnecting mid-ride, or the 5-second repeats: the workout for this ride is already running.
        XCTAssertEqual(act(.recording, local: .running, tied: 77), [])
        XCTAssertEqual(act(.recording, local: .busy), [])
        // A ride the watch already finished (ended on the watch, then reconnected) never starts again.
        XCTAssertEqual(act(.recording, local: .idle, finished: [77]), [])
        // A start the rider refused in Health isn't retried for the same ride.
        XCTAssertEqual(act(.recording, local: .idle, attempted: [77]), [])
        // Nothing else starts a workout.
        for phase in [BikeRideState.Phase.none, .armed, .paused, .saved, .discarded] {
            XCTAssertEqual(act(phase, local: .idle), [], "\(phase)")
        }
        XCTAssertEqual(act(.recording, 0, local: .idle), [])
    }

    func testPauseResumeFollowTheBike() {
        XCTAssertEqual(act(.paused, local: .running, tied: 77), [.pause])
        XCTAssertEqual(act(.paused, local: .paused, tied: 77), [])
        XCTAssertEqual(act(.recording, local: .paused, tied: 77), [.resume])
    }

    func testSavedEndsAndDiscardedDiscardsOnlyTheirOwnWorkout() {
        XCTAssertEqual(act(.saved, local: .running, tied: 77), [.end])
        XCTAssertEqual(act(.saved, local: .paused, tied: 77), [.end])
        XCTAssertEqual(act(.discarded, local: .running, tied: 77), [.discard])
        // Another ride's outcome, or a workout started by hand, is left alone.
        XCTAssertEqual(act(.saved, 12, local: .running, tied: 77), [])
        XCTAssertEqual(act(.saved, local: .running), [])
        XCTAssertEqual(act(.discarded, local: .running), [])
    }

    func testALateReconnectStillEndsTheTrackedWorkout() {
        // The bike keeps 4 and 5 readable for 10 minutes: a watch reconnecting (or recovering) late reads it on connect.
        let saved = BikeRideState(phase: .saved, rider: .sam, mode: .free, elapsed: 1800, session: 77)
        let packet = BikePackets.rideStatePacket(saved)
        let onConnect = try? BikePackets.rideState(packet, roster: .seeded)
        XCTAssertEqual(onConnect.map { BikeWorkoutRules.actions(for: $0, local: .busy, tied: 77, finished: []) }, [])
        XCTAssertEqual(onConnect.map { BikeWorkoutRules.actions(for: $0, local: .running, tied: 77, finished: []) }, [.end])
        XCTAssertEqual(act(.discarded, local: .paused, tied: 77), [.discard])
        // After those 10 minutes the bike reports no ride (session 0): the workout still ends, saved.
        XCTAssertEqual(act(.none, 0, local: .running, tied: 77), [.end])
    }

    func testAWorkoutAlreadyRunningIsAdoptedNotDuplicated() {
        // Started by hand or from the iPhone before the bike began recording.
        XCTAssertEqual(act(.recording, local: .running), [.adopt(session: 77)])
        XCTAssertEqual(act(.recording, local: .paused), [.adopt(session: 77), .resume])
        XCTAssertEqual(act(.paused, local: .running), [.adopt(session: 77), .pause])
        // Still running for an earlier ride (it ended while the watch was away and a new one began).
        XCTAssertEqual(act(.recording, 78, local: .running, tied: 77), [.adopt(session: 78)])
        XCTAssertEqual(act(.recording, local: .running, finished: [77]), [])
    }

    func testSomeoneElsesRideLeavesThisWatchAlone() {
        func act(_ phase: BikeRideState.Phase, local: BikeWorkoutRules.Local, tied: UInt32? = nil) -> [BikeWorkoutAction] {
            BikeWorkoutRules.actions(for: BikeRideState(phase: phase, rider: .alex, session: 77), local: local, tied: tied,
                                     finished: [], wearer: .sam)
        }
        // Alex rides with Sam's watch in the room: it doesn't start, and a workout of her own isn't taken over.
        XCTAssertEqual(act(.recording, local: .idle), [])
        XCTAssertEqual(act(.recording, local: .running), [])
        XCTAssertEqual(act(.paused, local: .paused), [])
        // A workout left over from one of her earlier rides is over.
        XCTAssertEqual(act(.recording, local: .running, tied: 76), [.end])
        // The ride was handed over after it started: the workout already tied to it still follows it to the end.
        XCTAssertEqual(act(.paused, local: .running, tied: 77), [.pause])
        XCTAssertEqual(act(.saved, local: .running, tied: 77), [.end])
        // Her own ride starts as ever.
        XCTAssertEqual(BikeWorkoutRules.actions(for: BikeRideState(phase: .recording, rider: .sam, session: 77), local: .idle, tied: nil,
                                                finished: [], wearer: .sam), [.start(session: 77)])
    }

    func testTheBikeMovingOnEndsTheWorkoutItFollowed() {
        XCTAssertEqual(act(.armed, 0, local: .running, tied: 77), [.end])
        XCTAssertEqual(act(.none, 0, local: .paused, tied: 77), [.end])
        XCTAssertEqual(act(.armed, 0, local: .running), [])
        XCTAssertEqual(act(.saved, local: .busy, tied: 77), [])
    }

    // MARK: Heart-rate zones (the bike's Effort rules)

    func testWatchZoneWinsOverLastRideAndSupportsOlderWatches() throws {
        func frame(bpm: Double?, max: Int?, lift: Bool = false) -> WatchSnapshot {
            WatchSnapshot(rider: .sam, state: "running", elapsed: 2, heartRate: bpm, activeCalories: nil,
                          bike: BikeReading(), timestamp: Date(), activity: lift ? WatchSnapshot.tonalActivity : nil,
                          maxHeart: max)
        }
        let data = try JSONEncoder().encode(frame(bpm: 152, max: 185))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("maxHeart"))
        let received = try JSONDecoder().decode(WatchSnapshot.self, from: data)
        XCTAssertEqual(received.ridingZone(fallbackMax: 160), 3)
        let old = try JSONEncoder().encode(frame(bpm: 152, max: nil))
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("watchZone"))
        let previous = try JSONDecoder().decode(WatchSnapshot.self, from: old)
        XCTAssertEqual(previous.ridingZone(fallbackMax: 160), 5)
        XCTAssertNil(previous.ridingZone())
        XCTAssertNil(frame(bpm: nil, max: 185).ridingZone(fallbackMax: 160))
        XCTAssertNil(frame(bpm: 152, max: 185, lift: true).ridingZone(fallbackMax: 160))
    }

    func testZonesMatchTheBike() {
        XCTAssertEqual(Effort.zoneFloor(2, maxHeart: 185), 121)
        XCTAssertEqual(Effort.zoneFloor(3, maxHeart: 185), 139)
        XCTAssertEqual(Effort.zoneFloor(4, maxHeart: 185), 158)
        XCTAssertEqual(Effort.zoneFloor(5, maxHeart: 185), 176)
        XCTAssertEqual(Effort.zone(bpm: 120, maxHeart: 185), 1)
        XCTAssertEqual(Effort.zone(bpm: 121, maxHeart: 185), 2)
        XCTAssertEqual(Effort.zone(bpm: 150, maxHeart: 185), 3)
        XCTAssertEqual(Effort.zone(bpm: 176, maxHeart: 185), 5)
        XCTAssertEqual(Effort.zone(bpm: 150, maxHeart: 100), 0)
        XCTAssertEqual(Effort.zone(bpm: .nan, maxHeart: 185), 0)
        XCTAssertEqual(Effort.maxHeart(age: 35), 185)
        XCTAssertNil(Effort.maxHeart(age: 150))
    }
}
