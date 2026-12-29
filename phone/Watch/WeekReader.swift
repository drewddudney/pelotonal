import Foundation
import HealthKit
import RideCore
import WatchKit
import WidgetKit

/// Health supplies this Watch's week. Ride standings arrive in a separate
/// transfer from the phone that has access to the selected gym.
enum WeekReader {
    static let refreshID = "homegym.week"
    static let interval: TimeInterval = 60 * 60
    private static let health = HKHealthStore()
    private static var group: UserDefaults? { UserDefaults(suiteName: WidgetSnapshot.appGroup) }

    /// Reads Health and stores the week; reloads the Lift and Ride complications when a number they show changed.
    static func refresh(rider: Rider) {
        Task { await read(rider: rider) }
    }

    static func backgroundRefresh(rider: Rider) async {
        schedule()
        await read(rider: rider)
    }

    /// Asks watchOS for the next background refresh, about an hour from now.
    static func schedule() {
        WKApplication.shared().scheduleBackgroundRefresh(withPreferredDate: Date().addingTimeInterval(interval),
                                                         userInfo: refreshID as NSString) { _ in }
    }

    @discardableResult
    static func read(rider: Rider, now: Date = Date()) async -> WeekTotals? {
        guard rider.isAssigned, HKHealthStore.isHealthDataAvailable() else { return nil }
        let calendar = LiftWeek.calendar()
        let monday = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? calendar.startOfDay(for: now)
        let predicate = HKQuery.predicateForSamples(withStart: monday, end: nil, options: .strictStartDate)
        let query = HKSampleQueryDescriptor(predicates: [.workout(predicate)], sortDescriptors: [])
        // Locked watch or no access: keep what's stored.
        guard let workouts = try? await query.result(for: health) else { return nil }
        let energy = HKQuantityType(.activeEnergyBurned)
        let items = workouts.compactMap { workout -> WeekTotals.Workout? in
            let kind: WeekTotals.Kind
            switch workout.workoutActivityType {
            case .traditionalStrengthTraining, .functionalStrengthTraining: kind = .lift
            case .cycling: kind = .ride
            default: return nil
            }
            return WeekTotals.Workout(kind: kind, start: workout.startDate,
                                      end: workout.startDate.addingTimeInterval(workout.duration),
                                      kcal: workout.statistics(for: energy)?.sumQuantity()?.doubleValue(for: .kilocalorie()))
        }
        let totals = WeekTotals.make(items, rider: rider, now: now, calendar: calendar)
        guard HouseholdDirectory.savedRider("rider") == rider else { return nil }
        if totals.save(to: group) {
            for kind in LiveRide.complicationKinds { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
        }
        return totals
    }
}
