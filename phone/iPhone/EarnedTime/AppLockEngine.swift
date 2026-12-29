import Foundation
import RideCore
#if APPLOCK
import FamilyControls
#endif

/// Whether Pelotonal may manage Screen Time on this iPhone.
enum AppLockAccess: Equatable {
    case notAsked
    case allowed
    /// Refused, or switched off later in Settings.
    case denied
    /// Asking failed (the simulator, a device with Screen Time restricted): the system's words.
    case failed(String)
}

/// The lock itself, as the earned-time store sees it. The real one (`ScreenTimeEngine`, Apple's Screen Time) is only
/// in the lock build, because it needs the Family Controls entitlement; the preview build has a stand-in for
/// screenshots. The plain simulator target shows only the partner code.
@MainActor
protocol AppLockEngine: AnyObject {
    var access: AppLockAccess { get }
    /// What's picked, as opaque bytes (Pelotonal can't see which apps they are).
    var locked: LockedSet { get }
    var alwaysOpen: Set<Data> { get }
    func requestAccess() async -> AppLockAccess
    /// Makes the lock screens match the saved state and sets the wake-ups that put the lock back.
    func enforce(now: Date)
    func open(before: LockState, saved: LockState, now: Date) -> Bool
}

#if APPLOCK
@MainActor
final class ScreenTimeEngine: AppLockEngine {
    private(set) var selection = LockSelection.load()

    var access: AppLockAccess {
        switch AuthorizationCenter.shared.authorizationStatus {
        case .approved: return .allowed
        case .denied: return .denied
        default: return .notAsked
        }
    }
    var locked: LockedSet { selection.lockedSet }
    var alwaysOpen: Set<Data> { selection.alwaysOpenSet }

    func requestAccess() async -> AppLockAccess {
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
            return access
        } catch FamilyControlsError.authorizationCanceled {
            return access   // "Don't Allow": not an error, the row just keeps offering
        } catch {
            return access == .notAsked ? .failed(error.localizedDescription) : access
        }
    }

    func commit(_ selection: LockSelection) {
        self.selection = selection
        selection.save()
        LockLog.note("picked: \(selection.lockedSet.summary); always open \(selection.alwaysOpenSet.count)")
    }

    /// The last thing written to the diary from here, so opening the app a hundred times is one line.
    private var lastNote = ""

    func enforce(now: Date) {
        guard let state = ScreenTimeLock.reconcile(now: now) else { return }
        let note = "check: \(state.enabled ? "on" : "off"), \(state.shouldShield(at: now) ? "lock screens up" : "lock screens down"), Screen Time access \(access)"
        if note != lastNote { lastNote = note; LockLog.note(note + "; " + LockLog.brief(state, now: now)) }
        ScreenTimeLock.watchDaily(state.enabled)
    }

    func open(before: LockState, saved: LockState, now: Date) -> Bool {
        ScreenTimeLock.apply(saved, before: before, now: now)
    }
}
#endif

#if PREVIEW
/// The preview build's stand-in: a fixed sample of locked apps and no real lock, so the screens can be seen in the
/// simulator.
@MainActor
final class SampleLockEngine: AppLockEngine {
    var access: AppLockAccess = Demo.flag("-demoLockNoAccess") ? .notAsked : .allowed
    var locked = LockedSet(apps: Set((1...6).map { Data([UInt8($0)]) }), categories: Set((1...2).map { Data([UInt8($0)]) }), sites: [Data([1])])
    var alwaysOpen: Set<Data> = Set((1...2).map { Data([UInt8($0)]) })
    func requestAccess() async -> AppLockAccess { access = .allowed; return access }
    func enforce(now: Date) {}
    func open(before: LockState, saved: LockState, now: Date) -> Bool { true }
}
#endif
