import Foundation

/// When a lift on the watch ends with the Tonal's workout.
///
/// A lift ends once the Tonal is done with the wearer's workout, however the lift started (the Tonal, the iPhone or the
/// wearer). The lift must have overlapped a Tonal workout of the wearer's, though:
/// - **Watch link:** the watch saw the Tonal's workout open for the wearer at some point during the lift
///   (`sawOpen`, kept across a dropped link and a relaunch). After that, any state without the wearer in an open
///   workout ends it: the Tonal idle or saved, or someone else's workout. That includes the first state read after a
///   reconnect, so a close the dropped link missed still ends it.
/// - **iPhone:** the phone saw the Tonal close the wearer's workout. It names its profile and the last moment it
///   knew the workout was still open; a lift started before that moment overlapped it.
///
/// A lift whose wearer never had a Tonal workout open during it (lifting off the Tonal) is never ended by the Tonal,
/// and someone else's workout alone changes nothing.
public struct TonalLiftEnd: Equatable, Sendable {
    /// How old a message from the iPhone may be: a late, queued one for an earlier workout changes nothing.
    public static let phoneMessageLimit: TimeInterval = 600

    /// The Tonal had a workout open with the wearer in it at some point during this lift.
    public private(set) var sawOpen: Bool

    /// `sawOpen`: the lift starts with the Tonal's workout open for the wearer (the Tonal or the iPhone started it, or
    /// the Tonal already said so when the wearer started it).
    public init(sawOpen: Bool = false) { self.sawOpen = sawOpen }

    /// The watch's own link read the Tonal's state. True when the lift's Tonal workout is over: end and save the lift.
    /// - Returns: also `opened` when this state is the first one during the lift with the wearer's workout open.
    public mutating func follow(_ state: TonalLinkState, wearer: Rider) -> (over: Bool, opened: Bool) {
        if state.lifting(for: wearer) {
            let opened = !sawOpen
            sawOpen = true
            return (false, opened)
        }
        return (sawOpen, false)
    }

    /// The iPhone opened Pelotonal on the Watch, and the first the Watch hears from the Tonal itself is that no workout is
    /// open: the wearer left it again before the Watch was there. Nothing to save. After three minutes it was a lift whose
    /// link came late, and is saved as any other.
    public static func neverHappened(fromPhone: Bool, heardOpen: Bool, lasted: TimeInterval) -> Bool {
        fromPhone && !heardOpen && lasted < 180
    }

    /// The iPhone says the Tonal closed its profile's workout. True when that ends this lift.
    /// - Parameters:
    ///   - sent: when the phone sent it (older than `phoneMessageLimit`: a late message, ignored).
    ///   - openUntil: the last moment the phone knew the workout was open; nil from an older phone (then `sent`).
    ///   - phoneRider: the phone's profile; nil from an older phone.
    ///   - liftStarted: when this lift started on the watch.
    ///   - wearer: whose lift it is.
    public static func phoneSaysOver(sent: Date, openUntil: Date?, phoneRider: Rider?, liftStarted: Date,
                                     wearer: Rider, now: Date) -> Bool {
        guard now.timeIntervalSince(sent) < phoneMessageLimit else { return false }
        if let phoneRider, phoneRider != wearer { return false }
        return liftStarted < (openUntil ?? sent)
    }
}
