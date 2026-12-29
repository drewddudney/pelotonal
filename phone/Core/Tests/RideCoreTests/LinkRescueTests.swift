import XCTest
@testable import RideCore

final class LinkRescueTests: HomeTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ second: Double) -> Date { start.addingTimeInterval(second) }

    /// Feeds one look a second and returns when each step was taken.
    private func run(seconds: Int, linked: (Int) -> Bool = { _ in false }, able: (Int) -> Bool = { _ in true }) -> [(Int, LinkRescue.Step)] {
        var rescue = LinkRescue()
        var steps: [(Int, LinkRescue.Step)] = []
        for second in 0...seconds {
            if let step = rescue.step(linked: linked(second), able: able(second), now: at(Double(second))) { steps.append((second, step)) }
        }
        return steps
    }

    /// The 2026-11-24 case: down for an hour. Restart, rebuild, then rebuilds that space out.
    func testTheLadder() {
        let steps = run(seconds: 3600)
        XCTAssertEqual(steps.prefix(6).map(\.0), [20, 45, 105, 225, 465, 765])
        XCTAssertEqual(steps.first?.1, .restartSearch)
        XCTAssertTrue(steps.dropFirst().allSatisfy { $0.1 == .rebuildBluetooth })
        // Every 5 minutes at the slowest: about a dozen more in the rest of the hour, not hundreds.
        XCTAssertEqual(steps.count, 15)
        for (earlier, later) in zip(steps.dropFirst(5), steps.dropFirst(6)) { XCTAssertEqual(later.0 - earlier.0, 300) }
    }

    /// The ordinary flap: back within 15 s, as nearly every drop was. Nothing is done.
    func testAnOrdinaryReconnectIsLeftAlone() {
        XCTAssertTrue(run(seconds: 600, linked: { $0 % 60 >= 15 }).isEmpty)
    }

    /// The link coming back starts the ladder over: the next outage gets the restart first, 20 s in.
    func testComingBackStartsOver() {
        let steps = run(seconds: 400, linked: { (100..<200).contains($0) })
        XCTAssertEqual(steps.map(\.0), [20, 45, 220, 245, 305])
        XCTAssertEqual(steps.map(\.1), [.restartSearch, .rebuildBluetooth, .restartSearch, .rebuildBluetooth, .rebuildBluetooth])
    }

    /// Bluetooth off, not allowed, or the link not wanted: nothing to do, and the clock starts when it can.
    func testNothingWhileBluetoothCannotBeUsed() {
        XCTAssertTrue(run(seconds: 600, able: { _ in false }).isEmpty)
        let steps = run(seconds: 200, able: { $0 >= 100 })
        XCTAssertEqual(steps.map(\.0), [120, 145])
    }

    func testDownTime() {
        var rescue = LinkRescue()
        XCTAssertEqual(rescue.down(at: at(0)), 0)
        _ = rescue.step(linked: false, able: true, now: at(0))
        XCTAssertEqual(rescue.down(at: at(12)), 12)
        _ = rescue.step(linked: true, able: true, now: at(13))
        XCTAssertEqual(rescue.down(at: at(20)), 0)
    }
}

final class LinkJournalTests: HomeTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ second: Double) -> Date { start.addingTimeInterval(second) }

    func testTextRoundTrip() {
        var journal = LinkJournal()
        journal.add(.scan, at: at(0))
        journal.add(.found, "rssi=-61", at: at(1.24))
        journal.add(.ready, "after=7.2s", at: at(8.5))
        journal.add(.drop, "CBErrorDomain 6: The connection has timed out unexpectedly. up=42s rssi=-70", at: at(50))
        let text = journal.text
        XCTAssertEqual(text.split(separator: "\n").count, 4)
        XCTAssertTrue(text.hasPrefix("1800000000.0 scan\n1800000001.2 found rssi=-61\n"))
        let back = LinkJournal(text: text)
        XCTAssertEqual(back.events.map(\.kind), [.scan, .found, .ready, .drop])
        XCTAssertEqual(back.events[3].detail, "CBErrorDomain 6: The connection has timed out unexpectedly. up=42s rssi=-70")
        XCTAssertEqual(back.events[1].at.timeIntervalSince1970, 1_800_000_001.2, accuracy: 0.05)
        XCTAssertEqual(back.text, text)
    }

    /// The watch's screen going on, dim (wrist down) and off sits in the diary beside the drops.
    func testScreenEventsRoundTrip() {
        var journal = LinkJournal()
        journal.add(.screen, "dim", at: at(0)); journal.add(.drop, "CBErrorDomain 6", at: at(3)); journal.add(.screen, "on", at: at(9))
        let back = LinkJournal(text: journal.text)
        XCTAssertEqual(back.events.map(\.kind), [.screen, .drop, .screen])
        XCTAssertEqual(back.events.map(\.detail), ["dim", "CBErrorDomain 6", "on"])
        XCTAssertTrue(journal.text.contains(" screen dim"))
    }

    func testALineItCannotReadIsSkippedAndNewlinesDoNotSplitAnEvent() {
        XCTAssertEqual(LinkJournal(text: "garbage\n1800000000.0 nonsense x\n1800000001.0 ready\n\n").events.map(\.kind), [.ready])
        var journal = LinkJournal()
        journal.add(.fail, "two\nlines", at: at(0))
        XCTAssertEqual(LinkJournal(text: journal.text).events.first?.detail, "two lines")
    }

    func testItKeepsTheNewestEvents() {
        var journal = LinkJournal()
        for i in 0..<(LinkJournal.limit + 50) { journal.add(.scan, "\(i)", at: at(Double(i))) }
        XCTAssertEqual(journal.events.count, LinkJournal.limit)
        XCTAssertEqual(journal.events.first?.detail, "50")
        XCTAssertEqual(journal.events.last?.detail, "\(LinkJournal.limit + 49)")
        XCTAssertEqual(LinkJournal(text: journal.text).events.count, LinkJournal.limit)
        // Small enough to hand the iPhone in one piece.
        XCTAssertLessThan(journal.text.utf8.count, 40_000)
    }

    /// A lift like 2026-11-24's: up, a short break, up, then down for good with the watch trying everything.
    func testOutages() {
        var journal = LinkJournal()
        journal.add(.ready, at: at(-30))
        journal.add(.lift, "start", at: at(0))
        journal.add(.drop, "timed out", at: at(60))
        journal.add(.connect, "remembered", at: at(62))
        journal.add(.ready, "after=8.0s", at: at(68))
        journal.add(.drop, "timed out again", at: at(200))
        journal.add(.restart, "auto", at: at(220))
        journal.add(.rebuild, "auto", at: at(245))
        let outages = journal.outages(from: at(0), to: at(600))
        XCTAssertEqual(outages.count, 2)
        XCTAssertEqual(outages[0].from, at(60)); XCTAssertEqual(outages[0].until, at(68))
        XCTAssertEqual(outages[0].reason, "timed out"); XCTAssertEqual(outages[0].rescues, 0)
        XCTAssertEqual(outages[0].length(endingBy: at(600)), 8)
        XCTAssertEqual(outages[1].from, at(200)); XCTAssertNil(outages[1].until)
        XCTAssertEqual(outages[1].rescues, 2)
        XCTAssertEqual(outages[1].length(endingBy: at(600)), 400)
    }

    /// The link wasn't up when the lift began: the first outage starts with the lift.
    func testALiftThatStartsWithoutTheLink() {
        var journal = LinkJournal()
        journal.add(.ready, at: at(-300))
        journal.add(.drop, "earlier", at: at(-200))
        journal.add(.scan, at: at(-198))
        journal.add(.ready, "after=30.0s", at: at(30))
        let outages = journal.outages(from: at(0), to: at(100))
        XCTAssertEqual(outages, [LinkJournal.Outage(from: at(0), until: at(30), reason: "", rescues: 0)])
        XCTAssertTrue(LinkJournal().outages(from: at(0), to: at(10)).first?.until == nil, "nothing recorded: down throughout")
    }

    /// A rebuild throws the link away even if it was up (the button, pressed by hand).
    func testARebuildWhileUpOpensAnOutage() {
        var journal = LinkJournal()
        journal.add(.ready, at: at(-10))
        journal.add(.rebuild, "auto", at: at(50))
        journal.add(.ready, "after=4.0s", at: at(54))
        let outages = journal.outages(from: at(0), to: at(100))
        XCTAssertEqual(outages.count, 1)
        XCTAssertEqual(outages[0].reason, "rebuild"); XCTAssertEqual(outages[0].length(endingBy: at(100)), 4)
    }
}

final class TonalSearchTests: HomeTestCase {
    func testFastestAdvertiserCannotStarveTheSpare() {
        let first = UUID(), second = UUID(), recovery = UUID()
        var search = TonalSearch()
        XCTAssertEqual(search.priority(first), 0)
        XCTAssertEqual(search.connectWait(first), 4)
        search.missed(first)
        XCTAssertGreaterThan(search.priority(first), 0)
        XCTAssertEqual(search.priority(second), 0)
        search.missed(second)
        // The first address arrives first on every scan for a whole outage.
        for i in 0..<145 {
            let chosen = [first, second].min { search.priority($0) < search.priority($1) }!
            XCTAssertEqual(chosen, i.isMultiple(of: 2) ? first : second)
            search.missed(chosen)
        }
        XCTAssertEqual(search.priority(recovery), 0)
    }

    func testBriefConnectionsDoNotMakeFailingAddressesFresh() {
        let first = UUID(), second = UUID(), spare = UUID()
        var search = TonalSearch()
        search.missed(first)
        search.missed(second, connectedFor: 1)
        search.missed(first, connectedFor: 4)
        XCTAssertEqual(search.priority(spare), 0)
        XCTAssertGreaterThan(search.priority(second), 0)
        XCTAssertLessThan(search.priority(second), search.priority(first))
        search.missed(spare, connectedFor: 10)
        XCTAssertEqual(search.priority(first), 0)
        XCTAssertEqual(search.priority(second), 0)
        XCTAssertGreaterThan(search.priority(spare), 0)
    }

    func testOnlyOneAddressGetsLongerAttempts() {
        let only = UUID()
        var search = TonalSearch()
        for _ in 0..<20 {
            search.missed(only)
            XCTAssertEqual(search.priority(only), 1)
            XCTAssertGreaterThan(search.connectWait(only), 4)
            XCTAssertLessThan(TonalSearch.alternativeWait + search.connectWait(only), LinkRescue.restartAfter)
        }
    }
}
