import Foundation
import ActivityKit
import WidgetKit
import RideCore

/// Keeps earned app time's places outside the app in step with the bank: the widget, the Control Center controls and
/// the Live Activity. `EarnedTimeStore` calls `refresh` whenever its state changes (an unlock, Lock Now, a credit, the
/// app coming forward, an unlock running out while the app is open).
///
/// The Live Activity runs while the locked apps are open. For an unlock by the clock it counts down to the end on its
/// own. For one that counts use, Screen Time counts in the background where the app can't see it, so the figure is
/// "as of" the last time the app ran; the activity goes stale at the latest end (the ceiling), and the app ends it
/// the next time it runs after the apps have locked.
@MainActor
enum AppTimeSurfaces {
    private static var last: AppTimeSnapshot?
    /// Live Activity changes, one after another.
    private static var work: Task<Void, Never>?

    static func refresh(_ state: LockState?, hasLock: Bool, now: Date = Date()) {
        // The widget and the controls: only when something they show changed. That includes the owner's color and name,
        // which two equal states can differ in: a person is the same one in any color.
        let snapshot = AppTimeSnapshot(state: state, hasLock: hasLock, written: now)
        let look = { (state: LockState?) in state.map { "\($0.ledger.owner.name) \($0.ledger.owner.color)" } }
        let restyled = last != nil && look(last?.state) != look(state)
        if last?.state != state || last?.hasLock != hasLock || last == nil || restyled {
            snapshot.save()
            WidgetCenter.shared.reloadTimelines(ofKind: AppTime.widgetKind)
            if #available(iOS 18.0, *) {
                AppTime.controlKinds.forEach { ControlCenter.shared.reloadControls(ofKind: $0) }
            }
        }
        last = snapshot
        // The Live Activity.
        let wanted = hasLock ? content(state, now: now) : nil
        let owner = state?.ledger.owner.name ?? ""
        let previous = work
        work = Task { @MainActor in
            await previous?.value
            await apply(wanted, owner: owner, restyled: restyled)
        }
    }

    /// Waits until the Live Activity has caught up (an App Intent waits for this before it returns, so a background
    /// launch isn't suspended halfway).
    static func settled() async {
        await work?.value
    }

    private static func content(_ state: LockState?, now: Date) -> AppTimeAttributes.ContentState? {
        .showing(state, at: now)
    }

    private static func apply(_ wanted: AppTimeAttributes.ContentState?, owner: String, restyled: Bool) async {
        let running = Activity<AppTimeAttributes>.activities.filter { $0.activityState == .active || $0.activityState == .stale }
        if let wanted {
            if let current = running.first {
                if !current.content.state.same(as: wanted) || current.activityState == .stale || restyled {
                    await current.update(ActivityContent(state: wanted, staleDate: wanted.end))
                }
                for extra in running.dropFirst() { await extra.end(nil, dismissalPolicy: .immediate) }
                AppTimeAttributes.up = Date()
            } else if ActivityAuthorizationInfo().areActivitiesEnabled {
                do {
                    _ = try Activity.request(attributes: AppTimeAttributes(owner: owner),
                                             content: ActivityContent(state: wanted, staleDate: wanted.end), pushType: nil)
                    // The lock's extensions look for it when they lock the apps without the app (`LockSurfaces`).
                    AppTimeAttributes.up = Date()
                } catch {
                    // iOS may refuse from the background (a notification's button); the widget still shows it.
                    #if APPLOCK
                    LockLog.note("live activity not started: \(error.localizedDescription)")
                    #endif
                }
            }
        } else {
            for activity in running {
                var final = activity.content.state
                final.locked = true
                final.asOf = Date()
                await activity.end(ActivityContent(state: final, staleDate: nil), dismissalPolicy: .after(Date().addingTimeInterval(30)))
            }
            if AppTimeAttributes.up != nil { AppTimeAttributes.up = nil }
        }
    }
}
