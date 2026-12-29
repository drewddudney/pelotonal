import Foundation
import DeviceActivity
import RideCore

/// Runs when an unlock ends (and at midnight and 23:59 as a safety net): puts the lock screens back unless a newer
/// unlock is still running. The saved state decides, never the wake-up itself.
///
/// It is also where an unlock's use is counted: Screen Time calls `eventDidReachThreshold` at each minute spent in the
/// locked apps, and `EarnedTime.useAlarm` decides whether to believe it. iOS 26 can send these early, so every one is
/// written to the diary with the clock time it came at and what was made of it ("counted", "NOT BELIEVED" and why,
/// "stale").
///
/// When it locks the apps it sends the "Apps locked" notification with what the unlock used and what's left, and when it
/// locks them or moves an unlock onto the clock it tries to end or correct the app's Live Activity (`LockSurfaces`).
/// Both come last: the lock's own work is saved first.
final class LockMonitor: DeviceActivityMonitor {
    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        // An unlock's own schedule starts the moment it's made: nothing to put back yet.
        if activity == .lockWindow {
            LockLog.note("unlock schedule started")
        } else if let set = activity.useSet {
            LockLog.note("use alarms set \(set): watching")
        } else {
            settle("day started", slack: 30)
        }
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        if let set = activity.useSet {
            // The latest end of an unlock that counted use. An older set's end says nothing about the live unlock.
            let live = LockFile.load()?.ledger.window?.meter?.set == set
            settle("use schedule ended (set \(set)\(live ? "" : ", not the live one"))", slack: live ? 30 : 0)
        } else {
            settle(activity == .lockWindow ? "unlock schedule ended" : "day ended", slack: 30)
        }
    }

    /// The end of an unlock nearer than Apple's 15-minute minimum (`ScreenTimeLock.schedule`). It can come a little early.
    override func intervalWillEndWarning(for activity: DeviceActivityName) {
        super.intervalWillEndWarning(for: activity)
        if let set = activity.useSet, LockFile.load()?.ledger.window?.meter?.set != set {
            return settle("use schedule warning (set \(set), not the live one)", slack: 0)
        }
        settle(activity.useSet == nil ? "unlock schedule warning (a short unlock's end)" : "use schedule warning (its latest end)", slack: 90)
    }

    /// A use alarm: Screen Time says the locked apps have been in use for this event's mark since its set was made.
    override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        super.eventDidReachThreshold(event, activity: activity)
        let now = Date()
        guard let set = activity.useSet, let mark = event.useSeconds else {
            LockLog.note("alarm \(event.rawValue) of \(activity.rawValue): not a use alarm, ignored")
            return
        }
        var verdict = EarnedTime.UseVerdict.stale
        var before: EarnedTime.Meter?
        var receipt: EarnedTime.Receipt?
        let made = LockFile.change { state in
            before = state.ledger.window?.meter
            let was = state.ledger
            verdict = state.ledger.useAlarm(set: set, seconds: mark, now: now)
            receipt = state.ledger.receipt(since: was, now: now)
        }
        let saved = made.state
        // "use alarm 3:00 set 12 +185s": the mark, its set, and the clock time since that set was made.
        var line = "use alarm \(LockLog.clock(mark)) set \(set)"
        if let before, before.set == set { line += " +\(Int(now.timeIntervalSince(before.armedAt)))s" }
        // What the alarm changed wasn't saved, so it changed nothing: no "Apps locked" for an unlock still open on disk.
        guard made.landed else {
            return LockLog.note("\(line): NOT SAVED (the lock file didn't take it), ignored; now \(LockLog.brief(saved, now: now))")
        }
        let allowance = before?.allowance ?? 0
        switch verdict {
        case .counted(let used, _):
            LockLog.note("\(line): counted, \(LockLog.clock(used)) of \(LockLog.clock(allowance)) used")
        case .nextSet(let used, _):
            LockLog.note("\(line): counted, \(LockLog.clock(used)) of \(LockLog.clock(allowance)) used; last of its set, making the next")
            if let saved { ScreenTimeLock.apply(saved, now: now) }
        case .finished(let used):
            ScreenTimeLock.reconcile(now: now)
            LockLog.note("\(line): counted, \(LockLog.clock(used)) of \(LockLog.clock(allowance)) used, under a minute left: over; lock screens up; now \(LockLog.brief(saved, now: now))")
            LockSurfaces.notice(receipt, now: now)
            LockSurfaces.liveActivity(saved, now: now)
        case .early(_, let again, let why):
            if again {
                LockLog.note("\(line): NOT BELIEVED (\(why.rawValue)), ignored (\(saved?.ledger.window?.meter?.early ?? 0) of \(EarnedTime.Meter.mostEarly) forgiven); making the alarms again")
            } else {
                LockLog.note("\(line): NOT BELIEVED (\(why.rawValue)) once too often, counting given up for this unlock: what's left runs by the clock; now \(LockLog.brief(saved, now: now))")
            }
            if let saved { ScreenTimeLock.apply(saved, now: now) }
            // Onto the clock: the Live Activity can count down by itself from here.
            if !again { LockSurfaces.liveActivity(saved, now: now) }
        case .stale:
            let live = saved?.ledger.window?.meter?.set
            LockLog.note("\(line): stale, ignored (\(live.map { "live set \($0)" } ?? "no unlock is counting use"))")
            // With nothing open the lock screens belong up, whatever sent this.
            if let saved, !saved.ledger.isOpen(at: now) {
                var ended: EarnedTime.Receipt?
                ScreenTimeLock.reconcile(now: now) { ended = $0 }
                LockSurfaces.notice(ended, now: now)
                LockSurfaces.liveActivity(saved, now: now)
            }
        }
    }

    private func settle(_ why: String, slack: TimeInterval) {
        var ended: EarnedTime.Receipt?
        let state = ScreenTimeLock.reconcile(slack: slack) { ended = $0 }
        LockLog.note("\(why): \(LockLog.brief(state)); lock screens \(state.map { $0.shouldShield(at: Date().addingTimeInterval(slack)) ? "up" : "down" } ?? "left alone")")
        LockSurfaces.notice(ended)
        LockSurfaces.liveActivity(state)
    }
}
