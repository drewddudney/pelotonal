import Foundation

/// HOMEGYM's Bluetooth link between the Apple Watch and the Tonal, with no iPhone in between (docs/HEART-RATE-TO-TONAL.md).
///
/// An Apple Watch can't advertise as a heart-rate sensor (watchOS has no peripheral role), so the gym's Tonal app is the
/// peripheral: it advertises the link service, and the watch connects as a central, the way the watch already connects
/// to the bike (docs/WATCH-LINK.md). Same UUID tail as the bike's link ("ridetogether"), its own service.
///
/// | Characteristic | Direction | Payload |
/// |---|---|---|
/// | `C0DE1002` | watch → Tonal, write with response | heart `[1, wearer, bpm]`: the bike's format (wearer = the person's place, 0 or 1) |
/// | `C0DE1003` | Tonal → watch, read + notify (optional) | state `[2, state, people]`: 0 idle, 1 workout open, 2 workout saved; people = who's in it, bit 0 the first place, bit 1 the second (both in a partner workout) |
/// | `C0DE1004` | Tonal → watch, read + notify | live `[3, workout, music, people, weight×2 (u16), min×2, max×2, words seq, music seq, mode, turn, watches, rest flags, rest left×10 (u16), rest seq]` (TonalLive; older Tonal apps send 13 or 15 bytes, 19 with the rest countdown) |
/// | `C0DE1005` | watch → Tonal, write with response | command `[4, command, wearer, value lo, value hi]` (TonalCommand); refusals are ATT errors 0x80–0x83; 11 = active calories so far, which the Tonal's workout summary uses in place of its own estimate; 12 = the wearer is done (older Tonal apps answer 0x83): their workout ends there with every set saved, and a partner goes on |
/// | `C0DE1006` | Tonal → watch, read | words `[6, words seq, music seq] + "movement\ntitle\nartist"` (UTF-8) |
/// | `C0DE1007` | Tonal → watch, notify | cue `[5, kind, left, people, seq]`: kind 0 reps left, 1 seconds left; left 2, 1, 0 (when the Tonal beeps) |
/// | `C0DE1008` | watch → Tonal, write with response (partner watches) | hello `[7, wearer, kind, name]`: whose watch this link is (kind 0 a watch), so the Tonal's Bluetooth panel can show it; sent on connecting and when the wearer changes |
///
/// The Tonal shows and records a wearer's heart rate only while they're in the workout, as it would a paired strap's.
/// The controls take the stock paths the original Tonal watch app took (docs/WATCH-CONTROLS.md), so the Tonal's own limits
/// apply: weight changes only between sets, inside the weight range. Weights are in the Tonal screen's units: a bar
/// move's weight is the total of both arms, as the Tonal shows it (workout flag 64); early Tonal apps sent the weight on
/// each arm.
///
/// Two watches at once: each is its own link and says whose it is (hello). In a partner workout the live packet also says
/// whose set it is and whose watches are linked (bytes 13 and 14; early Tonal apps send 13 bytes). The weight belongs to
/// the person whose set it is: another wearer's weight command gets 0x84.
///
/// A timed rest between sets (bytes 15–18): flags (1 counting down, 2 frozen: the Tonal is paused), the time left in
/// tenths of a second (u16 LE, as of the moment the Tonal sent or answered it) and the rest's sequence number. Early
/// Tonal apps send 15 bytes or fewer: no rest. Early watch apps read 13–15 bytes and ignore the rest.
public enum TonalLinkProtocol {
    public static let service = "C0DE1001-7269-6465-746F-676574686572"
    /// Not a service: the second name the Tonal advertises under. It bears three links, and older iPhone apps, which look
    /// for `service`, would take the watches' places. Only watches link under this one; a watch says that it looks for it
    /// (`TonalCommand.seeks`).
    public static let watchesOnly = "C0DE1009-7269-6465-746F-676574686572"
    /// Whose Watches the Tonal calls (newer Tonal apps): in its advertisement, as a maker's data under 0xFFFF, "HG"
    /// and one bit per slot. The Watch of somebody who doesn't lift stays away, so that it takes nobody's place. Nil: an
    /// older Tonal, or one that doesn't say; then everybody may come.
    public static func calls(_ maker: Data?, slot: UInt8) -> Bool? {
        guard let maker, slot < 8 else { return nil }
        let bytes = [UInt8](maker)
        guard bytes.count >= 5, bytes[0] == 0xFF, bytes[1] == 0xFF, bytes[2] == 0x48, bytes[3] == 0x47 else { return nil }
        return bytes[4] >> slot & 1 == 1
    }
    /// The Tonal calls this slot's Watch for a workout that is open (Pelotonal on the Tonal 0.17.23+, which says so in a byte
    /// after the slots). After the end it calls a Watch that doesn't know of it for a few minutes more: false. An older
    /// Tonal doesn't tell the two apart: false as well, the phone must not start a recording on a guess.
    public static func callsToLift(_ maker: Data?, slot: UInt8) -> Bool {
        guard calls(maker, slot: slot) == true, let maker else { return false }
        let bytes = [UInt8](maker)
        return bytes.count >= 6 && bytes[5] & 1 == 1
    }
    public static let heartIn = "C0DE1002-7269-6465-746F-676574686572"
    public static let stateOut = "C0DE1003-7269-6465-746F-676574686572"
    public static let liveOut = "C0DE1004-7269-6465-746F-676574686572"
    public static let commandIn = "C0DE1005-7269-6465-746F-676574686572"
    public static let wordsOut = "C0DE1006-7269-6465-746F-676574686572"
    public static let cueOut = "C0DE1007-7269-6465-746F-676574686572"
    public static let helloIn = "C0DE1008-7269-6465-746F-676574686572"
    /// The longest watch name the hello carries, in UTF-8 bytes.
    public static let helloNameBytes = 40

    /// The wearer's heart rate for the Tonal; nil for an implausible reading.
    public static func heart(bpm: Double, wearer: Rider) -> Data? {
        guard let slot = wearer.tonalSlot, bpm.isFinite, (30...230).contains(bpm) else { return nil }
        return Data([1, slot, UInt8(bpm.rounded())])
    }

    /// Whose watch this link is, for the Tonal (`C0DE1008`): `[7, wearer, 0 (a watch), name]`, the name cut to whole
    /// characters within `helloNameBytes`.
    public static func hello(wearer: Rider, name: String) -> Data {
        guard let slot = wearer.tonalSlot else { return Data() }
        var bytes: [UInt8] = [7, slot, 0]
        var text = ""
        for character in name.trimmingCharacters(in: .whitespacesAndNewlines) {
            guard (text + String(character)).utf8.count <= helloNameBytes else { break }
            text.append(character)
        }
        bytes.append(contentsOf: Array(text.utf8))
        return Data(bytes)
    }

    /// The Tonal's workout state, or nil for a packet this version doesn't know.
    public static func state(_ data: Data, roster: EquipmentRoster) -> TonalLinkState? {
        let bytes = [UInt8](data)
        guard bytes.count >= 3, bytes[0] == 2, let phase = TonalLinkState.Phase(rawValue: bytes[1]) else { return nil }
        // From the Tonal's 0.17.17 on: since when each of the two has been in the open workout, seconds since 1970, 0 = not.
        var began: [Rider: Date] = [:]
        for slot in 0..<2 where bytes.count >= 11 {
            let at = (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[3 + slot * 4 + $1]) << (8 * $1) }
            if at > 0 { for person in roster.tonal(1 << slot) { began[person] = Date(timeIntervalSince1970: Double(at)) } }
        }
        return TonalLinkState(phase: phase, people: roster.tonal(bytes[2]), began: began)
    }

    /// The Tonal's live state (`C0DE1004`), or nil for a packet this version doesn't know.
    public static func live(_ data: Data, roster: EquipmentRoster) -> TonalLive? {
        let b = [UInt8](data)
        guard b.count >= 13, b[0] == 3 else { return nil }
        func u16(_ i: Int) -> Double { Double(Int(b[i]) | Int(b[i + 1]) << 8) / 2 }
        return TonalLive(open: b[1] & 1 != 0, paused: b[1] & 2 != 0, setInProgress: b[1] & 4 != 0, weightOn: b[1] & 8 != 0,
                         weightChangeAllowed: b[1] & 16 != 0, weightKnown: b[1] & 32 != 0, weightIsTotal: b[1] & 64 != 0,
                         musicLoaded: b[2] & 1 != 0, musicPlaying: b[2] & 2 != 0, musicFromPhone: b[2] & 4 != 0,
                         people: roster.tonal(b[3]), weight: u16(4), minWeight: u16(6), maxWeight: u16(8),
                         wordsVersion: b[10], musicVersion: b[11], mode: TonalLive.Mode(rawValue: b[12]) ?? .other,
                         turn: b.count > 13 && b[13] != 0 ? roster.tonal(b[13]) : nil,
                         watches: b.count > 14 ? roster.tonal(b[14]) : [],
                         rest: b.count >= 19 ? rest(flags: b[15], tenths: Int(b[16]) | Int(b[17]) << 8, sequence: b[18]) : nil)
    }

    /// The rest in a live packet (bytes 15–18): nil unless the Tonal says one is counting down.
    static func rest(flags: UInt8, tenths: Int, sequence: UInt8) -> TonalRest? {
        guard flags & 1 != 0 else { return nil }
        return TonalRest(remaining: Double(tenths) / 10, frozen: flags & 2 != 0, sequence: sequence)
    }

    /// The movement and the track (`C0DE1006`).
    public static func words(_ data: Data) -> TonalWords? {
        let b = [UInt8](data)
        guard b.count >= 3, b[0] == 6 else { return nil }
        let text = String(decoding: b[3...], as: UTF8.self)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        func line(_ i: Int) -> String { i < lines.count ? lines[i].trimmingCharacters(in: .whitespaces) : "" }
        return TonalWords(wordsVersion: b[1], musicVersion: b[2], movement: line(0), title: line(1), artist: line(2))
    }

    /// A countdown cue (`C0DE1007`).
    public static func cue(_ data: Data, roster: EquipmentRoster) -> TonalCue? {
        let b = [UInt8](data)
        guard b.count >= 5, b[0] == 5, let kind = TonalCue.Kind(rawValue: b[1]), b[2] <= 2 else { return nil }
        let people = roster.tonal(b[3])
        guard b[3] == 0 || !people.isEmpty else { return nil }
        return TonalCue(kind: kind, left: Int(b[2]), people: people, sequence: b[4])
    }

    /// A command for the Tonal (`C0DE1005`) from `wearer`'s watch.
    /// ON has no legacy fallback. Only TonalOnGate can provide a packet for that tap.
    public static func command(_ command: TonalCommand, wearer: Rider) -> Data? {
        guard let who = wearer.tonalSlot else { return nil }
        switch command {
        case .setWeight(let pounds):
            guard pounds.isFinite else { return nil }
            let halves = UInt16(max(0, min(800, (pounds * 2).rounded())))
            return Data([4, 1, who, UInt8(halves & 0xff), UInt8(halves >> 8)])
        case .weight(let on): return on ? nil : Data([4, 2, who, 0])
        case .pause: return Data([4, 3, who])
        case .resume: return Data([4, 4, who])
        case .previous: return Data([4, 5, who])
        case .next: return Data([4, 6, who])
        case .musicPlay: return Data([4, 7, who])
        case .musicPause: return Data([4, 8, who])
        case .musicPrevious: return Data([4, 9, who])
        case .musicNext: return Data([4, 10, who])
        case .energy(let kcal):
            guard kcal.isFinite else { return nil }
            let value = UInt16(max(0, min(5000, kcal.rounded())))
            return Data([4, 11, who, UInt8(value & 0xff), UInt8(value >> 8)])
        case .end: return Data([4, 12, who])
        case .seeks: return Data([4, 13, who])
        }
    }

    /// Why the Tonal refused a command, from the ATT error code it answered with.
    public static func refusal(code: Int) -> TonalRefusal {
        switch code {
        case 0x80: return .notInWorkout
        case 0x81: return .notNow
        case 0x83: return .unknown
        case 0x84: return .partnersSet
        default: return .failed
        }
    }

    /// A watch reading this old is no longer the wearer's heart rate; it isn't sent.
    public static let freshFor: TimeInterval = 10

    /// Whether a reading taken at `at` still counts at `now`.
    public static func isFresh(_ at: Date?, now: Date = Date()) -> Bool {
        guard let at else { return false }
        let age = now.timeIntervalSince(at)
        return age >= -2 && age < freshFor
    }
}

/// One per connection. Live flag 128 offers v1. After the ordinary hello the watch opts in
/// with 08 01 wearer. Sequenced pictures replace earlier offers, including across byte wrap.
/// Trainer time since issue is authoritative. Local continuous time only rejects early.
public struct TonalOnGate {
    private var rider: Rider?
    private var serial: UInt8?
    private var held: Data?
    private var heard: ContinuousClock.Instant?

    public init() {}

    public mutating func optIn(_ data: Data, wearer: Rider) -> Data? {
        let b = [UInt8](data)
        guard let slot = wearer.tonalSlot, rider != wearer, b.count >= 19, b[0] == 3, b[1] & 128 != 0 else { return nil }
        rider = wearer
        return Data([8, 1, slot])
    }

    public mutating func receive(_ data: Data, roster: EquipmentRoster, now: ContinuousClock.Instant = .now) -> TonalLive? {
        let b = [UInt8](data)
        let offer = b.first == 9
        let sequenced = b.count == 20 && (offer || b[0] == 3 && b[1] & 128 != 0)
        if sequenced {
            guard rider != nil else { return nil }
            let next = b[offer ? 11 : 19]
            if let serial, !(1...127).contains(next &- serial) { return nil }
            serial = next
        } else if offer || serial != nil { return nil }

        held = nil
        guard offer else { return TonalLinkProtocol.live(data, roster: roster) }
        // A ready turn has no rest. Unpack music, people, turn, mode and linked watches.
        let low: UInt8 = b[1] & 32 == 0 ? 0 : b[1] & 64 == 0 ? 10 : 20
        let plain: [UInt8] = [3, b[1], b[2] & 7, b[2] >> 3 & 3, b[4], b[5], low, 0,
                              b[6], b[7], b[8], b[9], b[3] & 3, b[2] >> 5 & 3, b[3] >> 2 & 3]
        guard var live = TonalLinkProtocol.live(Data(plain), roster: roster), let rider else { return nil }
        let who = b[2] >> 7
        if who == rider.tonalSlot, live.lifting(for: rider), live.yourSet(rider),
           !live.weightOn, !live.paused {
            held = Data([10, 1, who] + b[10...]) // generation, serial, 64-bit nonce
            heard = now
            live.onPacket = held
        }
        return live
    }

    public mutating func packet(_ command: TonalCommand, wearer: Rider, shown: TonalLive? = nil,
                                now: ContinuousClock.Instant = .now) -> Data? {
        if command == .weight(on: true) {
            defer { held = nil }
            guard rider == wearer, rider?.tonalSlot == wearer.tonalSlot, let held, held == shown?.onPacket, let heard,
                  now >= heard, now - heard < .seconds(2) else { return nil }
            return held
        }
        switch command {
        case .weight, .pause, .resume, .next, .previous, .setWeight, .end: held = nil
        default: break
        }
        return TonalLinkProtocol.command(command, wearer: wearer)
    }
}

/// What the Tonal says it's doing (`C0DE1003`).
public struct TonalLinkState: Equatable, Sendable {
    public enum Phase: UInt8, Sendable { case idle = 0, lifting = 1, saved = 2 }
    public let phase: Phase
    /// Who's in the workout (both in a partner workout; empty for another profile or none).
    public let people: Set<Rider>
    /// Since when each of them has been in it; empty from a Tonal that doesn't say.
    public let began: [Rider: Date]
    public init(phase: Phase, people: Set<Rider>, began: [Rider: Date] = [:]) { self.phase = phase; self.people = people; self.began = began }
    /// A workout is open on the Tonal with `wearer` in it.
    public func lifting(for wearer: Rider) -> Bool { phase == .lifting && people.contains(wearer) }
}

/// What the Tonal is doing right now, for the watch's controls (`C0DE1004`). Weights in pounds.
public struct TonalLive: Equatable, Sendable {
    public enum Mode: UInt8, Sendable { case none = 0, weight = 1, adjustable = 2, other = 3 }
    public var open: Bool
    public var paused: Bool
    public var setInProgress: Bool
    /// The motors hold the weight (the Tonal's "weight on").
    public var weightOn: Bool
    /// The Tonal takes a new weight now: its weight mode, between reps (racked or handles down), as the original watch.
    public var weightChangeAllowed: Bool
    /// A weight profile is loaded (the weight and range below mean something).
    public var weightKnown: Bool
    /// The weight is a bar's total, both arms together, as the Tonal's screen shows it ("LBS TOTAL").
    public var weightIsTotal: Bool
    public var musicLoaded: Bool
    public var musicPlaying: Bool
    /// The Tonal's music is what a phone casts or AirPlays to it.
    public var musicFromPhone: Bool
    public var people: Set<Rider>
    public var weight: Double
    public var minWeight: Double
    public var maxWeight: Double
    public var wordsVersion: UInt8
    public var musicVersion: UInt8
    public var mode: Mode
    /// nil means the machine specified no turn. An assigned turn may have
    /// no visible name if this account cannot read the partner's profile.
    private let assignedTurn: Set<Rider>?
    public var turn: Set<Rider> { assignedTurn ?? [] }
    /// Whose watches are linked to the Tonal right now (empty: the Tonal doesn't say).
    public var watches: Set<Rider>
    /// A timed rest between sets counting down on the Tonal (nil: none, or a Tonal that doesn't say).
    public var rest: TonalRest?
    // Part of the rendered button's value. A queued action cannot borrow a later notification.
    var onPacket: Data?

    public init(open: Bool = false, paused: Bool = false, setInProgress: Bool = false, weightOn: Bool = false,
                weightChangeAllowed: Bool = false, weightKnown: Bool = false, weightIsTotal: Bool = false,
                musicLoaded: Bool = false,
                musicPlaying: Bool = false, musicFromPhone: Bool = false, people: Set<Rider> = [], weight: Double = 0,
                minWeight: Double = 0, maxWeight: Double = 0, wordsVersion: UInt8 = 0, musicVersion: UInt8 = 0,
                mode: Mode = .none, turn: Set<Rider>? = nil, watches: Set<Rider> = [], rest: TonalRest? = nil) {
        self.open = open; self.paused = paused; self.setInProgress = setInProgress; self.weightOn = weightOn
        self.weightChangeAllowed = weightChangeAllowed; self.weightKnown = weightKnown; self.weightIsTotal = weightIsTotal
        self.musicLoaded = musicLoaded
        self.musicPlaying = musicPlaying; self.musicFromPhone = musicFromPhone; self.people = people; self.weight = weight
        self.minWeight = minWeight; self.maxWeight = maxWeight; self.wordsVersion = wordsVersion
        self.musicVersion = musicVersion; self.mode = mode; self.assignedTurn = turn; self.watches = watches; self.rest = rest
    }

    /// The weight is `wearer`'s to change: it's their set, or the Tonal doesn't say whose it is.
    public func yourSet(_ wearer: Rider) -> Bool { assignedTurn?.contains(wearer) ?? true }

    /// Checked again at the end of a Digital Crown adjustment.
    public func canChangeWeight(for wearer: Rider) -> Bool {
        weightChangeAllowed && lifting(for: wearer) && yourSet(wearer)
    }

    /// `wearer` is in the open workout: the controls are theirs.
    public func lifting(for wearer: Rider) -> Bool { open && people.contains(wearer) }

    /// The weight a step from `from` lands on, inside the Tonal's range (the Tonal clamps it too).
    public func stepped(_ from: Double, by step: Double) -> Double {
        let next = (from + step).rounded()
        guard maxWeight > 0 else { return max(1, next) }
        return min(maxWeight, max(minWeight, next))
    }
}

/// A timed rest between sets on the Tonal (live bytes 15–18): the time left when the Tonal sent it, whether it stands
/// still, and its sequence number (the Tonal bumps it whenever it re-times the rest: a new rest, a pause or resume).
/// The time left, not an end time, because the Tonal's clock and the watch's disagree by seconds. RestCountdown puts it
/// on the watch's clock.
public struct TonalRest: Equatable, Sendable {
    /// Seconds left (tenths) when the Tonal sent the packet.
    public var remaining: TimeInterval
    /// The countdown stands still: the Tonal is paused.
    public var frozen: Bool
    public var sequence: UInt8
    public init(remaining: TimeInterval, frozen: Bool = false, sequence: UInt8 = 0) {
        self.remaining = remaining; self.frozen = frozen; self.sequence = sequence
    }
}

/// The movement on the Tonal and its music (`C0DE1006`).
public struct TonalWords: Equatable, Sendable {
    public var wordsVersion: UInt8
    public var musicVersion: UInt8
    public var movement: String
    public var title: String
    public var artist: String
    public init(wordsVersion: UInt8, musicVersion: UInt8, movement: String, title: String, artist: String) {
        self.wordsVersion = wordsVersion; self.musicVersion = musicVersion
        self.movement = movement; self.title = title; self.artist = artist
    }
}

/// The Tonal's countdown at the end of a set: 2, 1, 0 reps or seconds left, the moments it beeps (`C0DE1007`).
public struct TonalCue: Equatable, Sendable {
    public enum Kind: UInt8, Sendable { case reps = 0, seconds = 1 }
    public var kind: Kind
    public var left: Int
    /// Whose set it is (empty: anyone in the workout).
    public var people: Set<Rider>
    public var sequence: UInt8
    public init(kind: Kind, left: Int, people: Set<Rider>, sequence: UInt8) {
        self.kind = kind; self.left = left; self.people = people; self.sequence = sequence
    }
    /// The cue is for `wearer`'s watch.
    public func `for`(_ wearer: Rider) -> Bool { people.isEmpty || people.contains(wearer) }
}

/// What the watch asks the Tonal (`C0DE1005`).
public enum TonalCommand: Equatable, Sendable {
    case setWeight(Double)
    case weight(on: Bool)
    case pause, resume, previous, next
    case musicPlay, musicPause, musicPrevious, musicNext
    /// The wearer's active calories so far (HealthKit active energy), for the Tonal's workout summary.
    case energy(Double)
    /// The wearer is done: the Tonal ends their workout and saves their sets (0.15.6+).
    case end
    /// This watch also finds the Tonal under `watchesOnly` (said after the hello; an older Tonal answers "unknown").
    case seeks

    /// A workout command, which needs the wearer in the open workout (music doesn't).
    public var isWorkout: Bool {
        switch self {
        case .musicPlay, .musicPause, .musicPrevious, .musicNext: return false
        default: return true
        }
    }
}

/// Why the Tonal said no.
public enum TonalRefusal: Error, Equatable, Sendable {
    /// No workout is open on the Tonal with the wearer in it.
    case notInWorkout
    /// Not right now: the weight changes only between sets, in the weight mode.
    case notNow
    /// A partner workout and it's the other person's set: their weight is theirs to change.
    case partnersSet
    case unknown, failed

    public var message: String {
        switch self {
        case .notInWorkout: return "Start the workout on the Tonal first"
        case .notNow: return "Change the weight between sets"
        case .partnersSet: return "It’s your partner’s set"
        case .unknown: return "Update the Tonal app for this"
        case .failed: return "The Tonal didn’t take that"
        }
    }
}
