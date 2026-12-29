import Foundation
import os

/// Which day, week and month a moment belongs to: the home's own time zone where its server names one, else this device's.
/// The widgets and the Watch app get it with the race they show, so a trip never moves a ride into another month.
public enum HomeTime {
    private static let home = OSAllocatedUnfairLock<TimeZone?>(initialState: nil)

    public static var zone: TimeZone { home.withLock { $0 } ?? HouseholdSeed.current?.zone ?? .current }
    /// Nil or unknown: back to the build's own household's, or this device's.
    public static func use(_ id: String?) {
        let zone = id.flatMap(TimeZone.init(identifier:))
        home.withLock { $0 = zone }
    }
    public static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }
}
