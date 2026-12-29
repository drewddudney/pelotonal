import Foundation
import HealthKit
import RideCore

/// Steps from Apple Health for the earned-time bank: each day's total (Health merges the watch's and the phone's
/// counts so nothing is counted twice), and a wake-up when new steps arrive, in the background too.
final class StepReader {
    enum Access: Equatable {
        /// No Health on this device.
        case unavailable
        /// Never asked: the permission sheet hasn't been shown.
        case notAsked
        /// Asked. Health never says whether reading was allowed; a day with no steps looks the same as "no".
        case asked
    }

    private let store = HKHealthStore()
    private let steps = HKQuantityType(.stepCount)
    private var observer: HKObserverQuery?

    func access() async -> Access {
        guard HKHealthStore.isHealthDataAvailable() else { return .unavailable }
        let status = try? await store.statusForAuthorizationRequest(toShare: [], read: [steps])
        return status == .unnecessary ? .asked : .notAsked
    }

    /// Shows Health's permission sheet for reading steps (once; after that it returns at once).
    func request() async -> Access {
        guard HKHealthStore.isHealthDataAvailable() else { return .unavailable }
        try? await store.requestAuthorization(toShare: [], read: [steps])
        return await access()
    }

    /// Each day's steps from `start`'s day to now, oldest first. Empty when Health has nothing or reading isn't allowed.
    func dailyTotals(since start: Date, now: Date, calendar: Calendar = .current) async -> [(day: Date, steps: Double)] {
        guard HKHealthStore.isHealthDataAvailable() else { return [] }
        let first = calendar.startOfDay(for: start)
        return await withCheckedContinuation { done in
            let query = HKStatisticsCollectionQuery(quantityType: steps,
                                                    quantitySamplePredicate: HKQuery.predicateForSamples(withStart: first, end: now),
                                                    options: .cumulativeSum, anchorDate: first, intervalComponents: DateComponents(day: 1))
            query.initialResultsHandler = { _, results, _ in
                var out: [(day: Date, steps: Double)] = []
                results?.enumerateStatistics(from: first, to: now) { statistics, _ in
                    if let sum = statistics.sumQuantity()?.doubleValue(for: .count()), sum > 0 { out.append((statistics.startDate, sum)) }
                }
                done.resume(returning: out)
            }
            store.execute(query)
        }
    }

    /// Calls `changed` whenever Health has new steps. With background delivery (hourly is the most Health gives for
    /// steps) iOS wakes the app for it, which is also one of the lock's chances to put itself back.
    func observe(_ changed: @escaping () async -> Void) {
        guard HKHealthStore.isHealthDataAvailable(), observer == nil else { return }
        let query = HKObserverQuery(sampleType: steps, predicate: nil) { _, finished, _ in
            Task {
                await changed()
                finished()
            }
        }
        observer = query
        store.execute(query)
        store.enableBackgroundDelivery(for: steps, frequency: .hourly) { _, _ in }
    }
}

/// Tracked rides and lifts from Apple Health for the earned-time bank, beside steps. Recorded on the watch (Apple's
/// Workout app, Pelotonal) or by another fitness app, wherever it was done. Which of them earn is RideCore's rule
/// (`TrackedWorkout.earns`, `EarnedTime.sameSession`): this only reads them, and wakes the app when one is saved.
final class WorkoutReader {
    typealias Access = StepReader.Access

    private let store = HKHealthStore()
    private let workouts = HKObjectType.workoutType()
    private let steps = HKQuantityType(.stepCount)
    private var observer: HKObserverQuery?

    func access() async -> Access {
        guard HKHealthStore.isHealthDataAvailable() else { return .unavailable }
        let status = try? await store.statusForAuthorizationRequest(toShare: [], read: [workouts])
        return status == .unnecessary ? .asked : .notAsked
    }

    /// Shows Health's permission sheet for reading workouts (and steps, if they weren't asked for yet; once: after
    /// that it returns at once).
    func request() async -> Access {
        guard HKHealthStore.isHealthDataAvailable() else { return .unavailable }
        try? await store.requestAuthorization(toShare: [], read: [workouts, steps])
        return await access()
    }

    /// Workouts that ended from `start` to now, oldest first. Empty when Health has none or reading isn't allowed.
    /// Every kind comes back; only rides and lifts earn (`TrackedWorkout.earns`).
    func workouts(since start: Date, now: Date) async -> [TrackedWorkout] {
        guard HKHealthStore.isHealthDataAvailable() else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: now, options: [])
        let found: [HKWorkout] = await withCheckedContinuation { done in
            let query = HKSampleQuery(sampleType: workouts, predicate: predicate, limit: HKObjectQueryNoLimit,
                                      sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: true)]) { _, samples, _ in
                done.resume(returning: samples as? [HKWorkout] ?? [])
            }
            store.execute(query)
        }
        return found.filter { $0.endDate >= start && $0.endDate <= now }.map(Self.tracked)
    }

    /// Calls `changed` whenever Health has a new workout. Health may wake the app for it straight away in the
    /// background, so a ride or a lift finished away from home banks before Pelotonal is opened.
    func observe(_ changed: @escaping () async -> Void) {
        guard HKHealthStore.isHealthDataAvailable(), observer == nil else { return }
        let query = HKObserverQuery(sampleType: workouts, predicate: nil) { _, finished, _ in
            Task {
                await changed()
                finished()
            }
        }
        observer = query
        store.execute(query)
        store.enableBackgroundDelivery(for: workouts, frequency: .immediate) { _, _ in }
    }

    static func tracked(_ workout: HKWorkout) -> TrackedWorkout {
        let metadata = workout.metadata ?? [:]
        let typed = (metadata[HKMetadataKeyWasUserEntered] as? NSNumber)?.boolValue ?? false
        let indoor = (metadata[HKMetadataKeyIndoorWorkout] as? NSNumber)?.boolValue
        // The watch says which machine it was on; the phone's copy of a bike ride carries the ride's id.
        let machine = (metadata[TrackedWorkout.machineKey] as? String).flatMap(TrackedWorkout.Machine.init(rawValue:))
            ?? (metadata["RideTogetherRideID"] != nil ? .bike : nil)
        return TrackedWorkout(id: workout.uuid.uuidString, title: name(workout.workoutActivityType, indoor: indoor),
                              activity: activity(workout.workoutActivityType), start: workout.startDate, end: workout.endDate,
                              seconds: workout.duration, source: workout.sourceRevision.source.bundleIdentifier,
                              userEntered: typed, machine: machine)
    }

    /// The kinds that earn: cycling (indoor or outdoor) and hand cycling are rides; traditional and functional
    /// strength training are lifts. Basketball, pickleball, a run and the rest are `.other` and earn through steps.
    static func activity(_ type: HKWorkoutActivityType) -> TrackedWorkout.Activity {
        switch type {
        case .cycling, .handCycling: return .cycling
        case .traditionalStrengthTraining, .functionalStrengthTraining: return .strength
        default: return .other
        }
    }

    /// Apple's Fitness names for the kinds that earn ("Outdoor Cycle"), "Workout" for the rest (they never show).
    static func name(_ type: HKWorkoutActivityType, indoor: Bool?) -> String {
        switch type {
        case .cycling: return (indoor.map { $0 ? "Indoor " : "Outdoor " } ?? "") + "Cycle"
        case .handCycling: return "Hand Cycling"
        case .traditionalStrengthTraining: return "Traditional Strength Training"
        case .functionalStrengthTraining: return "Functional Strength Training"
        default: return "Workout"
        }
    }
}
