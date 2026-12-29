import Combine
import Foundation
import Network
import SwiftUI
import RideCore

/// Build the lookup and picker order once, when the companion returns a new catalog.
/// The first entry for a movement ID wins, matching the original lookup semantics.
struct MovementCatalog {
    let byID: [String: GymMovement]
    /// All of them: a saved workout may name one the picker leaves out.
    let ordered: [GymMovement]
    /// What "Add a Movement" shows, and the parts of the body those are for.
    private let picker: [GymMovement]
    let regions: [String]

    init(_ items: [GymMovement]) {
        var index: [String: GymMovement] = [:]
        index.reserveCapacity(items.count)
        for item in items where index[item.id] == nil { index[item.id] = item }
        byID = index
        ordered = index.values.sorted {
            // One that can be chosen comes first: whoever looks a name up takes that one.
            if ($0.hiddenInMovePicker == true) != ($1.hiddenInMovePicker == true) { return $1.hiddenInMovePicker == true }
            if $0.onMachine != $1.onMachine { return $0.onMachine }
            return ($0.name, $0.id) < ($1.name, $1.id)
        }
        picker = ordered.filter { $0.hiddenInMovePicker != true }
        regions = ["All"] + Set(picker.compactMap { GymFormat.area($0.bodyRegion) }).sorted()
    }

    func matching(_ query: String, region: String) -> [GymMovement] {
        guard !query.isEmpty || region != "All" else { return picker }
        return picker.filter { item in
            guard region == "All" || GymFormat.area(item.bodyRegion) == region else { return false }
            return query.isEmpty || item.name.localizedCaseInsensitiveContains(query)
                || item.muscleGroups.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }
}

/// Owns the companion client and the data loaded for each visible profile.
/// A successful directory read commits a new server. Failed checks leave
/// the current server and the last good dashboard intact.
@MainActor
final class HomeGymStore: ObservableObject {
    private let phone: PhoneStore
    @Published private(set) var server: String
    @Published private(set) var checkingServer = false
    var rider: Rider { phone.rider }
    var members: [Rider] { phone.members }
    var profileKey: String { rider.profileKey }
    var timeZone: TimeZone {
        dailyLift[profileKey]?.today.value?.timeZone.flatMap(TimeZone.init(identifier:)) ?? HomeTime.zone
    }
    var hasProfile: Bool { rider.isAssigned && matches(phone.directory) }
    func matches(_ directory: HouseholdDirectory?) -> Bool {
        address != nil && directory?.scope == address?.scope && directory?.accessID == client?.accessID
    }
    private var address: CompanionAddress? { phone.gymSession?.address }
    var client: HomeGymClient? { phone.gymSession?.client }
    var usesToken: Bool { client?.accessID != nil }
    var needsToken: Bool { defaults.string(forKey: CompanionAddress.accessKey) != nil }
    private var checkID = 0
    @Published private(set) var me: GymMe?
    /// A refresh publishes one coherent profile. Updating a page or a saved workout
    /// later only touches that profile's snapshot.
    private struct Dashboard {
        var loadedAt = Date()
        let summary: GymSummary
        var history: GymActivityPage
        var workouts: [GymCustomWorkout]
    }
    @Published private var dashboards: [String: Dashboard] = [:]
    @Published private(set) var stats: [String: [GymMovementStat]] = [:]
    @Published private(set) var catalog = MovementCatalog([])
    @Published private(set) var catalogError: HomeGymError?
    @Published private(set) var loadingCatalog = false
    @Published private(set) var statsError: HomeGymError?
    private var catalogTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var paging: Set<String> = []
    private var serverRevision = 0
    private var settingsRevision: [String: Int] = [:]

    /// The Daily Lift of each profile: today's plan (companion 2.0) and the settings the model plans by (2.1).
    @Published private(set) var dailyLift: [String: DailyLiftStatus] = [:]
    /// Friends in other homes, per profile (companion 2.3). Only for a profile this login may act as.
    @Published private var friendsByProfile: [String: GymFriends] = [:]
    private var friendsChanges = 0
    var hasFriends: Bool { me?.friends == true && profile?.canWrite == true }
    var friends: GymFriends? { hasFriends ? friendsByProfile[profileKey] : nil }
    /// Everybody's week over all machines of the gym (companion 2.4). Nil from an older one.
    @Published private var weeks: [String: MachineWeek] = [:]
    var week: MachineWeek? { weeks[profileKey] }
    /// As far as the server has said. A gym may do without either machine: then nothing of it is missing.
    var hasTonal: Bool { has("tonal") }
    var hasBike: Bool { has("peloton-bike") }
    private func has(_ kind: String) -> Bool { week?.hasMachine(kind) ?? true }
    /// The server keeps the gym's machines (`MyGym`) and everybody's picture and color.
    var hasGym: Bool { me?.gym == true }
    var hasPeople: Bool { me?.people != nil }
    var isDemo: Bool { phone.isDemo }
    /// The page that manages this home, for a login that may. A browser has no token to show there.
    var page: URL? { me?.owner == true && !usesToken ? address?.url.appending(path: "gym/") : nil }
    /// Colors chosen here that the server hasn't confirmed yet, by profile key.
    private var wantedColors: [String: UInt32] = [:]
    private var sendingColors: Set<String> = []
    /// Counts what the server has said about one person after a change.
    private var peopleChanges = 0
    @Published private(set) var loading = false
    @Published private(set) var error: HomeGymError?
    /// When the shown profile last loaded without an error (Apple Health export follows it).
    @Published private(set) var lastLoaded: Date?
    let coach: CoachStore
    private var coachAddressChanged: AnyCancellable?

    private let defaults = UserDefaults.standard
    private var pathMonitor: NWPathMonitor?
    private var lastPath: NWPath.Status?

    init(phone: PhoneStore) {
        self.phone = phone
        #if PREVIEW
        server = defaults.string(forKey: CompanionAddress.serverKey) ?? ""
        #else
        server = CompanionAddress.stored(in: defaults) ?? ""
        #endif
        coach = CoachStore()
        // Only connection changes affect the tabs. Chat updates belong to the sheet.
        coachAddressChanged = coach.$server.removeDuplicates().dropFirst().sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        if let directory = phone.directory, matches(directory) {
            coach.configure(for: directory, over: client)
        }
        ServerPictures.shared.heard = { [weak self] person, client in
            // Another gym may have been connected in the meantime.
            guard let self, client.isSame(as: self.client) else { return }
            changed(person)
        }
    }

    /// Verifies the proposed URL before saving it. A later check always wins,
    /// even when a previous server takes longer to answer.
    func connect(to text: String, useToken: Bool, secret: String) async throws {
        let candidate = try CompanionAddress(typed: text)
        let token = useToken ? secret.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let session: GymSession
        if useToken, token.isEmpty {
            guard let saved = phone.gymSession, saved.address == candidate, saved.accessID != nil else {
                throw HomeGymError.badToken
            }
            session = saved
        } else {
            session = try GymSession(address: candidate, token: useToken ? token : nil)
        }
        checkID += 1
        let id = checkID
        checkingServer = true
        defer { if id == checkID { checkingServer = false } }
        let account: GymMe
        do {
            account = try await session.client.me()
        } catch let failure as HomeGymError {
            if !Task.isCancelled, id == checkID, candidate == address, session.accessID == client?.accessID, failure.isDenied {
                stopRefreshing()
                revokeAccess(to: candidate, error: failure)
            }
            throw failure
        }
        try Task.checkCancellation()
        guard id == checkID else { throw CancellationError() }
        let directory = try session.client.directory(for: account)
        let previous = phone.gymSession
        try session.save(token: token.isEmpty ? nil : token, replacing: previous)
        // A /me started before this check must never overwrite its result.
        stopRefreshing()
        server = candidate.url.absoluteString
        apply(account, directory: directory, using: session)
        if let previous, previous.address != candidate || previous.accessID != session.accessID { previous.saved?.forget() }
        error = nil
        if hasProfile { await refreshDashboard() }
    }

    /// Disconnect works even when the gym is unreachable. Clear credentials
    /// first so a locked Keychain cannot leave a partially disconnected app.
    func disconnect() throws {
        let address = try CompanionAddress(server)
        let empty = try GymSession.disconnect(from: address)
        phone.gymSession?.saved?.forget()
        checkID += 1
        checkingServer = false
        stopRefreshing()
        resetProfileData()
        ServerPictures.shared.forget()
        server = ""
        #if !PREVIEW
        WidgetSnapshot.revoke(address.scope, at: Date())
        #endif
        coach.configure(for: empty, over: nil)
        phone.disconnect(empty)
    }

    private func revokeAccess(to address: CompanionAddress, error: HomeGymError) {
        if let session = phone.gymSession,
           let empty = try? HouseholdDirectory(account: .empty, address: address, accessID: session.accessID) {
            apply(.empty, directory: empty, using: session)
            session.saved?.forget(forGood: false)
        }
        self.error = error
    }

    private func apply(_ answer: GymMe, directory answered: HouseholdDirectory, using session: GymSession) {
        var account = answer, directory = answered
        if !wantedColors.isEmpty {
            // A color just chosen here is on its way: an answer from before it doesn't take it back.
            for index in account.profiles.indices {
                if let color = wantedColors[account.profiles[index].key] { account.profiles[index].color = PersonColor.hex(color) }
            }
            directory = (try? session.client.directory(for: account)) ?? answered
        }
        if let current = phone.directory, matches(current), directory.onlyLooksDiffer(from: current) {
            // A new color or name. The people, their access and everything loaded for them stay.
            Coach.rename(directory.coachName)
            objectWillChange.send()
            phone.install(directory, session: session)
        } else if phone.directory != directory {
            resetProfileData()
            phone.install(directory, session: session)
            coach.configure(for: directory, over: session.client)
        }
        if me != account { me = account }
        let letters = account.profiles.compactMap { person in
            person.initials.flatMap { letters in directory.rider(key: person.key).map { ($0.id, letters) } }
        }
        People.write(Dictionary(letters, uniquingKeysWith: { first, _ in first }))
        ServerPictures.shared.follow(account, directory: directory, client: session.client)
    }

    func select(_ rider: Rider) {
        guard phone.directory?.rider(id: rider.id) != nil else { return }
        stopRefreshing()
        phone.select(rider)
        objectWillChange.send()
        error = nil
        statsError = nil
        Task { await refreshDashboard() }
    }

    private func refreshDashboard() async {
        guard hasProfile, let client, me == nil || needsRefresh else { return }
        await refresh(client, verifyAccess: me == nil)
    }

    var profiles: [GymProfile] { me?.profiles ?? [] }
    var profile: GymProfile? { profiles.first { $0.key == profileKey } }
    static func key(_ rider: Rider) -> String { rider.profileKey }
    var summary: GymSummary? { summary(for: profileKey) }
    var workouts: [GymCustomWorkout] { dashboards[profileKey]?.workouts ?? [] }
    var history: [GymActivity] { activities(for: profileKey) ?? [] }
    var historyTotal: Int? { dashboards[profileKey]?.history.total }
    func summary(for key: String) -> GymSummary? { dashboards[key]?.summary }
    func activities(for key: String) -> [GymActivity]? { dashboards[key]?.history.items }

    /// Invalidate every in-flight page and write from the old roster. The
    /// current /me refresh may be the one installing the new roster.
    private func resetProfileData() {
        serverRevision += 1
        catalogTask?.cancel()
        catalogTask = nil
        catalog = MovementCatalog([])
        catalogError = nil
        statsError = nil
        loadingCatalog = false
        me = nil
        dashboards = [:]
        stats = [:]
        dailyLift = [:]
        friendsByProfile = [:]
        weeks = [:]
        wantedColors = [:]
        sendingColors = []
        settingsRevision = [:]
        paging.removeAll()
        error = nil
        lastLoaded = nil
    }

    private func stopRefreshing() {
        refreshTask?.cancel()
        refreshTask = nil
        loading = false
    }

    // MARK: Loading

    /// The Home and Lift tabs can appear together. Share a single request, owned by
    /// the store so dismissing either view cannot cancel the other tab's refresh.
    func refresh() async {
        guard let client, !checkingServer else { return }
        await refresh(client, verifyAccess: true)
    }

    private func refresh(_ client: HomeGymClient, verifyAccess: Bool) async {
        if let refreshTask { return await refreshTask.value }
        loading = true
        let task = Task {
            await fetchDashboard(client, verifyAccess: verifyAccess)
            guard !Task.isCancelled else { return }
            loading = false
            refreshTask = nil
        }
        refreshTask = task
        await task.value
    }

    /// What the gym said last stands until it answers again, and never over something newer.
    private func showSaved() async {
        guard let offline = phone.gymSession?.offline, hasProfile, dashboards[profileKey] == nil else { return }
        let key = profileKey, revision = serverRevision
        async let everybody = try? offline.weeks()
        async let summary = offline.summary(profile: key)
        async let page = offline.activities(profile: key, limit: 30)
        async let custom = offline.customWorkouts(profile: key)
        let snapshot = try? await Dashboard(loadedAt: .distantPast, summary: summary, history: page, workouts: custom), week = await everybody
        guard revision == serverRevision else { return }
        if let week, weeks.isEmpty { weeks = week.people }
        if let snapshot, dashboards[key] == nil { dashboards[key] = snapshot }
    }

    /// One page's own question: the server's answer, or the one saved here while it can't be reached.
    func ask<T>(_ question: (HomeGymClient) async throws -> T) async throws -> T {
        guard let session = phone.gymSession else { throw HomeGymError.badAddress }
        do { return try await question(session.client) } catch {
            guard (error as? HomeGymError)?.isConnectivity == true, let offline = session.offline, let old = try? await question(offline) else { throw error }
            return old
        }
    }

    private func fetchDashboard(_ client: HomeGymClient, verifyAccess: Bool) async {
        await showSaved()
        do {
            if verifyAccess, let session = phone.gymSession {
                var account: GymMe, changes: Int
                repeat {
                    // An answer that was on its way while somebody got a new color or picture may not know it yet.
                    changes = peopleChanges
                    account = try await client.me()
                    try Task.checkCancellation()
                } while changes != peopleChanges
                let directory = try client.directory(for: account)
                #if !PREVIEW
                if defaults.string(forKey: CompanionAddress.serverKey) == nil {
                    defaults.set(session.address.url.absoluteString, forKey: CompanionAddress.serverKey)
                }
                #endif
                apply(account, directory: directory, using: session)
                error = nil
            }
            guard hasProfile, profile != nil else { return }
            let key = profileKey
            // The plan is optional on older companions. Start it with the dashboard
            // reads, but never wait for it before showing a successful dashboard.
            async let plan: Void = loadDailyLift(for: key, client: client)
            // Their own page says what is wrong with them.
            async let friends: Void? = hasFriends ? try? await lookAtFriends() : nil
            async let week = loadWeeks(client)
            async let summary = client.summary(profile: key)
            async let page = client.activities(profile: key, limit: 30)
            async let custom = client.customWorkouts(profile: key)
            let snapshot = try await Dashboard(summary: summary, history: page, workouts: custom)
            try Task.checkCancellation()
            guard key == profileKey else { return }
            dashboards[key] = snapshot
            error = nil
            lastLoaded = snapshot.loadedAt
            await plan
            _ = await friends
            _ = await week
        } catch {
            guard !Task.isCancelled else { return }
            let failure = error as? HomeGymError ?? .transport(error)
            if failure.isDenied || failure == .badToken, let address {
                revokeAccess(to: address, error: failure)
                return
            }
            // The week over all machines also comes without the Tonal, but it was given up together with the dashboard. In a
            // gym that has no Tonal no dashboard can come, and nothing is wrong.
            let answered = failure.status == nil ? false : await loadWeeks(client)
            guard !Task.isCancelled else { return }
            let whole = answered && !hasTonal
            self.error = whole ? nil : failure
            if whole { lastLoaded = Date() }
        }
    }

    // MARK: Reconnecting by itself

    /// Watches the network: Tailscale coming on (a new VPN path) or Wi-Fi coming back retries a failed load.
    func startWatchingNetwork() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let status = path.status
            Task { @MainActor [weak self] in self?.networkChanged(status) }
        }
        monitor.start(queue: DispatchQueue(label: "homegym.network"))
        pathMonitor = monitor
    }

    private func networkChanged(_ status: NWPath.Status) {
        defer { lastPath = status }
        guard status == .satisfied, lastPath != nil else { return }
        // The path changes when Tailscale connects; give the tunnel a moment before asking.
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            ServerPictures.shared.retry()
            await retryIfNeeded()
        }
    }

    /// The app came back to the front: retry a failed load, and refresh data more than five minutes old.
    func becameActive() async {
        ServerPictures.shared.retry()
        guard !loading, !checkingServer else { return }
        if let session = phone.restoreAfterUnlock() {
            server = session.address.url.absoluteString
            if let directory = phone.directory, matches(directory) { coach.configure(for: directory, over: session.client) }
            await refresh()
        } else if error?.isConnectivity == true || (hasProfile && needsRefresh) {
            await refresh()
        }
    }

    /// Retries only when the last load failed for a network reason.
    func retryIfNeeded() async {
        guard !loading, error?.isConnectivity == true else { return }
        await refresh()
    }

    private var needsRefresh: Bool {
        guard let timestamp = dashboards[profileKey]?.loadedAt else { return true }
        return Date().timeIntervalSince(timestamp) > 300 || !LiftWeek.calendar(timeZone).isDateInToday(timestamp)
    }

    /// The last row and the loading footer can appear together. Discard a page if a
    /// newer dashboard has replaced its starting point while it was in flight.
    func loadMoreActivities() async {
        let key = profileKey
        guard let client, let snapshot = dashboards[key] else { return }
        let page = snapshot.history
        guard page.items.count < (page.total ?? .max), paging.insert(key).inserted else { return }
        let revision = serverRevision
        defer { if revision == serverRevision { paging.remove(key) } }
        do {
            let next = try await client.activities(profile: key, limit: 50, offset: page.items.count)
            guard revision == serverRevision, dashboards[key]?.loadedAt == snapshot.loadedAt else { return }
            var known = Set(page.items.map(\.id))
            var updated = page
            updated.items.append(contentsOf: next.items.filter { known.insert($0.id).inserted })
            updated.total = updated.items.count == page.items.count ? updated.items.count : next.total ?? page.total
            dashboards[key]?.history = updated
        } catch {
            guard revision == serverRevision, key == profileKey, !Task.isCancelled else { return }
            self.error = error as? HomeGymError ?? .transport(error)
        }
    }

    func loadStats() async {
        let key = profileKey, revision = serverRevision
        guard client != nil else { return }
        statsError = nil
        do {
            let response = try await ask { try await $0.movementStats(profile: key) }
            if revision == serverRevision { stats[key] = response }
        } catch {
            guard revision == serverRevision, key == profileKey, !Task.isCancelled else { return }
            statsError = error as? HomeGymError ?? .transport(error)
        }
    }

    func loadCatalog() async {
        if let catalogTask { return await catalogTask.value }
        guard catalog.ordered.isEmpty, client != nil else { return }
        catalogError = nil
        loadingCatalog = true
        let task = Task {
            do {
                let items = try await ask { try await $0.movements() }
                try Task.checkCancellation()
                catalog = MovementCatalog(items)
            } catch {
                guard !Task.isCancelled else { return }
                catalogError = error as? HomeGymError ?? .transport(error)
            }
            loadingCatalog = false
            catalogTask = nil
        }
        catalogTask = task
        await task.value
    }

    func reloadCustoms() async {
        guard let client else { return }
        await reloadCustoms(for: profileKey, client: client)
    }

    private func reloadCustoms(for key: String, client: HomeGymClient, created: String? = nil) async {
        let revision = serverRevision
        do {
            var response = try await client.customWorkouts(profile: key)
            guard revision == serverRevision else { return }
            if let created, let index = response.firstIndex(where: { $0.id == created }), index != 0 {
                let newWorkout = response.remove(at: index)
                response.insert(newWorkout, at: 0)
            }
            dashboards[key]?.workouts = response
        } catch {
            guard revision == serverRevision, key == profileKey, !Task.isCancelled else { return }
            self.error = error as? HomeGymError ?? .transport(error)
        }
    }

    // MARK: Writes

    /// Saves the draft to the shown profile's Tonal Custom tab.
    func create(_ draft: GymWorkoutDraft) async throws -> GymCreated {
        guard let client else { throw HomeGymError.badAddress }
        guard profile?.canWrite == true else { throw HomeGymError.notAllowed(rider.name) }
        let key = profileKey, revision = serverRevision
        let created = try await client.create(profile: key, draft: draft)
        if revision == serverRevision { await reloadCustoms(for: key, client: client, created: created.workoutId) }
        return created
    }

    func delete(_ workout: GymCustomWorkout) async throws {
        guard let client else { throw HomeGymError.badAddress }
        guard profile?.canWrite == true else { throw HomeGymError.notAllowed(rider.name) }
        let key = profileKey, revision = serverRevision
        try await client.delete(profile: key, workoutId: workout.workoutId)
        if revision == serverRevision { await reloadCustoms(for: key, client: client) }
    }

    // MARK: The gym's people and machines

    /// Only an addition to what the phone reads itself: a gym that doesn't answer leaves the last one standing. True when it
    /// did answer.
    @discardableResult private func loadWeeks(_ client: HomeGymClient) async -> Bool {
        guard hasGym else { return false }
        let revision = serverRevision
        guard let answer = try? await client.weeks(), revision == serverRevision else { return false }
        if weeks != answer.people { weeks = answer.people }
        return true
    }

    func profile(of rider: Rider) -> GymProfile? { profiles.first { $0.key == rider.profileKey } }
    /// This phone may change the person's color and picture on the server.
    func canEditLook(_ rider: Rider) -> Bool { hasPeople && profile(of: rider)?.canEditLook == true }
    /// A gym that keeps no pictures leaves them to this phone, as before.
    func canChangePicture(_ rider: Rider) -> Bool { !hasPeople || canEditLook(rider) }

    /// The server's answer about one person after a change: shown everywhere at once, without asking for everybody again.
    func take(_ person: GymProfile) {
        peopleChanges += 1
        guard var account = me, let session = phone.gymSession, matches(phone.directory),
              let index = account.profiles.firstIndex(where: { $0.key == person.key }) else { return }
        account.profiles[index] = person
        guard let directory = try? session.client.directory(for: account) else { return }
        apply(account, directory: directory, using: session)
    }

    /// The server has just answered a change: what couldn't be loaded before is asked for again.
    private func changed(_ person: GymProfile) {
        take(person)
        Task { await retryIfNeeded() }
    }

    /// Shows a person's new color at once and sends it. The old one comes back when the server says no; the error is for
    /// the page that asked and never touches the access. Several quick choices send only the last.
    func setColor(_ rgb: UInt32, for rider: Rider) async throws {
        guard let client, var person = profile(of: rider) else { throw HomeGymError.badAddress }
        let key = person.key, revision = serverRevision
        wantedColors[key] = rgb
        take(person)
        guard sendingColors.insert(key).inserted else { return }
        defer { if revision == serverRevision { sendingColors.remove(key) } }
        while let color = wantedColors[key] {
            do {
                person = try await client.saveColor(profile: key, rgb: color)
                guard revision == serverRevision else { return }
                if wantedColors[key] == color { wantedColors[key] = nil }
                changed(person)
            } catch {
                guard revision == serverRevision else { return }
                wantedColors[key] = nil
                take(person)
                throw error as? HomeGymError ?? .transport(error)
            }
        }
    }

    // MARK: Friends

    func lookAtFriends() async throws {
        guard let client else { throw HomeGymError.badAddress }
        let key = profileKey, revision = serverRevision, changes = friendsChanges
        let page = try await client.friends(profile: key)
        if revision == serverRevision, changes == friendsChanges, friendsByProfile[key] != page { friendsByProfile[key] = page }
    }

    /// The companion answers every change with the new page. A page that was asked for before the change is older than that.
    func changeFriends(_ work: (HomeGymClient, String) async throws -> GymFriends) async throws {
        guard let client else { throw HomeGymError.badAddress }
        let key = profileKey, revision = serverRevision
        friendsChanges += 1
        let page = try await work(client, key)
        guard revision == serverRevision else { throw CancellationError() }
        friendsChanges += 1
        friendsByProfile[key] = page
    }

    func sawFriends() async {
        let key = profileKey, revision = serverRevision
        guard let client, (try? await client.seenFriends(profile: key)) != nil, revision == serverRevision else { return }
        friendsByProfile[key]?.unseen = 0
    }

    /// A friend's workout becomes one of the profile's own, in the Tonal's Custom tab.
    func saveFriendsWorkout(_ post: GymFriends.Post) async throws -> GymCustomWorkout {
        guard let client else { throw HomeGymError.badAddress }
        let key = profileKey, revision = serverRevision
        let saved = try await client.save(profile: key, post: post.id)
        guard revision == serverRevision else { throw CancellationError() }
        await reloadCustoms(for: key, client: client, created: saved.workoutId)
        guard let workout = dashboards[key]?.workouts.first(where: { $0.workoutId == saved.workoutId }) else { throw HomeGymError.decoding("saved workout") }
        return workout
    }

    // MARK: Daily Lift

    /// Today's Daily Lift and the settings, for the shown profile. Each route answers on its own: an older server has the
    /// plans but answers 404 for the settings, which shows that it needs an update. Never touches `error`, the page's own.
    func loadDailyLift() async {
        guard let client else { return }
        await loadDailyLift(for: profileKey, client: client)
    }

    private func loadDailyLift(for key: String, client: HomeGymClient) async {
        let revision = serverRevision
        let saved = settingsRevision[key]
        async let list = Self.outcome { try await client.dailyLift(profile: key) }
        async let settings = Self.outcome { try await client.dailyLiftSettings(profile: key) }
        let (today, answer) = await (list, settings)
        // A load cancelled with the view that asked for it keeps what was shown, rather than an error.
        guard !Task.isCancelled, revision == serverRevision else { return }
        var status = dailyLift[key] ?? DailyLiftStatus()
        status.today = today
        if settingsRevision[key] == saved { status.settings = answer }
        dailyLift[key] = status
    }

    /// The Tonal's own training preferences, which say what "follow my trainer" means for the length.
    func loadTrainerPreferences() async {
        let key = profileKey, revision = serverRevision
        guard let client, case .ready(let preferences) = await Self.outcome({ try await client.preferences(profile: key) }), revision == serverRevision else { return }
        dailyLift[key, default: DailyLiftStatus()].trainer = preferences
    }

    /// Saves new settings for the shown profile; the companion's answer replaces what's shown.
    func saveDailyLift(_ settings: DailyLiftSettings) async throws -> DailyLiftSettingsAnswer {
        guard let client else { throw HomeGymError.badAddress }
        guard profile?.canWrite == true else { throw HomeGymError.notAllowed(rider.name) }
        let key = profileKey, revision = serverRevision
        do {
            let answer = try await client.saveDailyLiftSettings(profile: key, settings: settings)
            guard revision == serverRevision else { throw CancellationError() }
            settingsRevision[key, default: 0] += 1
            dailyLift[key, default: DailyLiftStatus()].settings = .ready(answer)
            return answer
        } catch let failure as HomeGymError {
            // The server went back to an older version since the settings loaded.
            if revision == serverRevision, failure.isMissingRoute { dailyLift[key, default: DailyLiftStatus()].settings = .missing }
            throw failure
        } catch {
            throw HomeGymError.transport(error)
        }
    }

    private nonisolated static func outcome<T: Equatable & Sendable>(_ load: @Sendable () async throws -> T) async -> DailyLiftStatus.Load<T> {
        do { return .ready(try await load()) }
        catch let failure as HomeGymError { return failure.isMissingRoute ? .missing : .failed(failure) }
        catch { return .failed(.transport(error)) }
    }
}

/// One profile's Daily Lift as far as it has loaded.
struct DailyLiftStatus: Equatable {
    enum Load<T: Equatable>: Equatable {
        case loading
        case ready(T)
        /// The companion doesn't have the route (404).
        case missing
        case failed(HomeGymError)

        var value: T? { if case .ready(let value) = self { return value }; return nil }
    }
    var today: Load<DailyLiftList> = .loading
    var settings: Load<DailyLiftSettingsAnswer> = .loading
    /// The Tonal's training preferences (loaded when the settings open).
    var trainer: GymPreferences?

    /// Neither route exists on this server: there's nothing to show.
    var unavailable: Bool { today == .missing && settings == .missing }

    /// The length "follow my trainer" means: the one in force while the saved settings follow the Tonal (its own
    /// length, or the companion's default when the Tonal has none), else the Tonal's own preference.
    var trainerMinutes: ClosedRange<Int>? {
        if let answer = settings.value, answer.settings.length.source == DailyLiftSettings.LengthSource.tonal,
           let low = answer.effective?.minMinutes, let high = answer.effective?.maxMinutes, low <= high {
            return low...high
        }
        return trainer?.minutes
    }
}
