import XCTest
@testable import RideCore

/// What the phone decides by itself about pictures and machines of a gym (companion 2.4).
final class PeopleAndMachinesTests: HomeTestCase {
    private func at(_ milliseconds: Int64) -> Date { Date(timeIntervalSince1970: Double(milliseconds) / 1000) }

    // MARK: Pictures

    func testTheNewestPictureWinsAtBothEnds() {
        let old = PersonPhoto(etag: "a", updatedAt: 1_798_483_200_123)
        func next(_ server: PersonPhoto?, _ phone: Int64?, removed: Bool = false, mayChange: Bool = true) -> PersonPhoto.Step {
            PersonPhoto.next(server: server, phone: phone.map { (at($0), removed) }, mayChange: mayChange)
        }
        XCTAssertEqual(next(old, 1_798_483_200_122), .take)
        XCTAssertEqual(next(old, 1_798_483_200_123), .nothing, "the same change")
        XCTAssertEqual(next(old, 1_798_483_200_124), .send)
        XCTAssertEqual(next(old, 1_798_483_200_124, removed: true), .send, "a removal is a change too")
        XCTAssertEqual(next(old, nil), .take)
        // Taken away on purpose, there or here.
        XCTAssertEqual(next(PersonPhoto(etag: nil, updatedAt: 9), 8), .take)
        XCTAssertEqual(next(PersonPhoto(etag: nil, updatedAt: 9), 9, removed: true), .nothing)
    }

    func testAServerWithoutAPictureGetsThePhonesOnce() {
        XCTAssertEqual(PersonPhoto.next(server: nil, phone: (at(5), false), mayChange: true), .send, "the first move from iCloud")
        XCTAssertEqual(PersonPhoto.next(server: nil, phone: (at(5), true), mayChange: true), .nothing, "never set and taken away look the same")
        XCTAssertEqual(PersonPhoto.next(server: nil, phone: nil, mayChange: true), .nothing)
    }

    func testAPhoneThatMayNotChangeItNeverSends() {
        XCTAssertEqual(PersonPhoto.next(server: nil, phone: (at(5), false), mayChange: false), .nothing)
        XCTAssertEqual(PersonPhoto.next(server: PersonPhoto(etag: "a", updatedAt: 4), phone: (at(5), false), mayChange: false), .nothing)
        XCTAssertEqual(PersonPhoto.next(server: PersonPhoto(etag: "a", updatedAt: 6), phone: (at(5), false), mayChange: false), .take)
    }

    func testTimesAreComparedAsTheServerKeepsThem() {
        // A date read back from JSON is a fraction of a microsecond off.
        let date = Date(timeIntervalSinceReferenceDate: Date(timeIntervalSince1970: 1_798_483_200.123).timeIntervalSinceReferenceDate + 3e-7)
        XCTAssertEqual(PersonPhoto.milliseconds(date), 1_798_483_200_123)
        XCTAssertEqual(PersonPhoto.next(server: PersonPhoto(etag: "a", updatedAt: 1_798_483_200_123), phone: (date, false), mayChange: true), .nothing)
    }

    // MARK: A machine's code

    /// The gym with one rower: `state`, and the open code's end when there is one.
    private func gym(_ state: String, open: String? = nil, named: String? = nil, machine: String = "m2", code: String? = nil) throws -> MyGym {
        let name = named.map { #""id":"\#($0)","# } ?? ""
        let pairing = open.map { #"{\#(name)"machine":"\#(machine)","expiresAt":"\#($0)"}"# } ?? "null"
        return try HomeGymDecoding.decoder.decode(MyGym.self, from: Data(#"""
            {"version":1,"canChange":true,"machines":[{"id":"m1","kind":"tonal","name":"Tonal","state":"ready","line":"Ready"},
             {"id":"m2","kind":"rower","name":"Rower","state":"\#(state)","line":""}],"pairing":\#(pairing),"code":\#(code.map { "\"\($0)\"" } ?? "null")}
            """#.utf8))
    }
    private let start = HomeGymDecoding.parseDate("2026-12-10T15:41:00Z")!
    private let end = "2026-12-10T09:51:00-06:00"

    func testWhereTheHomeIsStandsBesideTheCode() throws {
        func code(_ pairing: String, _ more: String) throws -> MachineCode {
            let gym = try HomeGymDecoding.decoder.decode(MyGym.self, from: Data(#"""
                {"version":1,"canChange":true,"machines":[{"id":"m2","kind":"rower","name":"Rower","state":"new","line":""}],
                 "pairing":{"id":"k","machine":"m2","expiresAt":"\#(end)"\#(pairing)},"code":"59401841"\#(more)}
                """#.utf8))
            return try XCTUnwrap(MachineCode(gym, now: start))
        }
        // The server's own door has a number to compare, an address everybody trusts has none, an older server neither.
        let door = #","address":"https://192.0.2.20:8750","check":"01234 5678 9012""#
        for code in try [code(door, ""), code("", door)] {
            XCTAssertEqual(code.address, "https://192.0.2.20:8750")
            XCTAssertEqual(code.check, "01234 5678 9012")
        }
        let trusted = try code(#","address":"https://gym.example.org""#, "")
        XCTAssertEqual(trusted.address, "https://gym.example.org")
        XCTAssertNil(trusted.check)
        let old = try code("", "")
        XCTAssertNil(old.address ?? old.check)
    }

    func testACodeIsKeptUntilTheMachineHasSignedIn() throws {
        let code = try XCTUnwrap(MachineCode(gym("new", open: end, code: "59401841"), now: start))
        XCTAssertEqual(code.digits, "59401841")
        XCTAssertEqual(code.machine, "m2")
        XCTAssertEqual(code.left(at: start), "10:00")
        XCTAssertEqual(code.left(at: start.addingTimeInterval(1.5)), "9:59")
        XCTAssertEqual(code.share(at: start.addingTimeInterval(300)), 0.5, accuracy: 0.001)

        let soon = start.addingTimeInterval(20)
        XCTAssertEqual(code.fate(in: try gym("new", open: end), at: soon), .open)
        XCTAssertEqual(code.fate(in: try gym("on"), at: soon), .connected)
        XCTAssertEqual(code.fate(in: try gym("new"), at: soon), .gone, "dropped on another phone")
        XCTAssertEqual(code.fate(in: try gym("new", open: "2026-12-10T09:55:00-06:00"), at: soon), .gone, "somebody made a newer one")
        XCTAssertEqual(code.fate(in: try gym("new", open: "2026-12-10T09:55:00-06:00", machine: "m1"), at: soon), .gone, "one code at a time")
        let late = start.addingTimeInterval(601)
        XCTAssertEqual(code.fate(in: try gym("new", open: end), at: late), .expired)
        XCTAssertEqual(code.fate(in: try gym("new"), at: late), .expired)
        XCTAssertEqual(code.fate(in: try gym("on"), at: late), .connected)
        XCTAssertEqual(code.left(at: late), "0:00")
    }

    func testACodeIsKnownByItsNameOrElseByItsExactEnd() throws {
        let code = try XCTUnwrap(MachineCode(gym("new", open: end, named: "a", code: "59401841"), now: start))
        XCTAssertEqual(code.pairing, "a")
        XCTAssertEqual(code.fate(in: try gym("new", open: end, named: "a"), at: start), .open)
        XCTAssertEqual(code.fate(in: try gym("new", open: end, named: "b"), at: start), .gone, "made in the same moment by somebody else")
        XCTAssertEqual(code.fate(in: try gym("new", open: end), at: start), .open, "a server that names none")
        XCTAssertEqual(code.fate(in: try gym("new", open: "2026-12-10T09:51:03-06:00"), at: start), .gone, "a newer one three seconds later")
        let old = try XCTUnwrap(MachineCode(gym("new", open: end, code: "59401841"), now: start))
        XCTAssertNil(old.pairing)
        XCTAssertEqual(old.fate(in: try gym("new", open: end, named: "a"), at: start), .open)
        XCTAssertEqual(old.fate(in: try gym("new", open: "2026-12-10T09:51:00.250-06:00", named: "a"), at: start), .gone)
    }

    func testAnAnswerBelongsToTheAccessItWasAskedOver() throws {
        let home = try CompanionAddress("https://gym.example.ts.net"), token = "hgc_" + String(repeating: "a", count: 43)
        let mine = try HomeGymClient(authorizing: home, token: token), again = try HomeGymClient(authorizing: home, token: token)
        XCTAssertTrue(mine.isSame(as: mine))
        XCTAssertFalse(mine.isSame(as: again), "connected anew")
        XCTAssertFalse(mine.isSame(as: nil))
        let tailnet = HomeGymClient(baseURL: home.url)
        XCTAssertFalse(tailnet.isSame(as: mine))
        XCTAssertTrue(tailnet.isSame(as: HomeGymClient(baseURL: home.url)))
        XCTAssertFalse(tailnet.isSame(as: HomeGymClient(baseURL: URL(string: "https://other.example.ts.net")!)))
    }

    func testAMachineThatWasOnBeforeLeavesItOpenWhoTookTheCode() throws {
        let code = try XCTUnwrap(MachineCode(gym("on", open: end, code: "59401841"), now: start))
        XCTAssertEqual(code.fate(in: try gym("on", open: end), at: start), .open)
        XCTAssertEqual(code.fate(in: try gym("on"), at: start), .used)
    }

    func testAMachineThatNeedsNoCodeHasNone() throws {
        XCTAssertNil(MachineCode(try gym("hand")))
        XCTAssertNil(MachineCode(try gym("new", open: end)), "the digits were for somebody else")
        let code = try XCTUnwrap(MachineCode(gym("new", open: end, code: "59401841"), now: start))
        let empty = try HomeGymDecoding.decoder.decode(MyGym.self, from: Data(#"{"version":1,"machines":[]}"#.utf8))
        XCTAssertEqual(code.fate(in: empty, at: start), .removed)
    }

    func testClocksThatDisagreeStillGiveTenMinutes() throws {
        // The phone's is behind the server's, or so far ahead that the code would be over before it was shown.
        for off in [-400.0, 700] {
            let now = start.addingTimeInterval(off), code = try XCTUnwrap(MachineCode(gym("new", open: end, code: "59401841"), now: now))
            XCTAssertEqual(code.left(at: now), "10:00")
            XCTAssertEqual(code.fate(in: try gym("new", open: end), at: now.addingTimeInterval(599)), .open)
            XCTAssertEqual(code.fate(in: try gym("on"), at: now.addingTimeInterval(20)), .connected)
            XCTAssertEqual(code.fate(in: try gym("new", open: end), at: now.addingTimeInterval(601)), .expired)
        }
    }

    // MARK: Without the gym's service

    func testAPhoneKnowsTheMachinesItHearsFrom() {
        let both = MyGym.known(tonal: "Alex lifted today", bike: "Sam rode yesterday")
        XCTAssertEqual(both.machines.map(\.name), ["Tonal", "Peloton Bike+"])
        XCTAssertEqual(both.machines.map(\.line), ["Alex lifted today", "Sam rode yesterday"])
        XCTAssertEqual(both.machines.map { both.kind($0.kind)?.mark }, ["lift", "ride"])
        XCTAssertFalse(both.canChange)
        XCTAssertFalse(both.kinds.contains { $0.canAdd == true })
        XCTAssertEqual(MyGym.known(tonal: "", bike: nil).machines.map(\.id), ["tonal"], "a new gym has a Tonal nobody has used")
    }

    func testAPageOpenedBeforeTheServerAnsweredFindsItsMachine() throws {
        let known = MyGym.known(tonal: "", bike: nil), gym = try gym("on")
        XCTAssertEqual(known.machine("tonal")?.name, "Tonal")
        XCTAssertEqual(gym.machine("m2")?.name, "Rower")
        XCTAssertEqual(gym.machine("tonal")?.id, "m1", "the server's machine of that kind")
        XCTAssertNil(gym.machine("peloton-bike"), "it has none")
        XCTAssertNil(gym.machine("m9"), "removed")
        var two = gym
        two.machines.append(two.machines[0])
        two.machines[2].id = "m3"
        XCTAssertNil(two.machine("tonal"), "nobody can say which one")
        XCTAssertEqual(two.machine("m3")?.id, "m3")
    }

    func testTheLastUseIsSaidAsTheServerSaysIt() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Winnipeg")!
        let now = HomeGymDecoding.parseDate("2026-12-10T15:41:00Z")!
        func said(_ text: String) -> String { MyGym.lastUse("Alex", "rode", at: HomeGymDecoding.parseDate(text)!, now: now, calendar: calendar) }
        XCTAssertEqual(said("2026-12-10T06:01:00Z"), "Alex rode today")
        XCTAssertEqual(said("2026-12-10T05:59:00Z"), "Alex rode yesterday")
        XCTAssertEqual(said("2026-12-08T18:00:00Z"), "Alex rode on Tuesday")
        XCTAssertEqual(said("2026-12-04T18:00:00Z"), "Alex rode on Friday")
        XCTAssertEqual(said("2026-12-03T18:00:00Z"), "Alex rode on Dec 3")
        XCTAssertEqual(said("2025-12-03T18:00:00Z"), "Alex rode on Dec 3, 2025")
    }

    // MARK: Drawings

    /// Every part of it, or the page would fall back to a mark. All of it on its box.
    func testTheWatchCanBeDrawn() throws {
        XCTAssertEqual(MyGym.Kind.watch.art.count, 14)
        for part in MyGym.Kind.watch.art {
            for step in try XCTUnwrap(PathData(part.d), part.d).steps {
                let ends: [CGPoint]
                switch step {
                case .move(let to), .line(let to): ends = [to]
                case .curve(let one, let two, let to): ends = [one, two, to]
                case .quad(let bend, let to): ends = [bend, to]
                case .close: ends = []
                }
                XCTAssertTrue(ends.allSatisfy { (0...200).contains($0.x) && (0...150).contains($0.y) }, part.d)
            }
            XCTAssertTrue(part.width == 0 || part.fill == nil || part.quiet, "only its pulse and its floor are plain lines")
            if let fill = part.fill { XCTAssertNotNil(PersonColor.rgb(fill), fill) }
        }
    }

    func testSmoothCurvesGoOnWhereTheLastOneCameFrom() throws {
        // S mirrors the second handle of the curve before it, T the bend.
        let both = try XCTUnwrap(PathData("M0 0C0 10 10 10 10 0S20 -10 20 0"))
        XCTAssertEqual(both.steps.last, .curve(.init(x: 10, y: -10), .init(x: 20, y: -10), to: .init(x: 20, y: 0)))
        XCTAssertEqual(PathData("m0 0c0 10 10 10 10 0s10-10 10 0")?.steps, both.steps)
        XCTAssertEqual(PathData("M0 0Q5 10 10 0T20 0")?.steps.last, .quad(.init(x: 15, y: -10), to: .init(x: 20, y: 0)))
        XCTAssertEqual(PathData("M0 0q5 10 10 0t10 0 10 0")?.steps.last, .quad(.init(x: 25, y: 10), to: .init(x: 30, y: 0)))
        // After anything else there is nothing to mirror.
        XCTAssertEqual(PathData("M5 5S9 9 9 5")?.steps.last, .curve(.init(x: 5, y: 5), .init(x: 9, y: 9), to: .init(x: 9, y: 5)))
        XCTAssertEqual(PathData("M0 0C0 10 10 10 10 0L20 0S30 9 30 0")?.steps.last, .curve(.init(x: 20, y: 0), .init(x: 30, y: 9), to: .init(x: 30, y: 0)))
        XCTAssertEqual(PathData("M0 0C0 10 10 10 10 0T20 0")?.steps.last, .quad(.init(x: 10, y: 0), to: .init(x: 20, y: 0)))
        for wrong in ["S1 1 2 2", "M0 0S1 1 2", "M0 0T1", "M0 0s"] { XCTAssertNil(PathData(wrong), wrong) }
    }
}
