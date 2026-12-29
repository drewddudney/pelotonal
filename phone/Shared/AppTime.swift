import Foundation
import RideCore
#if canImport(ActivityKit)
import ActivityKit
#endif
#if !WIDGETS
import UserNotifications
#endif

/// Earned app time outside the app: the home-screen and lock-screen widget, the Control Center controls and the Live
/// Activity. Shared by the iPhone app and the widget extension.
///
/// The widget extension never changes the lock (it has no Family Controls entitlement). It reads the bank and its
/// buttons run App Intents that iOS performs in the app (`AppTimeIntents.swift`). The app tells it what changed
/// (`AppTimeSurfaces`, in the app).
enum AppTime {
    static let widgetKind = "AppTime"
    static let toggleKind = AppBuild.id + ".apptime.toggle"
    static let useKind = AppBuild.id + ".apptime.use"
    static let lockKind = AppBuild.id + ".apptime.lock"
    static let controlKinds = [toggleKind, useKind, lockKind]

    /// Pelotonal on its Screen Time page, and on its "How long?" picker. PhoneApp.swift opens both.
    static let pageURL = URL(string: "homegym://apptime")!
    static let pickerURL = URL(string: "homegym://apptime/use")!
}

/// What the app last knew, kept in the App Group for the widget: the lock's state, and whether this build has the lock
/// at all (the plain TestFlight build has only the partner code). The lock build's own state file (`LockFile`) is
/// also read, because the lock-screen button and the monitor extension change the bank without the app; the newer of
/// the two wins.
struct AppTimeSnapshot: Codable, Equatable {
    var state: LockState?
    var hasLock: Bool
    var written: Date

    private static let key = "apptime-snapshot-v1"
    private static var defaults: UserDefaults? { UserDefaults(suiteName: LockFile.appGroup) }

    static func load() -> AppTimeSnapshot? {
        defaults?.data(forKey: key).flatMap { try? JSONDecoder().decode(AppTimeSnapshot.self, from: $0) }
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        Self.defaults?.set(data, forKey: Self.key)
    }

    /// The freshest state there is: the lock file when it was written after the snapshot (an extension spent or
    /// counted), the snapshot otherwise.
    static func current() -> (state: LockState?, hasLock: Bool) {
        let snapshot = load()
        if let snapshot, !snapshot.hasLock { return (nil, false) }
        let file = LockFile.load()
        let fileDate = LockFile.url.flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
        if let file, let snapshot, let fileDate, fileDate > snapshot.written { return (file, true) }
        if let snapshot { return (snapshot.state ?? file, true) }
        return (file, true)
    }
}

/// The bank as the widget and the controls show it, at one moment.
struct AppTimeStatus: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        /// This build has no lock (the plain build).
        case unavailable
        /// Earned time isn't set up on this iPhone.
        case notSetUp
        /// Set up, lock switched off.
        case off
        /// The locked apps are open.
        case open
        /// Locked: the bank is waiting.
        case locked
    }

    var phase: Phase
    /// Banked seconds.
    var balance = 0
    /// The person's "Use Now" lengths, minutes.
    var lengths: [Int] = EarnSettings.defaultPresets
    /// While open: when it opened, and when it ends by the clock (for an unlock that counts use, the latest).
    var start: Date?
    var end: Date?
    /// While open and counting use: the seconds of use left, as last counted.
    var useLeft: Int?
    /// The open unlock came out of the bank, so Lock Now gives some back.
    var paid = false
    /// How much of the dial is lit (`EarnedTime.dialShare`), and the bank's owner's color for it and for the one filled button.
    var share = 0.0
    var color = PersonColor.white

    var isOpen: Bool { phase == .open }
    var hasBank: Bool { balance >= EarnedTime.leastBank }
    var countsUse: Bool { useLeft != nil }

    /// What the first, second … "Use" button opens, as on the app's own page: the lengths that fit, then all of a smaller
    /// bank. Nil with nothing to open, or nothing that the button before doesn't say already.
    func use(_ index: Int = 0) -> Int? {
        guard phase == .locked || phase == .open, hasBank else { return nil }
        let offered = UnlockChoices.buttons(balance: balance, presets: lengths).seconds(of: balance)
        return offered.indices.contains(index) ? offered[index] : nil
    }

    static func make(_ state: LockState?, hasLock: Bool, at now: Date) -> AppTimeStatus {
        guard hasLock else { return AppTimeStatus(phase: .unavailable) }
        guard let state else { return AppTimeStatus(phase: .notSetUp) }
        let ledger = state.ledger.rolled(now: now)
        let open = state.enabled && ledger.isOpen(at: now)
        var status = AppTimeStatus(phase: !state.enabled ? .off : open ? .open : .locked)
        status.balance = ledger.balance
        status.lengths = ledger.settings.presetMinutes
        status.share = ledger.dialShare(at: now)
        status.color = PersonColor.legible(ledger.owner.color)
        if open, let window = ledger.window {
            status.start = window.start
            status.end = window.end
            status.useLeft = ledger.useLeft(at: now)
            status.paid = window.paid > 0
        }
        return status
    }

    /// The widget's sample (the gallery, and a placeholder).
    static let sample = AppTimeStatus(phase: .locked, balance: 110 * 60, share: 0.8, color: PersonColor.swatches[2].rgb)

    /// The bank's owner's color as last saved, for the Live Activity: what it carries names the owner without one.
    static var savedColor: UInt32 {
        AppTimeSnapshot.current().state.map { PersonColor.legible($0.ledger.owner.color) } ?? PersonColor.white
    }
}

enum AppTimeText {
    /// "1h 50m", "45m", "0m": short, for figures.
    static func short(_ seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        if minutes < 60 { return "\(minutes)m" }
        return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
    }
    /// "15 min", "1 h 5 min".
    static func long(_ seconds: Int) -> String { EarnedTime.minutesText(seconds) }
}

#if canImport(ActivityKit) && os(iOS)
/// The Live Activity while the locked apps are open.
struct AppTimeAttributes: ActivityAttributes {
    /// Whose bank it is ("Alex").
    var owner: String

    struct ContentState: Codable, Hashable {
        var start: Date
        /// When it ends by the clock; for an unlock that counts use, the latest it can end.
        var end: Date
        /// Seconds of use left as of `asOf`, for an unlock that counts use. Nil: it runs by the clock.
        var useLeft: Int?
        /// When the app last looked. Use is counted by Screen Time in the background; this only moves when the app runs.
        var asOf: Date
        /// Banked seconds besides what's open.
        var banked: Int
        /// Nothing goes back on Lock Now: the emergency pass or a partner code.
        var free: Bool
        /// Set on the final update, once it has locked.
        var locked: Bool = false

        /// The same content, whenever it was looked at.
        func same(as other: ContentState) -> Bool {
            var a = self, b = other
            a.asOf = .distantPast; b.asOf = .distantPast
            return a == b
        }

        /// What the Live Activity shows for this state; nil when nothing is open (the lock is off, or the apps are
        /// locked), which is when it ends. The app and the lock's extensions both go by this.
        static func showing(_ state: LockState?, at now: Date) -> ContentState? {
            guard let state, state.enabled else { return nil }
            let ledger = state.ledger.rolled(now: now)
            guard ledger.isOpen(at: now), let window = ledger.window else { return nil }
            return ContentState(start: window.start, end: window.end, useLeft: ledger.useLeft(at: now),
                                asOf: now, banked: ledger.balance, free: window.paid == 0)
        }
    }

    /// When the app last started or changed a Live Activity that is still up; nil once it has ended. Kept in the App
    /// Group so the lock's extensions know whether there is one to look for: asking ActivityKit costs them memory
    /// they have little of, and most unlocks (the ones made on a lock screen) never had a Live Activity.
    static var up: Date? {
        get { UserDefaults(suiteName: LockFile.appGroup)?.object(forKey: upKey) as? Date }
        set { UserDefaults(suiteName: LockFile.appGroup)?.set(newValue, forKey: upKey) }
    }
    private static let upKey = "apptime-live-activity-up"
}
#endif

#if !WIDGETS
/// Sends the "Apps locked" notification (`LockedNotice`: what the unlock used and what's left). The app sends it for
/// the "Lock My Apps Now" shortcut and for an unlock it finds run out while it is in the background; the lock's
/// monitor extension sends it when it locks the apps itself. Whichever process ended the unlock is the one that has
/// its receipt, so there is never a second one.
///
/// Quiet on purpose: no sound. It arrives as the lock screen goes up over the app in hand, or just after that app
/// was closed.
enum LockedNoticeSender {
    private static let lastKey = "apptime-locked-notice-id"

    /// `wait`: how long to wait for the system to take the request. An extension passes some, because its callback
    /// returning may be the last thing its process does.
    static func send(_ receipt: EarnedTime.Receipt, from place: String, now: Date = Date(), wait: TimeInterval = 0) {
        let center = UNUserNotificationCenter.current()
        let defaults = UserDefaults(suiteName: LockFile.appGroup)
        // A new request each time (the same one again might not show a banner), with the last one cleared away.
        if let last = defaults?.string(forKey: lastKey) { center.removeDeliveredNotifications(withIdentifiers: [last]) }
        let id = LockedNotice.id(at: now)
        defaults?.set(id, forKey: lastKey)
        let body = LockedNotice.body(receipt)
        let content = UNMutableNotificationContent()
        content.title = LockedNotice.title
        content.body = body
        content.threadIdentifier = LockedNotice.thread
        let done = DispatchSemaphore(value: 0)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { error in
            LockLog.note("locked notice from \(place), \"\(body)\": " + (error.map { "request refused: \($0.localizedDescription)" } ?? "request taken"))
            done.signal()
        }
        if wait > 0, done.wait(timeout: .now() + wait) == .timedOut {
            LockLog.note("locked notice from \(place): not taken within \(Int(wait)) s")
        }
    }
}
#endif
