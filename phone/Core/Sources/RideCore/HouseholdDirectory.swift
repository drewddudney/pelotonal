import CryptoKit
import Foundation

/// The address is part of the identity. A profile named "alex" on two servers
/// must never share history, a Watch assignment or a Health export checkpoint.
public struct CompanionAddress: Equatable, Sendable {
    public static let serverKey = "homegymServer"
    public static let accessKey = "homegym.access.id"

    /// An app that was set up before it saved the address had only the one this build came with.
    public static func stored(in defaults: UserDefaults = .standard) -> String? {
        if let saved = defaults.string(forKey: serverKey) { return saved }
        guard defaults.bool(forKey: "profileChosen"),
              let id = defaults.string(forKey: "rider"), Rider(rawValue: id) != nil else { return nil }
        return HouseholdSeed.current?.servers.first
    }

    public let url: URL
    public let scope: String

    /// As people type it, with or without "https://".
    public init(typed text: String) throws {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains(where: \.isWhitespace) else { throw HomeGymError.badAddress }
        let local = ["localhost", "127.0.0.1", "[::1]"].contains { text == $0 || text.hasPrefix($0 + ":") || text.hasPrefix($0 + "/") }
        try self.init(text.contains("://") ? text : (local ? "http://" : "https://") + text)
    }

    public init(_ address: String) throws {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: text), let host = parts.host?.lowercased(),
              !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil,
              let scheme = parts.scheme?.lowercased(),
              scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host)),
              parts.port.map({ (1...65535).contains($0) }) ?? true,
              !parts.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
        else { throw HomeGymError.badAddress }
        parts.host = host
        parts.scheme = scheme
        if parts.port == (scheme == "https" ? 443 : 80) { parts.port = nil }
        while parts.path.last == "/" { parts.path.removeLast() }
        guard let url = parts.url else { throw HomeGymError.badAddress }
        self.url = url
        scope = SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

/// An immutable identity with the display information needed offline by the Watch,
/// widgets and Screen Time extensions. Only the stable ID participates in equality.
/// A display-name change must not create a new owner or invalidate an old pairing.
public struct Rider: Identifiable, Hashable, Codable, Sendable {
    struct Member: Codable, Equatable, Sendable {
        let id: String
        let key: String
        let name: String
        let color: UInt32
        let bikeSlot: UInt8?
        let tonalSlot: UInt8?
    }

    let member: Member
    let peer: Member?
    public var id: String { member.id }
    public var rawValue: String { id }
    public var name: String { member.name }
    public var profileKey: String { member.key }
    public var color: UInt32 { member.color }
    public var bikeSlot: UInt8? { member.bikeSlot }
    public var tonalSlot: UInt8? { member.tonalSlot }
    public var isAssigned: Bool { !profileKey.isEmpty }
    /// One of the people this build came with. What the app keeps for them has no server in its name.
    public var isSeeded: Bool { HouseholdSeed.current?.members.contains(self) == true }
    public var partner: Rider { peer.map { Rider($0, peer: member) } ?? .unassigned }
    public var hasPartner: Bool { peer != nil }
    public var pair: [Rider] { hasPartner ? [self, partner] : [self] }

    static func color(_ hex: String?) -> UInt32? {
        let digits = hex?.trimmingCharacters(in: CharacterSet(charactersIn: "#")) ?? ""
        return digits.count == 6 ? UInt32(digits, radix: 16) : nil
    }

    /// Colors supplied by a household must remain legible on the apps' dark backgrounds.
    public var foregroundRGB: UInt32 { adjustedColor(fill: false) }
    public var avatarRGB: UInt32 { adjustedColor(fill: true) }

    private func adjustedColor(fill: Bool) -> UInt32 {
        let r = Double(color >> 16 & 255), g = Double(color >> 8 & 255), b = Double(color & 255)
        let luma = 0.213 * r + 0.715 * g + 0.072 * b
        let mix = fill ? max(0, 1 - 100 / max(luma, 1)) : max(0, (155 - luma) / max(255 - luma, 1))
        func adjusted(_ channel: Double) -> UInt32 {
            UInt32((channel * (1 - mix) + (fill ? 0 : 255) * mix).rounded())
        }
        return adjusted(r) << 16 | adjusted(g) << 8 | adjusted(b)
    }

    /// Neutral examples for WidgetKit's gallery. They never represent a real profile.
    public static let gallery: [Rider] = {
        let first = Member(id: "example.1", key: "one", name: "Alex", color: 0x4AA3FF, bikeSlot: nil, tonalSlot: nil)
        let second = Member(id: "example.2", key: "two", name: "Sam", color: 0xFF9A3D, bikeSlot: nil, tonalSlot: nil)
        return [Rider(first, peer: second), Rider(second, peer: first)]
    }()

    /// A placeholder with no network identity, hardware mapping or permissions.
    public static let unassigned = Rider(Member(id: "", key: "", name: "Partner", color: 0x85A4BD, bikeSlot: nil, tonalSlot: nil))

    init(_ member: Member, peer: Member? = nil) {
        self.member = member
        self.peer = peer
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// A plain id, as this app saved it before it had a directory: only the people this build came with have one.
    /// Any other id only resolves against an authorized directory.
    public init?(rawValue: String) {
        guard let old = HouseholdSeed.current?.members.first(where: { $0.id == rawValue }) else { return nil }
        self = old
    }

    private enum CodingKeys: String, CodingKey { case member, peer }

    public init(from decoder: Decoder) throws {
        if let text = try? decoder.singleValueContainer().decode(String.self), let old = Rider(rawValue: text) {
            self = old
            return
        }
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let member = try fields.decode(Member.self, forKey: .member)
        let peer = try fields.decodeIfPresent(Member.self, forKey: .peer)
        for item in [member, peer].compactMap({ $0 }) {
            guard item.id.utf8.count <= 196, !item.id.contains("/"), !item.id.contains("\\"),
                  item.bikeSlot.map({ $0 < 2 }) ?? true, item.tonalSlot.map({ $0 < 2 }) ?? true
            else { throw HomeGymError.invalidIdentifier }
        }
        self.init(member, peer: peer)
    }

    public func encode(to encoder: Encoder) throws {
        // Keep existing Screen Time, workout and complication records interoperable on upgrade.
        if let old = HouseholdSeed.current?.members.first(where: { $0.id == id }), member == old.member, peer == old.peer {
            var value = encoder.singleValueContainer()
            try value.encode(id)
        } else {
            var fields = encoder.container(keyedBy: CodingKeys.self)
            try fields.encode(member, forKey: .member)
            try fields.encodeIfPresent(peer, forKey: .peer)
        }
    }
}

/// An ordered, permission-filtered roster from GET /v1/me. Array order, capitalization
/// and display names are never used to assign Bluetooth wearers.
public struct HouseholdDirectory: Codable, Equatable, Sendable {
    public let scope: String
    public let accessID: UUID?
    private var members: [Rider.Member]
    public let suggestedID: String?
    /// Its rides, their charts and the race come from the build's own iCloud container, as long as its server has no ride feed.
    public let ridesFromCloud: Bool
    public let coachAddress: String?
    /// What the household calls its coach; nil without one.
    public let coachName: String?
    public let hasRideFeed: Bool
    /// The home's own time zone, where its server names one.
    public let timeZone: String?
    public static let cacheKey = "homegym.directory.v1"

    /// `ridesFromCloud` keeps the name it was first saved under.
    private enum CodingKeys: String, CodingKey {
        case scope, accessID, members, suggestedID, coachAddress, coachName, hasRideFeed, timeZone
        case ridesFromCloud = "usesLegacyBike"
    }

    public var riders: [Rider] {
        members.map { member in
            let peer = members.count == 2 ? members.first { $0.id != member.id } : nil
            return Rider(member, peer: peer)
        }
    }

    /// The coach is reached through this household's own server.
    public var hasServerCoach: Bool { coachAddress != nil && coachAddress != HouseholdSeed.current?.coachAddress }

    /// The household this build came with, on its own server: what the app keeps for it has no server in its name, and its
    /// people's older devices still talk through the build's iCloud container.
    public var isOwn: Bool {
        accessID == nil && HouseholdSeed.current?.owns(scope: scope) == true && riders.contains(where: \.isSeeded)
    }
    /// The race's rules for a household whose server doesn't send any.
    public var ownRace: RaceRules { isOwn ? HouseholdSeed.current?.race(for: riders) ?? .off : .off }
    public var ownClub: HouseholdClub? { isOwn ? HouseholdSeed.current?.club : nil }

    public func rider(id: String?) -> Rider? { riders.first { $0.id == id } }
    public func rider(key: String?) -> Rider? { riders.first { $0.profileKey == key } }

    public init(account: GymMe, address: CompanionAddress, accessID: UUID? = nil) throws {
        scope = address.scope
        self.accessID = accessID
        let seed = HouseholdSeed.current.flatMap { $0.owns(address) ? $0 : nil }
        let profiles = account.profiles
        guard account.version == 1, Set(profiles.map(\.key)).count == profiles.count else {
            throw HomeGymError.decoding("Invalid profile directory")
        }
        let palette: [UInt32] = [0x66BBF7, 0xFCA65B, 0x59D7AE, 0xDB92CD, 0x8C9DFA, 0xE2C268]
        var result: [Rider.Member] = []
        let names = profiles.map { profile in
            let name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? profile.key : name
        }
        let counts = names.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        for (index, profile) in profiles.enumerated() {
            let key = try HomeGymClient.checked(profile.key)
            let old = seed?.member(key: key, icloud: profile.icloud)
            let name = names[index]
            let label = counts[name, default: 0] > 1 ? "\(name) (\(key))" : name
            let color = Rider.color(profile.color ?? profile.displayColor)
            let bike = profile.bikeSlot ?? profile.watchSlot ?? old?.bikeSlot
            let tonal = profile.tonalSlot ?? profile.watchSlot ?? old?.tonalSlot
            guard bike.map({ $0 < 2 }) ?? true, tonal.map({ $0 < 2 }) ?? true else {
                throw HomeGymError.decoding("Unknown equipment slot")
            }
            let identity = old?.id ?? "hg.\(address.scope).\(key)"
            result.append(Rider.Member(id: identity, key: key, name: label,
                                       color: color ?? old?.color ?? palette[index % palette.count],
                                       bikeSlot: bike, tonalSlot: tonal))
        }
        try Self.checkSlots(result)
        members = result
        suggestedID = result.first { $0.key == account.user.profile }?.id
        hasRideFeed = account.rideFeed == true
        timeZone = account.timeZone.flatMap { TimeZone(identifier: $0) == nil ? nil : $0 }
        ridesFromCloud = seed != nil && accessID == nil && !hasRideFeed
            && result.contains { member in seed?.members.contains { $0.id == member.id } == true }
        // The coach behind this server, else one it advertises on its own origin. Other hosts require explicit setup.
        if let coach = account.coach, coach.path.hasPrefix("/"), !coach.path.hasPrefix("//"),
           let own = try? CompanionAddress(address.url.absoluteString + coach.path) {
            coachAddress = own.url.absoluteString
            let name = coach.name.trimmingCharacters(in: .whitespacesAndNewlines)
            coachName = name.isEmpty ? nil : String(name.prefix(24))
        } else if let text = account.coachURL, let coach = try? CompanionAddress(text),
           coach.url.host == address.url.host, coach.url.port == address.url.port, coach.url.scheme == address.url.scheme {
            coachAddress = coach.url.absoluteString
            coachName = nil
        } else {
            let own = accessID == nil && !profiles.isEmpty ? seed : nil
            coachAddress = own?.coachAddress
            coachName = own?.coachName
        }
    }

    private static func checkSlots(_ members: [Rider.Member]) throws {
        for slots in [members.compactMap(\.bikeSlot), members.compactMap(\.tonalSlot)] {
            guard slots.count == Set(slots).count else { throw HomeGymError.decoding("Duplicate equipment slot") }
        }
    }

    // Keep just the old server's opaque scope until a replacement connects.
    // That gives an offline Watch an explicit empty roster on its next sync.
    private static let disconnectedKey = "homegym.disconnected.scope"

    private init(disconnected scope: String) {
        self.scope = scope
        accessID = nil
        members = []
        suggestedID = nil
        ridesFromCloud = false
        coachAddress = nil
        coachName = nil
        hasRideFeed = false
        timeZone = nil
    }

    /// For a Watch whose iPhone has no gym: the machines know its wearer only by the place it takes, the first or the second.
    public static let places: HouseholdDirectory = {
        var directory = Self(disconnected: "places")
        directory.members = [Rider.Member(id: "place.1", key: "place-1", name: "Watch 1", color: 0x50A5FF, bikeSlot: 0, tonalSlot: 0),
                             Rider.Member(id: "place.2", key: "place-2", name: "Watch 2", color: 0xFFA416, bikeSlot: 1, tonalSlot: 1)]
        return directory
    }()
    public var isPlaces: Bool { scope == Self.places.scope }

    public static func disconnected(in defaults: UserDefaults = .standard) -> Self? {
        guard CompanionAddress.stored(in: defaults) == nil,
              let scope = defaults.string(forKey: disconnectedKey) else { return nil }
        return Self(disconnected: scope)
    }

    /// Call after the saved credential has been removed. Workouts, classes,
    /// Screen Time balances and partner pairings have separate lifetimes.
    public static func disconnect(from address: CompanionAddress, in defaults: UserDefaults = .standard) -> Self {
        defaults.set(address.scope, forKey: disconnectedKey)
        for key in [CompanionAddress.accessKey, CompanionAddress.serverKey, cacheKey,
                    "rider", "profileChosen", "watch.owner", WatchProfile.selectionKey] {
            defaults.removeObject(forKey: key)
        }
        return Self(disconnected: address.scope)
    }

    public static func cached(in defaults: UserDefaults = .standard) -> Self? {
        guard let data = defaults.data(forKey: cacheKey),
              let value = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        // The Watch has a paired account context instead of a server URL.
        // An explicit server always wins over any older pairing information.
        #if os(watchOS)
        if defaults.object(forKey: CompanionAddress.serverKey) == nil {
            guard let payload = defaults.data(forKey: WatchProfile.contextKey),
                  let profile = try? JSONDecoder().decode(WatchProfile.self, from: payload),
                  profile.directory == value else { return nil }
            return value
        }
        #endif
        guard let text = CompanionAddress.stored(in: defaults),
              let address = try? CompanionAddress(text), address.scope == value.scope,
              value.accessID?.uuidString == defaults.string(forKey: CompanionAddress.accessKey) else { return nil }
        return value
    }

    public func save(in defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.cacheKey)
        defaults.removeObject(forKey: Self.disconnectedKey)
    }

    /// Only used for an in-place upgrade before the app has received its first directory.
    public static func savedRider(_ key: String, in defaults: UserDefaults = .standard) -> Rider? {
        guard let id = defaults.string(forKey: key) else { return nil }
        if defaults.data(forKey: cacheKey) != nil { return cached(in: defaults)?.rider(id: id) }
        #if os(watchOS)
        if defaults.object(forKey: CompanionAddress.serverKey) == nil {
            guard defaults.object(forKey: WatchProfile.contextKey) == nil else { return nil }
            return Rider(rawValue: id)
        }
        #endif
        guard let text = CompanionAddress.stored(in: defaults),
              let address = try? CompanionAddress(text), HouseholdSeed.current?.owns(address) == true else { return nil }
        return Rider(rawValue: id)
    }
}

extension HouseholdDirectory {
    /// Everything about a household but its looks: whose server and access it is, the people with their rights to the
    /// machines, and where their data comes from. Two directories with the same footing differ in names or colors only,
    /// and a new color must not cost anybody the page they have open.
    public struct Footing: Hashable, Sendable {
        fileprivate struct Seat: Hashable, Sendable {
            let id: String
            let key: String
            let bikeSlot: UInt8?
            let tonalSlot: UInt8?
        }
        fileprivate let seats: [Seat]
        private let scope: String
        private let accessID: UUID?
        private let suggestedID: String?
        private let ridesFromCloud: Bool
        private let coachAddress: String?
        private let hasRideFeed: Bool
        private let timeZone: String?

        fileprivate init(_ directory: HouseholdDirectory, seats: [Seat]) {
            self.seats = seats
            scope = directory.scope
            accessID = directory.accessID
            suggestedID = directory.suggestedID
            ridesFromCloud = directory.ridesFromCloud
            coachAddress = directory.coachAddress
            hasRideFeed = directory.hasRideFeed
            timeZone = directory.timeZone
        }
    }

    public var footing: Footing {
        Footing(self, seats: members.map { .init(id: $0.id, key: $0.key, bikeSlot: $0.bikeSlot, tonalSlot: $0.tonalSlot) })
    }

    /// The same people with the same access, one of them in a new color or under a new name. The app then shows the
    /// new looks where it stands instead of starting over.
    public func onlyLooksDiffer(from other: HouseholdDirectory) -> Bool {
        self != other && !members.isEmpty && footing == other.footing
    }
}

/// Compact lookups shared by both Bluetooth clients. Build once per directory,
/// not once per live update. Unknown slots are never mapped to the first rider.
public struct EquipmentRoster: Sendable {
    private let bikes: [UInt8: Rider]
    private let masks: [Set<Rider>]

    public init(_ riders: [Rider]) {
        let bikeGroups = Dictionary(grouping: riders.filter { $0.bikeSlot != nil }, by: { $0.bikeSlot! })
        bikes = bikeGroups.compactMapValues { $0.count == 1 ? $0.first : nil }
        let tonalGroups = Dictionary(grouping: riders.filter { $0.tonalSlot != nil }, by: { $0.tonalSlot! })
        masks = (0..<4).map { bits in
            Set(tonalGroups.compactMap { slot, group in
                group.count == 1 && bits & (1 << Int(slot)) != 0 ? group.first : nil
            })
        }
    }

    public static let empty = EquipmentRoster([])
    public func bike(_ slot: UInt8) -> Rider? { bikes[slot] }
    public func tonal(_ bits: UInt8) -> Set<Rider> { masks[Int(bits & 3)] }
}
