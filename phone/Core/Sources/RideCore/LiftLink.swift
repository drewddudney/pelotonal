import Foundation

/// Which pages the watch's workout screen shows. A lift and a ride are two separate modes: a lift keeps the lift's
/// pages whatever its Bluetooth link to the Tonal is doing, and never borrows the bike's.
public enum WorkoutPages: Equatable, Sendable {
    /// The Tonal's weight, controls and music.
    case lift
    /// A lift whose Tonal isn't there to control: time, heart rate, and Reconnect to Tonal.
    case liftWithoutTonal
    /// The bike's metrics, controls and music.
    case ride

    /// - Parameters:
    ///   - lift: the workout is strength on the Tonal.
    ///   - tonalControls: the watch is connected to a Tonal that takes its controls.
    public static func choose(lift: Bool, tonalControls: Bool) -> WorkoutPages {
        guard lift else { return .ride }
        return tonalControls ? .lift : .liftWithoutTonal
    }

    public var isLift: Bool { self != .ride }
}

/// What a lift's pages say while the watch has no Tonal to control.
public struct LiftLinkNotice: Equatable, Sendable {
    /// How the watch's link to the Tonal stands.
    public enum Link: Equatable, Sendable, CaseIterable {
        case notConnected, looking, connecting
        /// Connected, but the Tonal's weight and controls haven't arrived (an older Tonal app never sends them).
        case withoutControls
        case bluetoothOff, bluetoothNotAllowed
    }

    /// The page's heading.
    public var title: String
    /// One line under the button.
    public var detail: String
    /// The watch is looking or connecting right now (the button shows it).
    public var trying: Bool
    /// Reconnect can do something (not with Bluetooth off or refused: that's fixed in Settings).
    public var canRetry: Bool

    public static let button = "Reconnect to Tonal"
    public static let buttonTrying = "Reconnecting…"

    public static func make(_ link: Link) -> LiftLinkNotice {
        let recording = "Still recording your lift. The controls return with the Tonal."   // two lines at 41 mm
        switch link {
        case .notConnected:
            return .init(title: "Tonal not connected", detail: recording, trying: false, canRetry: true)
        case .looking:
            return .init(title: "Looking for the Tonal", detail: recording, trying: true, canRetry: true)
        case .connecting:
            return .init(title: "Connecting to the Tonal", detail: recording, trying: true, canRetry: true)
        case .withoutControls:
            return .init(title: "Tonal connected", detail: "Your heart rate reaches the Tonal. Its controls haven't arrived.",
                         trying: false, canRetry: true)
        case .bluetoothOff:
            return .init(title: "Bluetooth is off", detail: "Turn on Bluetooth in the watch's Settings.",
                         trying: false, canRetry: false)
        case .bluetoothNotAllowed:
            return .init(title: "Bluetooth not allowed", detail: "Allow Bluetooth for Pelotonal in the watch's Settings.",
                         trying: false, canRetry: false)
        }
    }
}
