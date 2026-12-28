import Foundation
import GymCore
import Network

/// Everything the pages show of one gym. It shows what this phone saved first, then what the server says.
@MainActor @Observable
final class GymStore {
    /// One person's side of the trainer.
    struct Lifting: Equatable {
        var summary: GymSummary?
        /// Newest first, as many as were read so far.
        var lifts: [GymActivity] = []
        var liftCount: Int?
        var workouts: [GymCustomWorkout]?
        /// Today's planned workout, on a server that plans.
        var today: String?
    }

    private(set) var household: Household
    private(set) var person: Person
    private(set) var movements: [GymMovement] = []
    private(set) var movement: [String: GymMovement] = [:]
    private(set) var book: RideBook?
    private(set) var race: Race?
    private(set) var challenges: Challenges?
    /// Why the last try didn't work, or nil after one that did.
    private(set) var error: GymError?
    private(set) var updated: Date?
    private(set) var loading = false

    var isDemo: Bool { client.address == DemoGym.address }
    var address: ServerAddress { client.address }
    var calendar: HouseholdCalendar { household.calendar }
    var lifting: Lifting { byPerson[person.key] ?? Lifting() }
    var month: RaceMonth? { race?.current }
    /// Whether the person shown can have friends in other homes: the server knows how, and this phone may change something.
    var hasFriends: Bool { household.hasFriends && person.canWrite }
    var friends: GymFriends? { hasFriends ? friendsByPerson[person.key] : nil }
    var todaysWorkout: GymCustomWorkout? { lifting.today.flatMap { id in lifting.workouts?.first { $0.workoutId == id } } }

    private let client: GymClient
    private let saved: GymClient?
    private var byPerson: [String: Lifting] = [:]
    private var running: (person: String, task: Task<Void, Never>)?
    private var workoutChanges = 0
    private var friendsByPerson: [String: GymFriends] = [:]
    private var friendsChanges = 0
    private var started = false
    private static func chosen(_ address: ServerAddress) -> String { "person-" + address.folderName }

    init(client: GymClient, saved: GymClient?, household: Household) {
        self.client = client; self.saved = saved; self.household = household
        person = household.owner
        if let key = UserDefaults.standard.string(forKey: Self.chosen(client.address)), let last = household.people.first(where: { $0.key == key }) { person = last }
    }

    static func forgetPerson(at address: ServerAddress) { UserDefaults.standard.removeObject(forKey: chosen(address)) }

    // MARK: Reading

    func start() async {
        guard !started else { return }
        started = true
        if let saved { await load(from: saved, isSaved: true) }
        await refresh()
    }

    func refresh() async {
        let key = person.key
        if let running, running.person == key { return await running.task.value }
        running?.task.cancel()
        let task = Task { await load(from: client, isSaved: false) }
        running = (key, task)
        loading = true
        await task.value
        if running?.task == task { running = nil; loading = false }
    }

    func stop() async {
        running?.task.cancel()
        await running?.task.value
    }

    func refresh(ifOlderThan seconds: Double) async {
        guard started else { return }
        if let updated, error == nil, Date().timeIntervalSince(updated) < seconds { return }
        await refresh()
    }

    /// Tries again on its own while the reason may pass.
    func keepTrying() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(20))
            if error?.passes == true, !Task.isCancelled { await refresh() }
        }
    }
    func watchNetwork() async {
        for await path in NWPathMonitor() where path.status == .satisfied && error?.passes == true { await refresh() }
    }

    func show(_ next: Person) async {
        guard next != person else { return }
        person = next
        UserDefaults.standard.set(next.key, forKey: Self.chosen(address))
        if let saved, byPerson[next.key] == nil { await load(from: saved, isSaved: true) }
        await refresh()
    }

    /// One request of several: its error waits until the others are done.
    private nonisolated static func ask<T: Sendable>(_ work: @Sendable () async throws -> T) async -> Result<T, any Error> {
        do { return .success(try await work()) } catch { return .failure(error) }
    }

    private func load(from client: GymClient, isSaved: Bool) async {
        var problem: GymError?
        func take<T>(_ answer: Result<T, any Error>) -> T? {
            switch answer {
            case .success(let value): return value
            case .failure(let error): problem = problem ?? error as? GymError; return nil
            }
        }
        // The people come first: when even that fails, six more requests would only fail as slowly.
        guard let now = take(await Self.ask { try await client.household() }) else {
            if !isSaved, !Task.isCancelled { error = problem }
            return
        }
        if now != household {
            household = now
            person = now.people.first { $0.key == person.key } ?? now.owner
        }
        let key = person.key, changes = workoutChanges, known = movements, asksFriends = hasFriends, oldFriends = friendsChanges
        async let moves = Self.ask { known.isEmpty ? try await client.movements() : known }
        async let summary = Self.ask { try await client.summary(key) }
        async let page = Self.ask { try await client.activities(key) }
        async let workouts = Self.ask { try await client.customWorkouts(key) }
        async let plan = Self.ask { try await client.plan(key) }
        async let rides = Self.ask { try await client.rides(for: now) }
        async let friends = asksFriends ? try? await client.friends(key) : nil           // their own page says what is wrong with them

        let newMoves = take(await moves), newSummary = take(await summary), newPage = take(await page)
        let newWorkouts = take(await workouts), newPlan = take(await plan), newRides = take(await rides), newFriends = await friends
        guard !Task.isCancelled else { return }

        if let newMoves, newMoves != known {
            movements = newMoves.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            movement = Dictionary(newMoves.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
        var next = byPerson[key] ?? Lifting()
        if var newSummary {
            newSummary.dashboard = newSummary.dashboard.showingWholeBar(movements)
            next.summary = newSummary
        }
        if let newPage {
            // More pages than the first one may be here already. They stay when the new page reaches them.
            let place = newPage.items.last.flatMap { last in next.lifts.firstIndex { $0.id == last.id } }
            next.lifts = newPage.items + (place.map { Array(next.lifts[($0 + 1)...]) } ?? [])
            next.liftCount = newPage.total
        }
        // A workout built or removed meanwhile is newer than this answer.
        if let newWorkouts, changes == workoutChanges { next.workouts = newWorkouts }
        if let newPlan { next.today = newPlan?.openToday }
        if next != byPerson[key] { byPerson[key] = next }
        if let newRides { show(newRides, people: now.people) }
        if let newFriends, oldFriends == friendsChanges { friendsByPerson[key] = newFriends }
        if !isSaved {
            error = problem
            if problem == nil { updated = Date() }
        }
    }

    private func show(_ book: RideBook, people: [Person]) {
        self.book = book
        race = Race(book, people: people, now: Date())
        challenges = Challenges(book, people: people)
    }

    func loadMoreLifts() async {
        let key = person.key, have = lifting.lifts
        guard let count = lifting.liftCount, have.count < count,
              let page = try? await client.activities(key, offset: have.count), byPerson[key]?.lifts == have else { return }
        let known = Set(have.map(\.id)), more = page.items.filter { !known.contains($0.id) }
        byPerson[key]?.lifts += more
        // An empty page although more was promised: stop asking.
        byPerson[key]?.liftCount = more.isEmpty ? have.count : page.total
    }

    /// Straight from the server, never from what was saved here.
    func ask<T: Sendable>(_ work: @Sendable (GymClient) async throws -> T) async throws -> T { try await work(client) }

    /// One page's own question: the server's answer, or the one saved here while the server can't be reached.
    func read<T: Sendable>(_ work: @Sendable (GymClient) async throws -> T) async throws -> T {
        if error?.passes == true, let saved, let old = try? await work(saved) { return old }
        do { return try await work(client) } catch let failure as GymError where failure.passes {
            if let saved, let old = try? await work(saved) { return old }
            throw failure
        }
    }

    // MARK: Changing

    func create(_ draft: WorkoutDraft) async throws -> GymCreated {
        let key = person.key
        let made = try await client.create(key, draft)
        await reloadWorkouts(key)
        return made
    }
    func delete(_ workout: GymCustomWorkout) async throws {
        let key = person.key
        try await client.delete(key, workout: workout.workoutId)
        byPerson[key]?.workouts?.removeAll { $0.workoutId == workout.workoutId }
        await reloadWorkouts(key)
    }
    private func reloadWorkouts(_ key: String) async {
        workoutChanges += 1
        if let workouts = try? await client.customWorkouts(key) { byPerson[key]?.workouts = workouts }
    }

    // MARK: Friends

    func lookAtFriends() async throws {
        let key = person.key, changes = friendsChanges
        let page = try await client.friends(key)
        if changes == friendsChanges, friendsByPerson[key] != page { friendsByPerson[key] = page }
    }
    /// The server answers every change with the new page. A page that was asked for before the change is older than that.
    func changeFriends(_ work: @Sendable (GymClient, String) async throws -> GymFriends) async throws {
        let key = person.key
        friendsChanges += 1
        let page = try await work(client, key)
        friendsChanges += 1
        friendsByPerson[key] = page
    }
    func sawFriends() async {
        let key = person.key
        guard (try? await client.seenFriends(key)) != nil else { return }
        friendsByPerson[key]?.unseen = 0
    }
    /// A friend's workout becomes one of the person's own.
    func saveFriendsWorkout(_ post: GymFriends.Post) async throws -> GymCustomWorkout {
        let key = person.key
        let saved = try await client.save(key, post: post.id)
        await reloadWorkouts(key)
        guard let workout = byPerson[key]?.workouts?.first(where: { $0.workoutId == saved.workoutId }) else { throw GymError.unreadable("workout") }
        return workout
    }
}
