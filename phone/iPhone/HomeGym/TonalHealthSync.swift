import Foundation
import HealthKit
import RideCore

/// Saves one person's Tonal lifts to this iPhone's Apple Health as traditional strength workouts (indoor), with the
/// Tonal's calories as active energy and its heart rate, volume and reps as metadata. The person is fixed when it's
/// turned on, so switching the app to someone else's profile never puts their lifts in this phone's Health.
///
/// Only lifts recorded at home are saved; history imported from Tonal's cloud stays out. Passes after the first, after each
/// Tonal refresh, read only the newest pages. Lifts a watch workout
/// already covers are skipped (`TonalHealthExport`). Lifts an earlier version saved from the old history are listed
/// (`olderIDs`) for the Health screen to offer removing; nothing is deleted without that confirmation.
@MainActor
final class TonalHealthSync: ObservableObject {
    @Published private(set) var enabled: Bool
    /// Whose lifts (the profile picked when it was turned on).
    @Published private(set) var owner: Rider?
    @Published private(set) var status = "Off"
    @Published private(set) var busy = false
    /// While the history saves: lifts done and lifts to do.
    @Published private(set) var progress: (done: Int, of: Int)?
    /// Lift ids Pelotonal once saved to Health from the imported history, still in Health.
    @Published private(set) var olderIDs: [String] = [] {
        didSet { defaults.set(olderIDs, forKey: olderKey) }
    }
    /// What the last removal did.
    @Published private(set) var olderNote: String?

    private let store = HKHealthStore()
    private let defaults = UserDefaults.standard
    private let energy = HKQuantityType(.activeEnergyBurned)
    private static let idKey = TonalHealthExport.activityKey
    private static let pageSize = 100

    private var horizonKey: String { "health-tonal-horizon-\(owner?.rawValue ?? "")" }
    private var savedKey: String { "health-tonal-saved-\(owner?.rawValue ?? "")" }
    private var olderKey: String { "health-tonal-older-\(owner?.rawValue ?? "")" }
    private var saved: Set<String> {
        get { Set(defaults.stringArray(forKey: savedKey) ?? []) }
        set { defaults.set(Array(newValue), forKey: savedKey) }
    }

    init() {
        enabled = defaults.bool(forKey: "health-tonal")
        owner = HouseholdDirectory.savedRider("health-tonal-owner")
        if enabled, owner == nil { enabled = false }
        if enabled { status = "Waiting for the Tonal" }
        olderIDs = defaults.stringArray(forKey: olderKey) ?? []
    }

    func configure(_ directory: HouseholdDirectory?) {
        guard let owner else { return }
        // Their server may know the same person under another key now.
        if let now = directory?.rider(id: owner.id) { return self.owner = now }
        turnOff()
        self.owner = nil
        olderIDs = []
    }

    private func authorized(_ owner: Rider, client: HomeGymClient) -> Bool {
        guard let directory = HouseholdDirectory.cached(), directory.rider(id: owner.id) != nil else { return false }
        return (try? CompanionAddress(client.baseURL.absoluteString).scope) == directory.scope
    }

    /// Turning it on asks for Health permission, fixes whose lifts these are, then saves the history.
    func turnOn(owner: Rider, client: HomeGymClient?) async {
        guard !owner.isDemo else { return }
        guard HKHealthStore.isHealthDataAvailable() else { status = "Apple Health isn’t available on this device"; return }
        do {
            try await store.requestAuthorization(toShare: [HKObjectType.workoutType(), energy], read: [HKObjectType.workoutType()])
        } catch { status = error.localizedDescription; return }
        guard store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized else {
            status = "Allow Pelotonal to save workouts in Settings → Health → Data Access & Devices"; return
        }
        guard let client, authorized(owner, client: client) else { return }
        if self.owner != owner { defaults.removeObject(forKey: "health-tonal-horizon-\(owner.rawValue)") }
        self.owner = owner
        enabled = true
        defaults.set(owner.rawValue, forKey: "health-tonal-owner")
        defaults.set(true, forKey: "health-tonal")
        await sync(client: client)
    }

    func turnOff() {
        enabled = false
        defaults.set(false, forKey: "health-tonal")
        status = "Off"
        progress = nil
    }

    /// They were all taken out of Health.
    func forgotCopies() { olderIDs = []; olderNote = nil }

    /// Saves lifts not yet in Health. Safe to call often: it does nothing while a pass runs, and stops quietly (to go on
    /// next time) when the server can't be reached or Health is locked.
    func sync(client: HomeGymClient?) async {
        guard enabled, !busy, let owner, let client, authorized(owner, client: client),
              store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized else { return }
        busy = true
        defer { busy = false; progress = nil }
        let key = HomeGymStore.key(owner)
        let prefix = owner.isSeeded ? "" : owner.id + "/"
        let horizon = defaults.object(forKey: horizonKey) as? Date
        status = horizon == nil ? "Reading \(owner.name)’s Tonal history…" : "Checking for new lifts…"
        do {
            try await removeReplaced()
            // 1. The lifts: every page on the first pass, the newest pages after that.
            var lifts: [GymActivity] = []
            var offset = 0
            while true {
                let page = try await client.activities(profile: key, limit: Self.pageSize, offset: offset)
                lifts += page.items
                offset += page.items.count
                if let total = page.total, offset >= total { break }
                guard TonalHealthExport.needsOlderPage(page.items, limit: Self.pageSize, horizon: horizon) else { break }
            }
            let now = Date()
            guard let nextHorizon = TonalHealthExport.nextHorizon(after: lifts) else {
                status = "No Tonal lifts yet"
                return
            }

            // 2. Recover prior exports and check for overlapping workouts.
            let known = saved
            var done = known
            let since = TonalHealthExport.since(horizon: horizon, saved: known, in: lifts)
            let pending = try await pendingLifts(lifts, saved: &done, since: since, now: now, prefix: prefix)
            guard enabled, self.owner == owner else { return }

            // 3. Save them, four details at a time.
            var count = 0, unreadable = 0
            if pending.count > 3 { progress = (0, pending.count) }
            for start in stride(from: 0, to: pending.count, by: 4) {
                let chunk = pending[start..<min(start + 4, pending.count)]
                // Turning it off stops a pass that's running, between lifts (it used to run to the end).
                guard enabled else { saved = done; status = "Off"; return }
                let details = try await withThrowingTaskGroup(of: (GymActivity, GymActivityDetail?).self) { group in
                    for lift in chunk {
                        group.addTask {
                            do { return (lift, try await client.activity(profile: key, id: lift.id)) } catch let failure as HomeGymError where !failure.isConnectivity {
                                return (lift, nil)  // this one can't be read now; it's tried again next pass
                            }
                        }
                    }
                    var out: [(GymActivity, GymActivityDetail?)] = []
                    for try await pair in group { out.append(pair) }
                    return out.sorted { ($0.0.start ?? .distantPast) < ($1.0.start ?? .distantPast) }
                }
                for (lift, detail) in details {
                    guard let detail else { unreadable += 1; continue }
                    guard let record = TonalHealthExport.record(lift, detail: detail, now: now) else { continue }
                    guard enabled, self.owner == owner, authorized(owner, client: client) else { return }
                    try await save(record, prefix: prefix)
                    done.insert(lift.id)
                    count += 1
                }
                guard enabled, self.owner == owner else { return }
                saved = done
                if progress != nil { progress = (count, pending.count); status = "Saving lifts to Apple Health: \(count) of \(pending.count)" }
            }
            if pending.isEmpty && done != known { saved = done }
            // Keep the previous horizon so an unreadable lift is tried again next time.
            if unreadable == 0, nextHorizon != horizon { defaults.set(nextHorizon, forKey: horizonKey) }
            let note = unreadable > 0 ? " (\(unreadable) couldn’t be read; tried again next time)" : ""
            status = count > 0 ? "Saved \(count) Tonal lift\(count == 1 ? "" : "s") to Apple Health\(note)" : "Up to date with Apple Health"
        } catch let failure as HomeGymError {
            status = failure.isConnectivity ? "Waiting for your gym to reconnect" : "Paused: \(failure.localizedDescription)"
        } catch {
            status = "Paused, carries on next time: \(error.localizedDescription)"
        }
    }

    private func pendingLifts(_ lifts: [GymActivity], saved: inout Set<String>, since: Date?, now: Date, prefix: String) async throws -> [GymActivity] {
        guard lifts.contains(where: { TonalHealthExport.candidateSpan($0, saved: saved, since: since, now: now) != nil }) else {
            return []
        }
        // After a reinstall, Health may know about exports missing from the local list.
        for workout in try await ownWorkouts() {
            if let id = workout.metadata?[Self.idKey] as? String, id.hasPrefix(prefix) {
                saved.insert(String(id.dropFirst(prefix.count)))
            }
        }
        let starts = lifts.compactMap { TonalHealthExport.candidateSpan($0, saved: saved, since: since, now: now)?.start }
        guard let first = starts.min() else { return [] }
        let others = try await workouts(from: first.addingTimeInterval(-3600), to: now).filter { $0.metadata?[Self.idKey] == nil }
        // A lift our watch recorded, even only its end, is the watch's to make whole (`WholeLift`).
        let watch = others.filter {
            $0.workoutActivityType == .traditionalStrengthTraining && $0.metadata?[TrackedWorkout.machineKey] as? String == TrackedWorkout.Machine.tonal.rawValue
        }
        return TonalHealthExport.pending(lifts, saved: saved, existingWorkouts: others.map { DateInterval(start: $0.startDate, end: $0.endDate) },
                                         watch: watch.map { DateInterval(start: $0.startDate, end: $0.endDate) }, since: since, now: now)
    }

    /// Lifts saved from here before the watch made its own workout of them whole: one of the two is enough.
    func removeReplaced() async throws {
        guard let owner else { return }
        let prefix = owner.isSeeded ? "" : owner.id + "/", whole = Set(WholeLiftSync.replaced.map { prefix + $0 })
        guard !whole.isEmpty, store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized else { return }
        let twice = try await ownWorkouts().filter(savedByThisApp).filter { whole.contains($0.metadata?[Self.idKey] as? String ?? "") }
        guard !twice.isEmpty else { return }
        for workout in twice { try await deleteObjects(of: energy, predicate: HKQuery.predicateForObjects(from: workout)) }
        try await store.delete(twice)
    }

    /// Lists the lifts Pelotonal once saved from the imported history: its own Tonal workouts in Health whose lift the server
    /// lists as such. Reads only (the whole list, a few pages); deletes nothing. A read that fails part way
    /// keeps the last list.
    func findOlder(client: HomeGymClient?) async {
        guard let owner, owner.isSeeded, let client, authorized(owner, client: client), HKHealthStore.isHealthDataAvailable(),
              store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized else { return }
        do {
            let own = try await ownWorkouts().filter(savedByThisApp).compactMap { $0.metadata?[Self.idKey] as? String }
            guard !own.isEmpty else { olderIDs = []; return }
            let key = HomeGymStore.key(owner)
            var cloud = Set<String>()
            var offset = 0
            while true {
                let page = try await client.activities(profile: key, limit: Self.pageSize, offset: offset)
                cloud.formUnion(page.items.filter { !TonalHealthExport.recordedAtHome($0) }.map(\.id))
                offset += page.items.count
                if let total = page.total, offset >= total { break }
                guard page.items.count >= Self.pageSize else { break }
            }
            guard self.owner == owner, authorized(owner, client: client) else { return }
            olderIDs = TonalHealthExport.savedFromCloudHistory(ownSaved: own, cloudLifts: cloud, known: olderIDs)
        } catch {
            // The server or Health isn't reachable now: keep the last list; tried again when the screen opens.
        }
    }

    /// Deletes the lifts `findOlder` listed (each Pelotonal workout and the calories saved with it) from this iPhone's
    /// Health. Only called from the Health screen's confirmation. Workouts Pelotonal didn't save can't be touched.
    func removeOlder() async {
        guard owner?.isSeeded == true, !olderIDs.isEmpty, !busy else { return }
        busy = true
        defer { busy = false }
        let ids = Set(olderIDs)
        do {
            let doomed = try await ownWorkouts().filter(savedByThisApp).filter { ids.contains($0.metadata?[Self.idKey] as? String ?? "") }
            for workout in doomed {
                try await deleteObjects(of: energy, predicate: HKQuery.predicateForObjects(from: workout))
            }
            if !doomed.isEmpty { try await store.delete(doomed) }
            saved = saved.subtracting(ids)
            olderIDs = []
            olderNote = "Removed \(doomed.count) older lift\(doomed.count == 1 ? "" : "s") from Apple Health"
        } catch {
            olderNote = "Couldn’t remove them: \(error.localizedDescription)"
        }
    }

    // MARK: HealthKit

    /// Health lets an app delete only what it saved itself, so only those are ever listed or removed.
    private func savedByThisApp(_ workout: HKWorkout) -> Bool {
        workout.sourceRevision.source.bundleIdentifier == HKSource.default().bundleIdentifier
    }

    private func deleteObjects(of type: HKObjectType, predicate: NSPredicate) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            store.deleteObjects(of: type, predicate: predicate) { _, _, error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            }
        }
    }

    private func ownWorkouts() async throws -> [HKWorkout] {
        try await query(HKQuery.predicateForObjects(withMetadataKey: Self.idKey))
    }

    private func workouts(from start: Date, to end: Date) async throws -> [HKWorkout] {
        try await query(HKQuery.predicateForSamples(withStart: start, end: end))
    }

    private func query(_ predicate: NSPredicate) async throws -> [HKWorkout] {
        try await withCheckedThrowingContinuation { done in
            store.execute(HKSampleQuery(sampleType: .workoutType(), predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, error in
                if let error { done.resume(throwing: error) } else { done.resume(returning: samples as? [HKWorkout] ?? []) }
            })
        }
    }

    private static let tonal = HKDevice(name: "Tonal", manufacturer: "Tonal", model: "Tonal", hardwareVersion: nil,
                                        firmwareVersion: nil, softwareVersion: nil, localIdentifier: nil, udiDeviceIdentifier: nil)

    private func save(_ record: TonalHealthExport.Record, prefix: String) async throws {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: Self.tonal)
        try await builder.beginCollection(at: record.start)
        if let kcal = record.activeKcal {
            try await builder.addSamples([HKQuantitySample(type: energy, quantity: HKQuantity(unit: .kilocalorie(), doubleValue: kcal),
                                                           start: record.start, end: record.end, device: Self.tonal, metadata: nil)])
        }
        var metadata: [String: Any] = [
            HKMetadataKeyIndoorWorkout: true, HKMetadataKeyWorkoutBrandName: "Tonal",
            HKMetadataKeySyncIdentifier: prefix + record.syncIdentifier, HKMetadataKeySyncVersion: 1,
            Self.idKey: prefix + record.activityId, "HomeGymTitle": record.title,
        ]
        if let v = record.averageHeartRate { metadata["HomeGymAverageHeartRate"] = v }
        if let v = record.maxHeartRate { metadata["HomeGymMaxHeartRate"] = v }
        if let v = record.volumeLb { metadata["HomeGymVolumeLb"] = v }
        if let v = record.reps { metadata["HomeGymReps"] = v }
        try await builder.addMetadata(metadata)
        try await builder.endCollection(at: record.end)
        _ = try await builder.finishWorkout()
    }
}
