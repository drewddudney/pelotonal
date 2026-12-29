import Foundation
import RideCore

/// The workout the watch app is recording, as the Ride and Lift complications show it.
///
/// WorkoutManager writes it to the App Group when a workout starts, pauses or resumes (and reloads the complication),
/// renews it at every 15-second checkpoint, and clears it when the workout ends. The complication counts the elapsed
/// time itself with a timer text, so it needs no reloads while the ride runs.
struct LiveRide: Codable, Equatable, Sendable {
    /// The WidgetKit kind of the Ride complication.
    static let widgetKind = "RideQuickStart"
    /// The WidgetKit kind of the Lift complication (strength on the Tonal).
    static let liftKind = "TonalLift"
    /// Both complications that show the workout.
    static let complicationKinds = [widgetKind, liftKind]
    static let storageKey = "live-ride-v1"
    /// A ride the watch app hasn't checked in on for this long is over (the app stopped without ending it).
    static let staleAfter: TimeInterval = 5 * 60

    var rider: Rider
    /// The workout's start, moved later by any time spent paused: a timer counting up from here shows the workout's
    /// elapsed time, the same figure as the watch app's clock.
    var anchor: Date
    /// The elapsed time while paused; nil while the workout is running.
    var pausedElapsed: TimeInterval?
    /// When the watch app last confirmed the workout was still going.
    var heartbeat: Date
    /// True for strength on the Tonal; nil (a ride) in records written before lifting existed.
    var lifting: Bool?

    init(rider: Rider, elapsed: TimeInterval, paused: Bool, lifting: Bool = false, at now: Date = Date()) {
        let elapsed = max(0, elapsed.isFinite ? elapsed : 0)
        self.rider = rider
        self.lifting = lifting ? true : nil
        anchor = now.addingTimeInterval(-elapsed)
        pausedElapsed = paused ? elapsed : nil
        heartbeat = now
    }

    var paused: Bool { pausedElapsed != nil }
    var isLift: Bool { lifting == true }
    /// Where a paused timer stops.
    var pauseTime: Date? { pausedElapsed.map { anchor.addingTimeInterval($0) } }
    func isCurrent(at date: Date) -> Bool { date.timeIntervalSince(heartbeat) < Self.staleAfter }
}

// MARK: - Storage

extension LiveRide {
    private static var defaults: UserDefaults? { UserDefaults(suiteName: WidgetSnapshot.appGroup) }

    static func load() -> LiveRide? {
        guard let data = defaults?.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(LiveRide.self, from: data)
    }

    /// The recorded ride, if the watch app is still checking in on it.
    static func current(at date: Date = Date()) -> LiveRide? {
        load().flatMap { $0.isCurrent(at: date) ? $0 : nil }
    }

    /// Stores the ride, or clears it with nil. Returns true when that changes whether there's a ride.
    @discardableResult
    static func save(_ ride: LiveRide?) -> Bool {
        let had = defaults?.data(forKey: storageKey) != nil
        if let ride, let data = try? JSONEncoder().encode(ride) {
            defaults?.set(data, forKey: storageKey)
        } else {
            defaults?.removeObject(forKey: storageKey)
        }
        return had != (ride != nil)
    }
}

// MARK: - The quick-start link

/// `ridecompanion://ride`, the Ride complication's tap: the watch app opens on the start-ride flow.
/// `ridecompanion://lift`, the Lift complication's tap: the watch app opens connecting to the Tonal, on Lift.
enum RideLink {
    static let quickStart = URL(string: "ridecompanion://ride")!
    static let lift = URL(string: "ridecompanion://lift")!

    static func isQuickStart(_ url: URL) -> Bool { matches(url, quickStart) }
    static func isLift(_ url: URL) -> Bool { matches(url, lift) }

    private static func matches(_ url: URL, _ link: URL) -> Bool {
        url.scheme?.lowercased() == link.scheme && url.host?.lowercased() == link.host
    }
}
