import Foundation
import ActivityKit
import RideCore

/// What the lock's monitor extension does for earned time's Live Activity when it locks the apps, or moves an unlock
/// onto the clock, without the app running. The app keeps the Live Activity, the widget and the Control Center
/// controls in step whenever it runs (`AppTimeSurfaces`); this covers the one moment it can't see.
///
/// It is little, on purpose. Apple stops the monitor extension at about 6 MB of memory, and a stopped monitor counts
/// no use and puts no lock screen back. As measured in the simulator, loading WidgetKit adds about 1.1 MB
/// to a process like it, so the widget and the controls are never reloaded from here (the widget reads the bank again
/// by itself, every 5 minutes while an unlock that counts use is open); asking ActivityKit for the Live Activities
/// adds about 0.9 MB, so that is asked only when the app says one is up, only with room to spare, and only after
/// the lock's own work is saved.
///
/// Whether an app's Live Activity can be seen from here at all isn't something the simulator can show (a developer
/// on Apple's forum says the Screen Time extensions can't; Apple hasn't said). The diary gets the answer either way.
/// If it can't, the Live Activity stays as the app left it: it says "as of" when, and reads "Locked" from its latest
/// end.
enum LockSurfaces {
    /// The most this process may be using before it asks ActivityKit anything.
    static let room = 4 * 1_048_576
    /// How long a callback waits for the change to be made before it returns anyway.
    static let patience: TimeInterval = 2

    /// The "Apps locked" notification, when this extension was the one that ended an unlock (`receipt`): what it
    /// used and what's left. After the lock's own work, before the Live Activity. Loading the notification framework
    /// costs nothing here (it is already in the process, as measured in the simulator), but what sending
    /// costs can only be read on a phone, so it too is skipped without room to spare, and the diary says so.
    static func notice(_ receipt: EarnedTime.Receipt?, now: Date = Date()) {
        guard let receipt else { return }
        if let used = LockLog.memory(), used > room {
            LockLog.note("locked notice: not sent, too little memory to send from here")
            return
        }
        LockedNoticeSender.send(receipt, from: "the monitor", now: now, wait: patience)
    }

    /// Ends the Live Activity when `state` has nothing open, or brings its figures up to date when it has. Call it
    /// last: everything the lock needs must already be saved.
    static func liveActivity(_ state: LockState?, now: Date = Date()) {
        guard let since = AppTimeAttributes.up else { return }
        let age = "up since \(since.formatted(date: .omitted, time: .shortened))"
        if let used = LockLog.memory(), used > room {
            LockLog.note("live activity (\(age)): left to the app, too little memory to ask from here")
            return
        }
        let running = Activity<AppTimeAttributes>.activities.filter { $0.activityState == .active || $0.activityState == .stale }
        guard !running.isEmpty else {
            // Swiped away, or Apple doesn't show an app's Live Activities to this extension. Not asked again until
            // the app next says one is up.
            AppTimeAttributes.up = nil
            LockLog.note("live activity (\(age)): none seen from here")
            return
        }
        let wanted = AppTimeAttributes.ContentState.showing(state, at: now)
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            if let wanted {
                if let current = running.first, !current.content.state.same(as: wanted) || current.activityState == .stale {
                    await current.update(ActivityContent(state: wanted, staleDate: wanted.end))
                    LockLog.note("live activity (\(age)): brought up to date from here")
                }
            } else {
                for activity in running {
                    var final = activity.content.state
                    final.locked = true
                    final.asOf = now
                    await activity.end(ActivityContent(state: final, staleDate: nil), dismissalPolicy: .after(now.addingTimeInterval(30)))
                }
                AppTimeAttributes.up = nil
                LockLog.note("live activity (\(age)): ended from here")
            }
            done.signal()
        }
        if done.wait(timeout: .now() + patience) == .timedOut {
            LockLog.note("live activity (\(age)): not changed within \(Int(patience)) s, left going")
        }
    }
}
