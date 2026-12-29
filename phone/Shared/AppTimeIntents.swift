import AppIntents
import Foundation

/// The buttons of the widget, the Control Center controls and the Live Activity.
///
/// Each is a `LiveActivityIntent`, so iOS performs it in the Pelotonal app (launched in the background if need be),
/// not in the widget extension: only the app has Apple's Family Controls entitlement, which opening and locking apps
/// needs. The widget extension compiles them too (its buttons name them) with `WIDGETS` set, where they do nothing.
///
/// They spend from the bank and lock again exactly as the app's own Unlock and Lock Now buttons do
/// (`EarnedTimeStore.useFromSystem` / `lockNowFromSystem`). None of them loosens the lock, so none asks for the
/// partner's code. They're kept out of the Shortcuts app; the Siri shortcut is still "Lock My Apps Now"
/// (`LockAppsNowIntent`).

/// Opens the locked apps for one of the person's "Use Now" lengths, or all of a smaller bank.
struct UseAppTimeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Use App Time"
    static let description = IntentDescription("Opens your locked apps for one of your Use Now lengths, out of your Pelotonal bank.")
    static let openAppWhenRun = false
    static let isDiscoverable = false

    /// Minutes; nil (or 0) is the first "Use Now" length.
    @Parameter(title: "Minutes")
    var minutes: Int?
    /// Where it was tapped, for the lock's diary.
    @Parameter(title: "From")
    var origin: String?
    /// What the button said. True: it was drawn while the apps were open and read "Add", so it adds to the running
    /// unlock. Nil or false: it read "Use", drawn while they were locked. A widget or a control can be behind (the
    /// lock screen's own button opens the apps without Pelotonal running, and nothing redraws them then), so a "Use"
    /// pressed while the apps are in fact open buys nothing: it only brings the button up to date.
    @Parameter(title: "Adding")
    var adding: Bool?

    init() {}
    init(minutes: Int?, origin: String, adding: Bool = false) {
        self.minutes = minutes
        self.origin = origin
        self.adding = adding
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !WIDGETS
        EarnedTimeStore.shared.useFromSystem(minutes: (minutes ?? 0) > 0 ? minutes : nil, place: origin ?? "a widget",
                                             onlyIfLocked: adding != true)
        await AppTimeSurfaces.settled()
        #endif
        return .result()
    }
}

/// Locks the apps again, giving back what an unlock paid for and didn't use: the app's Lock Now.
struct LockAppTimeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Lock My Apps"
    static let description = IntentDescription("Locks your apps again and puts the unused minutes back in your Pelotonal bank.")
    static let openAppWhenRun = false
    static let isDiscoverable = false

    @Parameter(title: "From")
    var origin: String?

    init() {}
    init(origin: String) { self.origin = origin }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !WIDGETS
        EarnedTimeStore.shared.lockNowFromSystem(place: origin ?? "the Live Activity")
        await AppTimeSurfaces.settled()
        #endif
        return .result()
    }
}

/// Control Center's App Time switch: on opens the first "Use Now" length (nothing if the apps are already open), off
/// locks, as the app's Lock Now does (an emergency pass or a partner code ends too, giving nothing back).
@available(iOS 18.0, *)
struct SetAppTimeOpenIntent: SetValueIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Open or Lock My Apps"
    static let description = IntentDescription("Opens your locked apps for your first Use Now length, or locks them again.")
    static let openAppWhenRun = false
    static let isDiscoverable = false

    @Parameter(title: "Open")
    var value: Bool

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !WIDGETS
        if value {
            EarnedTimeStore.shared.useFromSystem(minutes: nil, place: "Control Center", onlyIfLocked: true)
        } else {
            EarnedTimeStore.shared.lockNowFromSystem(place: "Control Center")
        }
        await AppTimeSurfaces.settled()
        #endif
        return .result()
    }
}
