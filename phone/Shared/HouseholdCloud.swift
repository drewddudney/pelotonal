import Foundation
import CloudKit
import CryptoKit
import UIKit
import WidgetKit
import RideCore

/// One ride source at a time: the home's own server, or for a household this build came with, whose server has no rides,
/// the bike's backup in the build's own iCloud container.
@MainActor
final class HouseholdCloud: ObservableObject {
    /// Nil in a build without an iCloud container of its own: then nothing here ever asks iCloud.
    nonisolated static var container: CKContainer? { AppBuild.cloudContainer.map(CKContainer.init(identifier:)) }
    nonisolated static var database: CKDatabase? { container?.publicCloudDatabase }
    nonisolated private static func readsCloud(_ directory: HouseholdDirectory) -> Bool { directory.ridesFromCloud && AppBuild.cloudContainer != nil }
    private struct Cache: Codable, Sendable {
        var rides: [HouseholdRide]
        var settings: HouseholdSettings
        var updated: Date
        /// Optional, for the copies older versions saved.
        var raceIsShared: Bool?
    }

    /// Compute once when data or dates change, never on a heart-rate tick.
    private struct Report: Sendable {
        let cache: Cache
        let computed: Date
        let current: Prize.Month
        let completed: [Prize.Month]
        let widget: WidgetSnapshot

        init(_ cache: Cache, now: Date = Date()) {
            self.cache = cache
            computed = now
            let standings = Prize.Standings(rides: cache.rides, settings: cache.settings, now: now)
            current = standings.current
            completed = standings.completed
            widget = WidgetSnapshot.make(rides: cache.rides, settings: cache.settings,
                                         me: .unassigned, updated: cache.updated, now: now,
                                         standings: standings)
        }
    }

    @Published private var report: Report?
    @Published private(set) var revoked: Date?
    private var configured = false
    @Published private(set) var status = "Connect your gym to see rides"
    @Published private(set) var refreshFailed = false
    @Published private(set) var loading = false
    var rides: [HouseholdRide] { report?.cache.rides ?? [] }
    var settings: HouseholdSettings { report?.cache.settings ?? HouseholdSettings() }
    var month: Prize.Month? { report?.current }

    var completed: [Prize.Month] { report?.completed ?? [] }
    var updated: Date? { report?.cache.updated }
    /// The home's server sends the race itself and takes this iPhone's Move month for it.
    var raceIsShared: Bool { report?.cache.raceIsShared == true }
    var available: Bool { report != nil }
    /// Not a real home's rides: the Preview app's, or the made-up gym's. Nothing of them is kept, exported or on a widget.
    var sample: Bool { isPreview || directory?.isDemo == true }
    let isPreview: Bool
    private var directory: HouseholdDirectory?
    private var client: HomeGymClient?
    private var generation = UUID()
    private var refreshTask: Task<Void, Never>?
    /// The Move months this iPhone counted itself, kept for a refresh that started before them.
    private var counted: [MoveMonths.Total] = []

    init(sample: Bool = false) { isPreview = sample }

    func configure(_ next: HouseholdDirectory?, client: HomeGymClient?) {
        guard !configured || next != directory else { return }
        if configured, let directory, let next, next.onlyLooksDiffer(from: directory) {
            // Somebody's new color or name: the same rides, shown with it. A refresh under way goes on.
            self.directory = next
            self.client = client
            if let cache = report?.cache { report = Report(Self.restyled(cache, for: next)) }
            RiderPhotos.shared.rename(next)
            return
        }
        configured = true
        generation = UUID()
        refreshTask?.cancel()
        refreshTask = nil
        loading = false
        let previous = directory
        directory = next
        HomeTime.use(next?.timeZone)
        self.client = client
        report = nil
        counted = []
        revoked = nil
        refreshFailed = false
        status = "Waiting for bike history"
        RiderPhotos.shared.configure(next, sample: sample)
        if !sample, let stored = WidgetSnapshot.load(),
           previous != nil || next?.rider(id: stored.me.id) == nil ||
           Set(stored.riders.map(\.rider)) != Set(next?.riders ?? []) {
            WidgetSnapshot.clear()
        }
    }

    private var crossedMidnight: Bool {
        guard let report else { return false }
        return !LiftWeek.calendar(HomeTime.zone).isDateInToday(report.computed)
    }

    func becameActive() async {
        if crossedMidnight || Date().timeIntervalSince(updated ?? .distantPast) > 300 { await refresh() }
    }

    func refresh() async {
        if let refreshTask { await refreshTask.value; return }
        guard let directory, !directory.riders.isEmpty else { return }
        let token = generation
        let task = Task { await self.load(directory, client: self.client, token: token) }
        refreshTask = task
        await task.value
        if generation == token { refreshTask = nil }
    }

    private func load(_ directory: HouseholdDirectory, client: HomeGymClient?, token: UUID) async {
        guard token == generation else { return }
        loading = true
        defer { if token == generation { loading = false } }
        let fromCloud = Self.readsCloud(directory), source = fromCloud ? "bike" : "server"
        let key = "rides.\(directory.scope).\(source)" + (directory.accessID.map { "." + $0.uuidString } ?? "")
        // Roll over the standings even if this refresh ends up offline.
        if crossedMidnight, let old = report {
            let rebuilt = await Self.recompute(old.cache)
            guard generation == token, !Task.isCancelled else { return }
            accept(rebuilt, status: status)
        }
        if report == nil, !sample {
            let data = UserDefaults.standard.data(forKey: key) ??
                (fromCloud ? UserDefaults.standard.data(forKey: "household-cache-v1") : nil)
            if let data, let cached = await Self.decode(data, directory: directory), generation == token,
               cached.cache.updated > WidgetSnapshot.revokedBefore(directory.scope) {
                accept(cached, status: "Showing saved rides")
            }
        }
        guard token == generation, !Task.isCancelled else { return }
        do {
            let result = try await Self.fetch(directory, client: client, sample: sample,
                                              known: (report?.cache.settings.move.totals ?? []) + counted)
            guard token == generation, !Task.isCancelled else { return }
            if let data = result.data, !sample { UserDefaults.standard.set(data, forKey: key) }
            refreshFailed = false
            // Somebody may have changed their color or name while this was loading.
            let looks = self.directory.flatMap { $0 == directory ? nil : $0 }
            let report = looks.map { Report(Self.restyled(result.report.cache, for: $0)) } ?? result.report
            accept(report, status: report.cache.rides.isEmpty ? "No rides recorded yet" : "Rides up to date")
            if !sample { Task { await RiderPhotos.shared.sync() } }
        } catch {
            guard token == generation, !Task.isCancelled else { return }
            refreshFailed = true
            if fromCloud {
                status = Self.describe(error, haveCopy: available)
            } else if (error as? HomeGymError)?.isDenied == true {
                report = nil
                if !sample {
                    let now = Date()
                    UserDefaults.standard.removeObject(forKey: key)
                    WidgetSnapshot.revoke(directory.scope, at: now)
                    revoked = now
                }
                status = "This account can’t view bike history."
            } else if available {
                status = "Couldn’t refresh rides. Showing the last saved results."
            } else if let error = error as? HomeGymError, case .server(let code, _) = error, [404, 405, 501].contains(code) {
                status = "This server doesn’t share bike history yet."
            } else {
                status = "Couldn’t load rides from your gym."
            }
        }
    }

    /// This iPhone's fresh count, and whatever it saw from the other one, without waiting for the next refresh.
    func merge(_ totals: [MoveMonths.Total]) {
        counted = totals
        guard var cache = report?.cache, cache.settings.race.isOn else { return }
        let before = cache.settings.move
        cache.settings.move.merge(totals)
        guard cache.settings.move != before else { return }
        accept(Report(cache), status: status)
    }

    private func accept(_ next: Report, status: String) {
        report = next
        self.status = status
        guard !sample else { return }
        var widget = next.widget
        widget.me = WidgetSnapshot.deviceRider
        widget.legacySource = directory.map(Self.readsCloud) == true
        widget.timeZone = directory?.timeZone
        if widget.saveIfNewer() { WidgetCenter.shared.reloadAllTimelines() }
    }

    /// No orphaned ride or setting from a profile that is no longer visible.
    nonisolated private static func restricted(_ cache: Cache, to directory: HouseholdDirectory) -> Cache {
        let roster = directory.riders
        let members = Dictionary(uniqueKeysWithValues: roster.map { ($0.id, $0) })
        let rides = cache.rides.compactMap { item -> HouseholdRide? in
            guard let rider = members[item.rider.id] else { return nil }
            var ride = item
            ride.rider = rider
            return ride
        }
        var settings = HouseholdSettings()
        settings.participants = roster
        settings.race = cache.settings.race
        settings.club = cache.settings.club
        settings.move = MoveMonths(cache.settings.move.totals.filter { members[$0.rider.id] != nil })
        if readsCloud(directory) {
            // The rules are this build's to say, not a saved copy's. The bike only says in which month its race began.
            let begun = cache.settings.race.rules.first?.from
            settings.race = begun.map(directory.ownRace.starting(in:)) ?? directory.ownRace
            settings.club = directory.ownClub
        }
        for rider in roster {
            settings.goalMinutes[rider] = cache.settings.goalMinutes[rider]
            settings.fundName[rider] = cache.settings.fundName[rider]
            settings.fundTarget[rider] = cache.settings.fundTarget[rider]
        }
        return Cache(rides: rides, settings: settings, updated: cache.updated, raceIsShared: cache.raceIsShared)
    }

    /// The same rides and settings with the people's current names and colors.
    nonisolated private static func restyled(_ cache: Cache, for directory: HouseholdDirectory) -> Cache {
        let people = Dictionary(uniqueKeysWithValues: directory.riders.map { ($0.id, $0) })
        var cache = cache
        for index in cache.rides.indices {
            if let rider = people[cache.rides[index].rider.id] { cache.rides[index].rider = rider }
        }
        cache.settings.participants = directory.riders
        return cache
    }

    nonisolated private static func recompute(_ cache: Cache) async -> Report { Report(cache) }

    nonisolated private static func decode(_ data: Data, directory: HouseholdDirectory) async -> Report? {
        guard let cache = try? JSONDecoder().decode(Cache.self, from: data) else { return nil }
        return Report(restricted(cache, to: directory))
    }

    /// `known`: the Move months already here, kept when only they can't be read. Each shows when it was counted.
    nonisolated private static func fetch(_ directory: HouseholdDirectory, client: HomeGymClient?, sample: Bool,
                                          known: [MoveMonths.Total]) async throws -> (report: Report, data: Data?) {
        let cache: Cache
        if readsCloud(directory), !sample, let database {
            async let shared = try? fetchMoveMonths(database)
            var rides = try await fetchRides(database)
            rides.sort { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
            var preferences: HouseholdSettings
            do {
                let record = try await database.record(for: CKRecord.ID(recordName: "settings"))
                preferences = settings(record)
                // What decides the race is in the build (`restricted`); this is only the month it began in.
                if let begun = (record["prizeStartMonth"] as? String).flatMap(Challenges.YearMonth.init) {
                    preferences.race = RaceRules(rules: [.init(from: begun, counts: .distance)])
                }
            } catch let error as CKError where error.code == .unknownItem {
                preferences = HouseholdSettings()
            }
            preferences.move = MoveMonths(known + (await shared ?? []))
            cache = restricted(Cache(rides: rides, settings: preferences, updated: Date()), to: directory)
        } else if let client {
            let feed = try await client.rideFeed(for: directory)
            var settings = feed.settings, rides = feed.rides
            settings.move.merge(known)
            #if PREVIEW
            if let race = demoRace(directory.riders) { settings.race = race; settings.move = demoMove(directory.riders) }
            // `-demoRideName "45 Min - …"` saves the free rides under that name.
            if let name = UserDefaults.standard.string(forKey: "demoRideName") {
                for index in rides.indices where rides[index].shownTitle == "Free Ride" { rides[index].title = name }
            }
            #endif
            cache = Cache(rides: rides, settings: settings, updated: Date(), raceIsShared: feed.raceIsShared)
        } else {
            throw HomeGymError.badAddress
        }
        try Task.checkCancellation()
        return (Report(cache), try? JSONEncoder().encode(cache))
    }

    private enum SyncError: Error { case incompleteHistory }

    /// CloudKit can succeed at the query level while individual reads fail.
    /// A failed read or an exhausted widget page budget leaves the previous
    /// complete snapshot intact. A missing record type on first use is empty.
    nonisolated static func fetchRides(_ database: CKDatabase, since: Date? = nil, pageLimit: Int = .max) async throws -> [HouseholdRide] {
        let predicate = since.map { NSPredicate(format: "completedAt >= %@", $0 as NSDate) } ?? NSPredicate(value: true)
        let query = CKQuery(recordType: "Ride", predicate: predicate)
        var rides: [HouseholdRide] = []
        var pages = 0
        do {
            var page = try await database.records(matching: query, resultsLimit: 200)
            while true {
                try Task.checkCancellation()
                pages += 1
                for (_, result) in page.matchResults {
                    if let ride = ride(try result.get()) { rides.append(ride) }
                }
                guard let next = page.queryCursor else { return rides }
                guard pages < pageLimit else { throw SyncError.incompleteHistory }
                page = try await database.records(continuingMatchFrom: next, resultsLimit: 200)
            }
        } catch let error as CKError where pages == 0 && error.code == .unknownItem {
            return []
        }
    }

    /// The Move months the riders' iPhones have shared in the build's own container. The Event type also carries the bike's
    /// alerts; this asks for its own kind only, one small record per rider and month.
    nonisolated static func fetchMoveMonths(_ database: CKDatabase) async throws -> [MoveMonths.Total] {
        let query = CKQuery(recordType: "Event", predicate: NSPredicate(format: "kind == %@", MoveMonths.eventKind))
        var totals: [MoveMonths.Total] = []
        var page = try await database.records(matching: query, resultsLimit: 200)
        while true {
            for (_, result) in page.matchResults {
                let record = try result.get()
                if let total = MoveMonths.Total(rider: record["rider"] as? String, title: record["title"] as? String,
                                                 body: record["body"] as? String, at: record["at"] as? Date) { totals.append(total) }
            }
            guard let next = page.queryCursor else { return totals }
            page = try await database.records(continuingMatchFrom: next, resultsLimit: 200)
        }
    }

    #if PREVIEW
    /// `-demoRace distance|points|time|rides|calories|off`: a home with that race, with `-demoRaceChallenges` its weekly
    /// challenges and with `-demoPrize` a prize. `-demoCalories` races this month on the red Move ring with a prize and one
    /// rider's percentage; `-demoCaloriesSoon` shows the days before the first such month.
    nonisolated static func demoRace(_ riders: [Rider]) -> RaceRules? {
        let month = Challenges.YearMonth(containing: Date()), first = month.plusMonths(-3)
        let dollars = arguments.contains("-demoPrize") ? 100 : 0, challenges = arguments.contains("-demoRaceChallenges")
        if arguments.contains(where: { $0.hasPrefix("-demoCalories") }) {
            let from = month.plusMonths(arguments.contains("-demoCaloriesSoon") ? 1 : 0)
            return RaceRules(rules: [.init(from: first, counts: .distance, challenges: true, dollars: 100),
                                     .init(from: from, counts: .move, challenges: true, dollars: 100, percent: riders.first.map { [$0.profileKey: 90] } ?? [:])])
        }
        guard let name = UserDefaults.standard.string(forKey: "demoRace") else { return nil }
        return RaceRules(rules: [.init(from: dollars > 0 ? first : nil, counts: .init(rawValue: name), challenges: challenges, dollars: dollars)])
    }

    /// `-demoCaloriesAlone` has the second rider's iPhone not sharing yet.
    nonisolated private static func demoMove(_ riders: [Rider]) -> MoveMonths {
        let now = Date(), month = MoveMonths.month(of: now), alone = arguments.contains("-demoCaloriesAlone")
        return MoveMonths(zip(riders.prefix(alone ? 1 : 2), [(Int64(9_925), 240.0), (7_619, 2_400)]).compactMap { rider, sample in
            .init(rider: rider, month: month, calories: sample.0, read: now.addingTimeInterval(-sample.1))
        })
    }
    nonisolated private static var arguments: [String] { ProcessInfo.processInfo.arguments }
    #endif

    private static func describe(_ error: Error, haveCopy: Bool) -> String {
        let copy = haveCopy ? " Showing the last saved copy." : ""
        guard let ck = error as? CKError else { return "Couldn’t reach iCloud." + copy }
        switch ck.code {
        case .networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy:
            return "Offline." + copy
        case .badContainer, .missingEntitlement, .permissionFailure, .notAuthenticated:
            return "This device can’t access the bike backup." + copy
        default:
            return "iCloud error: \(ck.localizedDescription)." + copy
        }
    }

    /// Field names match the bike's CloudSync. Deletion markers and unknown riders are skipped.
    nonisolated static func ride(_ record: CKRecord) -> HouseholdRide? {
        if (record["deleted"] as? Int64 ?? 0) == 1 { return nil }
        guard let name = record["rider"] as? String, let rider = Rider(rawValue: name) else { return nil }
        let duration = record["durationMs"] as? Int64 ?? 0
        guard duration >= 1000, duration <= 86_400_000 else { return nil }
        let summary = record["heart"] as? String
        let heart = summary.flatMap(RideHeartSummary.init)
        let estimate = (record["source"] as? String) == "bike" ? summary.flatMap { ZoneScore.estimate(from: $0) } : nil
        return HouseholdRide(id: record.recordID.recordName, rider: rider,
                             mode: record["mode"] as? String ?? "free", title: record["title"] as? String ?? "Free ride",
                             classURL: record["classUrl"] as? String, completedAt: record["completedAt"] as? Date,
                             durationMs: duration, measuredMs: record["measuredMs"] as? Int64 ?? 0,
                             workJoules: record["workJoules"] as? Double ?? 0, distanceMeters: record["distanceMeters"] as? Double ?? 0,
                             averageCadence: record["averageCadence"] as? Double ?? 0, maxWatts: record["maxWatts"] as? Double ?? 0,
                             averageHeart: heart?.average, maxHeart: heart?.maximum, zoneMs: heart?.zoneMs, zoneMax: heart?.zoneMax,
                             estimatedPoints: estimate)
    }

    nonisolated static func settings(_ record: CKRecord) -> HouseholdSettings {
        var s = HouseholdSettings()
        for rider in HouseholdSeed.current?.members ?? [] {
            let key = rider.rawValue
            if let goal = record["goal\(key)Minutes"] as? Int64, goal > 0 { s.goalMinutes[rider] = goal }
            if let name = record["fund\(key)Name"] as? String, !name.isEmpty { s.fundName[rider] = name }
            if let target = record["fund\(key)Target"] as? Int64, target > 0 { s.fundTarget[rider] = target }
        }
        return s
    }

}

// MARK: - Rider photos (the gym's server, and RiderPhoto records)

/// The gym's own server, where it keeps everybody's picture (companion 2.4; `ServerPictures` in the iPhone app).
@MainActor
protocol PictureServer: AnyObject {
    /// It has this person's picture, and this device may change it there.
    func keeps(_ rider: Rider) -> Bool
    /// The picture on this device is another one now: chosen or taken away here, or a newer one from iCloud.
    func changed(_ rider: Rider, here: Bool)
}

/// The profile photos on this device. The newest change wins, whether it was made here, on the gym's server or in iCloud.
///
/// With a gym server that keeps pictures, a change made here goes there first; a refusal puts the old picture back. The
/// household this build came with also has them in the build's own iCloud container, which its older phones and bikes still
/// read:
///
/// Each photo is a 512-pixel JPEG in a RiderPhoto record in the container's public database (fields `rider`,
/// `photo`, `updatedAt`, `removed`). Only a record's creator may change it, so each iCloud user writes their own record
/// per rider, `photo-<rider>-<short hash of their iCloud user ID>`, and updates it in place. Readers take the rider's
/// newest record by `updatedAt`; `removed == 1` means no photo. A photo chosen while iCloud can't take it (offline,
/// signed out, or before the record type is deployed) stays on this device and uploads on a later household refresh.
/// The app group holds the local cache (RiderPhotoStore).
@MainActor
final class RiderPhotos: ObservableObject {
    static let shared = RiderPhotos()
    /// Bumps whenever a photo is chosen, removed or arrives from another device.
    @Published private(set) var version = 0
    /// Why a rider's photo hasn't reached the others yet ("Will sync when iCloud is ready"), or why it was put back.
    @Published private var notes: [Rider: String] = [:]
    /// Preview builds keep photos on the device and never touch iCloud.
    private(set) var sample = false
    private var entries: [String: RiderPhotoStore.Entry]
    private var images: [Rider: UIImage] = [:]
    private var syncing = false
    /// Asked to sync while a sync was running (e.g. a photo chosen mid-upload): go round once more.
    private var again = false

    private var cloudMembers: [Rider] = []
    /// Disconnecting and reconnecting the same rider also ends the previous transfer.
    private var connection = UUID()
    /// Asked before iCloud, where there is one.
    weak var server: PictureServer?
    /// What a change made here stands in place of, while the server is asked about it. Until then iCloud waits too.
    private var replaced: [Rider: (entry: RiderPhotoStore.Entry?, jpeg: Data?)] = [:]
    private init() { entries = RiderPhotoStore.index() }

    func configure(_ directory: HouseholdDirectory?, sample: Bool) {
        connection = UUID()
        self.sample = sample
        cloudMembers = !sample && AppBuild.cloudContainer != nil && directory?.isOwn == true ? directory?.riders.filter(\.isSeeded) ?? [] : []
        images.removeAll()
        notes.removeAll()
        #if os(iOS)
        if sample { useSamples(directory?.riders ?? []) }
        #endif
    }

    /// The same people with a new color or name: their pictures stay.
    func rename(_ directory: HouseholdDirectory) {
        cloudMembers = cloudMembers.compactMap { directory.rider(id: $0.id) }
    }

    func syncs(_ rider: Rider) -> Bool { cloudMembers.contains(rider) }

    func hasPhoto(_ rider: Rider) -> Bool { image(for: rider) != nil }

    /// The rider's photo, decoded once per change; nil shows their initial instead.
    func image(for rider: Rider) -> UIImage? {
        if let image = images[rider] { return image }
        guard let entry = entries[rider.rawValue], !entry.removed,
              let data = RiderPhotoStore.data(rider), let image = UIImage(data: data) else { return nil }
        images[rider] = image
        return image
    }

    /// Whether any photo chosen here is still waiting to reach iCloud.
    var hasPending: Bool { cloudMembers.contains { entries[$0.id]?.pending == true } }

    /// A few words when a rider's photo is not on the other devices yet, or was put back; nil when all is well.
    func note(on rider: Rider) -> String? {
        notes[rider] ?? (entries[rider.id]?.home == true && replaced[rider] == nil ? "Will sync when your gym answers" : nil)
    }

    /// Saves a new photo for `rider` (a square JPEG) and sends it to the other devices.
    func set(_ jpeg: Data, for rider: Rider) { change(to: jpeg, for: rider) }

    /// Goes back to the rider's initial, on every device.
    func remove(_ rider: Rider) { change(to: nil, for: rider) }

    private func change(to jpeg: Data?, for rider: Rider) {
        let old = current(rider), asks = server?.keeps(rider) == true
        let picture = asks && replaced[rider] == nil ? RiderPhotoStore.data(rider) : nil
        // Newer than what it replaces, whatever the clocks say.
        let date = max(Self.now(), old.map { Self.whole($0.updatedAt.addingTimeInterval(0.001)) } ?? .distantPast)
        let entry = RiderPhotoStore.Entry(updatedAt: date, removed: jpeg == nil, pending: syncs(rider), home: asks ? true : nil)
        guard RiderPhotoStore.write(jpeg, entry: entry, for: rider) else {
            notes[rider] = "Couldn’t save the photo on this device"; return
        }
        if asks, replaced[rider] == nil { replaced[rider] = (old, picture) }
        notes[rider] = nil
        apply(entry, for: rider)
        if asks { server?.changed(rider, here: true) } else if syncs(rider) { startUpload() }
    }

    // MARK: With the gym's server

    /// What this device knows about the rider's photo; nil when it has none and never heard of one.
    func standing(_ rider: Rider) -> RiderPhotoStore.Entry? { current(rider) }

    /// A person's picture from the gym's server, or nil: taken away there. Older phones and bikes find it in iCloud.
    func take(_ jpeg: Data?, as photo: PersonPhoto, for rider: Rider) {
        let entry = RiderPhotoStore.Entry(updatedAt: photo.date, removed: jpeg == nil, pending: syncs(rider), etag: photo.etag)
        guard RiderPhotoStore.write(jpeg, entry: entry, for: rider) else { return }
        apply(entry, for: rider)
        settle(entry, for: rider)
    }

    /// The server has `change` now, under its own time and name. One that was made after it stays as it is, and stays the
    /// newer one: the server's clock may be ahead, and this phone couldn't know its time for `change` yet.
    func sent(_ change: RiderPhotoStore.Entry, as photo: PersonPhoto?, for rider: Rider) {
        guard var entry = entries[rider.id] else { return }
        guard entry.updatedAt == change.updatedAt else {
            guard let photo, entry.home == true, entry.updatedAt <= photo.date else { return }
            entry.updatedAt = Self.whole(photo.date.addingTimeInterval(0.001))
            RiderPhotoStore.update(entry, for: rider)
            entries[rider.id] = entry
            return
        }
        if let photo { entry.updatedAt = photo.date; entry.etag = photo.etag }
        entry.home = nil
        settle(entry, for: rider)
    }

    /// The server can't be asked right now: the change waits with its time, and iCloud needn't.
    func waits(_ change: RiderPhotoStore.Entry, note: String, for rider: Rider) {
        guard let entry = entries[rider.id], entry.updatedAt == change.updatedAt else { return }
        settle(entry, note: note, for: rider)
    }

    /// The server said no to a change made here. The old picture comes back; what is no longer known is as good as never
    /// set, so that the next answer from anywhere fills it.
    func putBack(_ change: RiderPhotoStore.Entry, note: String, for rider: Rider) {
        guard entries[rider.id]?.updatedAt == change.updatedAt else { return }
        let old = replaced[rider]
        let entry = old?.entry ?? RiderPhotoStore.Entry(updatedAt: Date(timeIntervalSince1970: 0), removed: true)
        guard RiderPhotoStore.write(old?.jpeg, entry: entry, for: rider) else { return }
        apply(entry, for: rider)
        settle(entry, note: note, for: rider)
    }

    private func settle(_ entry: RiderPhotoStore.Entry, note: String? = nil, for rider: Rider) {
        RiderPhotoStore.update(entry, for: rider)
        entries[rider.id] = entry
        replaced[rider] = nil
        notes[rider] = note
        if entry.pending { startUpload() }
    }

    // MARK: With iCloud

    private func startUpload() {
        guard !cloudMembers.isEmpty else { return }
        Task { await sync() }
    }

    /// Uploads photos chosen here, then takes each rider's newest photo from iCloud. Part of the household refresh;
    /// never throws, and anything that fails is retried on the next refresh.
    func sync() async {
        guard !cloudMembers.isEmpty, let container = HouseholdCloud.container else { return }
        if syncing { again = true; return }
        syncing = true; defer { syncing = false }
        let database = container.publicCloudDatabase
        repeat {
            again = false
            let started = connection
            await push(container: container, database: database)
            if started == connection { await pull(database) }
        } while again
    }

    /// Saves each pending photo (or removal) to this iCloud user's record for that rider, updating it in place.
    private func push(container: CKContainer, database: CKDatabase) async {
        let started = connection
        for rider in cloudMembers {
            guard syncs(rider) else { return }
            guard let entry = entries[rider.rawValue], entry.pending, replaced[rider] == nil else { continue }
            var upload: URL?
            defer { if let upload { try? FileManager.default.removeItem(at: upload) } }
            do {
                let user = try await container.userRecordID()
                guard started == connection, syncs(rider) else { return }
                // The file may now hold another choice that the gym has yet to accept.
                guard entries[rider.rawValue] == entry, replaced[rider] == nil else { continue }
                let digest = SHA256.hash(data: Data(user.recordName.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
                let name = "photo-\(rider.rawValue)-\(digest)"
                let record = CKRecord(recordType: RiderPhotoStore.recordType, recordID: CKRecord.ID(recordName: name))
                record["rider"] = rider.rawValue
                record["updatedAt"] = entry.updatedAt
                record["removed"] = Int64(entry.removed ? 1 : 0)
                if entry.removed {
                    record["photo"] = nil
                } else {
                    guard let data = RiderPhotoStore.data(rider) else { continue }
                    // CloudKit reads the asset during the upload, so it gets its own copy.
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent("rider-photo-\(UUID().uuidString).jpg")
                    try data.write(to: url)
                    upload = url
                    record["photo"] = CKAsset(fileURL: url)
                }
                let result = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys, atomically: false)
                guard started == connection, syncs(rider) else { return }
                guard let saved = result.saveResults[record.recordID] else { continue }
                _ = try saved.get()
                // A newer choice made during the upload stays pending and goes next time.
                guard var current = entries[rider.rawValue], current == entry, replaced[rider] == nil else { continue }
                current.pending = false
                current.recordName = name
                RiderPhotoStore.update(current, for: rider)
                entries[rider.rawValue] = current
                say(nil, for: rider)
            } catch {
                guard started == connection, syncs(rider) else { return }
                guard entries[rider.rawValue] == entry else { continue }
                say(Self.note(for: error), for: rider)
            }
        }
    }

    /// Takes each rider's newest RiderPhoto record when it's newer than what this device has.
    private func pull(_ database: CKDatabase) async {
        let started = connection
        for rider in cloudMembers {
            guard started == connection, syncs(rider) else { return }
            guard replaced[rider] == nil else { continue }
            let query = CKQuery(recordType: RiderPhotoStore.recordType, predicate: NSPredicate(format: "rider == %@", rider.rawValue))
            query.sortDescriptors = [NSSortDescriptor(key: "updatedAt", ascending: false)]
            let newest: CKRecord?
            do {
                // Without the photo first, so an unchanged photo is never downloaded again.
                let page = try await database.records(matching: query, desiredKeys: ["rider", "updatedAt", "removed"], resultsLimit: 1)
                newest = page.matchResults.compactMap { try? $0.1.get() }.first
            } catch {
                return // Offline, or the record type isn't deployed yet: keep what's cached and try on the next refresh.
            }
            guard started == connection, syncs(rider) else { return }
            guard replaced[rider] == nil, let newest, let updatedAt = newest["updatedAt"] as? Date,
                  Self.isNewer(updatedAt, than: current(rider)) else { continue }
            let entry = RiderPhotoStore.Entry(updatedAt: updatedAt, removed: (newest["removed"] as? Int64 ?? 0) == 1,
                                              recordName: newest.recordID.recordName)
            var jpeg: Data?
            if !entry.removed {
                guard let full = try? await database.record(for: newest.recordID) else { continue }
                guard started == connection, syncs(rider) else { return }
                // An in-place update between the two reads needs fresh metadata on the next sync.
                guard full["updatedAt"] as? Date == updatedAt, (full["removed"] as? Int64 ?? 0) == 0,
                      let asset = full["photo"] as? CKAsset,
                      let url = asset.fileURL, let data = try? Data(contentsOf: url), data.count <= RiderPhotoStore.maximumBytes,
                      UIImage(data: data) != nil else { continue }
                jpeg = data
            }
            // The rider may have picked a photo here while this was downloading.
            guard replaced[rider] == nil, Self.isNewer(updatedAt, than: current(rider)),
                  RiderPhotoStore.write(jpeg, entry: entry, for: rider) else { continue }
            apply(entry, for: rider)
            replaced[rider] = nil
            notes[rider] = nil
            server?.changed(rider, here: false)
        }
    }

    /// iCloud's own troubles matter only where nobody else keeps the picture.
    private func say(_ note: String?, for rider: Rider) {
        if server?.keeps(rider) != true { notes[rider] = note }
    }

    /// This device's entry, ignoring one whose image has gone missing (so it's fetched again).
    private func current(_ rider: Rider) -> RiderPhotoStore.Entry? {
        guard let entry = entries[rider.rawValue] else { return nil }
        return entry.removed || entry.pending || RiderPhotoStore.data(rider) != nil ? entry : nil
    }

    /// A remote change applies when this device has nothing, or something older. Equal means it's the same change.
    static func isNewer(_ remote: Date, than local: RiderPhotoStore.Entry?) -> Bool {
        guard let local else { return true }
        return remote > local.updatedAt
    }

    private func apply(_ entry: RiderPhotoStore.Entry, for rider: Rider) {
        entries[rider.rawValue] = entry
        images[rider] = nil
        version += 1
        if entry.pending { say("Saving to iCloud…", for: rider) }
        if !sample { WidgetCenter.shared.reloadAllTimelines() }
    }

    static func note(for error: Error) -> String {
        switch (error as? CKError)?.code {
        case .networkUnavailable?, .networkFailure?: return "Will sync when you’re back online"
        case .notAuthenticated?: return "Will sync once this device is signed in to iCloud"
        default: return "Will sync when iCloud is ready"
        }
    }

    /// Whole milliseconds, as CloudKit stores them, so a change compares equal to its own record.
    private static func now() -> Date { whole(Date()) }
    private static func whole(_ date: Date) -> Date { Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded() / 1000) }
}

#if os(iOS)
extension RiderPhotos {
    /// Preview builds: photos stay on this device, and riders show their initials until a photo is chosen.
    /// `-samplePhotos` starts with labelled sample portraits (generated gradients, not people) instead.
    func useSamples(_ members: [Rider]) {
        sample = true
        guard ProcessInfo.processInfo.arguments.contains("-samplePhotos") else { return }
        for rider in members where entries[rider.rawValue] == nil {
            guard let jpeg = Self.samplePortrait(rider).jpegData(compressionQuality: 0.8) else { continue }
            let entry = RiderPhotoStore.Entry(updatedAt: Self.now(), sample: true)
            if RiderPhotoStore.write(jpeg, entry: entry, for: rider) { entries[rider.rawValue] = entry }
        }
        version += 1
    }

    /// A clearly labelled stand-in portrait: a soft gradient, an abstract head and shoulders, and "SAMPLE" across the front.
    /// `aspect` above 1 widens the picture around the same figure (for the crop sheet's demo).
    static func samplePortrait(_ rider: Rider, side: CGFloat = CGFloat(RiderPhotoStore.pixelSize), aspect: CGFloat = 1) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let width = (side * max(1, aspect)).rounded()
        let (top, bottom): (UIColor, UIColor) = rider.bikeSlot == 1
            ? (UIColor(red: 0.98, green: 0.55, blue: 0.62, alpha: 1), UIColor(red: 0.47, green: 0.16, blue: 0.42, alpha: 1))
            : (UIColor(red: 0.36, green: 0.86, blue: 0.80, alpha: 1), UIColor(red: 0.14, green: 0.20, blue: 0.52, alpha: 1))
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: side), format: format).image { context in
            let cg = context.cgContext
            let unit = side / 512, left = (width - side) / 2
            let colors = [top.cgColor, bottom.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width * 0.4, y: side),
                                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            UIColor(white: 1, alpha: 0.30).setFill()
            cg.fillEllipse(in: CGRect(x: left + 166 * unit, y: 92 * unit, width: 180 * unit, height: 196 * unit))
            UIBezierPath(roundedRect: CGRect(x: left + 76 * unit, y: 318 * unit, width: 360 * unit, height: 300 * unit), cornerRadius: 170 * unit).fill()
            let label = NSAttributedString(string: "SAMPLE", attributes: [
                .font: UIFont.systemFont(ofSize: 62 * unit, weight: .heavy),
                .foregroundColor: UIColor(white: 1, alpha: 0.92),
                .kern: 6 * unit,
            ])
            let size = label.size()
            label.draw(at: CGPoint(x: (width - size.width) / 2, y: 372 * unit))
        }
    }
}
#endif
