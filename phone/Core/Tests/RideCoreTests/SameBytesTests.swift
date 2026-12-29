import XCTest
@testable import RideCore

/// Both ends of the Watch's link to the trainer against the same bytes: what the trainer app sends is read as it was meant,
/// and what the Watch sends is what the trainer app expects. The data is the trainer app's own (`watch.json` of its tests),
/// beside `phone/` or where `TRAINER_APP` says. Without either there is nothing to compare with.
final class SameBytesTests: HomeTestCase {
    private var shared: Shared!
    private let places = Rider.allCases
    override func setUpWithError() throws { shared = try Shared.read() }

    func testTheServiceAndItsCharacteristics() {
        XCTAssertEqual(shared.service.uppercased(), TonalLinkProtocol.service)
        let read = 2, write = 8, notify = 16
        let needed = [TonalLinkProtocol.heartIn: write, TonalLinkProtocol.stateOut: read | notify, TonalLinkProtocol.liveOut: read | notify,
                      TonalLinkProtocol.commandIn: write, TonalLinkProtocol.wordsOut: read, TonalLinkProtocol.cueOut: notify,
                      TonalLinkProtocol.helloIn: write]
        XCTAssertEqual(Set(shared.characteristics.map { $0.id.uppercased() }), Set(needed.keys))
        for c in shared.characteristics {
            XCTAssertEqual(c.properties & needed[c.id.uppercased()]!, needed[c.id.uppercased()]!, c.id)
        }
    }

    func testEveryPictureIsReadAsItWasMeant() throws {
        var pictures = 0, rests = 0
        for (number, step) in shared.steps.enumerated() {
            guard let v = step.shown else { continue }
            let at = "step \(number)"
            let state = try XCTUnwrap(TonalLinkProtocol.state(Shared.bytes(step.state!), roster: .seeded), at)
            XCTAssertEqual(state, TonalLinkState(phase: v.open ? .lifting : .idle, people: people(v.people)), at)

            let live = try XCTUnwrap(self.live(step.live!), at)
            XCTAssertEqual(live.open, v.open, at)
            XCTAssertEqual(live.paused, v.open && v.paused, at)
            XCTAssertEqual(live.setInProgress, v.lifting, at)
            XCTAssertEqual(live.weightOn, v.on, at)
            XCTAssertEqual(live.weightChangeAllowed, v.mayChange, at)
            XCTAssertEqual(live.weightKnown, v.known, at)
            XCTAssertEqual(live.weightIsTotal, v.known && v.bar, at)
            XCTAssertEqual(live.musicLoaded, v.loaded || v.playing, at)
            XCTAssertEqual(live.musicPlaying, v.playing, at)
            XCTAssertEqual(live.musicFromPhone, v.phone, at)
            XCTAssertEqual(live.people, people(v.people), at)
            XCTAssertEqual(live.watches, people(v.watches), at)
            XCTAssertEqual(live.mode, v.mode == 1 ? .weight : .none, at)
            XCTAssertEqual(live.turn, v.open ? people(v.turn) : [], at)
            for person in places {
                XCTAssertEqual(live.yourSet(person), !v.open || v.turn == 0 || people(v.turn).contains(person), at)
            }
            XCTAssertEqual(live.weight, half(v.known ? v.weight : 0), at)
            XCTAssertEqual(live.minWeight, half(v.known ? v.low : 0), at)
            XCTAssertEqual(live.maxWeight, half(v.known ? v.high : 0), at)

            XCTAssertEqual(live.rest != nil, v.open && v.rest != 0, at)
            if let rest = live.rest {
                XCTAssertEqual(rest.frozen, v.frozen, at)
                let later = try XCTUnwrap(self.live(step.live2!)?.rest, at)
                let passed = v.frozen ? 0 : min(rest.remaining, (step.t2! - step.t!) / 1000)
                XCTAssertEqual(later.remaining, rest.remaining - passed, accuracy: 0.11, at)
                rests += 1
            }

            let words = try XCTUnwrap(TonalLinkProtocol.words(Shared.bytes(step.text!)), at)
            XCTAssertEqual(words.wordsVersion, live.wordsVersion, at)
            XCTAssertEqual(words.musicVersion, live.musicVersion, at)
            check(words.movement, is: v.open ? v.move : "", at)
            check(words.title, is: v.title, at)
            check(words.artist, is: v.artist, at)
            pictures += 1
        }
        XCTAssertGreaterThanOrEqual(pictures, 200)
        XCTAssertGreaterThanOrEqual(rests, 20)
    }

    /// The time left in a new rest is the trainer's, to a tenth.
    func testARestBeginsWithTheTimeTheTrainerHas() throws {
        var checked = 0, before: Shared.Picture?
        for step in shared.steps {
            guard let v = step.shown else { continue }
            defer { before = v }
            guard v.open, v.rest != 0, before?.open != true || before?.rest != v.rest else { continue }
            XCTAssertEqual(try XCTUnwrap(live(step.live!)?.rest).remaining, v.restLeft / 1000, accuracy: 0.051)
            checked += 1
        }
        XCTAssertGreaterThanOrEqual(checked, 5)
    }

    func testEveryCue() throws {
        var cues = 0
        for step in shared.steps {
            guard let cue = step.cue else { continue }
            let told = try XCTUnwrap(step.told.first)
            XCTAssertEqual(told.digit, 7)
            let heard = try XCTUnwrap(TonalLinkProtocol.cue(Shared.bytes(told.bytes), roster: .seeded))
            XCTAssertEqual(heard.kind, cue[0] == 1 ? .seconds : .reps)
            XCTAssertEqual(heard.left, cue[1])
            XCTAssertEqual(heard.people, people(cue[2]))
            cues += 1
            XCTAssertEqual(Int(heard.sequence), cues & 255)
        }
        XCTAssertGreaterThanOrEqual(cues, 30)
    }

    func testEverythingTheWatchSends() throws {
        var commands = Set<Int>()
        for sent in shared.sends {
            let bytes = try Shared.bytes(sent.bytes)
            if let c = sent.command {
                let command = try XCTUnwrap(self.command(c[0], c[2])), wearer = places[c[1]]
                XCTAssertEqual(TonalLinkProtocol.command(command, wearer: wearer), bytes, "\(command)")
                var gate = TonalOnGate()
                XCTAssertEqual(gate.packet(command, wearer: wearer), bytes, "\(command)")
                commands.insert(c[0])
            } else if let h = sent.heart {
                XCTAssertEqual(TonalLinkProtocol.heart(bpm: Double(h[1]), wearer: places[h[0]]), bytes)
            } else if let h = sent.hello {
                XCTAssertEqual(TonalLinkProtocol.hello(wearer: places[h.wearer], name: h.name), bytes, h.name)
            } else { XCTFail("unknown entry") }
        }
        XCTAssertTrue(commands.isSuperset(of: 1...12), "\(commands)")
    }

    /// Weight ON goes out only as the answer to the trainer's own offer, and nothing else the Watch writes can be taken for it.
    func testWeightOnIsTheAnswerToTheTrainersOffer() throws {
        let on = TonalCommand.weight(on: true), sam = places[1]
        func packet(_ name: String) throws -> Data { try Shared.bytes(XCTUnwrap(shared.on[name], name)) }
        var gate = TonalOnGate()
        XCTAssertNil(gate.packet(on, wearer: sam))
        XCTAssertEqual(gate.optIn(try packet("live"), wearer: sam), try packet("optIn"))
        let shown = try XCTUnwrap(gate.receive(packet("challenge"), roster: .seeded))
        XCTAssertEqual(gate.packet(on, wearer: sam, shown: shown), try packet("on"))
        XCTAssertNil(gate.packet(on, wearer: sam, shown: shown))
        XCTAssertEqual(gate.packet(.weight(on: false), wearer: sam), try packet("off"))
        XCTAssertEqual(gate.packet(.pause, wearer: sam), try packet("pause"))
        for person in places {
            XCTAssertNil(TonalLinkProtocol.command(on, wearer: person))
            for what in 1...13 {
                for value in [0, 1, 2, 10, 255, 256, 257, 400, 800] {
                    guard let command = command(what, value) else { continue }
                    let bytes = [UInt8](try XCTUnwrap(TonalLinkProtocol.command(command, wearer: person)))
                    XCTAssertEqual(Array(bytes.prefix(2)), [4, UInt8(what)])
                    if what == 2 { XCTAssertEqual(bytes, [4, 2, person.tonalSlot!, 0]) }
                }
            }
        }
    }

    func testEveryRefusal() {
        let meant: [String: TonalRefusal] = ["notInWorkout": .notInWorkout, "notNow": .notNow, "failed": .failed, "unknown": .unknown,
                                             "partnersSet": .partnersSet]
        XCTAssertEqual(Set(shared.refusals.keys), Set(meant.keys))
        for (name, code) in shared.refusals { XCTAssertEqual(TonalLinkProtocol.refusal(code: code), meant[name], name) }
    }

    private func live(_ hex: String) throws -> TonalLive? { try TonalLinkProtocol.live(Shared.bytes(hex), roster: .seeded) }
    private func people(_ bits: Int) -> Set<Rider> {
        Set(places.enumerated().filter { bits >> $0.offset & 1 != 0 }.map(\.element))
    }
    private func half(_ pounds: Double) -> Double { (pounds * 2 + 0.5).rounded(.down) / 2 }
    /// The trainer sends at most 60 UTF-16 units, without line breaks.
    private func check(_ heard: String, is said: String, _ at: String) {
        let flat = said.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        if flat.utf16.count <= 60 { XCTAssertEqual(heard, flat, at) }
        else { XCTAssertTrue(heard.utf16.count >= 58 && flat.hasPrefix(heard.dropLast()), at) }
    }
    private func command(_ what: Int, _ value: Int) -> TonalCommand? {
        switch what {
        case 1: return .setWeight(Double(value) / 2)
        case 2: return value == 0 ? .weight(on: false) : nil
        case 3: return .pause
        case 4: return .resume
        case 5: return .previous
        case 6: return .next
        case 7: return .musicPlay
        case 8: return .musicPause
        case 9: return .musicPrevious
        case 10: return .musicNext
        case 11: return .energy(Double(value))
        case 12: return .end
        case 13: return .seeks
        default: return nil
        }
    }
}

/// The trainer app's `watch.json`. Its own tests hold the Java side to it.
private struct Shared: Decodable {
    struct Characteristic: Decodable { let id: String; let properties: Int }
    struct Picture: Decodable {
        let move, title, artist: String
        let people, turn, mode, rest, watches: Int
        let weight, low, high, restLeft: Double
        let open, paused, lifting, on, mayChange, known, bar, loaded, playing, phone, frozen: Bool
    }
    struct Step: Decodable {
        let t, t2: Double?
        let shown: Picture?
        let state, live, text, live2: String?
        let cue: [Int]?
        let told: [Told]
        enum CodingKeys: String, CodingKey { case t, t2, shown = "in", state, live, text, live2, cue, told }
    }
    struct Told: Decodable {
        let digit: Int, bytes: String
        init(from decoder: Decoder) throws {
            var row = try decoder.unkeyedContainer()
            digit = try row.decode(Int.self); bytes = try row.decode(String.self)
        }
    }
    struct Hello: Decodable {
        let wearer: Int, name: String
        init(from decoder: Decoder) throws {
            var row = try decoder.unkeyedContainer()
            wearer = try row.decode(Int.self); name = try row.decode(String.self)
        }
    }
    struct Sent: Decodable { let command, heart: [Int]?; let hello: Hello?; let bytes: String }

    let service: String
    let characteristics: [Characteristic]
    let steps: [Step]
    let on: [String: String]
    let sends: [Sent]
    let refusals: [String: Int]

    static func read() throws -> Shared {
        let app: URL
        if let named = ProcessInfo.processInfo.environment["TRAINER_APP"] {
            app = URL(fileURLWithPath: named)
        } else {
            var folder = URL(fileURLWithPath: #filePath)
            for _ in 0..<5 { folder.deleteLastPathComponent() }     // phone/Core/Tests/RideCoreTests/SameBytesTests.swift
            app = folder.appendingPathComponent("trainer-app")
            guard FileManager.default.fileExists(atPath: app.path) else { throw XCTSkip("no trainer app here") }
        }
        return try JSONDecoder().decode(Shared.self, from: Data(contentsOf: app.appendingPathComponent("app/src/test/resources/watch.json")))
    }

    static func bytes(_ hex: String) throws -> Data {
        var rest = hex[...]
        var bytes = Data()
        while !rest.isEmpty {
            bytes.append(try XCTUnwrap(UInt8(rest.prefix(2), radix: 16)))
            rest = rest.dropFirst(2)
        }
        return bytes
    }
}
