import Foundation

/// Notices a workout nobody is doing any more, so the watch ends it by itself.
///
/// A workout only ends with the bike's when the watch hears the bike say so: one started from the iPhone or by hand
/// isn't tied to a bike ride, and a watch that has left the room (or whose bike was switched off) hears nothing at all.
/// Left alone it would record for hours.
///
/// Fed once a second while the workout is running or paused.
public struct RideIdle: Equatable, Sendable {
    /// A ride on the bike: this long with no pedaling and no word from the bike that the ride is still recording.
    public static let away: TimeInterval = 30 * 60
    /// The bike still says it's recording, but nobody pedals. Just longer than the bike's own limit (two hours).
    public static let still: TimeInterval = 130 * 60
    /// A workout that never had the bike (by hand, or a lift): nothing says whether it's still going, so only a long limit.
    public static let alone: TimeInterval = 4 * 3600
    /// Under this the pedals count as still.
    public static let minimumCadence = 10.0

    private let began: Date
    private var pedaled: Date
    private var heard: Date
    private var sawBike = false

    public init(began: Date) { self.began = began; pedaled = began; heard = began }

    /// The moment the workout should end at when it's been left behind, otherwise nil. A ride ends at its last sign of
    /// life, so the hours after it aren't recorded.
    /// - Parameters:
    ///   - onBike: the workout belongs to a ride on the bike (tied to it, or started by the iPhone because of it).
    ///   - cadence: the bike's cadence now, if it's fresh.
    ///   - bikeRecording: the connected bike says this workout's ride is recording.
    public mutating func leftBehind(onBike: Bool, cadence: Double?, bikeRecording: Bool, now: Date) -> Date? {
        if onBike { sawBike = true }
        if let cadence, cadence.isFinite, cadence >= Self.minimumCadence { sawBike = true; pedaled = now; heard = now }
        if bikeRecording { sawBike = true; heard = now }
        guard sawBike else { return now.timeIntervalSince(began) >= Self.alone ? now : nil }
        if now.timeIntervalSince(heard) >= Self.away { return heard }
        if now.timeIntervalSince(pedaled) >= Self.still { return pedaled }
        return nil
    }
}
