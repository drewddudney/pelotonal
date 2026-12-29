import XCTest
@testable import RideCore

final class EquipmentPhoneLinkTests: HomeTestCase {
    private let start = Date(timeIntervalSince1970: 1_798_000_000)
    private func at(_ second: Double) -> Date { start.addingTimeInterval(second) }
    private let a = UUID(), b = UUID(), c = UUID()

    /// The link goes, the phone sees the old address once more, and the Tonal takes a new one 10 s after the drop. Waiting for
    /// the old address took more than a day.
    func testANewAddressEndsTheWaitForTheOldOne() {
        var link = EquipmentPhoneLink()
        XCTAssertEqual(link.ready(known: nil, now: at(0)), [.search])
        XCTAssertEqual(link.found(a, now: at(1)), [.connect(a)])          // the search goes on: no stopSearch
        XCTAssertEqual(link.connected(a, now: at(2)), [.stopSearch, .readState(a)])
        XCTAssertEqual(link.ended(a, now: at(100)), [.search])
        XCTAssertEqual(link.found(a, now: at(103)), [.connect(a)])        // still on the air, gone before it answers
        XCTAssertEqual(link.found(b, now: at(3600)), [.cancel(a), .connect(b)])
        XCTAssertEqual(link.ended(a, now: at(3600)), [])                  // the given-up one reports its end
        XCTAssertEqual(link.connected(b, now: at(3601)), [.stopSearch, .readState(b)])
        XCTAssertTrue(link.linked)
    }

    /// Opening the app must help: it searches afresh, and the same address seen again after 10 s is tried anew.
    func testAStuckAttemptIsMadeAnew() {
        var link = EquipmentPhoneLink()
        XCTAssertEqual(link.ready(known: a, now: at(0)), [.connect(a), .search])
        XCTAssertEqual(link.found(a, now: at(1)), [])
        XCTAssertEqual(link.awake(), [.search])
        XCTAssertEqual(link.found(a, now: at(11)), [.cancel(a), .connect(a)])
        XCTAssertEqual(link.found(a, now: at(12)), [])
        XCTAssertEqual(link.connected(a, now: at(13)), [.stopSearch, .readState(a)])
        XCTAssertEqual(link.awake(), [])
        XCTAssertEqual(link.found(b, now: at(14)), [.stopSearch])          // a late report changes nothing on a link
    }

    /// iOS started the app again for the link: up, the state is read again (nobody else asks for it); waiting, the
    /// address may be long gone, so it searches.
    func testWhatIOSKept() {
        var up = EquipmentPhoneLink()
        XCTAssertEqual(up.ready(known: b, restored: (a, true), now: at(0)), [.stopSearch, .readState(a)])
        XCTAssertTrue(up.linked)
        var waiting = EquipmentPhoneLink()
        XCTAssertEqual(waiting.ready(known: b, restored: (a, false), now: at(0)), [.search])
        XCTAssertEqual(waiting.found(a, now: at(0.5)), [.cancel(a), .connect(a)])
        XCTAssertEqual(waiting.found(c, now: at(1)), [.cancel(a), .connect(c)])
        XCTAssertEqual(waiting.connected(a, now: at(2)), [.cancel(a)])     // not the one it waits for any more
        XCTAssertEqual(waiting.connected(c, now: at(2)), [.stopSearch, .readState(c)])
    }

    /// At the edge of the Tonal's reach link after link fails at once: fewer tries, so the watch's link has the air.
    func testFailingLinksSpaceOut() {
        var link = EquipmentPhoneLink(); var waits: [EquipmentPhoneLink.Action] = []
        for i in 0..<8 {
            _ = link.found(a, now: at(Double(i) * 30))
            _ = link.connected(a, now: at(Double(i) * 30 + 1))
            waits += link.ended(a, now: at(Double(i) * 30 + 3))
        }
        XCTAssertEqual(waits, [3, 3, 10, 10, 10, 20, 20, 20].map { .searchLater($0) })
        _ = link.found(a, now: at(300)); _ = link.connected(a, now: at(301))
        XCTAssertEqual(link.ended(a, now: at(400)), [.search])             // a real link counts from the start again
        _ = link.found(a, now: at(401)); _ = link.connected(a, now: at(402))
        XCTAssertEqual(link.ended(a, now: at(404)), [.searchLater(3)])
        link.off()
        XCTAssertFalse(link.linked)
        XCTAssertEqual(link.ended(a, now: at(500)), [])
    }

    /// Whatever happens in whatever order: a phone without a link is searching or about to, and never waits for an
    /// address while another one is on the air.
    func testNeverStuck() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<2000 {
            var link = EquipmentPhoneLink(), searching = false, later = false, asked: UUID?, now = 0.0
            func run(_ actions: [EquipmentPhoneLink.Action]) {
                for action in actions {
                    switch action {
                    case .search: searching = true; later = false
                    case .stopSearch: searching = false
                    case .connect(let id): asked = id
                    case .cancel(let id): if asked == id { asked = nil }
                    case .readState(let id): asked = id
                    case .searchLater: later = true
                    }
                }
            }
            run(link.ready(known: Bool.random(using: &random) ? a : nil, now: at(0)))
            for _ in 0..<60 {
                now += Double.random(in: 0.1...40, using: &random)
                let id = [a, b, c].randomElement(using: &random)!
                switch Int.random(in: 0..<5, using: &random) {
                case 0: if searching { run(link.found(id, now: at(now))); XCTAssertTrue(link.linked || asked == id) }
                case 1: if asked == id, !link.linked { run(link.connected(id, now: at(now))) }
                case 2: run(link.ended(id, now: at(now)))
                case 3: run(link.awake())
                default: if later { later = false; run(link.awake()) }
                }
                XCTAssertTrue(link.linked || searching || later)
            }
        }
    }
}
