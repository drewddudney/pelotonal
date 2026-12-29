import Foundation
import RideCore

/// Ride Arcade's phone-controller protocol `controller/1`: text JSON frames over a
/// WebSocket the game hosts on the home network. Every message is `{"t": <type>, ...}`. Decoding is lenient (numbers
/// may arrive as ints or floats, unknown fields are ignored) so a newer game can add fields without breaking the phone.
enum ArcadeProtocol {
    static let version = 1
    static let defaultPort = 47810
    static let path = "/controller"
    /// The WebSocket subprotocol; core's server refuses a handshake that doesn't offer it.
    static let subprotocol = "controller/1"
    /// Bonjour/NSD service the game registers.
    static let serviceType = "_ridearcade._tcp"
    static let urlScheme = "ridearcade"
    /// Digits in the bike's pairing code (six since the bike started asking for approval; older bikes showed four).
    static let pairingCodeLength = 6
    /// `ws://host:port/controller`, bracketing IPv6 literals.
    static func socketURL(host: String, port: Int) -> URL? {
        var h = host.trimmingCharacters(in: .whitespaces)
        if h.contains(":") && !h.hasPrefix("[") { h = "[\(h.replacingOccurrences(of: "%", with: "%25"))]" }
        return URL(string: "ws://\(h):\(port)\(path)")
    }

    /// Wall-clock milliseconds, the protocol's "phone ms".
    static func nowMs() -> Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded()) }
}

/// Session controls accepted by RideKartHost. Only the bike manages resistance.
enum ArcadeAction: String, Sendable {
    case pause, resume, endRun = "end_run", shift, shiftDown = "shift_down", menu
}

/// Held emulator controls. Acceleration deliberately belongs to the bike pedals.
enum ArcadeHeldButton: String, CaseIterable, Sendable {
    case brake, drift, item, trick
    case lookBack = "look_back"
    case menuA = "menu_a", menuB = "menu_b"
    case up, down, left, right, start
}

/// Never treat a new scoped game as the original unscoped console.
enum ConsoleSupport {
    static func accepts(game: String?, gameID: String?, controlsOnly: Bool, scoped: Bool) -> Bool {
        controlsOnly && !scoped && game == "kart" && (gameID == nil || gameID == "RMCE01" || gameID == "AMCE")
    }
}

enum ArcadeRole: String, Sendable {
    case runner, copilot
}

enum ArcadePhase: String, Sendable {
    case lobby, run, paused, results
}

/// A `state` frame (about 5 Hz).
struct ArcadeGameState: Equatable, Sendable {
    var phase: ArcadePhase = .lobby
    /// Which game is running (`game`), sent in every state frame so the layout follows the bike; nil when absent.
    var game: String?
    /// Existing wheel design serving a console game; unavailable race statistics stay hidden.
    var controlsOnly = false
    var gameTitle: String?
    var controllerSession: String?
    var scoped = false
    var gameID: String?
    var caps: Set<String>?
    /// The bike's control mode (`control_mode`: "menu" or "race"), and whether the game's phase set it (`control_mode_auto`).
    var controlMode: String?
    var controlModeAuto = false
    /// Mario Kart Wii's own pause menu is up, opened from this phone (`pause_menu`); nil from a bike without it.
    var pauseMenu: Bool?
    /// The bike's music player (`music`).
    var music: ArcadeMusic?
    /// Where the phone's typing lands on the bike right now (`text_target`, `text_v1`): "Your Mac", a field's hint; "" for nowhere.
    var textTarget: String?
    /// Goes up when the bike asks the phone to open its keyboard (`keyboard_seq`).
    var keyboardSeq: Int?
    /// The bike's text box is a password field (`text_secret`).
    var textSecret = false
    /// Mario Kart Wii's boost window (`kart_drive.challenge`), while one is open or just ended.
    var boost: ArcadeBoost?

    var kart: ArcadeKart?

    var supported: Bool {
        ConsoleSupport.accepts(game: game, gameID: gameID, controlsOnly: controlsOnly, scoped: scoped)
    }
}

struct ArcadeKart: Equatable, Sendable {
    enum Mode: String, Sendable { case auto, manual, manualOverride = "manual_override" }
    enum Hint: String, Sendable { case up, down }
    var hint: Hint?
    var virtualGears = false
    var gear: Int?
    var res: Int?
    var mode: Mode?
    var paddlesShift: Bool { virtualGears || mode == .auto }
}

struct ArcadeWelcome: Equatable, Sendable {
    var token: String
    var role: ArcadeRole
    var rider: String
    var game: String
    /// The game's stable id for the bike (`bike_id`); tokens are keyed by it when present.
    var bikeID: String?
    var controlsOnly = false
    var gameTitle: String?
    var capabilities: Set<String> = []
    var scoped = false
    var gameID: String?
    var controllerSession: String?
    var supported: Bool {
        ConsoleSupport.accepts(game: game, gameID: gameID, controlsOnly: controlsOnly, scoped: scoped)
    }
}

/// A message from the game.
enum ArcadeMessage: Sendable {
    case welcome(ArcadeWelcome)
    case state(ArcadeGameState)
    case pong(at: Int64)
    /// The game's own latency probe; the phone echoes `at` straight back in a `pong`.
    case ping(at: Int64)
    /// The game moved this phone to another role (the newest paired phone runs; an earlier one becomes co-pilot).
    case role(ArcadeRole)
    /// `pair_required`, `bad_code`, `locked`, `unknown_token`, `unpaired`, `bad_version`, `bad_message`, `bad_action`, `busy`,
    /// `confirm_required` (an `end_run` without `"confirmed": true`); while pairing, `pair_declined` (Don't pair on the
    /// bike), `pair_timeout` (nobody answered) and `pair_busy` (the bike is asking about another phone). Any other code
    /// decodes too.
    case error(code: String, text: String)
    /// Before `welcome`: the code was right and the bike is asking whoever is there to tap Pair. `timeoutMs` is how long
    /// it waits (a minute).
    case pairing(state: String, timeoutMs: Int)
    case other(String)

    static func decode(_ text: String) -> ArcadeMessage? {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["t"] as? String else { return nil }
        let f = Fields(object)
        switch type {
        case "welcome":
            return .welcome(ArcadeWelcome(token: f.string("token") ?? "",
                                          role: f.string("role").flatMap(ArcadeRole.init(rawValue:)) ?? .copilot,
                                          rider: f.string("rider") ?? "",
                                          game: f.string("game").flatMap { $0.isEmpty ? nil : $0 } ?? "",
                                          bikeID: (f.string("bike_id") ?? f.string("bike")).flatMap { $0.isEmpty ? nil : $0 },
                                          controlsOnly: object["controls_only"] as? Bool ?? false,
                                          gameTitle: f.string("game_title"),
                                          capabilities: Set(object["caps"] as? [String] ?? []),
                                          scoped: object["control_profile"] != nil,
                                          gameID: f.string("game_id"), controllerSession: f.string("controller_session")))
        case "state":
            var s = ArcadeGameState()
            s.phase = f.string("phase").flatMap(ArcadePhase.init(rawValue:)) ?? .lobby
            s.game = f.string("game").flatMap { $0.isEmpty ? nil : $0 }
            s.controlsOnly = object["controls_only"] as? Bool ?? false
            s.gameTitle = f.string("game_title")
            s.controllerSession = f.string("controller_session")
            s.scoped = object["control_profile"] != nil
            s.gameID = f.string("game_id")
            if let caps = object["caps"] as? [String] { s.caps = Set(caps) }
            s.controlMode = f.string("control_mode").flatMap { $0 == "menu" || $0 == "race" ? $0 : nil }
            s.controlModeAuto = object["control_mode_auto"] as? Bool ?? false
            s.pauseMenu = object["pause_menu"] as? Bool
            s.music = ArcadeMusic(object["music"])
            s.textTarget = f.string("text_target")
            s.keyboardSeq = f.int("keyboard_seq")
            s.textSecret = object["text_secret"] as? Bool ?? false
            s.boost = ArcadeBoost(drive: object["kart_drive"])
            if let data = object["kart"] as? [String: Any] {
                let kart = Fields(data)
                s.kart = ArcadeKart(hint: kart.string("hint").flatMap(ArcadeKart.Hint.init(rawValue:)),
                                    virtualGears: data["virtual_gears"] as? Bool ?? false,
                                    gear: kart.int("gear").flatMap { $0 > 0 ? $0 : nil },
                                    res: kart.int("res").flatMap { $0 >= 0 ? $0 : nil },
                                    mode: kart.string("mode").flatMap(ArcadeKart.Mode.init(rawValue:)))
            }
            return .state(s)
        case "pong":
            return .pong(at: f.int64("at") ?? 0)
        case "ping":
            return .ping(at: f.int64("at") ?? 0)
        case "role":
            guard let role = f.string("role").flatMap(ArcadeRole.init(rawValue:)) else { return .other("role") }
            return .role(role)
        case "error":
            return .error(code: f.string("code") ?? "error", text: f.string("text") ?? f.string("msg") ?? "")
        case "pairing":
            return .pairing(state: f.string("state") ?? "approval", timeoutMs: f.int("timeout_ms") ?? 60_000)
        default:
            return .other(type)
        }
    }

    /// Typed reads from a JSON object, accepting ints, floats and numeric strings.
    private struct Fields {
        let object: [String: Any]
        init(_ object: [String: Any]) { self.object = object }
        func string(_ key: String) -> String? {
            if let s = object[key] as? String { return s }
            if let n = object[key] as? NSNumber, !(object[key] is Bool) { return n.stringValue }
            return nil
        }
        func double(_ key: String) -> Double? {
            if let n = object[key] as? NSNumber { return n.doubleValue.isFinite ? n.doubleValue : nil }
            if let s = object[key] as? String { return Double(s) }
            return nil
        }
        func int(_ key: String) -> Int? { double(key).flatMap { Int(exactly: $0.rounded()) } }
        func int64(_ key: String) -> Int64? {
            if let n = object[key] as? NSNumber { return n.int64Value }
            if let s = object[key] as? String { return Int64(s) }
            return nil
        }
    }
}

/// Frames the phone sends.
enum ArcadeOutgoing {
    /// Full state lets the receiver release every button after a lost packet or disconnect.
    static func controls(steer: Double, held: Set<ArcadeHeldButton>, menu: Bool, seq: Int) -> String {
        let buttons = Dictionary(uniqueKeysWithValues: ArcadeHeldButton.allCases.map { ($0.rawValue, held.contains($0)) })
        let value = !menu && steer.isFinite ? min(max(steer, -1), 1) : 0
        let object: [String: Any] = ["t": "controls", "seq": seq, "steer": value,
                                    "mode": menu ? "menu" : "race", "buttons": buttons]
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    static func hello(device: String, name: String, deviceName: String = "", owner: String, token: String?, code: String?) -> String {
        var object: [String: Any] = ["t": "hello", "v": ArcadeProtocol.version, "device": device, "name": name, "owner": owner]
        if !deviceName.isEmpty { object["device_name"] = String(deviceName.prefix(64)) }
        if let token { object["token"] = token } else if let code { object["code"] = code }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "{\"t\":\"hello\",\"v\":1}" }
        return text
    }

    static func input(_ action: ArcadeAction, seq: Int, at: Int64, confirmed: Bool = false) -> String {
        let frame = "{\"t\":\"input\",\"a\":\"\(action.rawValue)\",\"seq\":\(seq),\"at\":\(at)"
        return confirmed ? frame + ",\"confirmed\":true}" : frame + "}"
    }

    static func ping(at: Int64, rtt: Double?) -> String {
        if let rtt, rtt.isFinite { return "{\"t\":\"ping\",\"at\":\(at),\"rtt\":\(Int(rtt.rounded()))}" }
        return "{\"t\":\"ping\",\"at\":\(at)}"
    }

    /// The echo of the game's `ping`.
    static func pong(at: Int64) -> String { "{\"t\":\"pong\",\"at\":\(at)}" }

    /// The bike's music (`music_v1`): `{"t":"music","action":"next","seq":n}`.
    static func music(_ command: ArcadeMusicCommand, seq: Int) -> String {
        "{\"t\":\"music\",\"action\":\"\(command.rawValue)\",\"seq\":\(seq)}"
    }

    /// Typing on the bike (`text_v1`): `{"t":"text","op":"insert","text":"…","seq":n}`, `{"t":"text","op":"delete","count":k,…}`.
    static func text(_ edit: TextSync.Edit, seq: Int) -> String? {
        let object: [String: Any]
        switch edit {
        case .insert(let text): object = ["t": "text", "op": "insert", "text": text, "seq": seq]
        case .delete(let count): object = ["t": "text", "op": "delete", "count": count, "seq": seq]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// A key on the bike (`text_v1`): `{"t":"text","op":"key","key":"enter","seq":n}`.
    static func textKey(_ key: ArcadeTextKey, seq: Int) -> String {
        "{\"t\":\"text\",\"op\":\"key\",\"key\":\"\(key.rawValue)\",\"seq\":\(seq)}"
    }
}

// MARK: - Music and boost (Ride Together's Mario Kart Wii)

enum ArcadeMusicCommand: String, Sendable {
    case playPause = "play_pause", next, previous
}

/// The keys the phone's keyboard sheet can press on the bike (`text_v1`).
enum ArcadeTextKey: String, Sendable, CaseIterable {
    case enter, tab, escape, left, right, up, down
}

/// `state.music`: what the bike's player has loaded.
struct ArcadeMusic: Equatable, Sendable {
    var available = false
    var playing = false
    var title = ""
    var artist = ""
    var canSkip = false

    init(available: Bool, playing: Bool, title: String, artist: String = "", canSkip: Bool) {
        self.available = available; self.playing = playing; self.title = title; self.artist = artist; self.canSkip = canSkip
    }

    /// nil when it's missing or not an object.
    init?(_ any: Any?) {
        guard let object = any as? [String: Any] else { return nil }
        available = object["available"] as? Bool ?? false
        playing = object["playing"] as? Bool ?? false
        title = (object["title"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        artist = (object["artist"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        canSkip = object["can_skip"] as? Bool ?? false
    }
}

/// A boost window: reach `target` watts before `remaining` runs out. Nothing fills over time; `progress` is the live
/// watts against the target (0–1).
struct ArcadeBoost: Equatable, Sendable {
    enum Status: String, Sendable {
        /// Open: watts `progress` toward `target`.
        case holding
        /// The start boost is earned and waits for GO.
        case ready
        case boost
        case missed
        /// The countdown ended without the start boost.
        case normalStart = "normal_start"
    }

    var status: Status
    /// `launch` (the start) or a window mid-race.
    var launch = false
    var target: Int?
    var watts: Int?
    var progress = 0.0
    /// Time left in the window, ms (nil while unknown).
    var remainingMs: Int?

    var open: Bool { status == .holding }
    var earned: Bool { status == .boost || status == .ready }

    init(status: Status, launch: Bool = false, target: Int?, watts: Int?, progress: Double, remainingMs: Int?) {
        self.status = status; self.launch = launch; self.target = target; self.watts = watts; self.progress = progress; self.remainingMs = remainingMs
    }

    /// `kart_drive`'s challenge; nil while the phase isn't valid or no window is open or just ended.
    init?(drive any: Any?) {
        guard let drive = any as? [String: Any], drive["phase_valid"] as? Bool == true,
              let challenge = drive["challenge"] as? [String: Any],
              let status = (challenge["status"] as? String).flatMap(Status.init(rawValue:)) else { return nil }
        func number(_ key: String) -> Double? { (challenge[key] as? NSNumber)?.doubleValue.nonNegative }
        self.status = status
        launch = challenge["kind"] as? String == "launch"
        target = number("low_watts").flatMap { Int(exactly: $0.rounded()) }.flatMap { $0 > 0 ? $0 : nil }
        watts = number("watts").flatMap { Int(exactly: $0.rounded()) }
        progress = min(max(number("progress") ?? 0, 0), 1)
        remainingMs = number("remaining_ms").flatMap { Int(exactly: $0.rounded()) }.flatMap { $0 > 0 ? $0 : nil }
    }
}

private extension Double {
    var nonNegative: Double? { isFinite && self >= 0 ? self : nil }
}

/// `ridearcade://pair?host=<ip>&port=47810&code=<6 digits>`, from the bike's QR code (an older bike's has 4).
struct PairingLink: Equatable, Sendable {
    var host: String
    var port: Int
    var code: String?

    /// Where a manual code or a retry should go, even when the QR specified a different port.
    var address: String {
        let name = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        return port == ArcadeProtocol.defaultPort ? name : "\(name):\(port)"
    }

    init(host: String, port: Int = ArcadeProtocol.defaultPort, code: String?) {
        self.host = host; self.port = port; self.code = code
    }

    init?(url: URL) {
        guard url.scheme?.lowercased() == ArcadeProtocol.urlScheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        // ridearcade://pair?… puts "pair" in the host; accept ridearcade:pair?… and ridearcade:///pair?… too.
        let route = (components.host ?? "") + components.path
        guard route.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased() == "pair" else { return nil }
        let items = components.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value?.trimmingCharacters(in: .whitespaces) }
        guard let host = value("host"), !host.isEmpty else { return nil }
        let port = value("port").flatMap(Int.init) ?? ArcadeProtocol.defaultPort
        guard (1...65535).contains(port) else { return nil }
        let code = value("code").map { $0.filter { $0.isASCII && $0.isNumber } }
        self.init(host: host, port: port, code: code.flatMap { ArcadeProtocol.pairingCodeLength == $0.count ? $0 : nil })
    }

    init?(string: String) {
        guard let url = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        self.init(url: url)
    }
}
