import Foundation

/// One household's server, seen through one phone key.
public struct GymClient: Sendable {
    public let address: ServerAddress
    private let key: PhoneKey?
    private let transport: any GymTransport

    public init(address: ServerAddress, key: PhoneKey?, transport: any GymTransport = NetworkTransport()) {
        self.address = address; self.key = key; self.transport = transport
    }

    /// The same server and key over another way.
    public func through(_ transport: any GymTransport) -> GymClient { GymClient(address: address, key: key, transport: transport) }

    // MARK: Reading

    /// The people this key opens, and the calendar they live by. This is also the check of a new address and key.
    public func household() async throws -> Household {
        let me: GymMe
        do { me = try await get("/v1/me") } catch GymError.unreadable, GymError.server { throw GymError.notAGymServer }
        // A server that never looked at the key must not get it stored for it.
        if key != nil, me.user.via != "token" { throw GymError.notAGymServer }
        let status: GymStatus? = try? await get("/v1/status")
        return try Household(me, zone: status?.calendar?.timeZone.flatMap(TimeZone.init(identifier:)))
    }

    public func summary(_ person: String) async throws -> GymSummary { try await get("/v1/profiles/\(Self.checked(person))/summary") }

    public func activities(_ person: String, limit: Int = 50, offset: Int = 0) async throws -> GymActivityPage {
        try await get("/v1/profiles/\(Self.checked(person))/activities", ["limit": min(max(limit, 1), 100), "offset": max(offset, 0)])
    }
    public func activity(_ person: String, id: String) async throws -> GymActivityDetail {
        try await get("/v1/profiles/\(Self.checked(person))/activities/\(Self.checked(id))")
    }

    public func movements() async throws -> [GymMovement] { try await (get("/v1/movements") as GymItems<GymMovement>).items }
    public func movementStats(_ person: String) async throws -> [GymMovementStat] {
        try await (get("/v1/profiles/\(Self.checked(person))/movements") as GymItems<GymMovementStat>).items
    }
    public func movement(_ person: String, id: String, sessions: Int = 30) async throws -> GymMovementDetail {
        try await get("/v1/profiles/\(Self.checked(person))/movements/\(Self.checked(id))", ["limit": min(max(sessions, 1), 100)])
    }

    /// The person's own workouts, the ones built on a phone first.
    public func customWorkouts(_ person: String) async throws -> [GymCustomWorkout] {
        let all = try await (get("/v1/profiles/\(Self.checked(person))/custom-workouts") as GymItems<GymCustomWorkout>).items
        return all.filter { $0.madeHere == true } + all.filter { $0.madeHere != true }
    }
    public func customWorkout(_ person: String, id: String) async throws -> GymCustomWorkoutDetail {
        try await get("/v1/profiles/\(Self.checked(person))/custom-workouts/\(Self.checked(id))")
    }

    /// The planned workouts, or nil on a server that doesn't plan any.
    public func plan(_ person: String) async throws -> GymPlan? {
        do { return try await get("/v1/profiles/\(Self.checked(person))/daily-lift") }
        catch GymError.server(let status, _) where status == 404 || status == 501 { return nil }
    }

    /// A movement's picture, on a server that has one.
    public func picture(_ id: String, points: Int) async throws -> Data {
        let pixels = min(max(points, 8), 400) * 2
        return try await data(for: request("/v1/assets/\(Self.checked(id))", ["w": pixels, "h": pixels]))
    }

    /// Every ride of the people this key opens, newest first. A list that changes while it is read is refused as a whole,
    /// so that half a month never looks like a standing.
    public func rides(for household: Household, now: Date = Date()) async throws -> RideBook {
        var rides: [Ride] = [], seen = Set<String>(), settings = RidePage.Settings()
        var offset = 0, total = 0
        let known = Set(household.people.map(\.key))
        repeat {
            let page: RidePage = try await get("/v1/rides", ["limit": 100, "offset": offset])
            if offset == 0 { total = page.total ?? page.items.count; settings = page.settings ?? settings }
            guard (page.total ?? total) == total, (page.offset ?? offset) == offset,
                  offset + page.items.count <= total, !page.items.isEmpty || offset == total else {
                throw GymError.unreadable("ride list")
            }
            for ride in page.items where known.contains(ride.rider) && ride.counts(at: now) && seen.insert(ride.id).inserted {
                rides.append(ride)
            }
            offset += page.items.count
        } while offset < total
        rides.sort { $0.completedAt > $1.completedAt }
        return RideBook(rides: rides, settings: settings, calendar: household.calendar)
    }

    // MARK: Changing

    public func create(_ person: String, _ draft: WorkoutDraft) async throws -> GymCreated {
        try await answer("/v1/profiles/\(Self.checked(person))/custom-workouts", "POST", draft.request)
    }
    public func delete(_ person: String, workout: String) async throws {
        var request = try self.request("/v1/profiles/\(Self.checked(person))/custom-workouts/\(Self.checked(workout))")
        request.httpMethod = "DELETE"
        _ = try await data(for: request)
    }

    // MARK: The wire

    /// Names from the server go into paths, so they may only hold what a name needs.
    static func checked(_ name: String) throws -> String {
        guard !name.isEmpty, name.count <= 128, name.unicodeScalars.allSatisfy({
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "_" || $0 == "-"
        }) else { throw GymError.unreadable("name") }
        return name
    }

    func request(_ path: String, _ query: [String: Int] = [:]) throws -> URLRequest {
        guard var parts = URLComponents(url: address.url, resolvingAgainstBaseURL: false) else { throw GymError.badAddress }
        parts.path += path
        if !query.isEmpty { parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: String($0.value)) } }
        guard let url = parts.url else { throw GymError.badAddress }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let key { request.setValue("Bearer " + key.text, forHTTPHeaderField: "Authorization") }
        return request
    }

    private func get<T: Decodable>(_ path: String, _ query: [String: Int] = [:]) async throws -> T {
        try Self.read(await data(for: request(path, query)))
    }

    /// A request that may change something, with a body or without one.
    func answer<T: Decodable>(_ path: String, _ method: String, _ body: (some Encodable)?) async throws -> T {
        var request = try self.request(path)
        request.httpMethod = method
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        return try Self.read(await data(for: request))
    }

    private struct Refusal: Decodable { var error: String }

    private func data(for request: URLRequest) async throws -> Data {
        let answer: (data: Data, status: Int)
        do { answer = try await transport.answer(to: request) } catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch { throw GymError.transport(error) }
        guard (200..<300).contains(answer.status) else {
            let message = (try? JSONDecoder().decode(Refusal.self, from: answer.data))?.error ?? ""
            throw GymError.status(answer.status, message: message)
        }
        return answer.data
    }

    static func read<T: Decodable>(_ data: Data) throws -> T {
        do { return try GymDates.decoder.decode(T.self, from: data) }
        catch let DecodingError.keyNotFound(key, _) { throw GymError.unreadable("no \(key.stringValue)") }
        catch let DecodingError.typeMismatch(_, context) { throw GymError.unreadable(context.codingPath.last?.stringValue ?? "type") }
        catch let DecodingError.valueNotFound(_, context) { throw GymError.unreadable(context.codingPath.last?.stringValue ?? "value") }
        catch let DecodingError.dataCorrupted(context) { throw GymError.unreadable(context.codingPath.last?.stringValue ?? "not JSON") }
        catch { throw GymError.unreadable("answer") }
    }
}
