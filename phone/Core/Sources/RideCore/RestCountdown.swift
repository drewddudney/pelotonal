import Foundation

/// The Tonal's rest between sets on the watch's own clock.
///
/// The Tonal sends the time left (TonalRest), re-reckoned the moment it sends or answers, so the watch takes the moment
/// a packet arrives, less the notification's trip, as "now" and counts down to its own end date. Taps at the end of a
/// rest are not made here: they are the Tonal's own seconds-left cues (2, 1, 0 at 3, 2 and 1 s left), which play
/// through the cue characteristic like a timed set's.
///
/// A running rest is kept through a short link drop: a watch's link can drop and be back within seconds, and the rest
/// goes on on the Tonal meanwhile. The Tonal's next packet re-times it or ends it.
public struct RestCountdown: Equatable, Sendable {
    /// When the rest ends on the watch's clock (while it runs).
    public var endsAt: Date
    /// Seconds left while the Tonal is paused (the countdown stands still); nil while it runs.
    public var frozenLeft: TimeInterval?
    /// The Tonal's sequence number for this timing of the rest.
    public var sequence: UInt8

    /// The notification's trip from the Tonal: about one connection interval (30 ms) and the watch's handling.
    public static let transit: TimeInterval = 0.05
    /// A new timing this close to the one shown is the same rest, re-sent: it isn't applied, so the shown second holds
    /// still instead of jittering by a tenth.
    public static let settle: TimeInterval = 0.3
    /// How long a rest is kept after the link drops with nothing more from the Tonal (and never past its end).
    public static let keepThroughDrop: TimeInterval = 30

    public init(endsAt: Date, frozenLeft: TimeInterval? = nil, sequence: UInt8 = 0) {
        self.endsAt = endsAt; self.frozenLeft = frozenLeft; self.sequence = sequence
    }

    /// `rest` as it arrived at `receipt`.
    public init(_ rest: TonalRest, at receipt: Date) {
        let left = max(0, rest.remaining)
        self.init(endsAt: receipt.addingTimeInterval(left - Self.transit), frozenLeft: rest.frozen ? left : nil,
                  sequence: rest.sequence)
    }

    public var frozen: Bool { frozenLeft != nil }

    /// Seconds left at `now`, never below 0.
    public func remaining(at now: Date) -> TimeInterval {
        if let frozenLeft { return frozenLeft }
        return max(0, endsAt.timeIntervalSince(now))
    }

    /// There's a rest to show at `now`: standing still, or running with time left.
    public func showing(at now: Date) -> Bool { frozen || endsAt > now }

    /// Whole seconds to show while it stands still, rounded up as a countdown reads (0.3 s left shows 0:01).
    public var frozenSeconds: Int { Int((frozenLeft ?? 0).rounded(.up)) }

    /// The countdown after a live packet heard at `now`: none when the packet has no rest, the one shown when the new
    /// timing is the same rest within `settle` of it, else the new timing.
    public static func heard(_ rest: TonalRest?, at now: Date, previous: RestCountdown?) -> RestCountdown? {
        guard let rest else { return nil }
        let next = RestCountdown(rest, at: now)
        guard let previous, previous.sequence == next.sequence, previous.frozen == next.frozen else { return next }
        if let was = previous.frozenLeft, let fresh = next.frozenLeft {
            return abs(was - fresh) < settle ? previous : next
        }
        return abs(previous.endsAt.timeIntervalSince(next.endsAt)) < settle ? previous : next
    }

    /// What's kept at `now` of `countdown` while the link has been down since `droppedAt`: a running rest with time
    /// left, for up to `keepThroughDrop`. A frozen one isn't kept: the Tonal may have resumed, skipped or ended it.
    public static func kept(_ countdown: RestCountdown?, droppedAt: Date, now: Date) -> RestCountdown? {
        guard let countdown, !countdown.frozen, countdown.endsAt > now,
              now.timeIntervalSince(droppedAt) <= keepThroughDrop else { return nil }
        return countdown
    }
}
