import Foundation

// HOMEGYM lock policy: what's locked and on what terms, and which changes to it need the partner's code.
//
// The partner code guards anything that weakens the lock: removing an app, category or website from the locked list,
// raising a rate or the bank limit (or taking the limit away), raising the emergency-pass minutes, and turning the lock
// off. Making it stricter (adding apps, lowering a rate, setting a limit) needs no code. Five more changes weaken it the
// same way and are guarded too: adding an app to the always-open list, letting unused time carry over to the next day,
// making the bank earn from the other person's workouts, unpairing from the partner's phone, and switching an unlock
// from running by the clock to counting only time spent in the apps, which makes the same minutes last longer. (The
// "Use Now" lengths aren't guarded: they change what is offered, not what is earned or how far it goes.)

/// The apps, categories and websites picked in Apple's picker. Pelotonal never learns what they are: Apple hands it
/// opaque tokens, kept here as their encoded bytes only to tell what was added and what was removed.
public struct LockedSet: Codable, Equatable, Sendable {
    public var apps: Set<Data>
    public var categories: Set<Data>
    public var sites: Set<Data>
    public init(apps: Set<Data> = [], categories: Set<Data> = [], sites: Set<Data> = []) {
        self.apps = apps; self.categories = categories; self.sites = sites
    }
    public var isEmpty: Bool { apps.isEmpty && categories.isEmpty && sites.isEmpty }

    /// "6 apps, 2 categories, 1 website", or "Nothing yet".
    public var summary: String {
        func part(_ count: Int, _ one: String, _ many: String) -> String? { count == 0 ? nil : "\(count) \(count == 1 ? one : many)" }
        let parts = [part(apps.count, "app", "apps"), part(categories.count, "category", "categories"), part(sites.count, "website", "websites")].compactMap { $0 }
        return parts.isEmpty ? "Nothing yet" : parts.joined(separator: ", ")
    }
}

public struct LockPolicy: Codable, Equatable, Sendable {
    public var enabled: Bool
    /// Whose workouts earn on this phone.
    public var owner: Rider
    public var settings: EarnSettings
    public var locked: LockedSet
    /// Apps that stay open even when their whole category is locked (Phone, Messages).
    public var alwaysOpen: Set<Data>
    public init(enabled: Bool, owner: Rider, settings: EarnSettings = EarnSettings(), locked: LockedSet = LockedSet(), alwaysOpen: Set<Data> = []) {
        self.enabled = enabled; self.owner = owner; self.settings = settings; self.locked = locked; self.alwaysOpen = alwaysOpen
    }

    /// A change that makes the lock easier to get past.
    public enum Weakening: Hashable, Sendable {
        case lockOff
        case removedApps(Int)
        case removedCategories(Int)
        case removedSites(Int)
        case addedAlwaysOpen(Int)
        case raisedRate(EarnSource)
        case raisedCap
        case removedCap
        case carriesOver
        case countsUse
        case raisedEmergency
        case changedOwner
        case unpaired

        /// What it does, for the approval sheet.
        public var text: String {
            func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
            switch self {
            case .lockOff: return "Turns the lock off"
            case .removedApps(let n): return "Unlocks \(count(n, "app", "apps"))"
            case .removedCategories(let n): return "Unlocks \(count(n, "category", "categories"))"
            case .removedSites(let n): return "Unlocks \(count(n, "website", "websites"))"
            case .addedAlwaysOpen(let n): return "Keeps \(count(n, "more app", "more apps")) always open"
            case .raisedRate(.tension): return "Earns more per minute under tension"
            case .raisedRate(.bike): return "Earns more per bike mile"
            case .raisedRate(.steps): return "Earns more per 1,000 steps"
            case .raisedRate(.workout): return "Earns more per minute of a tracked ride or lift"
            case .raisedCap: return "Raises the most the bank can hold"
            case .removedCap: return "Takes away the bank limit"
            case .carriesOver: return "Lets unused time carry over to the next day"
            case .countsUse: return "Counts only the time spent in locked apps, not the clock"
            case .raisedEmergency: return "Makes the emergency pass longer"
            case .changedOwner: return "Earns from the other person’s workouts"
            case .unpaired: return "Unpairs from your partner’s phone"
            }
        }
    }

    /// Everything in the change from `old` to `new` that weakens the lock, in the order the sheet lists it. Empty
    /// while the lock is off: there's nothing to weaken until it's on.
    public static func weakenings(from old: LockPolicy, to new: LockPolicy) -> [Weakening] {
        guard old.enabled else { return [] }
        var out: [Weakening] = []
        if !new.enabled { out.append(.lockOff) }
        let apps = old.locked.apps.subtracting(new.locked.apps).count
        if apps > 0 { out.append(.removedApps(apps)) }
        let categories = old.locked.categories.subtracting(new.locked.categories).count
        if categories > 0 { out.append(.removedCategories(categories)) }
        let sites = old.locked.sites.subtracting(new.locked.sites).count
        if sites > 0 { out.append(.removedSites(sites)) }
        let open = new.alwaysOpen.subtracting(old.alwaysOpen).count
        if open > 0 { out.append(.addedAlwaysOpen(open)) }
        for source in EarnSource.allCases where new.settings.rate(source) > old.settings.rate(source) { out.append(.raisedRate(source)) }
        if new.settings.capRank > old.settings.capRank { out.append(new.settings.capMinutes == 0 ? .removedCap : .raisedCap) }
        if new.settings.carryOver && !old.settings.carryOver { out.append(.carriesOver) }
        if new.settings.countsUse && !old.settings.countsUse { out.append(.countsUse) }
        if new.settings.emergencyMinutes > old.settings.emergencyMinutes { out.append(.raisedEmergency) }
        if new.owner != old.owner { out.append(.changedOwner) }
        return out
    }

    /// Whether the change must wait for the partner's code. Before the phones are paired there is no code to ask
    /// for, so nothing is guarded yet (the screen says so and asks to pair).
    public static func needsPartnerCode(from old: LockPolicy, to new: LockPolicy, paired: Bool) -> Bool {
        paired && !weakenings(from: old, to: new).isEmpty
    }

    /// Unpairing (or pairing again with a new key) while the lock is on is a weakening too.
    public static func unpairingNeedsCode(lockOn: Bool, paired: Bool) -> Bool { lockOn && paired }
}

/// A foreground refresh reads the bank several times. Reuse only an exact match for the
/// bytes just read. Another process can replace the file between any two reads.
public struct LockStateDecoder: Sendable {
    private var last: (data: Data, state: LockState)?

    public init() {}

    public mutating func decode(_ data: Data) -> LockState? {
        if let last, last.data == data { return last.state }
        guard let state = try? JSONDecoder().decode(LockState.self, from: data) else { return nil }
        last = (data, state)
        return state
    }
}

/// Everything about the lock that the app and its Screen Time extensions share (kept in the App Group): whether
/// it's on, the bank, and the partner-code record. Apple's picker selections are stored beside it by the app.
public struct LockState: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var ledger: EarnedTime
    public var gate: PartnerCodeGate
    /// Whether this phone holds a pairing key (the key itself stays in the Keychain; the lock screen only needs to
    /// know whether to mention the partner's code).
    public var paired: Bool
    /// Whether Pelotonal may post notifications, as last checked (nil: never checked). The lock screen's "Use Now"
    /// works by sending one, so without them it sends the person to the app.
    public var canNotify: Bool?
    /// When "Use Now" last sent its notification, so the lock screen can say so.
    public var asked: Date?
    /// The lock screen's button tried to send the notification and couldn't (set by its extension, which may not be
    /// allowed to even when the app is). It stays until the app next sees notifications newly allowed.
    public var askFailed: Bool?
    /// The "Use Now" lengths changed, and a lock screen drawn before that may still be up with the old menu (set by
    /// the app; see `takeMenuPress`).
    public var menuChanged: Bool?
    /// When the lock screen's "Enter Sam’s Code" was last pressed (set by its button extension): Pelotonal, coming
    /// forward within two minutes, opens on the code entry and clears it (`takeCodeAsk`; `PartnerCodeAsk`).
    public var codeAsked: Date?
    /// When a partner code was accepted to get in, while how long it opens is still to be picked. Good for
    /// `PartnerCode.grantLife`, so closing the picker by mistake doesn't lose the code; picking a length uses it up
    /// (`openWithCode`). Nil in an older state.
    public var codeGrant: Date?
    public init(enabled: Bool = false, ledger: EarnedTime, gate: PartnerCodeGate = PartnerCodeGate(), paired: Bool = false,
                canNotify: Bool? = nil, asked: Date? = nil, askFailed: Bool? = nil, menuChanged: Bool? = nil, codeAsked: Date? = nil,
                codeGrant: Date? = nil) {
        self.enabled = enabled; self.ledger = ledger; self.gate = gate; self.paired = paired
        self.canNotify = canNotify; self.asked = asked; self.askFailed = askFailed; self.menuChanged = menuChanged
        self.codeAsked = codeAsked; self.codeGrant = codeGrant
    }

    // MARK: Getting in with the partner's code

    /// A partner code typed to get in, for the phone of `owner`. Accepted, the code is spent, and the length it opens
    /// is picked next (`openWithCode`). A change waiting for approval checks its code with `gate` alone.
    public mutating func enterCode(_ typed: String, key: PartnerKey, owner: Rider, now: Date) -> PartnerCodeGate.Result {
        let result = gate.check(typed, key: key, owner: owner, now: now)
        if result == .accepted { codeGrant = now }
        return result
    }

    /// Whether an accepted code is waiting for its length to be picked.
    public func hasCodeGrant(now: Date) -> Bool { PartnerCode.grantIsFresh(codeGrant, now: now) }

    /// Opens the locked apps for the length picked, `seconds` (a minute at least, four hours at most:
    /// `PartnerCode.length`), with the code accepted last. Nil, opening nothing, when no accepted code is
    /// waiting: none was, it was picked for already, or it was accepted too long ago. A code opens once either way.
    @discardableResult
    public mutating func openWithCode(seconds: Int, now: Date, calendar: Calendar = .current) -> EarnedTime.Window? {
        let fresh = hasCodeGrant(now: now)
        codeGrant = nil
        guard fresh else { return nil }
        return ledger.partnerUnlock(seconds: seconds, now: now, calendar: calendar)
    }

    /// New settings from the app. If the lengths changed, the lock screen's menu means something new now.
    public mutating func apply(_ settings: EarnSettings, now: Date = Date()) {
        let before = ledger.settings.presetMinutes
        ledger.apply(settings, now: now)
        if ledger.settings.presetMinutes != before { menuChanged = true }
    }

    /// A line of the lock screen's menu was pressed: whether to act on it. A press is judged by its position and the
    /// lengths as they are now, and nothing records what a menu said when it was drawn. So the first press after the
    /// lengths changed isn't acted on: the lock screen is drawn again, showing the menu as it now is, and the press
    /// after that counts. (Otherwise "Other Amount…", drawn third beside two lengths, would open the third length
    /// added since.)
    public mutating func takeMenuPress() -> Bool {
        guard menuChanged == true else { return true }
        menuChanged = nil
        return false
    }

    /// Whether the lock screen's "Use Now" can be expected to work.
    public var canAsk: Bool { (canNotify ?? true) && askFailed != true }

    /// What the lock screen should say now. `picksHere`: it can show a menu under its small button (iOS 26.4 and later).
    /// `opensApp`: its button can open Pelotonal (iOS 26.5 and later).
    public func lockScreen(now: Date, picksHere: Bool = false, opensApp: Bool = false, calendar: Calendar = .current) -> LockScreen {
        LockScreen.make(ledger, paired: paired, canNotify: canAsk, asked: asked, picksHere: picksHere, opensApp: opensApp, codeAsked: codeAsked,
                        now: now, calendar: calendar)
    }

    /// Pelotonal came forward: whether the lock screen's "Enter Sam’s Code" was pressed in the last two minutes, so
    /// the code entry should go up. The mark is cleared either way, so it is answered once.
    public mutating func takeCodeAsk(now: Date) -> Bool {
        guard let asked = codeAsked else { return false }
        codeAsked = nil
        return PartnerCodeAsk.isFresh(asked, now: now)
    }

    /// The app's reading of its notification permission. Newly allowed, it gives the lock screen's button another try.
    public mutating func noteNotifications(allowed: Bool) {
        if allowed && canNotify == false { askFailed = nil }
        canNotify = allowed
    }

    /// The apps should be showing their lock screens: the lock is on and no unlock is running.
    public func shouldShield(at now: Date) -> Bool { enabled && !ledger.isOpen(at: now) }
}
