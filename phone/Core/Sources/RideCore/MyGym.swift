import CryptoKit
import Foundation

/// The gym as its own page shows it (companion 2.4, `GET /v1/gym`): the people and machines at home, the kinds of
/// machine that can be added, and an eight-digit code while one is waiting. Lines are ready-made words.
public struct MyGym: Codable, Equatable, Sendable {
    public struct Person: Codable, Equatable, Identifiable, Sendable {
        public var key: String
        public var name: String
        public var initials: String?
        public var color: String?
        public var photo: PersonPhoto?
        public var canEditLook: Bool?
        public var week: MachineWeek?
        public var id: String { key }
    }
    public struct Swatch: Codable, Equatable, Sendable {
        public var name: String
        public var color: String
    }

    public struct Machine: Codable, Equatable, Identifiable, Sendable {
        public enum State: String, Codable, Sendable {
            /// No code used yet.
            case new
            /// Seen in the last ten minutes.
            case on
            case ready, away
            /// Has no program of its own; its workouts are added by hand.
            case hand
            /// A word this app doesn't know yet.
            case other
            public init(from decoder: Decoder) throws {
                self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
            }
        }
        public var id: String
        public var kind: String
        public var name: String
        public var room: String?
        public var state: State
        /// "Ready · Alex lifted today"
        public var line: String
        /// The version of the program on it, when it says.
        public var app: String?
        public var canRemove: Bool?
    }

    /// An open code belongs to one machine. The digits come only once, in `code` of the answer that made them.
    public struct Pairing: Codable, Equatable, Sendable {
        /// Names this code and no other. It doesn't tell the digits. Nil from a server that names none.
        public var id: String?
        public var machine: String
        public var expiresAt: Date
        /// Where the machine finds this home. Nil from a server that doesn't say, or has no address of its own.
        public var address: String?
        /// Only for the server's own door in the home network, whose certificate nobody vouches for: the machine shows the
        /// same number before it sends anything. "01234 5678 9012"
        public var check: String?
        public func minutesLeft(at now: Date = Date()) -> Int { max(0, Int((expiresAt.timeIntervalSince(now) / 60).rounded(.up))) }
    }

    public struct Kind: Codable, Equatable, Identifiable, Sendable {
        public var key: String
        public var name: String
        public var maker: String?
        public var category: String?
        /// "lift", "ride", "walk", "run", "row" or "other".
        public var mark: String?
        /// The soft light behind its drawing, "#50A5FF".
        public var glow: String?
        /// The drawing, back to front, on a box of 200 × 150. Empty while the server has none.
        public var art: [Stroke]
        /// "code": the machine types a code. "hand": workouts are added by hand. "backend": it's part of the server.
        public var connect: [String]
        public var steps: [String]
        public var canAdd: Bool?
        public var id: String { key }
        public var takesCode: Bool { connect.contains("code") }

        public init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            key = try fields.decode(String.self, forKey: .key)
            name = try fields.decode(String.self, forKey: .name)
            maker = try? fields.decode(String.self, forKey: .maker)
            category = try? fields.decode(String.self, forKey: .category)
            mark = try? fields.decode(String.self, forKey: .mark)
            glow = try? fields.decode(String.self, forKey: .glow)
            art = (try? fields.decode([Stroke].self, forKey: .art)) ?? []
            connect = (try? fields.decode([String].self, forKey: .connect)) ?? []
            steps = (try? fields.decode([String].self, forKey: .steps)) ?? []
            canAdd = try? fields.decode(Bool.self, forKey: .canAdd)
        }
    }

    /// One path of a machine's drawing: SVG path data with a line (white, or grey when `quiet`) and maybe a fill.
    public struct Stroke: Codable, Equatable, Sendable {
        public var d: String
        /// Line width; 3 when it isn't given, 0 for no line.
        public var w: Double?
        public var q: Int?
        public var fill: String?
        public var width: Double { w ?? 3 }
        public var quiet: Bool { q == 1 }
        public init(d: String, w: Double? = nil, q: Int? = nil, fill: String? = nil) {
            self.d = d; self.w = w; self.q = q; self.fill = fill
        }
        /// A plain string is a white line of 3.
        public init(from decoder: Decoder) throws {
            if let text = try? decoder.singleValueContainer().decode(String.self) { self.init(d: text); return }
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            self.init(d: try fields.decode(String.self, forKey: .d), w: try? fields.decode(Double.self, forKey: .w),
                      q: try? fields.decode(Int.self, forKey: .q), fill: try? fields.decode(String.self, forKey: .fill))
        }
    }

    /// A line about the gym itself: phones, friends, software. Only what's really known is there.
    public struct Line: Codable, Equatable, Identifiable, Sendable {
        public var key: String
        public var name: String
        public var line: String
        public var id: String { key }
    }

    public var version: Int
    /// This login may add, rename and remove machines.
    public var canChange: Bool
    public var home: String?
    public var people: [Person]
    public var palette: [Swatch]
    public var machines: [Machine]
    public var pairing: Pairing?
    public var kinds: [Kind]
    public var gym: [Line]
    /// Eight digits, only in the answer to `.add` or `.newCode`.
    public var code: String?
    /// They stand beside the digits, as in `pairing`.
    public var address: String?
    public var check: String?
    /// The machine an `.add` has made, only in its answer. Somebody else may have added one at the same moment.
    public var addedMachine: String?

    public func kind(_ key: String) -> Kind? { kinds.first { $0.key == key } }
    /// The machine a page is about. One that was opened while only the phone knew the gym (`known`) has its kind for a
    /// name; the only machine of that kind takes its place once the server has answered.
    public func machine(_ id: String) -> Machine? {
        if let machine = machines.first(where: { $0.id == id }) { return machine }
        let same = machines.filter { $0.kind == id }
        return same.count == 1 ? same[0] : nil
    }
    /// "1234 5678"
    public static func spaced(_ code: String) -> String {
        code.count == 8 ? "\(code.prefix(4)) \(code.suffix(4))" : code
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        version = try fields.decode(Int.self, forKey: .version)
        machines = try fields.decode([Machine].self, forKey: .machines)
        canChange = try fields.decodeIfPresent(Bool.self, forKey: .canChange) ?? false
        home = try? fields.decode(String.self, forKey: .home)
        people = (try? fields.decode([Person].self, forKey: .people)) ?? []
        palette = (try? fields.decode([Swatch].self, forKey: .palette)) ?? []
        pairing = try? fields.decode(Pairing.self, forKey: .pairing)
        kinds = (try? fields.decode([Kind].self, forKey: .kinds)) ?? []
        gym = (try? fields.decode([Line].self, forKey: .gym)) ?? []
        code = try? fields.decode(String.self, forKey: .code)
        address = try? fields.decode(String.self, forKey: .address)
        check = try? fields.decode(String.self, forKey: .check)
        addedMachine = try? fields.decode(String.self, forKey: .addedMachine)
    }
}

extension MyGym {
    /// One change to the gym. Every one is answered with the gym as it is afterwards.
    public enum Action: Encodable, Equatable, Sendable {
        case add(kind: String, name: String? = nil, room: String? = nil)
        case edit(machine: String, name: String, room: String)
        /// A new code for a machine that waits for one.
        case newCode(machine: String)
        /// Drops the open code. With `pairing` only that one: somebody may have made a newer one, and that stays.
        case cancelCode(pairing: String? = nil)
        /// Its workouts stay.
        case remove(machine: String)

        private enum CodingKeys: String, CodingKey { case action, kind, machine, name, room, pairingId }
        public func encode(to encoder: Encoder) throws {
            var fields = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .add(let kind, let name, let room):
                try fields.encode("add", forKey: .action)
                try fields.encode(kind, forKey: .kind)
                try fields.encodeIfPresent(name, forKey: .name)
                try fields.encodeIfPresent(room, forKey: .room)
            case .edit(let machine, let name, let room):
                try fields.encode("edit", forKey: .action)
                try fields.encode(machine, forKey: .machine)
                try fields.encode(name, forKey: .name)
                try fields.encode(room, forKey: .room)
            case .newCode(let machine):
                try fields.encode("code", forKey: .action)
                try fields.encode(machine, forKey: .machine)
            case .cancelCode(let pairing):
                try fields.encode("cancel", forKey: .action)
                try fields.encodeIfPresent(pairing, forKey: .pairingId)
            case .remove(let machine):
                try fields.encode("remove", forKey: .action)
                try fields.encode(machine, forKey: .machine)
            }
        }
    }
}

extension HomeGymClient {
    /// Only when `GymMe.gym` is true: an older companion has no such route.
    public func myGym() async throws -> MyGym { try await get("/v1/gym") }
    public func change(_ action: MyGym.Action) async throws -> MyGym {
        try await answer("/v1/gym", method: "POST", body: action)
    }

    /// A person's picture (JPEG, square), only if it's exactly the one the list names.
    public func photo(profile: String, etag: String) async throws -> Data {
        var picture = try request("/v1/profiles/\(Self.checked(profile))/photo", query: [URLQueryItem(name: "v", value: Self.checked(etag))])
        picture.setValue("image/jpeg", forHTTPHeaderField: "Accept")
        let data = try await responseData(for: picture)
        guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == etag else {
            throw HomeGymError.decoding("The picture changed on its way")
        }
        return data
    }

    /// Sets the person's picture, or takes it away with nil. `chosen` is only for a change that waited for the server:
    /// without it the server uses its own clock, so a wrong phone clock can't lose the change. 409 means there is a newer
    /// one already: take that. The answer is the person as `/v1/me` shows them, with the etag to keep.
    public func savePhoto(profile: String, jpeg: Data?, chosen: Date? = nil) async throws -> GymProfile {
        struct Body: Encodable {
            let jpeg: String?
            let updatedAt: Int64?
            enum CodingKeys: String, CodingKey { case jpeg, updatedAt }
            func encode(to encoder: Encoder) throws {
                var fields = encoder.container(keyedBy: CodingKeys.self)
                try fields.encode(jpeg, forKey: .jpeg)   // an explicit null takes the picture away
                try fields.encodeIfPresent(updatedAt, forKey: .updatedAt)
            }
        }
        return try await answer("/v1/profiles/\(Self.checked(profile))/photo", method: "PUT",
                                body: Body(jpeg: jpeg?.base64EncodedString(), updatedAt: chosen.map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) }))
    }

    /// Sets the person's color on every device of the gym.
    public func saveColor(profile: String, rgb: UInt32) async throws -> GymProfile {
        try await answer("/v1/profiles/\(Self.checked(profile))/look", method: "PUT", body: ["color": PersonColor.hex(rgb)])
    }
}
