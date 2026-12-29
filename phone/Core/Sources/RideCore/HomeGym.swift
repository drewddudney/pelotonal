import Foundation

// HOMEGYM: the gym's Tonal, read through the companion API of the home server. The companion holds the backend sessions;
// this client never sees a Tonal token. Weights are pounds, volume is pounds × reps, work is joules, durations are
// seconds.
//
// Reserved for later (not built): GET /v1/profiles/{p}/live will carry the live workout (per-set reps and weights as
// the Tonal uploads them). It answers 501 today.

// MARK: - Profiles

public struct GymMe: Codable, Equatable, Sendable {
    public struct User: Codable, Equatable, Sendable {
        public var name: String?
        public var profile: String?
        public var via: String?
    }
    public var user: User
    public var profiles: [GymProfile]
    public var version: Int
    /// Optional capabilities. A v1/v2 server without these fields still works.
    public var rideFeed: Bool?
    public var coachURL: String?
    /// The household's AI coach, reached through this server: its name, and its path under the server's address.
    public var coach: GymCoach?
    /// The household can have friends in other homes (companion 2.3).
    public var friends: Bool?
    /// Pictures and colors of people live on the server (companion 2.4): 1 when it takes them.
    public var people: Int?
    /// The gym's machines and everybody's week over all of them (companion 2.4): `MyGym`, `MachineWeek`.
    public var gym: Bool?
    /// The home's own time zone ("Europe/Berlin"): everything by day, week or month goes by it.
    public var timeZone: String?
    /// This login may change the home itself.
    public var owner: Bool?
    public static let empty = GymMe(user: .init(), profiles: [], version: 1)
}

public struct GymCoach: Codable, Equatable, Sendable {
    public var name: String
    public var path: String
}

/// A profile the current login may see. Only its exact key belongs in API paths.
public struct GymProfile: Codable, Identifiable, Hashable, Sendable {
    public var key: String
    public var name: String
    public var nativeUserId: String?
    /// The profile's Tonal accent, "#RRGGBB" (nil when the profile never picked one).
    public var color: String?
    /// The gym's automatic accent, used only until someone picks a color.
    public var displayColor: String?
    public var canWrite: Bool
    public var watchSlot: UInt8?
    public var bikeSlot: UInt8?
    public var tonalSlot: UInt8?
    /// The letters for a circle without a picture, as every device draws them (companion 2.4).
    public var initials: String?
    /// Nil on an older server, and when nobody ever set one: keep the picture the phone has.
    public var photo: PersonPhoto?
    /// This login may change the profile's color and picture. Not the same right as `canWrite` (workouts).
    public var canEditLook: Bool?
    /// The id older apps of this home stored for this person, so that their records stay theirs. Never shown.
    public var icloud: String?
    public var id: String { key }
    public init(key: String, name: String, nativeUserId: String? = nil, color: String? = nil, canWrite: Bool = false) {
        self.key = key; self.name = name; self.nativeUserId = nativeUserId; self.color = color; self.canWrite = canWrite
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        key = try fields.decode(String.self, forKey: .key)
        name = try fields.decodeIfPresent(String.self, forKey: .name) ?? key
        nativeUserId = try fields.decodeIfPresent(String.self, forKey: .nativeUserId)
        color = try fields.decodeIfPresent(String.self, forKey: .color)
        canWrite = try fields.decodeIfPresent(Bool.self, forKey: .canWrite) ?? false
        watchSlot = try fields.decodeIfPresent(UInt8.self, forKey: .watchSlot)
        bikeSlot = try fields.decodeIfPresent(UInt8.self, forKey: .bikeSlot)
        tonalSlot = try fields.decodeIfPresent(UInt8.self, forKey: .tonalSlot)
        // Only for the eye: an odd one of these must never keep the profile from loading.
        displayColor = try? fields.decode(String.self, forKey: .displayColor)
        initials = try? fields.decode(String.self, forKey: .initials)
        photo = try? fields.decode(PersonPhoto.self, forKey: .photo)
        canEditLook = try? fields.decode(Bool.self, forKey: .canEditLook)
        icloud = try? fields.decode(String.self, forKey: .icloud)
    }
}

/// What the server knows about a person's picture. The newest `updatedAt` wins on every device; the picture itself
/// comes from `HomeGymClient.photo(profile:etag:)`.
public struct PersonPhoto: Codable, Hashable, Sendable {
    /// SHA-256 of the stored JPEG, 64 lower-case hex digits. Nil: the picture was taken away on purpose, show letters.
    public var etag: String?
    public var bytes: Int?
    /// Milliseconds since 1970.
    public var updatedAt: Int64
    public var removed: Bool { etag == nil }
    public var date: Date { Date(timeIntervalSince1970: Double(updatedAt) / 1000) }

    public init(etag: String?, bytes: Int? = nil, updatedAt: Int64) {
        self.etag = etag; self.bytes = bytes; self.updatedAt = updatedAt
    }

    /// What a phone does about one person's picture. It is kept on the gym's server, on every phone and, while older apps
    /// still read it there, in the household's iCloud. The newest change wins everywhere, a removal like any other.
    public enum Step: Equatable, Sendable {
        /// Both have the same change, or neither has one.
        case nothing
        /// The phone's is newer, or the server never had one: send it.
        case send
        /// The server's is newer: load it, or show the letters when it was taken away.
        case take
    }

    /// `server` is nil when nobody ever set one there, which says nothing about the one on the phone. `phone` is the change
    /// it shows, nil without any. Times count in whole milliseconds, as the server keeps them.
    public static func next(server: PersonPhoto?, phone: (at: Date, removed: Bool)?, mayChange: Bool) -> Step {
        guard let phone else { return server == nil ? .nothing : .take }
        guard let server else { return mayChange && !phone.removed ? .send : .nothing }
        let here = milliseconds(phone.at)
        if server.updatedAt > here { return .take }
        return here > server.updatedAt && mayChange ? .send : .nothing
    }

    public static func milliseconds(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }
}

// MARK: - Summary (the Tonal Home dashboard)

public struct GymSummary: Codable, Equatable, Sendable {
    public var dashboard: GymDashboard
    public var streak: GymStreak
    public var totals: GymTotals
}

public struct GymDashboard: Codable, Equatable, Sendable {
    public var weeks: [GymWeek]?
    public var days: [GymDay]?
    public var trend: [GymTrendPoint]?
    public var lifts: [GymLift]?
    public var bests: GymBests?
    public var mix: [GymMix]?
    public var recent: [GymRecent]?
    public var summary: GymDashboardSummary?
}

extension GymDashboard {
    /// The companion passes optional charts through from the trainer. Some
    /// versions send an empty object or a placeholder for unavailable series.
    /// Drop that chart as a unit so the other charts and history still load.
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        weeks = try? fields.decode([GymWeek].self, forKey: .weeks)
        days = try? fields.decode([GymDay].self, forKey: .days)
        trend = try? fields.decode([GymTrendPoint].self, forKey: .trend)
        lifts = try? fields.decode([GymLift].self, forKey: .lifts)
        bests = try? fields.decode(GymBests.self, forKey: .bests)
        mix = try? fields.decode([GymMix].self, forKey: .mix)
        recent = try? fields.decode([GymRecent].self, forKey: .recent)
        summary = try? fields.decode(GymDashboardSummary.self, forKey: .summary)
    }
}

/// One week of lifting, Monday first ("2026-11-16").
public struct GymWeek: Codable, Equatable, Sendable {
    public var start: String
    public var volume: Double
    public var workouts: Int
    public var minutes: Double?
}

public struct GymDay: Codable, Equatable, Sendable {
    public var date: String
    public var volume: Double
    public var workouts: Int
    public var future: Bool?
}

public struct GymTrendPoint: Codable, Equatable, Sendable {
    public var start: String
    public var volume: Double
    public var workouts: Int
    /// Average power that week, watts.
    public var power: Double?
}

/// A most-done lift: its top working-set weight per session, oldest first.
public struct GymLift: Codable, Equatable, Identifiable, Sendable {
    public var movementId: String
    public var name: String
    public var current: Double?
    public var best: Double?
    public var sessions: Int?
    public var series: [Double]
    public var id: String { movementId }
}

public struct GymBests: Codable, Equatable, Sendable {
    public var days: Int
    public var count: Int
    public var items: [GymBest]
}

public struct GymBest: Codable, Equatable, Identifiable, Sendable {
    public var movementId: String
    public var name: String
    public var before: Double?
    public var after: Double?
    public var gain: Double?
    public var date: String?
    public var id: String { movementId }
}

public struct GymMix: Codable, Equatable, Sendable {
    public var label: String
    public var workouts: Int
    public var volume: Double
}

public struct GymRecent: Codable, Equatable, Sendable {
    public var name: String
    public var date: String
    public var minutes: Double?
    public var volume: Double?
    public var reps: Double?
    public var area: String?
}

public struct GymDashboardSummary: Codable, Equatable, Sendable {
    public var thisWeekVolume: Double?
    public var lastWeekVolume: Double?
    public var bestWeekVolume: Double?
    public var avgWorkoutsPerWeek: Double?
    public var activeDays30: Int?
    public var totalWorkouts: Int?
    public var totalVolume: Double?
    public var avgWeekVolume12: Double?
}

public struct GymStreak: Codable, Equatable, Sendable {
    public var currentWeeks: Int?
    public var maxWeeks: Int?
}

public struct GymTotals: Codable, Equatable, Sendable {
    public var volumeLb: Double?
    public var workouts: Int?
    public var durationSec: Double?
    public var avgWorkoutsPerWeek: Double?
    public var movements: Int?
}

// MARK: - Activity

public struct GymActivityPage: Codable, Equatable, Sendable {
    /// Every workout the profile has (nil if the backend didn't say).
    public var total: Int?
    public var offset: Int
    public var limit: Int
    public var items: [GymActivity]
}

/// One finished Tonal workout in the history list.
public struct GymActivity: Codable, Equatable, Identifiable, Hashable, Sendable {
    public var id: String
    public var workoutId: String?
    public var title: String
    public var start: Date?
    public var end: Date?
    public var durationSec: Double?
    public var volumeLb: Double?
    public var reps: Double?
    public var workJ: Double?
    public var workoutType: String?
    public var targetArea: String?
    /// The backend has set-by-set detail for it (workouts recorded at home do; some imported rows don't).
    public var hasSets: Bool
    /// "home" or "imported", where the server knows it.
    public var source: String?
}

public struct GymActivityDetail: Codable, Equatable, Identifiable, Sendable {
    public struct HeartRate: Codable, Equatable, Sendable {
        public var avg: Double?
        public var max: Double?
    }
    public var id: String
    public var workoutId: String?
    public var title: String
    public var start: Date?
    public var end: Date?
    public var durationSec: Double?
    public var volumeLb: Double?
    public var reps: Double?
    public var workJ: Double?
    public var workoutType: String?
    public var targetArea: String?
    public var calories: Double?
    public var heartRate: HeartRate?
    /// A lift the Tonal measured itself comes with this one filled and `heartRate` empty.
    public struct HeartRateSummary: Codable, Equatable, Sendable {
        public var avgBpm: Double?
        public var maxBpm: Double?
    }
    public var heartRateSummary: HeartRateSummary?
    /// The average and the highest heart rate, wherever the server put them.
    public var pulse: HeartRate? { heartRate ?? heartRateSummary.map { HeartRate(avg: $0.avgBpm, max: $0.maxBpm) } }
    public var movements: [GymMovementGroup]
}

/// The sets of one movement in one block of a workout.
public struct GymMovementGroup: Codable, Equatable, Identifiable, Sendable {
    public var movementId: String
    public var name: String
    public var block: Int?
    public var volumeLb: Double?
    public var reps: Double?
    public var avgWeightLb: Double?
    public var topWeightLb: Double?
    public var offMachine: Bool
    public var sets: [GymSet]
    public var id: String { "\(block ?? 0)-\(movementId)" }
}

public struct GymSet: Codable, Equatable, Sendable {
    public var round: Int?
    public var rounds: Int?
    public var reps: Double?
    public var repGoal: Double?
    public var weightLb: Double?
    public var volumeLb: Double?
    public var durationSec: Double?
    public var oneRepMaxLb: Double?
    public var warmUp: Bool
    public var dropSet: Bool
    public var burnout: Bool
    public var spotter: Bool
    public var eccentric: Bool
    public var chains: Bool
    public var start: Date?
    /// The same weight in the server's own words.
    public var units: Units?

    public struct Units: Codable, Equatable, Sendable {
        /// What the trainer's dial says. `weightLb` is the load on one motor, and two of them pull on a bar.
        public var displayedLb: Double?
    }

    public var dialLb: Double? { units?.displayedLb ?? weightLb }

    /// The Tonal modes that were on for this set, in the Tonal's words.
    public var modes: [String] {
        var out: [String] = []
        if warmUp { out.append("Warm-up") }
        if eccentric { out.append("Eccentric") }
        if chains { out.append("Chains") }
        if burnout { out.append("Burnout") }
        if spotter { out.append("Spotter") }
        if dropSet { out.append("Drop set") }
        return out
    }
}

// MARK: - Movements

/// A movement in the Tonal catalog.
public struct GymMovement: Codable, Equatable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var shortName: String?
    public var muscleGroups: [String]
    public var bodyRegion: String?
    public var family: String?
    public var onMachine: Bool
    public var countReps: Bool
    public var twoSided: Bool
    public var imageAssetId: String?
    public var accessory: String?
    /// The Tonal keeps its placeholders ("Bar Move") three times; its own picker shows the first of each.
    public var hiddenInMovePicker: Bool?
    public init(id: String, name: String, shortName: String? = nil, muscleGroups: [String] = [], bodyRegion: String? = nil,
                family: String? = nil, onMachine: Bool = true, countReps: Bool = true, twoSided: Bool = false,
                imageAssetId: String? = nil, accessory: String? = nil) {
        self.id = id; self.name = name; self.shortName = shortName; self.muscleGroups = muscleGroups
        self.bodyRegion = bodyRegion; self.family = family; self.onMachine = onMachine; self.countReps = countReps
        self.twoSided = twoSided; self.imageAssetId = imageAssetId; self.accessory = accessory
    }
}

public struct GymItems<Item: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    public var items: [Item]
}

/// A profile's record on one movement: how often, and the best it has done.
public struct GymMovementStat: Codable, Equatable, Identifiable, Hashable, Sendable {
    public var movementId: String
    public var name: String
    public var muscleGroups: [String]
    public var bodyRegion: String?
    public var onMachine: Bool
    public var imageAssetId: String?
    public var totalSets: Int
    public var lastPerformed: Date?
    /// Estimated one-rep max: the best seen, and the latest.
    public var best1RMLb: Double?
    public var best1RMDate: Date?
    public var latest1RMLb: Double?
    public var bestBlockVolumeLb: Double?
    public var bestPowerW: Double?
    public var id: String { movementId }
}

extension GymMovementStat {
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        // Personal records may have a calendar day without a time. Anchor
        // display-only dates at local noon. Workout start/end stay strict.
        func dayOrTimestamp(_ key: CodingKeys) throws -> Date? {
            if let text = try? fields.decode(String.self, forKey: key),
               (try? HomeGymClient.checkedDate(text)) != nil {
                let parts = text.split(separator: "-").compactMap { Int($0) }
                let day = DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)
                let calendar = Calendar(identifier: .gregorian)
                guard let date = calendar.date(from: day), calendar.date(date, matchesComponents: day) else {
                    throw DecodingError.dataCorruptedError(forKey: key, in: fields, debugDescription: "Invalid calendar date")
                }
                return date
            }
            return try fields.decodeIfPresent(Date.self, forKey: key)
        }

        movementId = try fields.decode(String.self, forKey: .movementId)
        name = try fields.decode(String.self, forKey: .name)
        muscleGroups = try fields.decode([String].self, forKey: .muscleGroups)
        bodyRegion = try fields.decodeIfPresent(String.self, forKey: .bodyRegion)
        onMachine = try fields.decode(Bool.self, forKey: .onMachine)
        imageAssetId = try fields.decodeIfPresent(String.self, forKey: .imageAssetId)
        totalSets = try fields.decode(Int.self, forKey: .totalSets)
        lastPerformed = try dayOrTimestamp(.lastPerformed)
        best1RMLb = try fields.decodeIfPresent(Double.self, forKey: .best1RMLb)
        best1RMDate = try dayOrTimestamp(.best1RMDate)
        latest1RMLb = try fields.decodeIfPresent(Double.self, forKey: .latest1RMLb)
        bestBlockVolumeLb = try fields.decodeIfPresent(Double.self, forKey: .bestBlockVolumeLb)
        bestPowerW = try fields.decodeIfPresent(Double.self, forKey: .bestPowerW)
    }
}

public struct GymMovementDetail: Codable, Equatable, Sendable {
    public var stat: GymMovementStat
    public var movement: GymMovement?
    /// Newest first.
    public var sessions: [GymMovementSession]
}

public struct GymMovementSession: Codable, Equatable, Sendable {
    public var date: Date?
    public var topWeightLb: Double?
    public var reps: Double
    public var volumeLb: Double
    public var sets: [GymSet]
    public var units: Units?

    public struct Units: Codable, Equatable, Sendable { public var topDisplayedLb: Double? }

    /// The heaviest set as the trainer's dial says it, a bar as a whole.
    public var topDialLb: Double? { units?.topDisplayedLb ?? topWeightLb }
}

// MARK: - Custom workouts

/// A workout in the profile's Tonal Custom tab.
public struct GymCustomWorkout: Codable, Equatable, Identifiable, Hashable, Sendable {
    public var workoutId: String
    public var title: String
    public var durationSec: Double?
    public var targetArea: String?
    public var completed: Bool
    public var lastCompletedAt: Date?
    public var assetId: String?
    /// Built in HOMEGYM (only these can be deleted from the phone).
    public var madeHere: Bool
    public var id: String { workoutId }
}

public struct GymCustomWorkoutDetail: Codable, Equatable, Sendable {
    public var workoutId: String
    public var title: String
    public var description: String?
    public var durationSec: Double?
    public var targetArea: String?
    public var blocks: [GymBlock]
    public var madeHere: Bool
}

public struct GymBlock: Codable, Equatable, Sendable {
    public var number: Int?
    public var rounds: Int
    public var items: [GymBlockItem]
}

public struct GymBlockItem: Codable, Equatable, Sendable {
    public var movementId: String
    public var name: String?
    public var reps: Int?
    public var seconds: Int?
    public var restSec: Int
    public var warmUp: Bool
    public var eccentric: Bool
    public var chains: Bool
    public var burnout: Bool
    public var spotter: Bool
    public var dropSet: Bool
}

/// What the builder sends: blocks of movements, each block repeated `rounds` times, with `restSec` after each movement.
public struct GymWorkoutDraft: Codable, Equatable, Sendable {
    public struct Block: Codable, Equatable, Identifiable, Sendable {
        public var id = UUID()
        public var rounds: Int
        public var restSec: Int
        public var items: [Item]
        public init(rounds: Int = 3, restSec: Int = 30, items: [Item] = []) {
            self.rounds = rounds; self.restSec = restSec; self.items = items
        }
        enum CodingKeys: String, CodingKey { case rounds, restSec, items }
    }
    public struct Item: Codable, Equatable, Identifiable, Sendable {
        public var id = UUID()
        public var movementId: String
        /// Reps for a counted movement, or `seconds` for a timed one (exactly one of them).
        public var reps: Int?
        public var seconds: Int?
        public var warmUp: Bool?
        public var eccentric: Bool?
        public var chains: Bool?
        public var burnout: Bool?
        public var spotter: Bool?
        public var dropSet: Bool?
        public init(movementId: String, reps: Int? = 10, seconds: Int? = nil) {
            self.movementId = movementId; self.reps = reps; self.seconds = seconds
        }
        enum CodingKeys: String, CodingKey { case movementId, reps, seconds, warmUp, eccentric, chains, burnout, spotter, dropSet }
    }
    public var title: String
    public var description: String?
    public var blocks: [Block]
    public init(title: String = "", description: String? = nil, blocks: [Block] = [Block()]) {
        self.title = title; self.description = description; self.blocks = blocks
    }

    /// What's missing before it can be sent, in words for the screen (nil when it's ready).
    public var problem: String? {
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Name the workout" }
        if title.count > 200 { return "Use a shorter name" }
        if blocks.isEmpty { return "Add a block" }
        for (index, block) in blocks.enumerated() {
            if block.items.isEmpty { return "Add a movement to block \(index + 1)" }
            if !(1...10).contains(block.rounds) { return "Block \(index + 1): 1 to 10 sets" }
        }
        return nil
    }
    /// About how many sets the Tonal will run (movements × rounds plus rests), for the 512-set limit.
    public var setCount: Int {
        let total = blocks.reduce(0) { $0 + $1.rounds * $1.items.count * ($1.restSec > 0 ? 2 : 1) }
        return blocks.last?.restSec ?? 0 > 0 ? max(0, total - 1) : total
    }
}

public struct GymCreated: Codable, Equatable, Sendable {
    public var workoutId: String
    public var title: String
    public var durationSec: Double?
    public var sets: Int
}

public struct GymHealth: Codable, Equatable, Sendable {
    public var ok: Bool
    public var version: Int
    public var backend: Bool
}

// MARK: - Client

public enum HomeGymError: Error, LocalizedError, Equatable {
    /// The companion answered with an error. `message` is the companion's own words, shown only for the requests a
    /// person can fix (a builder mistake); everything else gets plain words for the status.
    case server(status: Int, message: String)
    /// The address could not be reached. Keep system details out of the UI.
    case unreachable(String)
    /// The phone has no internet at all.
    case offline
    /// The answer didn't decode.
    case decoding(String)
    /// A profile or id with characters a path can't carry.
    case invalidIdentifier
    /// The address in Profile → Gym Server is invalid.
    case badAddress
    case badToken
    /// The current account lacks access to the named profile.
    case notAllowed(String)

    /// Worth retrying by itself when the network changes or the app comes back to the front.
    public var isConnectivity: Bool {
        switch self {
        case .unreachable, .offline: return true
        case .server(let status, _): return status == 502 || status == 503 || status == 504
        default: return false
        }
    }

    /// Tailscale is the likely fix: offer to open it.
    public var needsTailscale: Bool {
        if case .unreachable = self { return true }
        return false
    }

    public var title: String {
        switch self {
        case .unreachable: return "Can’t reach your gym"
        case .offline: return "You’re offline"
        case .server(let status, _) where (502...504).contains(status): return "Server unavailable"
        case .server(let status, _) where status == 401 || status == 403: return "Not allowed"
        case .notAllowed: return "Profile unavailable"
        case .badAddress: return "Check the address"
        case .badToken: return "Check the access token"
        default: return "Couldn’t load your gym"
        }
    }

    public var errorDescription: String? {
        switch self {
        case .unreachable: return "Check your gym’s address and your network connection."
        case .offline: return "Pelotonal will retry when your connection returns."
        case .server(let status, let message):
            switch status {
            case 401, 403: return "This account can’t access that resource. Check your household permissions."
            case 404: return "That item isn’t available at your gym."
            case 400, 409, 413, 422, 501: return message
            case 502...504: return "The workout service is temporarily unavailable. Pelotonal will retry."
            default: return "Your gym couldn’t complete the request. Try again in a moment."
            }
        case .decoding: return "Your gym’s answer isn’t in a form this app knows."
        case .invalidIdentifier: return "The server returned an invalid profile or workout ID."
        case .badAddress: return "Enter a secure Pelotonal address without a password or extra parameters."
        case .badToken: return "Use a token from your gym with its secure address."
        case .notAllowed(let profile): return "Your account doesn’t have access to this action for \(profile)."
        }
    }

    /// For a change somebody asked for here. A page loads again by itself, as `localizedDescription` promises; a change
    /// isn't sent again.
    public var changeWords: String { isConnectivity ? "Your gym didn’t answer. Try again." : localizedDescription }

    public var isDenied: Bool { status == 401 || status == 403 }

    /// The status of an answer that was a refusal or a failure; nil when there was no answer.
    public var status: Int? {
        if case .server(let status, _) = self { return status }
        return nil
    }

    /// The error for a failed request: no internet at all, or the server not answering (Tailscale).
    public static func transport(_ error: Error) -> HomeGymError {
        let code = (error as? URLError)?.code
        switch code {
        case .notConnectedToInternet?, .dataNotAllowed?, .internationalRoamingOff?: return .offline
        default: return .unreachable((error as NSError).localizedDescription)
        }
    }
}

/// One authenticated companion. Only the non-secret access ID is shared
/// with the directory and the offline cache.
public struct HomeGymClient: Sendable {
    public let baseURL: URL
    private let session: any CompanionTransport
    private let token: String?
    public let accessID: UUID?

    public init(baseURL: URL, session: (any CompanionTransport)? = nil) {
        self.baseURL = baseURL
        self.session = session ?? CompanionRequestPolicy.transport
        token = nil
        accessID = nil
    }

    /// The token format is defined by the companion, independent of the
    /// trainer's credentials. It can only be supplied to a verified HTTPS URL.
    public init(authorizing address: CompanionAddress, token: String, accessID: UUID = UUID(),
                session: (any CompanionTransport)? = nil) throws {
        guard address.url.scheme == "https", token.hasPrefix("hgc_"), token.utf8.count == 47,
              token.utf8.dropFirst(4).allSatisfy({ byte in
                  (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte) || byte == 95 || byte == 45
              }) else { throw HomeGymError.badToken }
        baseURL = address.url
        self.token = token
        self.accessID = accessID
        self.session = session ?? CompanionRequestPolicy.transport
    }

    /// The same gym and login over another way.
    public func through(_ session: any CompanionTransport) -> HomeGymClient {
        HomeGymClient(baseURL: baseURL, session: session, token: token, accessID: accessID)
    }
    private init(baseURL: URL, session: any CompanionTransport, token: String?, accessID: UUID?) {
        (self.baseURL, self.session, self.token, self.accessID) = (baseURL, session, token, accessID)
    }

    /// The same gym over the same access. An answer that was asked for over another one is no answer any more.
    public func isSame(as other: HomeGymClient?) -> Bool { baseURL == other?.baseURL && accessID == other?.accessID }

    /// The coach at this address. The key of this server goes along only when this server is the one asked.
    public func coach(at address: String) -> CoachClient? {
        guard let endpoint = try? CompanionAddress(address) else { return nil }
        let own = baseURL.absoluteString.hasSuffix("/") ? baseURL.absoluteString : baseURL.absoluteString + "/"
        return CoachClient(baseURL: endpoint.url, session: session,
                           token: endpoint.url.absoluteString.hasPrefix(own) ? token : nil)
    }

    public func directory(for account: GymMe) throws -> HouseholdDirectory {
        // A server configured for network identity alone can ignore a bearer
        // header. Do not store a token the server has not actually checked.
        if accessID != nil, account.user.via != "token" { throw HomeGymError.badToken }
        return try HouseholdDirectory(account: account, address: CompanionAddress(baseURL.absoluteString), accessID: accessID)
    }

    public func health() async throws -> GymHealth { try await get("/v1/health") }
    public func me() async throws -> GymMe { try await get("/v1/me") }
    public func movements() async throws -> [GymMovement] { try await (get("/v1/movements") as GymItems<GymMovement>).items }

    public func summary(profile: String) async throws -> GymSummary {
        try await get("/v1/profiles/\(Self.checked(profile))/summary")
    }
    public func activities(profile: String, limit: Int = 30, offset: Int = 0) async throws -> GymActivityPage {
        try await get("/v1/profiles/\(Self.checked(profile))/activities",
                      query: [URLQueryItem(name: "limit", value: String(min(max(limit, 1), 100))),
                              URLQueryItem(name: "offset", value: String(max(offset, 0)))])
    }
    public func activity(profile: String, id: String) async throws -> GymActivityDetail {
        try await get("/v1/profiles/\(Self.checked(profile))/activities/\(Self.checked(id))")
    }
    public func movementStats(profile: String) async throws -> [GymMovementStat] {
        try await (get("/v1/profiles/\(Self.checked(profile))/movements") as GymItems<GymMovementStat>).items
    }
    public func movement(profile: String, id: String, sessions: Int = 30) async throws -> GymMovementDetail {
        try await get("/v1/profiles/\(Self.checked(profile))/movements/\(Self.checked(id))",
                      query: [URLQueryItem(name: "limit", value: String(min(max(sessions, 1), 100)))])
    }
    public func customWorkouts(profile: String) async throws -> [GymCustomWorkout] {
        let list: GymItems<GymCustomWorkout> = try await get("/v1/profiles/\(Self.checked(profile))/custom-workouts")
        // The companion returns the trainer's group order. Keep that order
        // within each group, with phone-built workouts first on the phone.
        return list.items.filter(\.madeHere) + list.items.filter { !$0.madeHere }
    }
    public func customWorkout(profile: String, id: String) async throws -> GymCustomWorkoutDetail {
        try await get("/v1/profiles/\(Self.checked(profile))/custom-workouts/\(Self.checked(id))")
    }
    /// Saves a new workout to the profile's Tonal Custom tab.
    public func create(profile: String, draft: GymWorkoutDraft) async throws -> GymCreated {
        var request = try self.request("/v1/profiles/\(Self.checked(profile))/custom-workouts", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(draft)
        return try await send(request)
    }
    /// Removes a workout built in HOMEGYM from the profile's Custom tab.
    public func delete(profile: String, workoutId: String) async throws {
        let request = try self.request("/v1/profiles/\(Self.checked(profile))/custom-workouts/\(Self.checked(workoutId))",
                                       method: "DELETE")
        let _: Empty? = try await send(request, allowEmpty: true)
    }
    // MARK: Daily Lift (DailyLift.swift)

    /// The planned Daily Lift days from `from` to `to` ("2026-12-09"; nil leaves the companion's own window, about
    /// yesterday to two weeks ahead, which holds its today).
    public func dailyLift(profile: String, from: String? = nil, to: String? = nil) async throws -> DailyLiftList {
        var query: [URLQueryItem] = []
        if let from { query.append(URLQueryItem(name: "from", value: try Self.checkedDate(from))) }
        if let to { query.append(URLQueryItem(name: "to", value: try Self.checkedDate(to))) }
        return try await get("/v1/profiles/\(Self.checked(profile))/daily-lift", query: query)
    }
    /// How the model plans the profile's Daily Lift, and what that comes to on `date` (nil: the companion's today).
    /// A companion older than 2.1 answers 404 (`HomeGymError.isMissingRoute`).
    public func dailyLiftSettings(profile: String, date: String? = nil) async throws -> DailyLiftSettingsAnswer {
        let query = try date.map { [URLQueryItem(name: "date", value: try Self.checkedDate($0))] } ?? []
        return try await get("/v1/profiles/\(Self.checked(profile))/daily-lift/settings", query: query)
    }
    /// Stores new settings (`{"settings": …}`) and returns the full answer for them. 400 carries the companion's
    /// reason; 403 means this login may read the profile but not change it.
    public func saveDailyLiftSettings(profile: String, settings: DailyLiftSettings) async throws -> DailyLiftSettingsAnswer {
        var request = try self.request("/v1/profiles/\(Self.checked(profile))/daily-lift/settings", method: "PUT")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(DailyLiftSettingsRequest(settings: settings))
        return try await send(request)
    }
    /// The training preferences set on the Tonal (companion 2.0).
    public func preferences(profile: String) async throws -> GymPreferences {
        try await get("/v1/profiles/\(Self.checked(profile))/preferences")
    }

    /// A movement or workout picture (PNG), square at `size` points × 2.
    public func assetURL(_ id: String, size: Int = 160) -> URL? {
        try? assetRequest(id, size: size).url
    }

    public func assetData(_ id: String, size: Int) async throws -> Data {
        try await responseData(for: assetRequest(id, size: size))
    }
    /// The same picture in any shape, in pixels: a hero is 1086 × 588.
    public func assetData(_ id: String, width: Int, height: Int) async throws -> Data {
        try await responseData(for: assetRequest(id, width: width, height: height))
    }
    public func assetURL(_ id: String, width: Int, height: Int) -> URL? {
        try? assetRequest(id, width: width, height: height).url
    }

    private func assetRequest(_ id: String, size: Int) throws -> URLRequest {
        let pixels = min(max(size, 8), 800) * 2
        return try assetRequest(id, width: pixels, height: pixels)
    }
    private func assetRequest(_ id: String, width: Int, height: Int) throws -> URLRequest {
        func pixels(_ value: Int) -> String { String(min(max(value, 16), 1600)) }
        var image = try request("/v1/assets/\(Self.checked(id))", query: [
            URLQueryItem(name: "w", value: pixels(width)), URLQueryItem(name: "h", value: pixels(height))
        ])
        image.setValue("image/png", forHTTPHeaderField: "Accept")
        return image
    }

    // MARK: Plumbing

    private struct Empty: Decodable {}
    private struct ErrorBody: Decodable { var error: String }

    static func checked(_ value: String) throws -> String {
        guard !value.isEmpty, value.count <= 128,
              value.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "-" || $0 == "_" })
        else { throw HomeGymError.invalidIdentifier }
        return value
    }

    /// A calendar day as the companion writes it, "2026-12-09".
    static func checkedDate(_ value: String) throws -> String {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.map(\.count) == [4, 2, 2],
              parts.allSatisfy({ $0.unicodeScalars.allSatisfy { $0.isASCII && CharacterSet.decimalDigits.contains($0) } })
        else { throw HomeGymError.invalidIdentifier }
        return value
    }

    func request(_ path: String, method: String = "GET", query: [URLQueryItem] = []) throws -> URLRequest {
        var parts = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        let basePath = parts?.path ?? ""
        parts?.path = (basePath.hasSuffix("/") ? String(basePath.dropLast()) : basePath) + path
        if !query.isEmpty { parts?.queryItems = query }
        guard let url = parts?.url else { throw HomeGymError.invalidIdentifier }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return request
    }

    func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        try await send(request(path, query: query))
    }

    private func send<T: Decodable>(_ request: URLRequest) async throws -> T {
        guard let value: T = try await send(request, allowEmpty: false) else { throw HomeGymError.decoding("empty reply") }
        return value
    }

    /// A request that may change something, with a body or without one.
    func answer<T: Decodable>(_ path: String, method: String, body: (some Encodable)?) async throws -> T {
        var request = try self.request(path, method: method)
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        return try await send(request)
    }

    func responseData(for request: URLRequest) async throws -> Data {
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.companionData(for: request)
        } catch {
            throw HomeGymError.transport(error)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let message = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error ?? "HTTP \(status)"
            throw HomeGymError.server(status: status, message: message)
        }
        return data
    }

    private func send<T: Decodable>(_ request: URLRequest, allowEmpty: Bool) async throws -> T? {
        let data = try await responseData(for: request)
        if allowEmpty && data.isEmpty { return nil }
        do {
            return try HomeGymDecoding.decoder.decode(T.self, from: data)
        } catch let DecodingError.keyNotFound(key, context) {
            throw HomeGymError.decoding("missing \(key.stringValue) at \(context.codingPath.map(\.stringValue).joined(separator: "."))")
        } catch let DecodingError.typeMismatch(_, context) {
            throw HomeGymError.decoding("wrong type at \(context.codingPath.map(\.stringValue).joined(separator: "."))")
        } catch {
            throw HomeGymError.decoding(String(describing: type(of: error)))
        }
    }
}

/// The companion's timestamps: ISO 8601 with `Z` or `+00:00` and 0–6 fractional digits.
public enum HomeGymDecoding {
    public static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { container in
            let value = try container.singleValueContainer()
            let text = try value.decode(String.self)
            guard let date = parseDate(text) else {
                throw DecodingError.dataCorruptedError(in: value, debugDescription: "Unreadable date")
            }
            return date
        }
        return decoder
    }()

    private static let timestamp = Date.ISO8601FormatStyle(timeZoneSeparator: .colon)

    public static func parseDate(_ text: String) -> Date? {
        // Parse the fraction separately so older OS versions also retain all six digits.
        guard let boundary = text.index(text.startIndex, offsetBy: 19, limitedBy: text.endIndex),
              text[..<boundary].contains("T") else { return nil }
        var suffix = text[boundary...]
        var fraction = 0.0
        if suffix.first == "." {
            let digits = suffix.dropFirst().prefix { $0.isNumber }
            fraction = Double("0." + digits) ?? 0
            suffix = text[digits.endIndex...]
        }
        // Older companion records omit the UTC designator.
        let seconds = String(text[..<boundary]) + (suffix.isEmpty ? "Z" : String(suffix))
        return try? timestamp.parse(seconds).addingTimeInterval(fraction)
    }
}
