import Foundation
import FamilyControls
import ManagedSettings
import DeviceActivity
import RideCore

// The Screen Time side of the lock, shared by the lock build of the app and its three extensions. It needs Apple's
// Family Controls entitlement, so distribution builds use the HomeGymLock scheme.

extension ManagedSettingsStore.Name {
    static let homeGymLock = Self("homegym.lock")
}

extension DeviceActivityName {
    /// One unlock: its end (or its warning, for unlocks under 15 minutes) puts the lock back.
    static let lockWindow = Self("homegym.lock.window")
    /// Every day, midnight to 23:59: two more chances a day to put the lock back if an unlock's own wake-up never came.
    static let lockDaily = Self("homegym.lock.daily")

    /// One set of use alarms for an unlock that counts use (`EarnedTime.Meter`): "homegym.lock.use.7" is set 7. Its
    /// events are the alarms; its end is the unlock's latest end by the clock.
    static let usePrefix = "homegym.lock.use."
    static func use(set: Int) -> Self { Self(usePrefix + String(set)) }
    /// The set's number, when this is one.
    var useSet: Int? { rawValue.hasPrefix(Self.usePrefix) ? Int(rawValue.dropFirst(Self.usePrefix.count)) : nil }
}

extension DeviceActivityEvent.Name {
    /// The alarm at `seconds` of use since its set was made: "s300".
    static func use(seconds: Int) -> Self { Self("s" + String(seconds)) }
    var useSeconds: Int? { rawValue.hasPrefix("s") ? Int(rawValue.dropFirst()) : nil }
}

/// What was picked in Apple's picker. Pelotonal can't see which apps these are, only show their icons and names
/// through Apple's own label view.
struct LockSelection: Codable, Equatable {
    /// Apps, categories and websites that show the lock screen.
    var locked = FamilyActivitySelection()
    /// Apps that stay open even when their whole category is locked (Phone, Messages).
    var alwaysOpen = FamilyActivitySelection()

    private static var url: URL? { LockFile.folder?.appendingPathComponent("applock-selection-v1.json") }

    static func load() -> LockSelection {
        url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(LockSelection.self, from: $0) } ?? LockSelection()
    }

    func save() {
        guard let url = Self.url, let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private static func bytes<T: Encodable>(_ tokens: Set<T>) -> Set<Data> {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return Set(tokens.compactMap { try? encoder.encode($0) })
    }

    /// The picked tokens as plain bytes, for telling what a change added and what it removed (`LockPolicy`).
    var lockedSet: LockedSet {
        LockedSet(apps: Self.bytes(locked.applicationTokens), categories: Self.bytes(locked.categoryTokens), sites: Self.bytes(locked.webDomainTokens))
    }
    var alwaysOpenSet: Set<Data> { Self.bytes(alwaysOpen.applicationTokens) }

    /// Apple shields at most this many apps picked one by one; whole categories don't count toward it.
    static let mostApps = 50
}

enum ScreenTimeLock {
    private static var store: ManagedSettingsStore { ManagedSettingsStore(named: .homeGymLock) }

    /// Lock screens up over everything picked, except the always-open apps.
    static func raise(_ selection: LockSelection) {
        let open = selection.alwaysOpen.applicationTokens
        let apps = Set(selection.locked.applicationTokens.subtracting(open).prefix(LockSelection.mostApps))
        let categories = selection.locked.categoryTokens
        let sites = selection.locked.webDomainTokens
        let store = store
        store.shield.applications = apps.isEmpty ? nil : apps
        store.shield.applicationCategories = categories.isEmpty ? nil : .specific(categories, except: open)
        store.shield.webDomains = sites.isEmpty ? nil : sites
        store.shield.webDomainCategories = categories.isEmpty ? nil : .specific(categories, except: selection.alwaysOpen.webDomainTokens)
    }

    /// Lock screens down.
    private static func lower() {
        let store = store
        store.shield.applications = nil
        store.shield.applicationCategories = nil
        store.shield.webDomains = nil
        store.shield.webDomainCategories = nil
    }

    /// A one-off schedule from now to `end`. Apple's shortest schedule is 15 minutes, so for a nearer end (the
    /// emergency pass, the last few banked minutes) it runs 15 minutes and its warning marks the end instead.
    private static func schedule(until end: Date, now: Date) -> (schedule: DeviceActivitySchedule, byWarning: Bool) {
        let calendar = Calendar.current
        let parts: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
        let shortest: TimeInterval = 15 * 60
        var last = end
        var warning: DateComponents?
        if end.timeIntervalSince(now) < shortest {
            last = now.addingTimeInterval(shortest + 5)
            let early = Int(last.timeIntervalSince(end).rounded())
            warning = DateComponents(minute: early / 60, second: early % 60)
        }
        return (DeviceActivitySchedule(intervalStart: calendar.dateComponents(parts, from: now),
                                       intervalEnd: calendar.dateComponents(parts, from: last),
                                       repeats: false, warningTime: warning), warning != nil)
    }

    /// Asks to be woken when an unlock that runs by the clock ends. False when Screen Time didn't take it.
    @discardableResult
    static func watch(until end: Date, now: Date = Date()) -> Bool {
        let center = DeviceActivityCenter()
        center.stopMonitoring([.lockWindow])
        guard end > now else { return false }
        let made = schedule(until: end, now: now)
        do {
            try center.startMonitoring(.lockWindow, during: made.schedule)
            LockLog.note("wake-up set for \(Int(end.timeIntervalSince(now)))s from now\(made.byWarning ? " (by warning, short unlock)" : "")")
            return true
        } catch {
            LockLog.note("wake-up NOT set: \(error.localizedDescription)")
            return false
        }
    }

    /// Makes one set of use alarms in the phone's Screen Time: an event at each of the meter's marks, counting time
    /// in the locked apps from now, on a schedule that ends at the unlock's latest end. False when it couldn't be.
    private static func arm(_ meter: EarnedTime.Meter, until end: Date, now: Date) -> Bool {
        let selection = LockSelection.load()
        // What the lock screens cover: everything picked, less the always-open apps picked one by one. Apple's
        // counter has no "except", so an always-open app inside a locked category is counted with its category.
        let apps = selection.locked.applicationTokens.subtracting(selection.alwaysOpen.applicationTokens)
        let categories = selection.locked.categoryTokens
        let sites = selection.locked.webDomainTokens
        // An event that names nothing counts every app on the phone.
        guard !(apps.isEmpty && categories.isEmpty && sites.isEmpty) else {
            LockLog.note("use alarms NOT set (set \(meter.set)): nothing is picked to count")
            return false
        }
        var events: [DeviceActivityEvent.Name: DeviceActivityEvent] = [:]
        for mark in meter.alarms {
            let threshold = DateComponents(hour: mark / 3600, minute: mark % 3600 / 60, second: mark % 60)
            events[.use(seconds: mark)] = DeviceActivityEvent(applications: apps, categories: categories, webDomains: sites, threshold: threshold)
        }
        guard let first = meter.alarms.first, let last = meter.alarms.last, end > now else {
            LockLog.note("use alarms NOT set (set \(meter.set)): nothing left to count")
            return false
        }
        let made = schedule(until: end, now: now)
        do {
            try DeviceActivityCenter().startMonitoring(.use(set: meter.set), during: made.schedule, events: events)
            LockLog.note("use alarms set \(meter.set): \(events.count) from \(LockLog.clock(first)) to \(LockLog.clock(last)) of use, "
                         + "\(LockLog.clock(meter.used)) of \(LockLog.clock(meter.allowance)) counted, latest end in \(Int(end.timeIntervalSince(now)))s"
                         + (made.byWarning ? " (by warning)" : ""))
            return true
        } catch {
            LockLog.note("use alarms NOT set (set \(meter.set)): \(error.localizedDescription)")
            return false
        }
    }

    /// One path for a shield button, the foreground app and the monitor. Only
    /// the process that just paid for an unlock can undo that purchase.
    @discardableResult
    static func apply(_ saved: LockState, before: LockState? = nil, now: Date) -> Bool {
        if saved.shouldShield(at: now) {
            raise(LockSelection.load())
            _ = follow(saved, now: now)
            return false
        }
        let opened = LockFile.lowerIfRelocked(before: before, saved: saved, now: now,
                                              follow: { follow($0, now: $1) }, lower: lower)
        if !opened, LockFile.load()?.enabled == true { raise(LockSelection.load()) }
        return opened
    }

    /// Sets the wake-ups the open unlock needs and clears the ones it doesn't. Safe to call from every wake-up.
    ///
    /// - An unlock by the clock: the wake-up at its end (set again each time, as before).
    /// - An unlock that counts use: its live set of alarms. A set that is already being watched is left alone,
    ///   because setting it again would start its count over. One that isn't (a new unlock, more time added, a set
    ///   that was lost) is made from what's counted so far. If Screen Time won't take it, what's left of the unlock
    ///   runs by the clock.
    /// - Nothing open: no use alarms.
    ///
    /// It goes by what is saved at this moment, not by the caller's copy: the app, the monitor and the lock screen's
    /// buttons are three processes, and another of them may have changed the unlock since that copy was read. When
    /// nothing can be read it changes nothing, like the lock screens. Returns the state as it now is on disk.
    private static func follow(_ given: LockState?, now: Date, again: Bool = true) -> (state: LockState?, relocks: Bool) {
        guard let state = LockFile.load() ?? given else { return (nil, false) }
        let center = DeviceActivityCenter()
        let watched = center.activities
        let sets = watched.filter { $0.useSet != nil }
        guard state.enabled, let window = state.ledger.window, state.ledger.isOpen(at: now) else {
            if !sets.isEmpty { center.stopMonitoring(sets) }
            return (state, false)
        }
        guard let meter = window.meter else {
            if !sets.isEmpty { center.stopMonitoring(sets) }
            return (state, watch(until: window.end, now: now))
        }
        if watched.contains(.use(set: meter.set)) {
            let old = sets.filter { $0 != .use(set: meter.set) }
            if !old.isEmpty { center.stopMonitoring(old) }
            return (state, true)
        }
        // The live set isn't being watched. Count on from here under a new number, so nothing an old set still
        // sends can be taken for this one's.
        var fresh: EarnedTime.Meter?
        var made = LockFile.change { fresh = $0.ledger.remakeAlarms(now: now) }
        guard let fresh, made.landed, let end = made.state?.ledger.window?.end else {
            // It stopped counting use between the look and now (another process got there), or the new number wasn't
            // saved: go by what's there.
            return again ? follow(made.state, now: now, again: false) : (made.state, false)
        }
        if !sets.isEmpty { center.stopMonitoring(sets) }
        center.stopMonitoring([.lockWindow])
        if arm(fresh, until: end, now: now) { return (made.state, true) }
        // Only if the set that failed is still the live one: another process may have made its own since.
        var until: Date?
        made = LockFile.change { until = $0.ledger.countByClock(set: fresh.set, now: now) }
        if let until, made.landed {
            LockLog.note("use can't be counted: what's left of this unlock runs by the clock; now \(LockLog.brief(made.state, now: now))")
            return (made.state, watch(until: until, now: now))
        }
        return again ? follow(made.state, now: now, again: false) : (made.state, false)
    }

    /// The daily safety net, running while the lock is on.
    static func watchDaily(_ on: Bool) {
        let center = DeviceActivityCenter()
        guard on else { center.stopMonitoring([.lockDaily, .lockWindow]); return }
        guard !center.activities.contains(.lockDaily) else { return }
        let schedule = DeviceActivitySchedule(intervalStart: DateComponents(hour: 0, minute: 0),
                                              intervalEnd: DateComponents(hour: 23, minute: 59), repeats: true)
        do { try center.startMonitoring(.lockDaily, during: schedule) } catch { LockLog.note("daily safety net NOT set: \(error.localizedDescription)") }
    }

    /// Makes the lock screens match the saved state: an unlock that has run out is closed and the lock goes back
    /// up; a running unlock, or the lock being off, means down. Called from every wake-up there is (the app
    /// launching or coming forward, Apple Health waking it, an unlock's end, midnight), because any one of them can
    /// fail to come. `slack` treats an unlock ending within that many seconds as over, for wake-ups that come early.
    /// `ended` is called, after the lock screens are set, when this call was the one that ended an unlock: with what
    /// it came to, for the "Apps locked" notification.
    @discardableResult
    static func reconcile(now: Date = Date(), slack: TimeInterval = 0, ended: ((EarnedTime.Receipt) -> Void)? = nil) -> LockState? {
        // No readable state (never set up, or the file can't be read just now): leave the lock screens as they are
        // rather than risk taking them down.
        var receipt: EarnedTime.Receipt?
        let saved = LockFile.change {
            let was = $0.ledger
            $0.ledger.settle(now: now, slack: slack)
            receipt = $0.ledger.receipt(since: was, now: now)
        }
        guard let state = saved.state else { return nil }
        if !saved.landed, state.shouldShield(at: now.addingTimeInterval(slack)) {
            raise(LockSelection.load())
        } else {
            apply(state, now: now)
        }
        if let receipt, saved.landed { ended?(receipt) }
        return LockFile.load() ?? state
    }
}
