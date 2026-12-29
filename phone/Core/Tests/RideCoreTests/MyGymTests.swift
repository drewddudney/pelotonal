import CryptoKit
import XCTest
@testable import RideCore

/// What a companion 2.4 adds: pictures and colors of people, everybody's week over all machines, and the gym itself.
/// Synthetic people and machines in the shapes of the contract.
final class MyGymTests: HomeTestCase {
    private let stub = StubTransport()
    private var client: HomeGymClient!

    override func setUp() {
        super.setUp()
        stub.reset()
        client = HomeGymClient(baseURL: URL(string: "https://gym.example.ts.net")!, session: stub)
    }

    private static let week = #"""
        {"version":1,"total":{"sessions":4,"minutes":212,"activeDays":3,"streakWeeks":6},
         "figures":[{"value":12400,"text":"12.4K","word":"lb lifted","kind":"tonal"},{"value":3,"text":"3","word":"active days"}],
         "kinds":[{"kind":"tonal","sessions":2,"minutes":120,"metrics":{"volumeLb":12400}},
                  {"kind":"peloton-bike","sessions":2,"minutes":92,"metrics":{},"goalMinutes":120}],
         "days":[{"date":"2026-12-07","kinds":["tonal"],"minutes":40},{"date":"2026-12-08","kinds":["tonal","rower"],"minutes":60},
                 {"date":"2026-12-09","kinds":["walking-pad"],"minutes":30},{"date":"2026-12-10","kinds":[],"minutes":0},
                 {"date":"2026-12-11","kinds":[],"minutes":0},{"date":"2026-12-12","kinds":[],"minutes":0},{"date":"2026-12-13","kinds":[],"minutes":0}],
         "recent":[{"kind":"peloton-bike","id":"r1","title":"Free Ride","at":"2026-12-09T18:28:00-06:00","minutes":46,"facts":["46 min","15.4 mi"]},
                   {"kind":"rower","id":"r2","title":"Row","at":"2026-12-08","minutes":20,"facts":["20 min"]}],
         "marks":{"tonal":"lift","peloton-bike":"ride","rower":"row"}}
        """#

    // MARK: People

    func testServerPaletteDoesNotBecomeAChosenColor() async throws {
        stub.reply(##"""
          {"version":1,"user":{"profile":"a"},"profiles":[
            {"key":"a","name":"Ana","color":null,"displayColor":"#D45B6B"},
            {"key":"b","name":"Ben","color":"#12ABCD","displayColor":"#FFFFFF"},
            {"key":"c","name":"Cleo","color":null,"displayColor":false},
            {"key":"d","name":"Dia","color":null}]}
          """##)
        var account = try await client.me()
        let directory = try client.directory(for: account)
        XCTAssertNil(account.profiles[0].color)
        XCTAssertEqual(directory.rider(key: "a")?.color, 0xD45B6B)
        XCTAssertEqual(directory.rider(key: "b")?.color, 0x12ABCD)
        XCTAssertNotNil(directory.rider(key: "c"))
        XCTAssertNotNil(directory.rider(key: "d"))
        // Reordering the directory must not change an automatic accent. A pending local choice still wins.
        account.profiles.reverse()
        XCTAssertEqual(try client.directory(for: account).rider(key: "a")?.color, 0xD45B6B)
        account.profiles[3].color = "#7DBA32"
        XCTAssertEqual(try client.directory(for: account).rider(key: "a")?.color, 0x7DBA32)
    }

    func testMeKnowsPicturesLettersAndWhoMayChangeThem() async throws {
        let etag = String(repeating: "a1", count: 32)
        stub.reply(##"""
          {"version":1,"apiVersion":2,"user":{"profile":"a"},"people":1,"gym":true,"profiles":[
            {"key":"a","name":"Ana","color":"#DCFF31","canWrite":true,"initials":"A","photo":{"etag":"\##(etag)","bytes":51234,"updatedAt":1798483200123},"canEditLook":true},
            {"key":"b","name":"Ben Hill","canWrite":false,"initials":"BH","photo":{"etag":null,"updatedAt":1798483200000},"canEditLook":false},
            {"key":"c","name":"Cleo","canWrite":false,"photo":null},
            {"key":"d","name":"Dia","canWrite":false,"initials":7,"photo":"later","canEditLook":"yes"}]}
          """##)
        let me = try await client.me()
        XCTAssertEqual(me.people, 1)
        XCTAssertEqual(me.gym, true)
        XCTAssertEqual(me.profiles[0].photo, PersonPhoto(etag: etag, bytes: 51234, updatedAt: 1_798_483_200_123))
        XCTAssertEqual(me.profiles[0].photo?.date.timeIntervalSince1970 ?? 0, 1_798_483_200.123, accuracy: 0.001)
        XCTAssertEqual(me.profiles[0].canEditLook, true)
        XCTAssertEqual(me.profiles[1].initials, "BH")
        XCTAssertEqual(me.profiles[1].photo?.removed, true, "taken away on purpose")
        XCTAssertNil(me.profiles[2].photo, "never set: keep what the phone shows")
        XCTAssertNil(me.profiles[2].canEditLook)
        // Odd looks never keep somebody out of the app.
        XCTAssertEqual(me.profiles[3].name, "Dia")
        XCTAssertNil(me.profiles[3].initials)
        XCTAssertNil(me.profiles[3].photo)
        // They survive the phone's own cache.
        XCTAssertEqual(try HomeGymDecoding.decoder.decode(GymMe.self, from: JSONEncoder().encode(me)), me)
    }

    func testAnOlderCompanionSimplyHasNoneOfIt() async throws {
        stub.reply(#"{"version":1,"user":{},"profiles":[{"key":"a","name":"Ana","canWrite":true}]}"#)
        let me = try await client.me()
        XCTAssertNil(me.people)
        XCTAssertNil(me.gym)
        XCTAssertNil(me.profiles[0].photo)
        XCTAssertNil(me.profiles[0].canEditLook)
    }

    func testAPictureIsOnlyTakenWhenItIsTheOneTheListNames() async throws {
        let jpeg = "not really a jpeg", etag = SHA256.hash(data: Data(jpeg.utf8)).map { String(format: "%02x", $0) }.joined()
        stub.reply(jpeg)
        let data = try await client.photo(profile: "a", etag: etag)
        XCTAssertEqual(data, Data(jpeg.utf8))
        XCTAssertEqual(stub.last?.url?.absoluteString, "https://gym.example.ts.net/v1/profiles/a/photo?v=\(etag)")
        XCTAssertEqual(stub.last?.value(forHTTPHeaderField: "Accept"), "image/jpeg")
        do {
            _ = try await client.photo(profile: "a", etag: String(repeating: "0", count: 64))
            XCTFail("another picture under this name")
        } catch HomeGymError.decoding {}
        do {
            _ = try await client.photo(profile: "a/b", etag: etag)
            XCTFail("a path in a key")
        } catch HomeGymError.invalidIdentifier {}
    }

    func testSavingAPictureOrAColorSendsJustThatAndAnswersThePerson() async throws {
        let person = ##"{"key":"a","name":"Ana","color":"#DCFF31","canWrite":true,"initials":"A","photo":{"etag":"ff","bytes":3,"updatedAt":9},"canEditLook":true}"##
        func body() throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(stub.lastBody)) as? [String: Any])
        }
        stub.reply(person)
        let saved = try await client.savePhoto(profile: "a", jpeg: Data([1, 2, 3]))
        XCTAssertEqual(saved.photo?.etag, "ff")
        XCTAssertEqual(stub.last?.httpMethod, "PUT")
        XCTAssertEqual(stub.last?.url?.path, "/v1/profiles/a/photo")
        XCTAssertEqual(try body()["jpeg"] as? String, "AQID")
        XCTAssertEqual(try body().count, 1, "the server's clock decides unless the change has waited")

        _ = try await client.savePhoto(profile: "a", jpeg: nil, chosen: Date(timeIntervalSince1970: 1_798_483_200.123))
        XCTAssertTrue(try body()["jpeg"] is NSNull, "null takes the picture away")
        XCTAssertEqual(try body()["updatedAt"] as? Int64, 1_798_483_200_123)

        let colored = try await client.saveColor(profile: "a", rgb: 0xDCFF31)
        XCTAssertEqual(colored.color, "#DCFF31")
        XCTAssertEqual(stub.last?.url?.path, "/v1/profiles/a/look")
        XCTAssertEqual(try body() as? [String: String], ["color": "#DCFF31"])

        stub.reply(#"{"error":"There is a newer picture."}"#, status: 409)
        do {
            _ = try await client.savePhoto(profile: "a", jpeg: Data([1]))
            XCTFail("a newer one wins")
        } catch HomeGymError.server(let status, let message) {
            XCTAssertEqual(status, 409)
            XCTAssertEqual(message, "There is a newer picture.")
        }
    }

    // MARK: The week

    func testTheWeekOfEverybodyOverAllMachines() async throws {
        stub.reply(#"{"version":1,"people":{"a":\#(Self.week)}}"#)
        let weeks = try await client.weeks()
        XCTAssertEqual(stub.last?.url?.path, "/v1/week")
        let week = try XCTUnwrap(weeks.people["a"])
        XCTAssertEqual(week.total, .init(sessions: 4, minutes: 212, activeDays: 3, streakWeeks: 6))
        XCTAssertEqual(week.figures.map(\.text), ["12.4K", "3"])
        XCTAssertEqual(week.kinds.map(\.goalMinutes), [nil, 120])
        XCTAssertEqual(week.days.count, 7)
        XCTAssertEqual([week.mark("tonal"), week.mark("peloton-bike"), week.mark("rower"), week.mark("unheard-of")], [.dot, .ring, .dot, .dot])

        // Home counts lifts and rides itself and adds only the rest.
        let rest = week.beyond()
        XCTAssertEqual(rest.days.map(\.kinds), [[], ["rower"], ["walking-pad"], [], [], [], []])
        XCTAssertEqual(rest.recent.map(\.id), ["r2"])

        // A time, or only a day in the gym's own zone.
        let zone = TimeZone(identifier: "America/Winnipeg")!
        XCTAssertEqual(week.recent[0].date, HomeGymDecoding.parseDate("2026-12-10T00:28:00Z"))
        XCTAssertNil(week.recent[1].date)
        XCTAssertEqual(week.recent[1].date(in: zone), HomeGymDecoding.parseDate("2026-12-08T06:00:00Z"))
        XCTAssertEqual(week.recent[0].date(in: zone), week.recent[0].date)
        XCTAssertEqual(try JSONDecoder().decode(MachineWeek.self, from: JSONEncoder().encode(week)), week)
    }

    func testHomesWeekIsTheAppsOwnLiftsAndRidesAndWhatOtherMachinesAdd() async throws {
        stub.reply(#"{"version":1,"people":{"a":\#(Self.week)}}"#)
        let machines = try await client.weeks().people["a"]
        let zone = TimeZone(identifier: "America/Winnipeg")!, rider = Rider.alex
        func at(_ text: String) -> Date { HomeGymDecoding.parseDate(text)! }
        let ride = HouseholdRide(id: "r", rider: rider, completedAt: at("2026-12-09T18:28:00-06:00"), durationMs: 2_700_000, measuredMs: 2_700_000,
                                 workJoules: 300_000, distanceMeters: 20_000)
        let cycling = RideWeek(rider, rides: [ride], now: at("2026-12-10T09:41:00-06:00"), zone: zone)
        let lifting = LiftWeek(rider: rider, weekStart: "2026-12-07", days: [1, 2, 0, 0, 0, 0, 0], workouts: 3, volume: 1, minutes: 1, updated: ride.completedAt!)

        let week = PersonWeek(lifting: lifting, cycling: cycling, machines: machines, zone: zone)
        // The answer says nothing about the walking pad's mark, so its day has the plain dot and word.
        XCTAssertEqual(week.days.map { $0.entries.map(\.word) }, [["Lift"], ["Lift", "Row"], ["Ride", "Workout"], [], [], [], []])
        XCTAssertEqual(week.days[2].entries.map(\.mark), [.ring, .dot])
        XCTAssertEqual(week.days[0].date, at("2026-12-07T00:00:00-06:00"))
        XCTAssertEqual(week.days[6].date, at("2026-12-13T00:00:00-06:00"))
        XCTAssertEqual(week.activeDays, 3)

        // Without the gym's service it is the week it has always been, and last week's answer adds nothing to this one.
        XCTAssertEqual(PersonWeek(lifting: lifting, cycling: cycling, zone: zone).days.map(\.entries.count), [1, 1, 1, 0, 0, 0, 0])
        let next = RideWeek(rider, rides: [ride], now: at("2026-12-14T00:01:00-06:00"), zone: zone)
        XCTAssertEqual(PersonWeek(lifting: nil, cycling: next, machines: machines, zone: zone).activeDays, 0)
    }

    /// While Home loads, the lift can come from the server's summary after the ride is there. The marks must not change places.
    func testADaySaysLiftThenRideThenTheRestWhoeverToldOfThem() throws {
        let zone = TimeZone(identifier: "America/Winnipeg")!, rider = Rider.alex
        let tuesday = HomeGymDecoding.parseDate("2026-12-08T18:28:00-06:00")!
        let ride = HouseholdRide(id: "r", rider: rider, completedAt: tuesday, durationMs: 2_700_000, measuredMs: 2_700_000,
                                 workJoules: 300_000, distanceMeters: 20_000)
        var machines = try JSONDecoder().decode(MachineWeek.self, from: Data(Self.week.utf8))
        machines.marks["other-tonal"] = "lift"
        machines.days[1].kinds = ["rower", "other-tonal"]
        let day = PersonWeek(lifting: nil, cycling: RideWeek(rider, rides: [ride], now: tuesday, zone: zone), machines: machines, zone: zone).days[1]
        XCTAssertEqual(day.entries.map(\.word), ["Lift", "Ride", "Row"])
        XCTAssertEqual(day.entries.map(\.mark), [.dot, .ring, .dot])
    }

    func testAMachineTheServerDoesNotKnowKeepsItsFigureWhenTheAppHasItsWorkouts() throws {
        func week(_ figures: String, marks: String) throws -> MachineWeek {
            try JSONDecoder().decode(MachineWeek.self, from: Data(#"""
                {"total":{"sessions":0,"minutes":0,"activeDays":0},"days":[],"marks":{\#(marks)},
                 "figures":[\#(figures){"value":0,"text":"0","word":"active days"}]}
                """#.utf8))
        }
        func figure(_ kind: String) -> String { #"{"value":1,"text":"1","word":"w","kind":"\#(kind)"},"# }
        let lifts = #""tonal":"lift""#, all = lifts + #","peloton-bike":"ride","rower":"row""#
        let own: Set<String> = ["tonal", "peloton-bike"]
        // The bike isn't paired yet, but its rides are here. Without any, the gym has none.
        let unpaired = try week(figure("tonal"), marks: lifts)
        XCTAssertEqual(MachineWeek.figured(unpaired, own: own), ["tonal", "peloton-bike"])
        XCTAssertEqual(MachineWeek.figured(unpaired, own: ["tonal"]), ["tonal"])
        // The same for a Tonal that isn't on the list, and for a gym without any machine.
        XCTAssertEqual(MachineWeek.figured(try week(figure("peloton-bike"), marks: #""peloton-bike":"ride""#), own: own), ["peloton-bike", "tonal"])
        XCTAssertEqual(MachineWeek.figured(try week("", marks: ""), own: []), [])
        // Of three machines the server shows the two used most, as everywhere in the house.
        XCTAssertEqual(MachineWeek.figured(try week(figure("tonal") + figure("rower"), marks: all), own: own), ["tonal", "rower"])
        // No word from the server: both.
        XCTAssertEqual(MachineWeek.figured(nil, own: []), ["tonal", "peloton-bike"])
    }

    func testPartialFiguresRespectTheMachineListAndLocalWorkouts() throws {
        let cases: [(String, Set<String>, [String])] = [
            ("", [], ["tonal", "peloton-bike"]),
            (#","marks":{}"#, [], []),
            (#","marks":{"tonal":"lift"}"#, [], ["tonal"]),
            (#","marks":{"rower":"row"}"#, ["peloton-bike"], ["peloton-bike"]),
            (#","marks":{"tonal":"lift"}"#, ["peloton-bike"], ["tonal", "peloton-bike"])
        ]
        for (marks, own, expected) in cases {
            for figures in ["", #","figures":[]"#, #","figures":{"new":true}"#] {
                let json = #"{"total":{"sessions":0,"minutes":0,"activeDays":0},"days":[]\#(marks)\#(figures)}"#
                let week = try JSONDecoder().decode(MachineWeek.self, from: Data(json.utf8))
                XCTAssertEqual(MachineWeek.figured(week, own: own), expected, marks + figures)
            }
        }
    }

    func testUnusableFiguresStayUnknownWithoutLosingTheOtherMachine() throws {
        for (value, text) in [("1e32", "too large"), ("-9", "-9"), ("0", "—"), ("0", "0")] {
            let data = Data(#"""
                {"total":{"sessions":1,"minutes":0,"activeDays":1},"days":[],"figures":[
                 {"kind":"peloton-bike","value":\#(value),"text":"\#(text)","word":"min ridden"},
                 {"kind":"tonal","value":2450,"text":"2,450","word":"lb lifted"}]}
                """#.utf8)
            let week = try JSONDecoder().decode(MachineWeek.self, from: data)
            XCTAssertEqual(week.reportedValue(for: "peloton-bike"), text == "0" ? 0 : nil)
            XCTAssertEqual(week.reportedValue(for: "tonal"), 2450)
        }
    }

    func testAnUnknownPartOfAWeekIsLeftOutNotTheWholeWeek() async throws {
        stub.reply(#"{"version":2,"people":{"a":{"total":{"sessions":0,"minutes":0,"activeDays":0},"days":[],"figures":{"new":1},"recent":[{"kind":1}]}}}"#)
        let week = try await client.weeks().people["a"]
        XCTAssertEqual(week?.total.activeDays, 0)
        XCTAssertNil(week?.total.streakWeeks)
        XCTAssertEqual(week?.figures, [])
        XCTAssertEqual(week?.recent, [])
        XCTAssertEqual(week?.mark("tonal"), .dot)
        XCTAssertNil(week?.hasMachine("tonal"))
    }

    func testMachineAvailabilitySurvivesSavingAnIncompleteWeek() throws {
        let cases: [(String, Bool?, Bool?)] = [
            ("", nil, nil),
            (#","marks":null"#, nil, nil),
            (#","marks":{"tonal":{"new":1}}"#, nil, nil),
            (#","marks":{}"#, false, false),
            (#","marks":{"tonal":"lift"}"#, true, false),
            (#","marks":{"peloton-bike":"ride"}"#, false, true),
            (#","marks":{"tonal":"lift","peloton-bike":"ride"}"#, true, true)
        ]
        for (field, tonal, bike) in cases {
            let json = #"{"total":{"sessions":0,"minutes":0,"activeDays":0},"days":[]\#(field)}"#
            let week = try JSONDecoder().decode(MachineWeek.self, from: Data(json.utf8))
            let saved = try JSONDecoder().decode(MachineWeek.self, from: JSONEncoder().encode(week))
            XCTAssertEqual(week, saved, field)
            XCTAssertEqual(saved.hasMachine("tonal"), tonal, field)
            XCTAssertEqual(saved.hasMachine("peloton-bike"), bike, field)
            XCTAssertEqual(saved.marks["peloton-bike"], bike == true ? "ride" : nil, field)
        }
    }

    // MARK: The gym

    private static let gym = ##"""
        {"version":1,"canChange":true,"home":"Our Gym",
         "people":[{"key":"a","name":"Ana","initials":"A","color":"#DCFF31","photo":null,"canEditLook":true,"week":\##(MyGymTests.week)},{"key":"b","name":"Ben"}],
         "palette":[{"name":"Lime","color":"#DCFF31"}],
         "machines":[{"id":"m1","kind":"tonal","name":"Tonal","room":"","state":"ready","line":"Ready · Ana lifted today","app":"","canRemove":false},
                     {"id":"m2","kind":"rower","name":"Rower","room":"Garage","state":"new","line":"Waiting for its code","app":"","canRemove":true},
                     {"id":"m3","kind":"kayak","name":"Kayak","state":"sinking","line":"Oh no"}],
         "pairing":{"id":"kQ3v","machine":"m2","expiresAt":"2026-12-29T18:12:00-06:00"},
         "kinds":[{"key":"tonal","name":"Tonal","maker":"Tonal","category":"strength","mark":"lift","glow":"#FFC83D","past":"lifted","week":["volumeLb","lb lifted"],
                   "facts":["minutes","pounds"],"connect":["backend"],"app":"Pelotonal on the Tonal","watch":{"slots":2,"field":"tonalSlot"},"steps":[],"art":[],"canAdd":false},
                  {"key":"rower","name":"Rower","maker":"","mark":"row","glow":"#FE8498","connect":["code","hand"],"steps":["Type this code."],
                   "art":["M10 138H190",{"d":"M1 1L2 2","w":1.1,"q":1,"fill":"#26262b"},{"d":"M0 0H9","w":0,"fill":"#e9e9ec"}],"canAdd":true}],
         "gym":[{"key":"phones","name":"iPhones","line":"2 phones"}]}
        """##

    func testTheGymWithItsMachinesPeopleAndKinds() async throws {
        stub.reply(Self.gym)
        let gym = try await client.myGym()
        XCTAssertEqual(stub.last?.url?.path, "/v1/gym")
        XCTAssertEqual(stub.last?.httpMethod, "GET")
        XCTAssertTrue(gym.canChange)
        XCTAssertEqual(gym.people.map(\.name), ["Ana", "Ben"])
        XCTAssertEqual(gym.people[0].week?.total.sessions, 4)
        XCTAssertEqual(gym.machines.map(\.state), [.ready, .new, .other])
        XCTAssertEqual(gym.machines[1].room, "Garage")
        XCTAssertNil(gym.code)
        XCTAssertNil(gym.addedMachine)
        let pairing = try XCTUnwrap(gym.pairing)
        XCTAssertEqual(pairing.id, "kQ3v")
        XCTAssertEqual(pairing.expiresAt, HomeGymDecoding.parseDate("2026-12-30T00:12:00Z"))
        XCTAssertEqual(pairing.minutesLeft(at: pairing.expiresAt.addingTimeInterval(-601)), 11)
        XCTAssertEqual(pairing.minutesLeft(at: pairing.expiresAt.addingTimeInterval(-600)), 10)
        XCTAssertEqual(pairing.minutesLeft(at: pairing.expiresAt.addingTimeInterval(9)), 0)
        XCTAssertEqual(gym.kind("tonal")?.canAdd, false)
        XCTAssertEqual(gym.kind("tonal")?.takesCode, false)
        let rower = try XCTUnwrap(gym.kind("rower"))
        XCTAssertTrue(rower.takesCode)
        XCTAssertEqual(rower.art.count, 3)
        XCTAssertEqual(rower.art[0], .init(d: "M10 138H190"))
        XCTAssertEqual([rower.art[0].width, rower.art[1].width, rower.art[2].width], [3, 1.1, 0])
        XCTAssertEqual([rower.art[0].quiet, rower.art[1].quiet], [false, true])
        XCTAssertEqual(MyGym.spaced("12345678"), "1234 5678")
        XCTAssertEqual(MyGym.spaced("1234"), "1234")
    }

    func testEveryChangeOfTheGymIsOneShortRequest() async throws {
        let cases: [(MyGym.Action, [String: String])] = [
            (.add(kind: "rower"), ["action": "add", "kind": "rower"]),
            (.add(kind: "rower", name: "Rower", room: "Garage"), ["action": "add", "kind": "rower", "name": "Rower", "room": "Garage"]),
            (.edit(machine: "m2", name: "Big Rower", room: ""), ["action": "edit", "machine": "m2", "name": "Big Rower", "room": ""]),
            (.newCode(machine: "m2"), ["action": "code", "machine": "m2"]),
            (.cancelCode(), ["action": "cancel"]),
            (.cancelCode(pairing: "kQ3v"), ["action": "cancel", "pairingId": "kQ3v"]),
            (.remove(machine: "m2"), ["action": "remove", "machine": "m2"]),
        ]
        stub.reply(String(Self.gym.dropLast()) + #","code":"12345678","addedMachine":"m2"}"#, status: 201)
        for (action, body) in cases {
            let gym = try await client.change(action)
            XCTAssertEqual(gym.code, "12345678")
            XCTAssertEqual(gym.addedMachine, "m2")
            XCTAssertEqual(stub.last?.httpMethod, "POST")
            XCTAssertEqual(stub.last?.url?.path, "/v1/gym")
            XCTAssertEqual(stub.last?.value(forHTTPHeaderField: "Content-Type"), "application/json")
            XCTAssertEqual(try JSONSerialization.jsonObject(with: XCTUnwrap(stub.lastBody)) as? [String: String], body)
        }
        stub.reply(#"{"error":"Only the household can change its gym."}"#, status: 403)
        do {
            _ = try await client.change(.cancelCode())
            XCTFail("refused")
        } catch let error as HomeGymError {
            XCTAssertEqual(error, .server(status: 403, message: "Only the household can change its gym."))
        }
    }

    // MARK: Large pictures

    func testAPictureComesInTheShapeItIsShownIn() async throws {
        stub.reply("png")
        _ = try await client.assetData("img1", width: 1086, height: 588)
        XCTAssertEqual(stub.last?.url?.absoluteString, "https://gym.example.ts.net/v1/assets/img1?w=1086&h=588")
        XCTAssertEqual(stub.last?.value(forHTTPHeaderField: "Accept"), "image/png")
        XCTAssertEqual(client.assetURL("img1", width: 5000, height: 1)?.query, "w=1600&h=16")
        XCTAssertEqual(client.assetURL("img1", size: 4)?.query, "w=16&h=16", "squares stay as they were")
        XCTAssertNil(client.assetURL("../me", width: 100, height: 100))
    }
}
