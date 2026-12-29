import Foundation

/// A local choice on the Watch can correct the wearer during a lift.
/// A ride belongs to the bike rider. Saving and recovery keep their
/// existing owner. Phone changes always wait until the workout ends.
public enum WatchOwner {
    /// The watch phases in which a workout is under way.
    public static let activePhases: Set<String> = ["recovering", "starting", "running", "paused", "saving"]

    /// - Parameters:
    ///   - phase: the watch workout's phase ("idle", "starting", "running", "paused", "saving", "recovering", …).
    ///   - lift: the workout is a lift on the Tonal (not a ride).
    public static func changeable(phase: String, lift: Bool) -> Bool {
        guard activePhases.contains(phase) else { return true }
        return lift && phase != "saving" && phase != "recovering"
    }
}
