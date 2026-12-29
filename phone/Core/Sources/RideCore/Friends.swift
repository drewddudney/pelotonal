import Foundation

/// The friends page of one profile: people in other homes, what they lifted and rode, and what this profile shares.
/// The server's Friends service talks to them; the phone only talks to the companion. The same page as in the public phone
/// app (`GymCore/Friends.swift`): change them together. Rides stay out at home (`canRide` is false), because they are
/// in iCloud and not on the server.
public struct GymFriends: Codable, Equatable, Sendable {
    public struct Friend: Codable, Equatable, Hashable, Identifiable, Sendable {
        public var code: String
        public var name: String
        /// When they shared something last.
        public var lastAt: Date?
        public var id: String { code }
        public init(code: String, name: String, lastAt: Date? = nil) { self.code = code; self.name = name; self.lastAt = lastAt }
    }
    public struct Reaction: Codable, Equatable, Identifiable, Sendable {
        public var emoji: String
        public var count: Int
        public var mine: Bool
        /// The others.
        public var names: [String]
        public var id: String { emoji }
        public init(emoji: String, count: Int = 0, mine: Bool = false, names: [String] = []) { self.emoji = emoji; self.count = count; self.mine = mine; self.names = names }
    }
    public enum Kind: String, Codable, Sendable { case workout, ride, plan }
    public struct Post: Codable, Equatable, Identifiable, Sendable {
        public var id: String
        public var kind: Kind
        public var name: String
        public var mine: Bool
        /// It didn't leave the server yet.
        public var waiting: Bool
        /// "Pelotonal", "Swonal" or nothing.
        public var app: String
        public var at: Date
        public var title: String
        public var reactions: [Reaction]
        // Of a finished workout or ride.
        public var seconds: Double?
        public var pounds: Double?
        public var sets: Int?
        public var bests: [String]?
        public var miles: Double?
        public var watts: Double?
        // Of a workout to try.
        public var words: String?
        public var moves: [String]?

        public init(id: String, kind: Kind, name: String, mine: Bool = false, app: String = "Pelotonal", at: Date, title: String, reactions: [Reaction] = [],
                    seconds: Double? = nil, pounds: Double? = nil, sets: Int? = nil, bests: [String]? = nil, miles: Double? = nil, watts: Double? = nil,
                    moves: [String]? = nil) {
            self.id = id; self.kind = kind; self.name = name; self.mine = mine; waiting = false; self.app = app; self.at = at; self.title = title
            self.reactions = reactions; self.seconds = seconds; self.pounds = pounds; self.sets = sets; self.bests = bests; self.miles = miles
            self.watts = watts; self.moves = moves
        }

        /// Everybody else who cheered, each once.
        public var cheers: [String] { reactions.flatMap(\.names).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
    }

    public var on: Bool
    public var nickname: String
    public var canRide: Bool
    /// Turned off, but something that was shared before is still out there.
    public var leftovers: Bool
    public var workouts: Bool
    public var rides: Bool
    public var code: String
    public var friends: [Friend]
    /// People of this home who use it too and aren't followed yet.
    public var nearby: [Friend]
    public var posts: [Post]
    public var unseen: Int
    public var checking: Bool
    public var problem: String

    public init(nickname: String = "", canRide: Bool = true) {
        on = false; self.nickname = nickname; self.canRide = canRide; leftovers = false; workouts = false; rides = false; code = ""
        friends = []; nearby = []; posts = []; unseen = 0; checking = false; problem = ""
    }

    /// Posts come from strangers' programs through a server that may be newer. One this app can't read is left out.
    private struct Maybe: Decodable {
        let post: Post?
        init(from decoder: any Decoder) throws { post = try? Post(from: decoder) }
    }
    public init(from decoder: any Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        self.init(nickname: try box.decode(String.self, forKey: .nickname), canRide: try box.decodeIfPresent(Bool.self, forKey: .canRide) ?? false)
        on = try box.decode(Bool.self, forKey: .on)
        leftovers = try box.decodeIfPresent(Bool.self, forKey: .leftovers) ?? false
        guard on else { return }
        workouts = try box.decode(Bool.self, forKey: .workouts)
        rides = try box.decode(Bool.self, forKey: .rides)
        code = try box.decode(String.self, forKey: .code)
        friends = try box.decode([Friend].self, forKey: .friends)
        nearby = try box.decodeIfPresent([Friend].self, forKey: .nearby) ?? []
        posts = try box.decode([Maybe].self, forKey: .posts).compactMap(\.post)
        unseen = try box.decodeIfPresent(Int.self, forKey: .unseen) ?? 0
        checking = try box.decodeIfPresent(Bool.self, forKey: .checking) ?? false
        problem = try box.decodeIfPresent(String.self, forKey: .problem) ?? ""
    }

    /// The newest post of somebody else.
    public var latest: Post? { posts.first { !$0.mine } }
}

/// What a person changes about sharing. What is nil stays as it is.
public struct FriendsSettings: Encodable, Equatable, Sendable {
    public var on: Bool?
    public var nickname: String?
    public var workouts: Bool?
    public var rides: Bool?
    public init(on: Bool? = nil, nickname: String? = nil, workouts: Bool? = nil, rides: Bool? = nil) {
        self.on = on; self.nickname = nickname; self.workouts = workouts; self.rides = rides
    }
}

/// The code somebody is followed by. It is public: it opens nothing.
public enum FriendCode {
    public static let length = 63
    private static let letters = Set("023456789acdefghjklmnpqrstuvwxyz")

    /// The first code in a text, such as a whole message or a scanned square. Whether it is a right one, the server checks.
    public static func find(in text: String) -> String? {
        let text = text.lowercased()
        var from = text.startIndex
        while let start = text.range(of: "npub1", range: from..<text.endIndex) {
            let rest = text[start.upperBound...].prefix { letters.contains($0) }
            if rest.count == length - 5 { return "npub1" + rest }
            from = start.upperBound
        }
        return nil
    }
}

extension HomeGymClient {
    private func friends(_ profile: String, _ method: String, _ more: String = "", _ body: (some Encodable & Sendable)?) async throws -> GymFriends {
        try await answer("/v1/profiles/\(Self.checked(profile))/friends" + more, method: method, body: body)
    }
    private static let nothing: [String: String]? = nil

    /// The page. The companion (2.3) answers it only to who may act as this profile.
    public func friends(profile: String) async throws -> GymFriends { try await friends(profile, "GET", "", Self.nothing) }
    // Everything that changes something answers with the new page.
    public func share(profile: String, settings: FriendsSettings) async throws -> GymFriends { try await friends(profile, "PUT", "", settings) }
    public func follow(profile: String, code: String) async throws -> GymFriends { try await friends(profile, "POST", "/follow", ["code": code]) }
    public func unfollow(profile: String, code: String) async throws -> GymFriends {
        try await friends(profile, "DELETE", "/follow/\(Self.checked(code))", Self.nothing)
    }
    public func react(profile: String, post: String, emoji: String, on: Bool) async throws -> GymFriends {
        struct Wish: Encodable { let post: String, emoji: String, on: Bool }
        return try await friends(profile, "POST", "/reactions", Wish(post: post, emoji: emoji, on: on))
    }
    public func share(profile: String, workout: String) async throws -> GymFriends { try await friends(profile, "POST", "/share", ["workoutId": workout]) }
    /// One own post, or all of them.
    public func takeBack(profile: String, post: String?) async throws -> GymFriends {
        try await friends(profile, "DELETE", "/posts" + (post.map { "/" + (try Self.checked($0)) } ?? ""), Self.nothing)
    }
    public func seenFriends(profile: String) async throws {
        struct Done: Decodable {}
        let _: Done = try await answer("/v1/profiles/\(Self.checked(profile))/friends/seen", method: "POST", body: [String: String]())
    }
    /// A shared workout becomes one of the profile's own.
    public func save(profile: String, post: String) async throws -> SavedFromFriend {
        try await answer("/v1/profiles/\(Self.checked(profile))/friends/save", method: "POST", body: ["post": post])
    }
}

public struct SavedFromFriend: Codable, Equatable, Sendable {
    public var workoutId: String
    public var title: String
}

extension HomeGymError {
    /// Friends says itself what is wrong ("This is your own code"), also with a status that elsewhere means the login.
    private var friendsOwnWords: String? {
        guard case .server(_, let message) = self, !message.hasPrefix("HTTP "), !message.hasPrefix("Trainer backend"),
              message != "Unknown path" else { return nil }
        return message
    }
    public var friendsWords: String { friendsOwnWords ?? localizedDescription }
    /// The same about a change, which isn't sent again by itself.
    public var friendsChangeWords: String { friendsOwnWords ?? changeWords }
}
