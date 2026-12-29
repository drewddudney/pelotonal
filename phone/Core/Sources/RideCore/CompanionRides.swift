import Foundation

/// A v2 companion reports whether each profile has a workout in progress.
/// Absence or an unreachable backend is unknown, never evidence of an end.
public struct GymStatus: Decodable, Sendable {
    public struct Profile: Decodable, Sendable {
        public let key: String
        public let openWorkout: Bool?
        public let openWorkoutSource: String?
    }
    public let ok: Bool
    public let profiles: [Profile]

    public func lifting(profile key: String) -> Bool? {
        let matches = profiles.filter { $0.key == key }
        guard ok, matches.count == 1, let entry = matches.first, entry.openWorkoutSource == "backend" else { return nil }
        return entry.openWorkout
    }
}

/// Optional mobile ride feed on the same authenticated origin as /v1/me.
/// The feed uses profile keys, never display names. A partial page is not a
/// leaderboard and must not replace the previous complete snapshot.
public struct CompanionRides: Sendable {
    public let rides: [HouseholdRide]
    public let settings: HouseholdSettings
    /// The server sends the race itself, so it also takes the riders' months for it.
    public let raceIsShared: Bool

    init(rides: [HouseholdRide], _ sent: Page.Settings?, for directory: HouseholdDirectory) {
        self.rides = rides
        var settings = (sent ?? .init()).resolve(for: directory.riders)
        // The household this build came with has rules of its own until its server sends settings.
        if sent == nil { (settings.race, settings.club) = (directory.ownRace, directory.ownClub) }
        self.settings = settings
        raceIsShared = sent?.race != nil
    }

    struct Page: Decodable {
        struct Settings: Decodable {
            struct Fund: Decodable { let name: String?, target: Int64? }
            /// Somebody's month by the red Move ring; `at` is when their iPhone counted it, in ms.
            struct Move: Decodable { let rider: String, month: String, calories: Int64, at: Int64 }
            var goalMinutes: [String: Lenient<Int64>]?
            var race: RaceRules?
            var move: [Lenient<Move>]?
            var funds: [String: Lenient<Fund>]?
            var club: HouseholdClub?

            private enum Keys: String, CodingKey { case goalMinutes, race, move, funds, club }
            init() {}
            /// One setting this version can't read must not cost anybody their rides or the other settings.
            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: Keys.self)
                goalMinutes = try? fields.decode([String: Lenient<Int64>].self, forKey: .goalMinutes)
                race = try? fields.decode(RaceRules.self, forKey: .race)
                move = try? fields.decode([Lenient<Move>].self, forKey: .move)
                funds = try? fields.decode([String: Lenient<Fund>].self, forKey: .funds)
                club = try? fields.decode(HouseholdClub.self, forKey: .club)
            }

            func resolve(for roster: [Rider]) -> HouseholdSettings {
                var settings = HouseholdSettings()
                settings.participants = roster
                settings.race = race ?? .off
                settings.club = club
                settings.move = MoveMonths((move ?? []).compactMap { row in
                    guard let row = row.value, let rider = roster.first(where: { $0.profileKey == row.rider }) else { return nil }
                    return .init(rider: rider, month: row.month, calories: row.calories, read: Date(timeIntervalSince1970: Double(row.at) / 1000))
                })
                for rider in roster {
                    settings.goalMinutes[rider] = goalMinutes?[rider.profileKey]?.value.flatMap { (1...10_080).contains($0) ? $0 : nil }
                    guard settings.race.hasPrizes, let fund = funds?[rider.profileKey]?.value else { continue }
                    let name = fund.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    settings.fundName[rider] = name.isEmpty ? nil : String(name.prefix(60))
                    settings.fundTarget[rider] = fund.target.flatMap { (1...1_000_000).contains($0) ? $0 : nil }
                }
                return settings
            }
        }

        struct Item: Decodable {
            let id: String
            let rider: String
            let completedAt: Date
            let durationMs: Int64
            var measuredMs: Int64?
            var workJoules: Double?
            var distanceMeters: Double?
            var averageCadence: Double?
            var maxWatts: Double?
            var averageHeart: Int?
            var maxHeart: Int?
            var zoneMs: [Int64]?
            var zoneMax: Int?
            var mode: String?
            var title: String?
            var classURL: String?
            /// The ride's chart is on the server too.
            var trace: Bool?
            /// What a ride without a pulse is worth, in hundredths of a point.
            var pointEstimate: Int64?

            func ride(for owner: Rider) -> HouseholdRide {
                HouseholdRide(id: id, rider: owner, mode: mode ?? "free", title: title ?? "Free ride",
                              classURL: classURL, completedAt: completedAt, durationMs: durationMs,
                              measuredMs: measuredMs ?? 0, workJoules: workJoules ?? 0,
                              distanceMeters: distanceMeters ?? 0, averageCadence: averageCadence ?? 0,
                              maxWatts: maxWatts ?? 0, averageHeart: averageHeart, maxHeart: maxHeart, zoneMs: zoneMs, zoneMax: zoneMax,
                              estimatedPoints: pointEstimate, trace: trace)
            }
        }
        var settings: Settings?
        var total: Int?
        var offset: Int?
        let items: [Item]
    }
}

public extension HomeGymClient {
    func status() async throws -> GymStatus { try await get("/v1/status") }

    func rideFeed(for directory: HouseholdDirectory) async throws -> CompanionRides {
        guard accessID == directory.accessID, try CompanionAddress(baseURL.absoluteString).scope == directory.scope else {
            throw HomeGymError.badAddress
        }
        let roster = directory.riders
        let authorized = Dictionary(uniqueKeysWithValues: roster.map { ($0.profileKey, $0) })
        var config: CompanionRides.Page.Settings?
        var rides: [HouseholdRide] = []
        var seen = Set<String>()
        var offset = 0
        var total: Int?
        let pageSize = 100
        let now = Date()
        repeat {
            try Task.checkCancellation()
            let page: CompanionRides.Page = try await get("/v1/rides", query: [
                URLQueryItem(name: "limit", value: String(pageSize)), URLQueryItem(name: "offset", value: String(offset))
            ])
            if offset == 0 {
                total = page.total
                config = page.settings
            }
            // A full page without a total is ambiguous. Never publish a
            // partial competition, a repeated page or a drifting total.
            guard page.items.count <= pageSize, page.total == total,
                  (page.offset ?? 0) == offset,
                  total.map({ $0 >= offset + page.items.count && ($0 == offset || !page.items.isEmpty) })
                    ?? (page.items.count < pageSize) else {
                throw HomeGymError.decoding("Incomplete or changing ride history")
            }
            for item in page.items {
                guard let owner = authorized[item.rider] else { continue }
                let ride = item.ride(for: owner)
                guard ride.countable(now: now), seen.insert(item.id).inserted else { continue }
                rides.append(ride)
            }
            offset += page.items.count
        } while offset < (total ?? 0)
        rides.sort { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        return CompanionRides(rides: rides, config, for: directory)
    }

    /// The race as the home has it now and everybody's Move months, without the rides.
    func race(for directory: HouseholdDirectory) async throws -> CompanionRides {
        guard accessID == directory.accessID, try CompanionAddress(baseURL.absoluteString).scope == directory.scope else {
            throw HomeGymError.badAddress
        }
        let page: CompanionRides.Page = try await get("/v1/rides", query: [URLQueryItem(name: "limit", value: "1"), URLQueryItem(name: "offset", value: "0")])
        return CompanionRides(rides: [], page.settings, for: directory)
    }

    /// One ride's chart, as the bike packed it (TraceCodec). Nil when the server has none for this ride.
    func trace(ride id: String) async throws -> Data? {
        struct Answer: Decodable { let trace: String }
        do {
            let answer: Answer = try await get("/v1/rides/\(Self.checked(id))/trace")
            return Data(base64Encoded: answer.trace)
        } catch let error as HomeGymError {
            if case .server(status: 404, _) = error { return nil }
            throw error
        }
    }

    /// This phone's owner's month on the red Move ring, for a race that goes by it. False: the server has a newer reading, or
    /// its race has just gone over to something else. Neither is a mistake.
    @discardableResult
    func share(_ total: MoveMonths.Total) async throws -> Bool {
        struct Body: Encodable { let month: String, calories: Int64, at: Int64 }
        struct Answer: Decodable { let kept: Bool }
        let body = Body(month: total.month, calories: total.calories, at: Challenges.ms(total.read))
        do {
            let answer: Answer = try await answer("/v1/profiles/\(Self.checked(total.rider.profileKey))/move", method: "PUT", body: body)
            return answer.kept
        } catch HomeGymError.server(status: 409, _) { return false }
    }
}
