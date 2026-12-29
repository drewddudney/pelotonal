import Foundation
import HealthKit
import RideCore

/// Puts the whole lift in Health where the watch recorded only a part of it (`WholeLift` has the rules and the reason).
/// The watch does it; the iPhone does when the watch doesn't answer (to Health the two apps are one, so it may).
/// First the whole workout is saved, then the part goes; if the part can't go, the whole one goes again. So Health never
/// loses a lift and never keeps it twice.
@MainActor
final class LiftHealth {
    static let shared = LiftHealth()
    enum Outcome: Equatable {
        /// Health has no workout of ours for this lift.
        case none
        /// It had all of it.
        case whole
        case replaced(kcal: Double?)
    }

    private let store = HKHealthStore()
    private let energy = HKQuantityType(.activeEnergyBurned)
    private let heart = HKQuantityType(.heartRate)
    private var last: Task<Outcome, Error>?

    /// One after the other: the Tonal's word and the iPhone's may come for the same lift.
    func complete(_ lift: WholeLift, usual: Double?) async throws -> Outcome {
        let before = last
        let next = Task { () throws -> Outcome in
            _ = try? await before?.value
            return try await self.run(lift, usual: usual)
        }
        last = next
        return try await next.value
    }

    private func run(_ lift: WholeLift, usual: Double?) async throws -> Outcome {
        // Health knows the iPhone app and the watch app as one source. What the iPhone copied from the server is no part of ours.
        let mine = try await HKSampleQueryDescriptor(
            predicates: [.workout(NSCompoundPredicate(andPredicateWithSubpredicates: [
                HKQuery.predicateForSamples(withStart: lift.start.addingTimeInterval(-3600), end: lift.end.addingTimeInterval(3600)),
                HKQuery.predicateForObjects(from: .default()),
                HKQuery.predicateForWorkouts(with: .traditionalStrengthTraining)
            ]))], sortDescriptors: [SortDescriptor(\.startDate)]).result(for: store).filter { $0.metadata?[TonalHealthExport.activityKey] == nil }
        let parts = mine.map {
            WholeLift.Part(id: $0.uuid, start: $0.startDate, end: $0.endDate, seconds: $0.duration,
                           kcal: $0.statistics(for: energy)?.sumQuantity()?.doubleValue(for: .kilocalorie()),
                           whole: $0.metadata?[WholeLift.metadataKey] as? Bool == true)
        }
        switch lift.step(parts, usual: usual) {
        case .nothing:
            return parts.contains { $0.start < lift.end && $0.end > lift.start } ? .whole : .none
        case .delete(let ids):
            try await store.delete(mine.filter { ids.contains($0.uuid) })
            return .replaced(kcal: parts.first(where: \.whole)?.kcal)
        case .replace(let start, let end, let kcal, let ids):
            // Without leave to save calories the part, which has some, is worth more.
            guard store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized,
                  kcal == nil || store.authorizationStatus(for: energy) == .sharingAuthorized else { throw HKError(.errorAuthorizationDenied) }
            let old = mine.filter { ids.contains($0.uuid) }
            let new = try await save(lift, start: start, end: end, kcal: kcal, instead: old)
            do { try await store.delete(old) } catch {
                try? await store.delete(new)
                throw error
            }
            return .replaced(kcal: kcal)
        }
    }

    private func save(_ lift: WholeLift, start: Date, end: Date, kcal: Double?, instead old: [HKWorkout]) async throws -> HKWorkout {
        // The heartbeats the watch measured are in Health already. They become part of the new workout where that is possible.
        let beats = await heartbeats(start, end)
        if !beats.isEmpty, let saved = try? await build(lift, start: start, end: end, kcal: kcal, beats: beats, instead: old) { return saved }
        return try await build(lift, start: start, end: end, kcal: kcal, beats: [], instead: old)
    }

    private func heartbeats(_ start: Date, _ end: Date) async -> [HKQuantitySample] {
        #if os(watchOS)
        return (try? await HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: heart, predicate: HKQuery.predicateForSamples(withStart: start, end: end, options: [.strictStartDate, .strictEndDate]))],
            sortDescriptors: [SortDescriptor(\.startDate)]).result(for: store)) ?? []
        #else
        return []                                                // the iPhone app never asked to read them
        #endif
    }

    private func build(_ lift: WholeLift, start: Date, end: Date, kcal: Double?, beats: [HKQuantitySample],
                       instead old: [HKWorkout]) async throws -> HKWorkout {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: old.first?.device ?? .local())
        do {
            try await builder.beginCollection(at: start)
            if let kcal, kcal > 0 {
                try await builder.addSamples([HKQuantitySample(type: energy, quantity: HKQuantity(unit: .kilocalorie(), doubleValue: kcal), start: start, end: end)])
            }
            if !beats.isEmpty { try await builder.addSamples(beats) }
            let machine = old.compactMap { $0.metadata?[TrackedWorkout.machineKey] as? String }.first ?? TrackedWorkout.Machine.tonal.rawValue
            try await builder.addMetadata([
                TrackedWorkout.machineKey: machine, WholeLift.metadataKey: true, HKMetadataKeyIndoorWorkout: true,
                HKMetadataKeySyncIdentifier: lift.syncIdentifier, HKMetadataKeySyncVersion: 1
            ])
            try await builder.endCollection(at: end)
            guard let saved = try await builder.finishWorkout() else { throw CocoaError(.fileWriteUnknown) }
            return saved
        } catch {
            builder.discardWorkout()
            throw error
        }
    }
}
