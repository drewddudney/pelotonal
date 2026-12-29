import Foundation

// The bike ↔ watch link, v2 (docs/WATCH-LINK.md): Ride Together's private service publishes the bike's ride
// state (C0DE0003) and now playing (C0DE0004), and takes ride and music commands (C0DE0005). Pure, so it's tested.

/// The bike's ride, from a C0DE0003 packet.
public struct BikeRideState: Equatable, Codable, Sendable {
    public enum Phase: UInt8, Codable, Sendable {
        case none = 0
        /// Waiting for the rider to pedal.
        case armed = 1
        case recording = 2
        case paused = 3
        /// Finished and saved by the bike.
        case saved = 4
        case discarded = 5
    }
    public enum Mode: UInt8, Codable, Sendable {
        case free = 0, classRide = 1, watch = 2, game = 3
    }
    public var phase: Phase
    /// Who's riding: the bike's current rider.
    public var rider: Rider
    /// Nil for a mode this app doesn't know yet.
    public var mode: Mode?
    /// The ride's elapsed seconds on the bike.
    public var elapsed: UInt32
    /// The ride's id (a hash, new per ride); 0 when there's no ride. States 4 and 5 carry the id of the ride that ended.
    public var session: UInt32

    public init(phase: Phase, rider: Rider, mode: Mode? = .free, elapsed: UInt32 = 0, session: UInt32) {
        self.phase = phase; self.rider = rider; self.mode = mode; self.elapsed = elapsed; self.session = session
    }

    /// A ride is under way on the bike (recording or paused).
    public var inProgress: Bool { phase == .recording || phase == .paused }
}

/// What the bike's music player has loaded, from a C0DE0004 packet.
public struct BikeNowPlaying: Equatable, Codable, Sendable {
    public var playing: Bool
    public var title: String
    public var artist: String
    /// "YouTube Music"
    public var service: String
    public init(playing: Bool, title: String, artist: String, service: String) {
        self.playing = playing; self.title = title; self.artist = artist; self.service = service
    }
}

/// A request to the bike (C0DE0005). The bike applies it exactly as its own buttons would, then notifies the new state.
public enum BikeCommand: UInt8, CaseIterable, Sendable {
    case pause = 1
    case resume = 2
    /// End the ride through the bike's normal save path.
    case endAndSave = 3
    /// End the ride and throw it away (bike 0.36.15 on; older bikes ignore it).
    case endAndDiscard = 4
    case playPause = 10
    case nextTrack = 11
    case previousTrack = 12

    /// Ride commands change the ride state; music commands change now playing.
    public var isRide: Bool { rawValue < 10 }

    /// Whether a ride state settles this ride command: the bike carried it out, or the ride moved on (ended) anyway.
    public func settled(by phase: BikeRideState.Phase) -> Bool {
        switch self {
        case .pause: return phase != .recording
        case .resume: return phase != .paused
        case .endAndSave, .endAndDiscard: return phase != .recording && phase != .paused
        case .playPause, .nextTrack, .previousTrack: return true
        }
    }
}

extension BikePackets {
    public static let serviceUUID = "C0DE0001-7269-6465-746F-676574686572"
    public static let rideStateUUID = "C0DE0003-7269-6465-746F-676574686572"

    /// C0DE0003's type byte.
    public static let rideStateType: UInt8 = 2
    /// C0DE0005's type byte.
    public static let commandType: UInt8 = 3
    /// C0DE0004's largest value in UTF-8 bytes.
    public static let nowPlayingLimit = 180

    /// C0DE0003, 12 bytes: type 2, state, rider slot (0 or 1), mode, elapsed seconds (u32 LE), session (u32 LE).
    /// Longer packets are accepted (later fields are ignored); an unknown type, state or rider is refused.
    public static func rideState(_ data: Data, roster: EquipmentRoster) throws -> BikeRideState {
        guard data.count >= 12 else { throw PacketError.truncated }
        var packet = PacketReader(data)
        guard try packet.u8() == rideStateType,
              let phase = BikeRideState.Phase(rawValue: try packet.u8()) else { throw PacketError.unexpected }
        let rider = try packet.u8()
        guard let owner = roster.bike(rider) else { throw PacketError.unexpected }
        return try BikeRideState(phase: phase, rider: owner,
                                 mode: BikeRideState.Mode(rawValue: packet.u8()),
                                 elapsed: packet.u32(), session: packet.u32())
    }

    /// The C0DE0003 packet for a state (the bike's encoding; the watch uses it for tests and its demo bike).
    public static func rideStatePacket(_ state: BikeRideState) -> Data {
        func le(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24 & 0xFF)] }
        return Data([rideStateType, state.phase.rawValue, state.rider.bikeSlot ?? 255, state.mode?.rawValue ?? 0]
                    + le(state.elapsed) + le(state.session))
    }

    /// C0DE0004: `playing|title|artist|service` in UTF-8. Nil when nothing is loaded (an empty value). A value cut
    /// mid-character loses that character; missing fields read as empty.
    public static func nowPlaying(_ data: Data) -> BikeNowPlaying? {
        guard !data.isEmpty else { return nil }
        var text = String(decoding: data.prefix(nowPlayingLimit), as: UTF8.self)
        while text.hasSuffix("\u{FFFD}") { text.removeLast() }
        var fields = text.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        while fields.count < 4 { fields.append("") }
        let playing = fields[0] == "1"
        guard fields[0] == "0" || playing else { return nil }
        return BikeNowPlaying(playing: playing, title: fields[1], artist: fields[2], service: fields[3])
    }

    /// The C0DE0004 value for what's playing (the bike's encoding, for tests and the demo bike).
    public static func nowPlayingPacket(_ playing: BikeNowPlaying?) -> Data {
        guard let playing else { return Data() }
        func field(_ s: String) -> String { s.replacingOccurrences(of: "|", with: "").replacingOccurrences(of: "\n", with: " ") }
        var bytes = Array("\(playing.playing ? 1 : 0)|\(field(playing.title))|\(field(playing.artist))|\(field(playing.service))".utf8)
        if bytes.count > nowPlayingLimit { bytes = Array(bytes.prefix(nowPlayingLimit)) }
        return Data(bytes)
    }

    /// C0DE0005: `[3, command]`.
    /// `[3, cmd, wearer]`: the bike carries out a command only from its rider's own watch (separate profiles).
    public static func command(_ command: BikeCommand, wearer: Rider) -> Data {
        guard let slot = wearer.bikeSlot else { return Data() }
        return Data([commandType, command.rawValue, slot])
    }
}

// MARK: - The watch workout follows the bike

/// What the watch's workout does when the bike's ride state arrives.
public enum BikeWorkoutAction: Equatable, Sendable {
    /// Start an indoor-cycling workout for this ride.
    case start(session: UInt32)
    /// Tie the workout already running (started by hand, from the iPhone, or for an earlier ride) to this ride.
    case adopt(session: UInt32)
    case pause
    case resume
    /// End the workout and save it to Health.
    case end
    /// End the workout without saving it.
    case discard
}

/// The rules that tie one watch workout to one bike ride: recording starts it, paused pauses it, recording again resumes
/// it, saved ends and saves it, discarded throws it away. The session id makes this idempotent: reconnecting, or hearing
/// the same state again, never starts a second workout, and a ride the watch already finished never starts another.
public enum BikeWorkoutRules {
    /// The watch workout as it stands.
    public enum Local: Equatable, Sendable {
        case idle
        case running
        case paused
        /// Starting, saving or recovering: wait, and look again when it settles.
        case busy
    }

    /// - Parameters:
    ///   - tied: the bike ride the running workout follows; nil for one started by hand or from the iPhone.
    ///   - finished: rides the watch has already ended a workout for.
    ///   - attempted: rides the watch already tried to start a workout for (a refused Health prompt isn't retried).
    ///   - wearer: whose watch this is. Someone else's ride on the bike neither starts its workout nor takes one over.
    public static func actions(for state: BikeRideState, local: Local, tied: UInt32?,
                               finished: Set<UInt32>, attempted: Set<UInt32> = [], wearer: Rider? = nil) -> [BikeWorkoutAction] {
        let session = state.session
        let someoneElse = wearer != nil && wearer != state.rider
        switch local {
        case .busy:
            return []
        case .idle:
            guard !someoneElse, state.phase == .recording, session != 0, !finished.contains(session), !attempted.contains(session) else { return [] }
            return [.start(session: session)]
        case .running, .paused:
            let mine = tied == session && session != 0
            switch state.phase {
            case .recording, .paused:
                guard session != 0 else { return [] }
                var out: [BikeWorkoutAction] = []
                if !mine {
                    // Someone else's ride: a workout still tied to an earlier ride is over, and any other is left alone.
                    if someoneElse { return tied != nil ? [.end] : [] }
                    // A ride the watch already finished stays finished; anything else adopts the running workout.
                    guard !finished.contains(session) else { return [] }
                    out.append(.adopt(session: session))
                }
                if state.phase == .recording && local == .paused { out.append(.resume) }
                if state.phase == .paused && local == .running { out.append(.pause) }
                return out
            case .saved:
                return mine ? [.end] : []
            case .discarded:
                return mine ? [.discard] : []
            case .none, .armed:
                // The ride this workout followed is over and the bike has moved on (it ended while the watch was away).
                return tied != nil && tied != session ? [.end] : []
            }
        }
    }
}

// MARK: - Heart-rate zones

extension Effort {
    /// Peloton-style zones as shares of max heart rate, the bike's rules: under 65%, 65–75%, 75–85%, 85–95%, 95% and up.
    public static let zoneFloors: [Double] = [0, 0.65, 0.75, 0.85, 0.95]
    public static let zoneNames = ["Warm up", "Endurance", "Tempo", "Threshold", "Max effort"]

    public static func validHeart(_ bpm: Double) -> Bool { bpm.isFinite && bpm >= 30 && bpm <= 230 }
    public static func validMax(_ maxHeart: Int) -> Bool { (120...230).contains(maxHeart) }

    /// First bpm of zone 1–5 for a max heart rate.
    public static func zoneFloor(_ zone: Int, maxHeart: Int) -> Int {
        zone <= 1 ? 0 : Int((zoneFloors[min(5, zone) - 1] * Double(maxHeart) - 1e-9).rounded(.up))
    }

    /// Zone 1–5, or 0 when the reading or the max heart rate is unusable.
    public static func zone(bpm: Double, maxHeart: Int) -> Int {
        guard validHeart(bpm), validMax(maxHeart) else { return 0 }
        for zone in stride(from: 5, to: 1, by: -1) where bpm >= Double(zoneFloor(zone, maxHeart: maxHeart)) { return zone }
        return 1
    }

    /// 220 minus age, when that's a usable max heart rate.
    public static func maxHeart(age: Int) -> Int? {
        let max = 220 - age
        return validMax(max) ? max : nil
    }
}
