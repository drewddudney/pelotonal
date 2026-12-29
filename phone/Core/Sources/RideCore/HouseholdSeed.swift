import Foundation
import os

/// What a build with a household of its own brings along: how its people and their records were known before their server
/// said so itself. It is one file beside the project that git ignores (Private/README.md). Without it there is no such
/// household, and nothing here applies.
public struct HouseholdSeed: Decodable, Sendable {
    /// The addresses of this household's server. An app that was set up before it saved one uses the first.
    public let servers: [String]
    public let timeZone: String?
    public let coachAddress: String?
    public let coachName: String?
    /// Known by the plain ids that this app has saved, on this phone and in iCloud, since before servers had their own.
    public let members: [Rider]
    /// By which rules this household raced, as long as its server doesn't say.
    public let race: RaceRules
    public let club: HouseholdClub?
    /// A word in the name of the game that has a picture of its own in this build.
    let picturedGame: String?
    /// The key a person has on the server, now or later, and their id here.
    private let ids: [String: String]

    var zone: TimeZone? { timeZone.flatMap(TimeZone.init(identifier:)) }
    func owns(_ address: CompanionAddress) -> Bool { servers.contains { (try? CompanionAddress($0))?.scope == address.scope } }
    func owns(scope: String) -> Bool { servers.contains { (try? CompanionAddress($0))?.scope == scope } }
    func member(key: String, icloud: String?) -> Rider? {
        let id = ids[key] ?? icloud
        return members.first { $0.id == id }
    }
    /// The race's rules with the keys these people have on their server today.
    func race(for riders: [Rider]) -> RaceRules {
        race.rekeyed { key in
            guard let id = ids[key] else { return key }
            return riders.first { $0.id == id }?.profileKey ?? key
        }
    }

    private struct File: Decodable {
        struct Coach: Decodable { let name: String?, address: String }
        struct Person: Decodable { let id: String, name: String, keys: [String], color: String?, bikeSlot: UInt8?, tonalSlot: UInt8? }
        let servers: [String]
        let timeZone: String?
        let coach: Coach?
        let people: [Person]
        let race: RaceRules?
        let club: HouseholdClub?
        let picturedGame: String?
    }

    public init(from decoder: Decoder) throws {
        let file = try File(from: decoder)
        let members = file.people.map { person in
            Rider.Member(id: person.id, key: person.keys.first ?? person.id, name: person.name,
                         color: Rider.color(person.color) ?? Rider.unassigned.color, bikeSlot: person.bikeSlot, tonalSlot: person.tonalSlot)
        }
        servers = file.servers
        timeZone = file.timeZone
        coachAddress = file.coach?.address
        coachName = file.coach?.name
        self.members = members.map { member in Rider(member, peer: members.count == 2 ? members.first { $0.id != member.id } : nil) }
        race = file.race ?? .off
        club = file.club
        picturedGame = file.picturedGame?.lowercased()
        ids = Dictionary(file.people.flatMap { person in person.keys.map { ($0, person.id) } }, uniquingKeysWith: { first, _ in first })
    }

    private static let loaded = OSAllocatedUnfairLock<HouseholdSeed?>(initialState: bundled())
    /// Nil in every published build.
    public static var current: HouseholdSeed? { loaded.withLock { $0 } }
    /// Tests bring their own.
    static func use(_ seed: HouseholdSeed?) { loaded.withLock { $0 = seed } }

    private static func bundled() -> HouseholdSeed? {
        guard let url = Bundle.main.url(forResource: "Household", withExtension: "json"), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(HouseholdSeed.self, from: data)
    }
}

/// The gym or studio whose classes this household books, with a page to book them on.
public struct HouseholdClub: Codable, Equatable, Sendable {
    public let name: String
    public let url: URL

    public init?(name: String, url: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 80, let url = URL(string: url), url.scheme?.lowercased() == "https", url.host?.isEmpty == false,
              url.user == nil, url.password == nil else { return nil }
        (self.name, self.url) = (name, url)
    }

    private enum Keys: String, CodingKey { case name, url }
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Keys.self)
        guard let club = try Self(name: fields.decode(String.self, forKey: .name), url: fields.decode(String.self, forKey: .url)) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a club's page"))
        }
        self = club
    }
    public func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: Keys.self)
        try fields.encode(name, forKey: .name)
        try fields.encode(url.absoluteString, forKey: .url)
    }
}
