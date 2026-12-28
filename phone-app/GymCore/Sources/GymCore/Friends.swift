import Foundation

/// The friends page of one person: people in other homes, what they lifted and rode, and what this person shares.
/// The server talks to them; the phone only talks to the server.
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

extension GymClient {
    private func friends(_ person: String, _ method: String, _ more: String = "", _ body: (some Encodable & Sendable)?) async throws -> GymFriends {
        try await answer("/v1/profiles/\(Self.checked(person))/friends" + more, method, body)
    }
    private static let nothing: [String: String]? = nil

    public func friends(_ person: String) async throws -> GymFriends { try await friends(person, "GET", "", Self.nothing) }
    // Everything that changes something answers with the new page.
    public func share(_ person: String, _ settings: FriendsSettings) async throws -> GymFriends { try await friends(person, "PUT", "", settings) }
    public func follow(_ person: String, code: String) async throws -> GymFriends { try await friends(person, "POST", "/follow", ["code": code]) }
    public func unfollow(_ person: String, code: String) async throws -> GymFriends {
        try await friends(person, "DELETE", "/follow/\(Self.checked(code))", Self.nothing)
    }
    public func react(_ person: String, post: String, emoji: String, on: Bool) async throws -> GymFriends {
        struct Wish: Encodable { let post: String, emoji: String, on: Bool }
        return try await friends(person, "POST", "/reactions", Wish(post: post, emoji: emoji, on: on))
    }
    public func share(_ person: String, workout: String) async throws -> GymFriends { try await friends(person, "POST", "/share", ["workoutId": workout]) }
    /// One own post, or all of them.
    public func takeBack(_ person: String, post: String?) async throws -> GymFriends {
        try await friends(person, "DELETE", "/posts" + (post.map { "/" + (try Self.checked($0)) } ?? ""), Self.nothing)
    }
    public func seenFriends(_ person: String) async throws {
        struct Done: Decodable {}
        let _: Done = try await answer("/v1/profiles/\(Self.checked(person))/friends/seen", "POST", [String: String]())
    }
    /// A shared workout becomes one of the person's own.
    public func save(_ person: String, post: String) async throws -> SavedFromFriend {
        try await answer("/v1/profiles/\(Self.checked(person))/friends/save", "POST", ["post": post])
    }
}

public struct SavedFromFriend: Codable, Equatable, Sendable {
    public var workoutId: String
    public var title: String
}
