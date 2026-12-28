import Foundation

/// Somebody whose workouts this phone may see.
public struct Person: Codable, Hashable, Identifiable, Sendable {
    public let key: String
    public let name: String
    /// 0xRRGGBB, bright enough for a dark page.
    public let color: UInt32
    public let canWrite: Bool
    public var id: String { key }

    public init(key: String, name: String, color: UInt32, canWrite: Bool = false) {
        self.key = key; self.name = name; self.color = color; self.canWrite = canWrite
    }
}

public struct Household: Equatable, Sendable {
    public let people: [Person]
    /// The person the key was made for.
    public let owner: Person
    public let calendar: HouseholdCalendar
    /// The server can show what friends in other homes share.
    public let hasFriends: Bool

    public static let palette: [UInt32] = [0x66BBF7, 0xFCA65B, 0x59D7AE, 0xDB92CD, 0x8C9DFA, 0xE2C268]

    public init(people: [Person], owner: Person, zone: TimeZone? = nil, hasFriends: Bool = false) {
        self.people = people; self.owner = owner; self.hasFriends = hasFriends; calendar = HouseholdCalendar(zone: zone ?? .current)
    }

    init(_ me: GymMe, zone: TimeZone?) throws {
        guard me.version == 1 else { throw GymError.unreadable("version \(me.version)") }
        guard Set(me.profiles.map(\.key)).count == me.profiles.count else { throw GymError.unreadable("people") }
        let names = Dictionary(grouping: me.profiles, by: \.name)
        let people = try me.profiles.enumerated().map { index, profile in
            let same = (names[profile.name]?.count ?? 0) > 1
            return Person(key: try GymClient.checked(profile.key), name: same ? "\(profile.name) (\(profile.key))" : profile.name,
                          color: Self.bright(Self.number(profile.color) ?? Self.palette[index % Self.palette.count]),
                          canWrite: profile.canWrite ?? false)
        }
        guard let owner = people.first(where: { $0.key == me.user.profile }) ?? people.first else { throw GymError.notAllowed }
        self.init(people: people, owner: owner, zone: zone, hasFriends: me.friends ?? false)
    }

    static func number(_ color: String?) -> UInt32? {
        guard let color, color.hasPrefix("#"), color.count == 7 else { return nil }
        return UInt32(color.dropFirst(), radix: 16)
    }

    /// Mixes a dark color with white until it reads on black.
    static func bright(_ color: UInt32) -> UInt32 {
        let parts = [16, 8, 0].map { Double((color >> $0) & 0xFF) }
        let light = parts[0] * 0.299 + parts[1] * 0.587 + parts[2] * 0.114
        guard light < 150 else { return color }
        let mix = (150 - light) / (255 - light)
        return parts.reduce(0) { $0 << 8 | UInt32(($1 + (255 - $1) * mix).rounded()) }
    }
}
