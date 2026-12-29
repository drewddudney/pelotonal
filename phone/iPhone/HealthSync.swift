import Foundation
import HealthKit
import RideCore

/// Saves this phone owner's bike rides to their Apple Health as indoor cycling workouts with active calories and distance.
/// Rides a watch workout already recorded are skipped so calories are never counted twice. Heart rate isn't written
/// from here; it reaches Health through the watch's own workout. The owner is fixed when it's turned on, so switching
/// the app to someone else's profile never puts their rides in this phone's Health.
@MainActor
final class HealthSync: ObservableObject {
    @Published var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: "health-export") } }
    /// Whose rides (set when it's turned on; an install from before this keeps the profile it first syncs for).
    private var owner: Rider? {
        get { HouseholdDirectory.savedRider("health-export-owner") }
        set { UserDefaults.standard.set(newValue?.rawValue, forKey: "health-export-owner") }
    }
    @Published private(set) var status = "Off"
    @Published private(set) var busy = false
    private let store = HKHealthStore()
    private var savedKey: String {
        guard let owner, !owner.isSeeded else { return "health-exported-rides" }
        return "health-exported-rides.\(owner.id)"
    }
    func configure(_ directory: HouseholdDirectory?) {
        let previous = UserDefaults.standard.string(forKey: "health-export-owner")
        if enabled, let previous, directory?.rider(id: previous) == nil {
            enabled = false
            status = "Off"
        }
    }
    private var saved: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: savedKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: savedKey) }
    }
    private let energy = HKQuantityType(.activeEnergyBurned), distance = HKQuantityType(.distanceCycling)

    init() {
        enabled = UserDefaults.standard.bool(forKey: "health-export")
        if enabled { status = "Waiting for bike rides" }
    }

    /// Turning it on asks for Health permission, then saves any rides not yet in Health.
    func turnOn(rides: [HouseholdRide], owner: Rider) async {
        guard !owner.isDemo else { return }
        guard HKHealthStore.isHealthDataAvailable() else { status = "Apple Health isn’t available on this device"; enabled = false; return }
        do {
            try await store.requestAuthorization(toShare: [HKObjectType.workoutType(), energy, distance], read: [HKObjectType.workoutType()])
            guard store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized else {
                status = "Allow Pelotonal to save workouts in Settings → Health → Data Access"; enabled = false; return
            }
            guard HouseholdDirectory.cached()?.rider(id: owner.id) != nil else { return }
            enabled = true
            self.owner = owner
            await sync(rides: rides, owner: owner)
        } catch { status = error.localizedDescription; enabled = false }
    }

    func sync(rides: [HouseholdRide], owner: Rider) async {
        guard enabled, !busy, store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized else { return }
        busy = true; defer { busy = false }
        if UserDefaults.standard.string(forKey: "health-export-owner") == nil, owner.isSeeded {
            self.owner = owner
        }
        guard let owner = self.owner else { return }
        let prefix = owner.isSeeded ? "" : owner.id + "/"
        let now = Date()
        let known = saved
        let mine = rides.filter { $0.rider == owner }
        guard mine.contains(where: { HealthExport.eligible($0, owner: owner, saved: known, now: now) }) else {
            status = mine.contains(where: { $0.interval != nil }) ? "Up to date with Apple Health" : "No bike rides to save yet"
            return
        }

        // Keep the full lookup window for prior exports, including rides with corrected dates.
        let spans = mine.lazy.compactMap(\.interval)
        guard let first = spans.map(\.start).min(), let last = spans.map(\.end).max() else { return }
        do {
            let existing = try await workouts(from: first.addingTimeInterval(-3600), to: last.addingTimeInterval(3600))
            var done = known
            var others: [DateInterval] = []
            for workout in existing {
                if let value = workout.metadata?[Self.rideKey] {
                    if let id = value as? String, id.hasPrefix(prefix) {
                        done.insert(String(id.dropFirst(prefix.count)))
                    }
                } else {
                    others.append(DateInterval(start: workout.startDate, end: workout.endDate))
                }
            }
            let pending = HealthExport.pending(mine, owner: owner, saved: done, existingWorkouts: others, now: now)
            var count = 0
            for ride in pending {
                guard enabled, self.owner == owner else { return }
                try await save(ride, identifier: prefix + ride.id)
                done.insert(ride.id)
                count += 1
            }
            guard enabled, self.owner == owner else { return }
            if done != known { saved = done }
            status = count > 0 ? "Saved \(count) bike ride\(count == 1 ? "" : "s") to Apple Health" : "Up to date with Apple Health"
        } catch { status = "Couldn’t save to Health: \(error.localizedDescription)" }
    }

    /// Something was saved from here once.
    static var hasCopies: Bool {
        UserDefaults.standard.dictionaryRepresentation().contains { key, value in
            (key.hasPrefix("health-exported-rides") || key.hasPrefix("health-tonal-saved-")) && (value as? [Any])?.isEmpty == false
        }
    }

    /// Takes every lift and ride out of Health that this app copied there from a gym, whoever's they were, with their
    /// calories and miles. What the Watch recorded is no copy and stays. Returns how many went.
    static func removeCopies() async throws -> Int {
        let store = HKHealthStore()
        let copies = try await HKSampleQueryDescriptor(predicates: [.workout(NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: .default()),
            NSCompoundPredicate(orPredicateWithSubpredicates: [TonalHealthExport.activityKey, rideKey].map { HKQuery.predicateForObjects(withMetadataKey: $0) })
        ]))], sortDescriptors: []).result(for: store)
        for copy in copies {
            for type in [HKQuantityType(.activeEnergyBurned), HKQuantityType(.distanceCycling)] {
                do { try await store.deleteObjects(of: type, predicate: HKQuery.predicateForObjects(from: copy)) }
                catch let error as HKError where error.code == .errorNoData || error.code == .errorAuthorizationDenied {}
            }
        }
        if !copies.isEmpty { try await store.delete(copies) }
        // Turned on again, everything is saved again.
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where ["health-exported-rides", "health-tonal-saved-", "health-tonal-horizon-", "health-tonal-older-"].contains(where: key.hasPrefix) {
            defaults.removeObject(forKey: key)
        }
        return copies.count
    }
    private static let rideKey = "RideTogetherRideID"

    private func workouts(from start: Date, to end: Date) async throws -> [HKWorkout] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        return try await withCheckedThrowingContinuation { done in
            store.execute(HKSampleQuery(sampleType: .workoutType(), predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, error in
                if let error { done.resume(throwing: error) } else { done.resume(returning: samples as? [HKWorkout] ?? []) }
            })
        }
    }

    private func save(_ ride: HouseholdRide, identifier: String) async throws {
        guard let span = ride.interval, let kcal = ride.activeCalories else { return }
        let configuration = HKWorkoutConfiguration(); configuration.activityType = .cycling; configuration.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
        try await builder.beginCollection(at: span.start)
        var samples: [HKSample] = [HKQuantitySample(type: energy, quantity: HKQuantity(unit: .kilocalorie(), doubleValue: kcal), start: span.start, end: span.end)]
        if ride.hasMeasuredDistance, ride.distanceMeters > 0 {
            samples.append(HKQuantitySample(type: distance, quantity: HKQuantity(unit: .meter(), doubleValue: ride.distanceMeters), start: span.start, end: span.end))
        }
        try await builder.addSamples(samples)
        try await builder.addMetadata([HKMetadataKeyIndoorWorkout: true, Self.rideKey: identifier, "RideTogetherTitle": ride.title,
                                       HKMetadataKeySyncIdentifier: "ride-together-\(identifier)", HKMetadataKeySyncVersion: 1])
        try await builder.endCollection(at: span.end)
        _ = try await builder.finishWorkout()
    }
}
