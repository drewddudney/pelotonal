import XCTest
@testable import RideCore

final class TonalLinkProtocolTests: HomeTestCase {
    func testHeartUsesTheBikeFormat() {
        XCTAssertEqual(TonalLinkProtocol.heart(bpm: 128.4, wearer: .alex), Data([1, 0, 128]))
        XCTAssertEqual(TonalLinkProtocol.heart(bpm: 96.6, wearer: .sam), Data([1, 1, 97]))
        XCTAssertNil(TonalLinkProtocol.heart(bpm: 12, wearer: .alex))
        XCTAssertNil(TonalLinkProtocol.heart(bpm: .nan, wearer: .alex))
    }

    func testState() {
        XCTAssertEqual(TonalLinkProtocol.state(Data([2, 1, 1]), roster: .seeded), TonalLinkState(phase: .lifting, people: [.alex]))
        XCTAssertEqual(TonalLinkProtocol.state(Data([2, 1, 3]), roster: .seeded), TonalLinkState(phase: .lifting, people: [.alex, .sam]))
        XCTAssertEqual(TonalLinkProtocol.state(Data([2, 2, 2]), roster: .seeded), TonalLinkState(phase: .saved, people: [.sam]))
        XCTAssertEqual(TonalLinkProtocol.state(Data([2, 0, 0]), roster: .seeded), TonalLinkState(phase: .idle, people: []))
        XCTAssertEqual(TonalLinkProtocol.state(Data([2, 1, 0xFD]), roster: .seeded)?.people, [.alex])
        XCTAssertNil(TonalLinkProtocol.state(Data([3, 1, 1]), roster: .seeded), "another packet type")
        XCTAssertNil(TonalLinkProtocol.state(Data([2, 9, 1]), roster: .seeded), "an unknown phase")
        XCTAssertNil(TonalLinkProtocol.state(Data([2, 1]), roster: .seeded), "too short")
        let partner = TonalLinkState(phase: .lifting, people: [.alex, .sam])
        XCTAssertTrue(partner.lifting(for: .alex)); XCTAssertTrue(partner.lifting(for: .sam))
        XCTAssertFalse(TonalLinkState(phase: .lifting, people: [.sam]).lifting(for: .alex))
        XCTAssertFalse(TonalLinkState(phase: .idle, people: [.alex]).lifting(for: .alex))
    }

    func testFreshness() {
        let now = Date()
        XCTAssertTrue(TonalLinkProtocol.isFresh(now.addingTimeInterval(-3), now: now))
        XCTAssertFalse(TonalLinkProtocol.isFresh(now.addingTimeInterval(-11), now: now))
        XCTAssertFalse(TonalLinkProtocol.isFresh(nil, now: now))
    }

    /// Packets exactly as an early Tonal app builds them.
    func testLive() {
        // open, weight on, change allowed, weight known; music loaded + playing; Alex; 52 lb in 5-200; versions 3/1; weight mode
        let packet = Data([3, 1 | 8 | 16 | 32, 1 | 2, 1, 104, 0, 10, 0, 144, 1, 3, 1, 1])
        let live = TonalLinkProtocol.live(packet, roster: .seeded)
        XCTAssertEqual(live?.open, true); XCTAssertEqual(live?.paused, false); XCTAssertEqual(live?.weightOn, true)
        XCTAssertEqual(live?.weightChangeAllowed, true); XCTAssertEqual(live?.weightKnown, true)
        XCTAssertEqual(live?.musicLoaded, true); XCTAssertEqual(live?.musicPlaying, true); XCTAssertEqual(live?.musicFromPhone, false)
        XCTAssertEqual(live?.people, [.alex]); XCTAssertEqual(live?.weight, 52); XCTAssertEqual(live?.minWeight, 5)
        XCTAssertEqual(live?.maxWeight, 200); XCTAssertEqual(live?.wordsVersion, 3); XCTAssertEqual(live?.musicVersion, 1)
        XCTAssertEqual(live?.mode, .weight); XCTAssertEqual(live?.weightIsTotal, false)
        // a bar move, 15 lb total in 10-200 (the Tonal's screen units), flag 64
        let bar = TonalLinkProtocol.live(Data([3, 1 | 16 | 32 | 64, 0, 1, 30, 0, 20, 0, 144, 1, 0, 0, 1]), roster: .seeded)
        XCTAssertEqual(bar?.weightIsTotal, true); XCTAssertEqual(bar?.weight, 15); XCTAssertEqual(bar?.minWeight, 10)
        XCTAssertEqual(bar.map { $0.stepped(15, by: 1) }, 16, "a bar's total moves 1 lb a step, as on the Tonal")
        XCTAssertEqual(live?.lifting(for: .alex), true); XCTAssertEqual(live?.lifting(for: .sam), false)
        XCTAssertEqual(TonalLinkProtocol.live(Data([3, 2, 0, 3, 5, 0, 2, 0, 0, 2, 0, 0, 9]), roster: .seeded)?.mode, .other, "unknown mode")
        XCTAssertEqual(TonalLinkProtocol.live(Data([3, 2, 0, 3, 5, 0, 2, 0, 0, 2, 0, 0, 2]), roster: .seeded)?.weight, 2.5, "half pounds")
        XCTAssertNil(TonalLinkProtocol.live(Data([2, 1, 1]), roster: .seeded), "the state packet")
        XCTAssertNil(TonalLinkProtocol.live(packet.prefix(12), roster: .seeded), "too short")
        let range = TonalLive(weightKnown: true, weight: 52, minWeight: 5, maxWeight: 200)
        XCTAssertEqual(range.stepped(52, by: 1), 53); XCTAssertEqual(range.stepped(5, by: -1), 5); XCTAssertEqual(range.stepped(200, by: 1), 200)
        XCTAssertEqual(range.stepped(52.5, by: 1), 54, "the Tonal's whole pounds")
    }

    /// Two watches at once: the hello, whose set it is and whose watches are linked (bytes 13 and 14).
    func testPartnerWatches() {
        XCTAssertEqual([UInt8](TonalLinkProtocol.hello(wearer: .sam, name: "Sam’s Apple Watch")),
                       [7, 1, 0] + Array("Sam’s Apple Watch".utf8))
        XCTAssertEqual([UInt8](TonalLinkProtocol.hello(wearer: .alex, name: "  Alex  ")), [7, 0, 0] + Array("Alex".utf8))
        let long = TonalLinkProtocol.hello(wearer: .alex, name: String(repeating: "é", count: 30))   // 2 bytes each
        XCTAssertEqual(long.count, 3 + 40, "cut to whole characters within 40 bytes")
        XCTAssertNotNil(String(data: long.dropFirst(3), encoding: .utf8))

        // Sam's set in a partner workout, both watches linked
        let partner = TonalLinkProtocol.live(Data([3, 1 | 16 | 32, 0, 3, 40, 0, 10, 0, 144, 1, 0, 0, 1, 2, 3]), roster: .seeded)
        XCTAssertEqual(partner?.people, [.alex, .sam]); XCTAssertEqual(partner?.turn, [.sam])
        XCTAssertEqual(partner?.watches, [.alex, .sam])
        XCTAssertEqual(partner?.yourSet(.sam), true); XCTAssertEqual(partner?.yourSet(.alex), false)
        // an older Tonal (13 bytes) says neither: the weight is anyone's in the workout, as before
        let old = TonalLinkProtocol.live(Data([3, 1, 0, 3, 40, 0, 10, 0, 144, 1, 0, 0, 1]), roster: .seeded)
        XCTAssertEqual(old?.turn, []); XCTAssertEqual(old?.watches, []); XCTAssertEqual(old?.yourSet(.alex), true)
        XCTAssertEqual(TonalLinkProtocol.refusal(code: 0x84), .partnersSet)
        XCTAssertEqual(TonalLinkProtocol.refusal(code: 0x85), .failed)
    }

    func testFilteredPartnerTurnStaysReserved() throws {
        let roster = EquipmentRoster([.alex])
        let party: [UInt8] = [3, 1 | 16 | 32, 0, 3, 40, 0, 10, 0, 144, 1, 0, 0, 1]
        let hidden = try XCTUnwrap(TonalLinkProtocol.live(Data(party + [2, 3]), roster: roster))
        XCTAssertTrue(hidden.lifting(for: .alex))
        XCTAssertTrue(hidden.turn.isEmpty)
        XCTAssertFalse(hidden.yourSet(.alex))
        XCTAssertFalse(hidden.canChangeWeight(for: .alex))
        XCTAssertNil(TonalLinkProtocol.cue(Data([5, 0, 2, 2, 7]), roster: roster))
        XCTAssertEqual(TonalLinkProtocol.cue(Data([5, 0, 2, 0, 7]), roster: roster)?.for(.alex), true)
        XCTAssertEqual(TonalLinkProtocol.live(Data(party + [0, 3]), roster: roster)?.yourSet(.alex), true)
        XCTAssertEqual(TonalLinkProtocol.live(Data(party + [1, 3]), roster: roster)?.canChangeWeight(for: .alex), true)
    }

    /// The rest countdown (bytes 15–18): flags, tenths left (u16 LE), sequence. Older packets have none.
    func testRest() {
        let base: [UInt8] = [3, 1 | 16 | 32, 0, 1, 40, 0, 10, 0, 144, 1, 0, 0, 1, 0, 1]
        // counting down, 42.5 s left (425 = 0x01A9), sequence 7
        let resting = TonalLinkProtocol.live(Data(base + [1, 0xA9, 0x01, 7]), roster: .seeded)
        XCTAssertEqual(resting?.rest, TonalRest(remaining: 42.5, frozen: false, sequence: 7))
        // everything before byte 15 reads as it did from a 15-byte packet
        var withoutRest = resting; withoutRest?.rest = nil
        XCTAssertEqual(withoutRest, TonalLinkProtocol.live(Data(base), roster: .seeded))
        // frozen: the Tonal is paused mid-rest
        XCTAssertEqual(TonalLinkProtocol.live(Data(base + [1 | 2, 90, 0, 8]), roster: .seeded)?.rest, TonalRest(remaining: 9, frozen: true, sequence: 8))
        // a long rest: up to about 1 h 49 min fits (u16 tenths; 0xFFF0 = 65520)
        XCTAssertEqual(TonalLinkProtocol.live(Data(base + [1, 0xF0, 0xFF, 1]), roster: .seeded)?.rest?.remaining, 6552)
        // no rest: flags 0 (between sets without a timed rest, or mid-set); "frozen" alone means nothing
        XCTAssertNil(TonalLinkProtocol.live(Data(base + [0, 50, 0, 3]), roster: .seeded)?.rest)
        XCTAssertNil(TonalLinkProtocol.live(Data(base + [2, 50, 0, 3]), roster: .seeded)?.rest)
        // older Tonal builds: 15 and 13 bytes, and a cut-off rest
        XCTAssertNil(TonalLinkProtocol.live(Data(base), roster: .seeded)?.rest)
        XCTAssertNil(TonalLinkProtocol.live(Data(base.prefix(13)), roster: .seeded)?.rest)
        XCTAssertNil(TonalLinkProtocol.live(Data(base + [1, 50, 0]), roster: .seeded)?.rest, "18 bytes: no sequence, no rest")
        XCTAssertNotNil(TonalLinkProtocol.live(Data(base + [1, 50, 0]), roster: .seeded), "the rest of the packet still reads")
        // a later Tonal may add bytes after the rest
        XCTAssertEqual(TonalLinkProtocol.live(Data(base + [1, 50, 0, 3, 99]), roster: .seeded)?.rest?.remaining, 5)
    }

    func testWordsAndCues() {
        var words = Data([6, 3, 1]); words.append(Data("Bench Press\nRunnin’\nThe Band".utf8))
        XCTAssertEqual(TonalLinkProtocol.words(words), TonalWords(wordsVersion: 3, musicVersion: 1, movement: "Bench Press", title: "Runnin’", artist: "The Band"))
        XCTAssertEqual(TonalLinkProtocol.words(Data([6, 0, 0]))?.movement, "")
        XCTAssertEqual(TonalLinkProtocol.words(Data([6, 1, 0]) + Data("Row".utf8))?.title, "")
        XCTAssertNil(TonalLinkProtocol.words(Data([3, 0, 0])))
        let cue = TonalLinkProtocol.cue(Data([5, 0, 2, 1, 7]), roster: .seeded)
        XCTAssertEqual(cue, TonalCue(kind: .reps, left: 2, people: [.alex], sequence: 7))
        XCTAssertEqual(cue?.for(.alex), true); XCTAssertEqual(cue?.for(.sam), false)
        XCTAssertEqual(TonalLinkProtocol.cue(Data([5, 1, 0, 0, 8]), roster: .seeded)?.for(.sam), true, "nobody named: anyone in the workout")
        XCTAssertNil(TonalLinkProtocol.cue(Data([5, 2, 1, 0, 8]), roster: .seeded), "unknown kind")
        XCTAssertNil(TonalLinkProtocol.cue(Data([5, 0, 3, 0, 8]), roster: .seeded), "only the last three")
    }

    func testCommands() {
        XCTAssertEqual(TonalLinkProtocol.command(.setWeight(53), wearer: .alex), Data([4, 1, 0, 106, 0]))
        XCTAssertEqual(TonalLinkProtocol.command(.setWeight(150.5), wearer: .sam), Data([4, 1, 1, 45, 1]))
        XCTAssertEqual(TonalLinkProtocol.command(.setWeight(-3), wearer: .alex), Data([4, 1, 0, 0, 0]))
        XCTAssertNil(TonalLinkProtocol.command(.weight(on: true), wearer: .alex))
        XCTAssertEqual(TonalLinkProtocol.command(.weight(on: false), wearer: .sam), Data([4, 2, 1, 0]))
        XCTAssertEqual(TonalLinkProtocol.command(.pause, wearer: .alex), Data([4, 3, 0]))
        XCTAssertEqual(TonalLinkProtocol.command(.resume, wearer: .alex), Data([4, 4, 0]))
        XCTAssertEqual(TonalLinkProtocol.command(.previous, wearer: .alex), Data([4, 5, 0]))
        XCTAssertEqual(TonalLinkProtocol.command(.next, wearer: .alex), Data([4, 6, 0]))
        XCTAssertEqual(TonalLinkProtocol.command(.musicPlay, wearer: .alex), Data([4, 7, 0]))
        XCTAssertEqual(TonalLinkProtocol.command(.musicNext, wearer: .sam), Data([4, 10, 1]))
        XCTAssertEqual(TonalLinkProtocol.command(.energy(312.6), wearer: .alex), Data([4, 11, 0, 57, 1]))
        XCTAssertEqual(TonalLinkProtocol.command(.energy(-1), wearer: .sam), Data([4, 11, 1, 0, 0]))
        XCTAssertEqual(TonalLinkProtocol.command(.end, wearer: .alex), Data([4, 12, 0]))
        XCTAssertEqual(TonalLinkProtocol.command(.end, wearer: .sam), Data([4, 12, 1]))
        XCTAssertTrue(TonalCommand.end.isWorkout)
        XCTAssertEqual(TonalLinkProtocol.command(.seeks, wearer: .sam), Data([4, 13, 1]))
        XCTAssertNotEqual(TonalLinkProtocol.watchesOnly, TonalLinkProtocol.service)
        // The household app's bytes: WatchPackets.MAKER and call(people).
        let sam = Data([0xFF, 0xFF, 0x48, 0x47, 2])
        XCTAssertEqual(TonalLinkProtocol.calls(sam, slot: 0), false)
        XCTAssertEqual(TonalLinkProtocol.calls(sam, slot: 1), true)
        XCTAssertEqual(TonalLinkProtocol.calls(Data([0xFF, 0xFF, 0x48, 0x47, 3]), slot: 0), true)
        XCTAssertEqual(TonalLinkProtocol.calls(Data([0x4C, 0, 0x48, 0x47, 2]).dropFirst(0), slot: 0), nil, "somebody else's data")
        let open = Data([0xFF, 0xFF, 0x48, 0x47, 2, 1]), over = Data([0xFF, 0xFF, 0x48, 0x47, 2, 0])
        XCTAssertTrue(TonalLinkProtocol.callsToLift(open, slot: 1)); XCTAssertFalse(TonalLinkProtocol.callsToLift(open, slot: 0), "somebody else's lift")
        XCTAssertFalse(TonalLinkProtocol.callsToLift(over, slot: 1), "only tells a Watch of the end")
        XCTAssertEqual(TonalLinkProtocol.calls(over, slot: 1), true, "which may come for that")
        XCTAssertFalse(TonalLinkProtocol.callsToLift(sam, slot: 1), "a Tonal that doesn't say whether the workout is open")
        XCTAssertFalse(TonalLinkProtocol.callsToLift(nil, slot: 1))
        XCTAssertNil(TonalLinkProtocol.calls(nil, slot: 0)); XCTAssertNil(TonalLinkProtocol.calls(Data([0xFF, 0xFF]), slot: 0))
        XCTAssertEqual(TonalLinkProtocol.refusal(code: 0x83), .unknown)
        XCTAssertTrue(TonalCommand.energy(5).isWorkout)
        XCTAssertTrue(TonalCommand.next.isWorkout); XCTAssertFalse(TonalCommand.musicPause.isWorkout)
        XCTAssertEqual(TonalLinkProtocol.refusal(code: 0x80), .notInWorkout)
        XCTAssertEqual(TonalLinkProtocol.refusal(code: 0x81), .notNow)
        XCTAssertEqual(TonalLinkProtocol.refusal(code: 14), .failed)
    }
}

final class TonalOnTests: HomeTestCase {
    private var packets = [String: Data]()
    private var gate = TonalOnGate()
    private let on = TonalCommand.weight(on: true)
    private let now = ContinuousClock.now

    override func setUpWithError() throws {
        let local = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("golden_watch_on.json")
        let data = try Data(contentsOf: local)
        if let android = ProcessInfo.processInfo.environment["WATCH_ON_GOLDEN"] {
            XCTAssertEqual(data, try Data(contentsOf: URL(fileURLWithPath: android)))
        }
        for (key, hex) in try JSONDecoder().decode([String: String].self, from: data) {
            var rest = hex[...]
            var bytes = Data()
            while !rest.isEmpty {
                bytes.append(try XCTUnwrap(UInt8(rest.prefix(2), radix: 16)))
                rest = rest.dropFirst(2)
            }
            packets[key] = bytes
        }
    }

    private func join() {
        gate = TonalOnGate()
        XCTAssertEqual(gate.optIn(packets["live"]!, wearer: .sam), packets["optIn"])
    }

    func testAnOfferMustBelongToThisDirectoryAndWearer() throws {
        let json = #"{"version":1,"user":{},"profiles":[{"key":"a","name":"QA","tonalSlot":1,"canWrite":false},{"key":"b","name":"QB","tonalSlot":0,"canWrite":false}]}"#
        let account = try JSONDecoder().decode(GymMe.self, from: Data(json.utf8))
        let directory = try HouseholdDirectory(account: account, address: CompanionAddress("https://gym.example"))
        let roster = EquipmentRoster(directory.riders)
        let wearer = try XCTUnwrap(directory.rider(key: "a"))
        let partner = try XCTUnwrap(directory.rider(key: "b"))
        XCTAssertNil(gate.optIn(packets["live"]!, wearer: .unassigned))
        XCTAssertNil(gate.packet(on, wearer: .unassigned))
        XCTAssertEqual(gate.optIn(packets["live"]!, wearer: wearer), packets["optIn"])
        let shown = try XCTUnwrap(gate.receive(packets["challenge"]!, roster: roster, now: now))
        XCTAssertTrue(shown.people.contains(wearer))
        XCTAssertFalse(shown.people.contains(.sam))
        XCTAssertNil(gate.packet(on, wearer: partner, shown: shown, now: now))
        XCTAssertNil(gate.packet(on, wearer: wearer, shown: shown, now: now))
        XCTAssertEqual(gate.packet(.weight(on: false), wearer: wearer), packets["off"])

        var other = TonalOnGate()
        XCTAssertEqual(other.optIn(packets["live"]!, wearer: wearer), packets["optIn"])
        let unrelated = try XCTUnwrap(other.receive(packets["challenge"]!, roster: .empty, now: now))
        XCTAssertNil(other.packet(on, wearer: wearer, shown: unrelated, now: now))
    }

    func testUnlistedPartnersTurnCannotAuthorizeAnOffer() throws {
        join()
        var packet = try XCTUnwrap(packets["challenge"])
        // The offer names slot 1, yet the turn mask names only slot 0.
        packet[2] = (packet[2] & 0b1001_1111) | 0b0010_0000
        let live = try XCTUnwrap(gate.receive(packet, roster: EquipmentRoster([.sam]), now: now))
        XCTAssertFalse(live.yourSet(.sam))
        XCTAssertNil(gate.packet(on, wearer: .sam, shown: live, now: now))
    }

    func testBothEndsAndOneUse() throws {
        join()
        let b = packets["challenge"]!
        var shown = try XCTUnwrap(gate.receive(b, roster: .seeded, now: now))
        XCTAssertEqual(gate.packet(on, wearer: .sam, shown: shown, now: now), packets["on"])
        XCTAssertNil(gate.receive(b, roster: .seeded))
        XCTAssertNil(gate.packet(on, wearer: .sam, shown: shown))
        shown.onPacket = nil
        XCTAssertEqual(shown, TonalLinkProtocol.live(packets["live"]!, roster: .seeded))
    }

    func testNoDowngradeAndNoRefreshingAnEarlierTap() throws {
        var old = packets["live"]!
        old[1] &= 127
        for size in [13, 15, 19] {
            let data = old.prefix(size)
            XCTAssertNil(gate.optIn(data, wearer: .sam))
            let shown = try XCTUnwrap(gate.receive(data, roster: .seeded))
            XCTAssertNil(gate.packet(on, wearer: .sam, shown: shown))
            XCTAssertEqual(gate.packet(.weight(on: false), wearer: .sam), packets["off"])
            XCTAssertEqual(gate.packet(.pause, wearer: .sam), packets["pause"])
        }
        join()
        let before = gate.receive(packets["live"]!, roster: .seeded)
        XCTAssertNotNil(gate.receive(packets["challenge"]!, roster: .seeded))
        XCTAssertNil(gate.packet(on, wearer: .sam, shown: before))
    }

    func testExpiryClockJumpWrongWearerReconnectAndStop() {
        let b = packets["challenge"]!
        for delay in [Duration.seconds(2), .seconds(3), .milliseconds(-1)] {
            join()
            let shown = gate.receive(b, roster: .seeded, now: now)
            XCTAssertNil(gate.packet(on, wearer: .sam, shown: shown, now: now + delay))
        }
        join()
        let shown = gate.receive(b, roster: .seeded)
        XCTAssertNil(gate.packet(on, wearer: .alex, shown: shown))
        join()
        XCTAssertNil(gate.packet(on, wearer: .sam, shown: shown))
        for stop in [TonalCommand.pause, .weight(on: false), .next, .setWeight(60)] {
            join()
            let live = gate.receive(b, roster: .seeded)
            XCTAssertNotNil(gate.packet(stop, wearer: .sam))
            XCTAssertNil(gate.packet(on, wearer: .sam, shown: live))
        }
    }

    func testNewTurnAndReorderingAcrossSerialWrap() {
        join()
        var packet = packets["challenge"]!
        let first = gate.receive(packet, roster: .seeded)
        packet[10] &+= 1
        packet[11] = 255
        packet[12] &+= 1
        let next = gate.receive(packet, roster: .seeded)
        XCTAssertNotNil(next)
        XCTAssertNil(gate.packet(on, wearer: .sam, shown: first))
        packet[11] = 0
        let latest = gate.receive(packet, roster: .seeded)
        XCTAssertNil(gate.receive(packets["challenge"]!, roster: .seeded))
        XCTAssertNotNil(gate.packet(on, wearer: .sam, shown: latest))
        packet[11] = 1
        let ready = gate.receive(packet, roster: .seeded)
        var paused = packets["live"]!
        paused[1] |= 2
        paused.append(2)
        XCTAssertEqual(gate.receive(paused, roster: .seeded)?.paused, true)
        XCTAssertNil(gate.receive(packet, roster: .seeded))
        XCTAssertNil(gate.packet(on, wearer: .sam, shown: ready))
    }
}
