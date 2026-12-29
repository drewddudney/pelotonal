import Foundation
import SwiftUI
import UserNotifications
import RideCore
#if APPLOCK
import AppIntents
#endif

/// Earned app time on this iPhone: the bank (`LockState`, in the App Group), what feeds it (Tonal lifts from the server,
/// the household's bike rides, Apple Health steps, and rides and lifts tracked in Apple Health away from the machines),
/// spending it, and the partner pairing. Every change that weakens the lock goes through `propose`, which holds it until
/// the partner's code is typed.
///
/// Only the lock build can lock apps (`hasLock`). The normal TestFlight build carries the partner half: pairing and
/// showing the other person's code.
@MainActor
final class EarnedTimeStore: ObservableObject {
    static let shared = EarnedTimeStore()

    /// This build can lock apps: the lock build (Screen Time), or the preview build's stand-in (`-demoNoLock`: as a build
    /// without it looks).
    #if PREVIEW
    static let hasLock = !Demo.flag("-demoNoLock")
    #else
    static var hasLock: Bool {
        #if APPLOCK
        return true
        #else
        return false
        #endif
    }
    #endif

    /// Nil until the lock is set up on this phone. Every change also reaches the widget, the Control Center controls
    /// and the Live Activity (`AppTimeSurfaces`).
    @Published private(set) var state: LockState? {
        didSet { AppTimeSurfaces.refresh(state, hasLock: Self.hasLock) }
    }
    @Published private(set) var access: AppLockAccess = .notAsked
    @Published private(set) var locked = LockedSet()
    @Published private(set) var alwaysOpen: Set<Data> = []
    @Published private(set) var pairing: PartnerPairing?
    /// The code this iPhone shows for the partner's phone: the clock's, or the one New Code made ahead of it (saved,
    /// so a restart doesn't go back to a code already used).
    @Published private(set) var showing = PartnerCodeShowing()
    @Published private(set) var syncing = false
    /// Why the last look for workouts fell short, in plain words (nil when it didn't).
    @Published private(set) var note: String?
    @Published private(set) var stepsToday: Double?
    @Published private(set) var stepsAccess: StepReader.Access = .notAsked
    /// Whether Apple Health has been asked for workouts (tracked rides and lifts earn).
    @Published private(set) var workoutsAccess: StepReader.Access = .notAsked
    /// A change waiting for the partner's code.
    @Published var approval: Approval?
    /// The "How long?" picker is wanted: its notification was tapped (or its "Other amount" button).
    @Published var wantsPicker = false
    /// The entry for the partner's code is wanted: the lock screen's "Enter Sam’s Code" was pressed, its
    /// notification tapped, or `homegym://apptime/code` opened. The Screen Time tab puts it up and clears this.
    @Published var wantsCode = false
    /// Whether Pelotonal may post notifications. The lock screen's "Use Now" works by sending one.
    @Published private(set) var notificationsAllowed = true

    struct Approval: Identifiable {
        let id = UUID()
        let changes: [LockPolicy.Weakening]
        fileprivate let commit: () -> Void
    }

    let engine: AppLockEngine?
    private let steps = StepReader()
    private let workouts = WorkoutReader()
    private var windowTask: Task<Void, Never>?
    private var started = false

    private init() {
        #if APPLOCK
        engine = ScreenTimeEngine()
        #elseif PREVIEW
        engine = SampleLockEngine()
        #else
        engine = nil
        #endif
    }

    /// The bank as it stands right now: with carry-over off, an earlier day's time is already gone.
    var ledger: EarnedTime? { state?.ledger.rolled(now: Date()) }
    var isOn: Bool { state?.enabled ?? false }
    var isPaired: Bool { pairing != nil }
    /// Whose iPhone this is, once the pairing or the lock says so.
    var owner: Rider? { pairing?.owner ?? state?.ledger.owner }

    /// Keep an existing lock paired to exactly the same phone. Before
    /// pairing, consult the live roster so an old two-person snapshot can
    /// never invite a removed profile or hide a newly eligible partner.
    func pairingOwner(in phone: PhoneStore, choice: Rider? = nil) -> Rider {
        if let pairing { return pairing.owner }
        let current = state?.ledger.owner ?? choice ?? phone.rider
        return phone.isDemo ? .unassigned : phone.directory?.rider(id: current.id) ?? .unassigned
    }

    // MARK: Starting

    /// At launch (also a background launch for new steps or a new workout): load what's saved, put the lock where it
    /// should be, and start listening for steps and workouts.
    func start() {
        guard !started else { return }
        started = true
        pairing = PartnerPairing.load()
        showing = Self.loadShowing()
        state = Self.read()
        refreshEngine()
        // A build without the lock (the plain simulator target) only shows the partner code: it never earns or locks,
        // even if a lock build left a bank behind on this phone.
        guard state != nil, Self.hasLock else { return }
        dress(PhoneStore.shared.members)
        setPaired(isPaired)
        enforce()
        takeCodeAsk()
        registerLengths()
        observeSteps()
        observeWorkouts()
        Task { await refreshNotifications() }
        #if PREVIEW
        wantsPicker = Demo.flag("-demoLockPicker")
        // `-demoShortcutLock 8`: the "Lock My Apps Now" shortcut runs after that many seconds, as an automation
        // would with Pelotonal in the background (press Home first to see the notification it sends).
        if let wait = Demo.value("demoShortcutLock").flatMap(Double.init) {
            let hold = UIApplication.shared.beginBackgroundTask()
            Task {
                try? await Task.sleep(for: .seconds(wait))
                stopForShortcut()
                try? await Task.sleep(for: .seconds(2))
                UIApplication.shared.endBackgroundTask(hold)
            }
        }
        #endif
    }

    /// Reads whether Pelotonal may post notifications and saves it where the lock screen can see it: with them off,
    /// "Use Now" would do nothing, so the lock screen sends the person to the app instead. `asking` puts up Apple's
    /// prompt if it has never been answered.
    func refreshNotifications(asking: Bool = false) async {
        guard Self.hasLock, state != nil else { return }
        #if PREVIEW
        notificationsAllowed = !Demo.flag("-demoNoNotify")
        #else
        let center = UNUserNotificationCenter.current()
        var status = await center.notificationSettings().authorizationStatus
        if asking, status == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            status = await center.notificationSettings().authorizationStatus
        }
        let allowed = status == .authorized || status == .provisional || status == .ephemeral
        notificationsAllowed = allowed
        if state?.canNotify != allowed { mutate { $0.noteNotifications(allowed: allowed) } }
        #endif
    }

    /// A lock build turned the lock on here, and this build can't lock or unlock anything (it lacks the entitlement).
    var lockLeftOn: Bool { !Self.hasLock && state?.enabled == true }

    private func observeSteps() {
        #if !PREVIEW
        steps.observe { [weak self] in WatchWorkoutStarter.shared.awake(); await self?.stepsChanged() }
        #endif
    }

    private func observeWorkouts() {
        #if !PREVIEW
        workouts.observe { [weak self] in WatchWorkoutStarter.shared.awake(); await self?.workoutsChanged() }
        #endif
    }

    /// The app came to the front: an unlock may have run out, or the lock screen may have spent some of the bank.
    func becameActive() {
        guard started, Self.hasLock else { return }
        reload()
        enforce()
        takeCodeAsk()
        Task { await refreshNotifications() }
    }

    /// The lock screen's "Enter Sam’s Code" was pressed in the last two minutes (it opened Pelotonal, or its owner did
    /// after the notification): put up the code entry. Answered once (`LockState.takeCodeAsk`).
    private func takeCodeAsk() {
        var fresh = false
        let now = Date()
        mutate { fresh = $0.takeCodeAsk(now: now) }
        if fresh { openCodeEntry(from: "the lock screen") }
    }

    /// Puts up the entry for the partner's code on the Screen Time tab, and takes back the lock screen's
    /// notification for it (still waiting, or delivered): its owner is where it would have led.
    func openCodeEntry(from place: String) {
        // A notification's tap can launch Pelotonal before its screens are up, as with "How long?".
        start()
        reload()
        guard Self.hasLock, state != nil, isPaired else { note("code entry from \(place): not paired, Screen Time only"); return }
        wantsCode = true
        note("code entry from \(place)")
        #if !PREVIEW
        let center = UNUserNotificationCenter.current()
        Task {
            let waiting = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(PartnerCodeAsk.noticeID) }
            let shown = await center.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix(PartnerCodeAsk.noticeID) }
            if !waiting.isEmpty { center.removePendingNotificationRequests(withIdentifiers: waiting) }
            if !shown.isEmpty { center.removeDeliveredNotifications(withIdentifiers: shown) }
        }
        #endif
    }

    private static func read() -> LockState? {
        #if PREVIEW
        return sample()
        #else
        return LockFile.load()
        #endif
    }

    private func reload() {
        #if !PREVIEW
        if let saved = LockFile.load() { state = saved }
        #endif
    }

    /// Changes the saved state. False when the change didn't land (`LockFile.change`): what the closure worked out
    /// along the way didn't happen.
    @discardableResult
    private func mutate(_ change: (inout LockState) -> Void) -> Bool {
        #if PREVIEW
        guard var copy = state else { return false }
        change(&copy)
        state = copy
        return true
        #else
        let made = LockFile.change(change)
        if let saved = made.state { state = saved }
        return made.landed
        #endif
    }

    private func refreshEngine() {
        guard let engine else { return }
        // A request that failed keeps its message until the system has an answer of its own.
        if case .failed = access, engine.access == .notAsked {} else { access = engine.access }
        locked = engine.locked
        alwaysOpen = engine.alwaysOpen
    }

    /// The "How long?" notification's buttons follow the person's lengths, and iOS wants them registered ahead.
    private func registerLengths() {
        guard let lengths = state?.ledger.settings.presetMinutes else { return }
        RideNotifications.registerCategories(presets: lengths)
    }

    /// Lock screens to match the state, and a timer for the end of a running unlock while the app is open.
    private func enforce() {
        let now = Date()
        var ended: EarnedTime.Receipt?
        if !mutate({
            let was = $0.ledger
            $0.ledger.settle(now: now)
            ended = $0.ledger.receipt(since: was, now: now)
        }) { ended = nil }
        engine?.enforce(now: now)
        // An unlock ran out and this was the process that found it. In the background (woken for new steps, or still
        // running after the person left) say so; in front, the numbers are on the screen.
        if let ended, UIApplication.shared.applicationState == .background { announce(ended, from: "the app, in the background") }
        refreshWindow(at: now)
    }

    /// Screen Time can shift a usage-based unlock onto the clock while scheduling it.
    private func refreshWindow(at now: Date) {
        reload()
        refreshEngine()
        windowTask?.cancel()
        guard let end = state?.ledger.window?.end, end > now else { return }
        windowTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(end.timeIntervalSinceNow + 0.2))
            guard !Task.isCancelled else { return }
            self?.enforce()
        }
    }

    // MARK: Setting up

    /// Creates this phone's bank for `owner` (off until apps are picked and the lock is turned on), then asks Apple
    /// Health for workouts and steps (one sheet: the workouts' ask carries steps too).
    func setUp(owner: Rider) async {
        guard state == nil, Self.hasLock, !owner.isDemo else { return }
        let fresh = LockState(enabled: false, ledger: EarnedTime(owner: pairing?.owner ?? owner, now: Date()), paired: isPaired)
        #if PREVIEW
        state = fresh
        #else
        LockFile.create(fresh)
        state = LockFile.load()
        #endif
        await allowWorkouts()
        await allowSteps()
        observeSteps()
        observeWorkouts()
    }

    func allowSteps() async {
        #if PREVIEW
        stepsAccess = .asked
        #else
        stepsAccess = await steps.request()
        await stepsChanged()
        #endif
    }

    /// Health's sheet for reading workouts (with steps, if they weren't asked for yet), then banks what's there.
    func allowWorkouts() async {
        #if PREVIEW
        workoutsAccess = .asked
        #else
        workoutsAccess = await workouts.request()
        await workoutsChanged()
        #endif
    }

    /// The "Allow notifications" row: Apple's prompt the first time; once it has been refused, the app's page in Settings.
    func allowNotifications() async {
        await refreshNotifications(asking: true)
        #if !PREVIEW
        if !notificationsAllowed, let url = URL(string: UIApplication.openNotificationSettingsURLString) { await UIApplication.shared.open(url) }
        #endif
    }

    func requestAccess() async {
        guard let engine else { return }
        access = await engine.requestAccess()
        enforce()
    }

    // MARK: Earning

    /// Looks at the four sources (Tonal lifts, bike rides, steps, tracked rides and lifts) and banks what's new. Safe to
    /// call often. `gym` is the app's Tonal store (its client reaches the server); `rides` are the household's bike rides.
    func sync(gym: HomeGymStore, rides: [HouseholdRide]) async {
        // In a task of its own, so it isn't cancelled with the caller: pull-to-refresh cancels its work when the page
        // redraws, and a cancelled request to the server would read as "Tailscale is off".
        await Task { await self.look(gym: gym, rides: rides) }.value
    }

    private func look(gym: HomeGymStore, rides: [HouseholdRide]) async {
        guard Self.hasLock, let ledger = state?.ledger, gym.members.contains(ledger.owner), !syncing else { return }
        #if PREVIEW
        if Demo.value("demoLock") == "empty" { return }   // the nothing-banked screen, without the sample rides
        #endif
        syncing = true
        defer { syncing = false }
        let now = Date()
        var earnings = rides.filter { $0.rider == ledger.owner }.compactMap(EarnedTime.Earning.ride)
        earnings += await stepEarnings(since: ledger.since, now: now)
        earnings += await workoutEarnings(since: ledger.since, now: now)
        var problem: String?
        do {
            earnings += try await liftEarnings(for: ledger, gym: gym, now: now)
        } catch let failure as HomeGymError {
            problem = failure.isConnectivity ? "Tonal lifts will sync when your gym is reachable" : "Couldn’t read Tonal lifts: \(failure.title)"
        } catch {
            problem = "Couldn’t read Tonal lifts"
        }
        guard state?.ledger.owner == ledger.owner, gym.members.contains(ledger.owner) else { return }
        // Credit on disk, not on the copy read above: the lock screen may have spent from the bank while this was fetching.
        mutate { $0.ledger.credit(earnings, now: now); $0.ledger.trim(now: now) }
        note = problem
    }

    private func stepEarnings(since: Date, now: Date) async -> [EarnedTime.Earning] {
        #if PREVIEW
        // The preview build has no Apple Health: the sample bank already carries a day of steps.
        stepsAccess = Demo.flag("-demoStepsNotAsked") ? .notAsked : .asked
        stepsToday = stepsAccess == .asked && state?.ledger.balance ?? 0 > 0 ? 6240 : nil
        return []
        #else
        stepsAccess = await steps.access()
        let days = await steps.dailyTotals(since: since, now: now)
        stepsToday = days.last(where: { Calendar.current.isDate($0.day, inSameDayAs: now) })?.steps ?? (stepsAccess == .asked ? 0 : nil)
        return days.map { EarnedTime.Earning.steps($0.steps, on: $0.day) }
        #endif
    }

    /// New steps arrived (possibly in the background): bank them and check the lock.
    private func stepsChanged() async {
        guard let since = state?.ledger.since else { return }
        let now = Date()
        let earnings = await stepEarnings(since: since, now: now)
        mutate { $0.ledger.credit(earnings, now: now) }
        enforce()
    }

    /// Rides and lifts tracked in Apple Health since `since`, as earnings. Only cycling, hand cycling and traditional or
    /// functional strength training earn; typed-in ones, and Pelotonal's own copies of Tonal lifts and bike rides (they earn
    /// from the server and iCloud), don't (`TrackedWorkout.earns`). One at the same time as a lift or a ride is that session,
    /// counted once (`EarnedTime.sameSession`).
    private func workoutEarnings(since: Date, now: Date) async -> [EarnedTime.Earning] {
        #if PREVIEW
        // The preview build has no Apple Health: the sample bank already carries a tracked ride.
        workoutsAccess = Demo.flag("-demoWorkoutsNotAsked") ? .notAsked : .asked
        return []
        #else
        workoutsAccess = await workouts.access()
        return await workouts.workouts(since: since, now: now).compactMap(EarnedTime.Earning.workout)
        #endif
    }

    /// A workout was saved to Health (possibly in the background, possibly far from home): bank it if it's a tracked
    /// ride or lift, and check the lock.
    private func workoutsChanged() async {
        guard let since = state?.ledger.since else { return }
        let now = Date()
        let earnings = await workoutEarnings(since: since, now: now)
        mutate { $0.ledger.credit(earnings, now: now) }
        enforce()
    }

    /// The owner's finished lifts since the lock was set up, each with its time under tension. A lift's detail is
    /// fetched once; one that ended in the last two hours is read again in case the Tonal was still uploading sets.
    private func liftEarnings(for ledger: EarnedTime, gym: HomeGymStore, now: Date) async throws -> [EarnedTime.Earning] {
        #if PREVIEW
        return []
        #else
        // By the key their server knows them under today, not the one from when the lock was set up.
        guard let owner = gym.members.first(where: { $0 == ledger.owner }), let client = gym.client else { throw HomeGymError.badAddress }
        let key = HomeGymStore.key(owner)
        let lifts: [GymActivity]
        if gym.rider == ledger.owner, let loaded = gym.activities(for: key) { lifts = loaded }
        else { lifts = try await client.activities(profile: key, limit: 30).items }
        var out: [EarnedTime.Earning] = []
        for lift in lifts {
            guard !lift.id.isEmpty, let ended = lift.end ?? lift.start.flatMap({ start in lift.durationSec.map { start.addingTimeInterval($0) } }),
                  ended <= now, ledger.counts(ended, now: now) else { continue }
            guard !ledger.hasCounted("lift:" + lift.id) || now.timeIntervalSince(ended) < 2 * 3600 else { continue }
            do {
                let detail = try await client.activity(profile: key, id: lift.id)
                // The start lets the bank see a tracked lift at the same time (one session, counted once).
                out.append(.lift(id: lift.id, title: lift.title, tensionSeconds: EarnedTime.tensionSeconds(detail), ended: ended,
                                 started: lift.start))
            } catch let failure as HomeGymError where !failure.isConnectivity {
                continue   // this one can't be read now; it's tried again next time
            }
        }
        return out
        #endif
    }

    // MARK: Spending

    /// Keep the exact pre-purchase state until Screen Time accepts a relock.
    /// A widget may be acting on an older snapshot, so check eligibility inside the write.
    private func purchase(at now: Date, _ open: (inout LockState) -> EarnedTime.Window?) -> Bool {
        guard let engine else { return false }
        var before: LockState?
        let saved = mutate { current in
            guard current.enabled else { return }
            let original = current
            if open(&current) != nil { before = original }
        }
        guard saved, let before, let state else { return false }
        let opened = engine.open(before: before, saved: state, now: now)
        refreshWindow(at: now)
        if !opened { note = "Screen Time couldn’t set a lock timer. Check the balance and try again." }
        return opened
    }

    @discardableResult
    func unlock(seconds: Int, from place: String = "the app", onlyIfLocked: Bool = false) -> Bool {
        let now = Date()
        let opened = purchase(at: now) { state in
            guard !onlyIfLocked || !state.ledger.isOpen(at: now) else { return nil }
            let window = try? state.ledger.unlock(seconds: seconds, now: now)
            if window != nil { state.asked = nil }
            return window
        }
        if opened { note("unlock \(seconds)s from \(place)") }
        return opened
    }

    /// The "How long?" notification was answered. One of its lengths opens the apps right away (this may be a
    /// background launch: the person is still looking at the lock screen, which lifts). A plain tap, or "Other
    /// amount", brings up the picker.
    func answerNotice(_ action: String) {
        start()
        reload()
        guard Self.hasLock, let bank = ledger else { return }
        if let seconds = UnlockChoices.seconds(forAction: action, balance: bank.balance, presets: bank.settings.presetMinutes) {
            guard seconds >= EarnedTime.leastBank else { note("notification: nothing left to open"); return }
            unlock(seconds: seconds, from: "the notification", onlyIfLocked: true)
        } else {
            wantsPicker = true
        }
    }

    /// The "Lock my apps now" shortcut (run by a Shortcuts automation when a locked app closes): ends an unlock that
    /// was paid for from the bank and gives back what's unused. An emergency pass or a partner code is left running:
    /// they give nothing back, so ending one early would only waste it. Returns the seconds given back.
    @discardableResult
    func stopForShortcut() -> Int {
        start()
        reload()
        let now = Date()
        guard Self.hasLock, let ledger = state?.ledger, ledger.isOpen(at: now), ledger.window?.paid ?? 0 > 0 else {
            note("shortcut: nothing to stop")
            return 0
        }
        var refund = 0
        var ended: EarnedTime.Receipt?
        if !mutate({
            guard ($0.ledger.window?.paid ?? 0) > 0 else { return }
            let was = $0.ledger
            refund = $0.ledger.lockNow(now: now)
            ended = $0.ledger.receipt(since: was, now: now)
        }) { return 0 }
        note("lock now from the shortcut, \(refund)s back")
        enforce()
        if let ended { announce(ended, from: "the shortcut") }
        return refund
    }

    /// The "Apps locked" notification: what the unlock that just ended used, and what's left (`LockedNotice`). Sent for
    /// the shortcut and for an unlock that ran out, never for a press on Lock Now in the app, on the Live Activity, the
    /// widget or in Control Center: those are the person's own press, on something that shows the bank. (When the lock's
    /// monitor extension locks the apps, it sends its own: `LockSurfaces.notice`.)
    private func announce(_ receipt: EarnedTime.Receipt, from place: String) {
        guard notificationsAllowed else { note("locked notice from \(place): not sent, notifications are off"); return }
        LockedNoticeSender.send(receipt, from: place)
    }

    // MARK: From outside the app

    /// "Use" on the widget, in Control Center or Siri (an App Intent that iOS runs in the app, which may have been
    /// launched in the background just for it): opens the locked apps for `minutes` (nil: the first "Use Now"
    /// length), or all of a smaller bank, exactly as the app's Unlock button would. Nothing while the lock is off or
    /// with nothing banked. `onlyIfLocked`: nothing while the apps are already open. Control Center's switch and
    /// every button that read "Use" pass it: they can be showing "locked" during an unlock the lock screen opened
    /// without the app, and a press on one of those must not buy a second length. A button that read "Add" doesn't.
    /// Returns the seconds opened.
    @discardableResult
    func useFromSystem(minutes: Int?, place: String, onlyIfLocked: Bool = false) -> Int {
        start()
        reload()
        guard Self.hasLock, isOn, let bank = ledger else { note("\(place): use with the lock off or not set up"); return 0 }
        guard !onlyIfLocked || !bank.isOpen(at: Date()) else { note("\(place): already open, nothing added"); return 0 }
        let seconds = min((minutes ?? bank.settings.presetMinutes.first ?? 15) * 60, bank.balance)
        guard seconds >= EarnedTime.leastBank else { note("\(place): nothing banked to open"); return 0 }
        return unlock(seconds: seconds, from: place, onlyIfLocked: onlyIfLocked) ? seconds : 0
    }

    /// "Lock Now" on the Live Activity, the widget or in Control Center: the app's Lock Now. Returns false when
    /// nothing was open.
    @discardableResult
    func lockNowFromSystem(place: String) -> Bool {
        start()
        reload()
        let now = Date()
        guard Self.hasLock, ledger?.isOpen(at: now) == true else { note("\(place): nothing to lock"); return false }
        var refund = 0
        guard mutate({ refund = $0.ledger.lockNow(now: now) }) else { return false }
        note("lock now from \(place), \(refund)s back")
        enforce()
        return true
    }

    /// A line in the lock's diary (`LockLog`), in builds that have the real lock.
    private func note(_ what: String) {
        #if APPLOCK
        LockLog.note("\(what); \(LockLog.brief(state))")
        #endif
    }

    func useEmergencyPass() {
        let now = Date()
        if purchase(at: now, { try? $0.ledger.useEmergencyPass(now: now) }) {
            note("emergency pass from the app")
        }
    }

    /// "Lock Now": back to locked, with the unused banked minutes returned.
    func lockNow() {
        let now = Date()
        mutate { $0.ledger.lockNow(now: now) }
        note("lock now")
        enforce()
    }

    /// Checks a code typed from the partner's phone. Each code works once; an accepted one is spent whatever it was for.
    private func check(_ code: String) -> PartnerCodeGate.Result {
        guard let pairing, state != nil else { return .malformed }
        var result = PartnerCodeGate.Result.malformed
        let now = Date()
        guard mutate({ result = $0.gate.check(code, key: pairing.key, owner: pairing.owner, now: now) }) else { return .malformed }
        return result
    }

    /// A partner code typed to get in. Accepted, it is spent and nothing opens yet: the person picks how long it opens
    /// (`openWithCode`), within `PartnerCode.grantLife`.
    func enterPartnerCode(_ code: String) -> PartnerCodeGate.Result {
        guard let pairing, state != nil else { return .malformed }
        var result = PartnerCodeGate.Result.malformed
        let now = Date()
        guard mutate({ result = $0.enterCode(code, key: pairing.key, owner: pairing.owner, now: now) }) else { return .malformed }
        if result == .accepted { note("partner code accepted, length to pick") }
        return result
    }

    /// A code was accepted to get in and its length is still to be picked: the code entry opens on the picker.
    var hasCodeGrant: Bool { state?.hasCodeGrant(now: Date()) ?? false }

    /// The length picked for the code accepted last: opens the locked apps for `seconds` (a minute up to four hours,
    /// `PartnerCode.length`). False, opening nothing, when no accepted code is waiting any more.
    @discardableResult
    func openWithCode(seconds: Int) -> Bool {
        let now = Date()
        let opened = purchase(at: now) { $0.openWithCode(seconds: seconds, now: now) }
        if opened { note("partner code opens \(seconds)s") }
        return opened
    }

    // MARK: The code shown for the partner's phone

    /// "New Code": the next code for the partner's phone, at once, instead of after the rest of the three minutes. False
    /// at the limit (`PartnerCode.mostAhead`).
    @discardableResult
    func newCode() -> Bool {
        var next = showing
        guard isPaired, next.makeNew(at: Date()) else { return false }
        showing = next
        Self.saveShowing(next)
        return true
    }

    private static let showingKey = "homegym.partnerCode.showing"

    private static func loadShowing() -> PartnerCodeShowing {
        guard let data = UserDefaults.standard.data(forKey: showingKey),
              let saved = try? JSONDecoder().decode(PartnerCodeShowing.self, from: data) else { return PartnerCodeShowing() }
        return saved
    }

    private static func saveShowing(_ showing: PartnerCodeShowing?) {
        if let showing, let data = try? JSONEncoder().encode(showing) {
            UserDefaults.standard.set(data, forKey: showingKey)
        } else {
            UserDefaults.standard.removeObject(forKey: showingKey)
        }
    }

    // MARK: Changing the deal

    /// The lock as it stands, for comparing a change against.
    var policy: LockPolicy? {
        guard let state else { return nil }
        return LockPolicy(enabled: state.enabled, owner: state.ledger.owner, settings: state.ledger.settings, locked: locked, alwaysOpen: alwaysOpen)
    }

    /// Makes a change now if it doesn't weaken the lock (or the phones aren't paired yet); otherwise holds it for the
    /// partner's code. `commit` does the change.
    func propose(_ new: LockPolicy, commit: @escaping () -> Void) {
        guard let old = policy else { return }
        if LockPolicy.needsPartnerCode(from: old, to: new, paired: isPaired) {
            approval = Approval(changes: LockPolicy.weakenings(from: old, to: new), commit: commit)
        } else {
            commit()
        }
    }

    /// The partner's code for the change that's waiting. Accepted: the change is made.
    func approve(_ code: String) -> PartnerCodeGate.Result {
        guard let approval else { return .malformed }
        let result = check(code)
        if result == .accepted {
            approval.commit()
            self.approval = nil
        }
        return result
    }

    /// New rates, cap and pass lengths. Raising any of them needs the code; lowering doesn't.
    func change(settings: EarnSettings) {
        guard var new = policy else { return }
        new.settings = settings.clamped()
        propose(new) { [weak self] in
            self?.mutate { $0.apply(settings) }
            self?.registerLengths()
        }
    }

    /// The lengths "Use Now" offers (minutes). They change what is offered, not what is earned, so no code is asked.
    func change(lengths: [Int]) {
        guard var settings = state?.ledger.settings else { return }
        settings.presetMinutes = EarnSettings.presets(lengths)
        guard settings != state?.ledger.settings else { return }
        change(settings: settings)
    }

    /// Turning the lock on is free; turning it off needs the code.
    func setEnabled(_ on: Bool) {
        guard var new = policy else { return }
        new.enabled = on
        propose(new) { [weak self] in
            self?.mutate {
                $0.enabled = on
                if !on { $0.ledger.lockNow(now: Date()) }
            }
            self?.note("lock turned \(on ? "on" : "off")")
            self?.enforce()
            // The lock screen's "Use Now" needs notifications: ask once, when the lock first goes on.
            if on { Task { await self?.refreshNotifications(asking: true) } }
        }
    }

    /// The bank's owner in a new color or under a new name, for the lock screen and the widgets, which only know what is
    /// saved here. Still the same person, so nobody's code is asked.
    func dress(_ members: [Rider]) {
        #if PREVIEW
        // The sample bank and pairing are made before the server's people are known: they become the person shown.
        if let key = Demo.value("demoOwner") ?? Demo.value("demoProfile"), Demo.value("demoLock") != nil || Demo.flag("-demoPaired"),
           let now = members.first(where: { $0.profileKey == key.lowercased() }) {
            if state != nil, state?.ledger.owner != now { mutate { $0.ledger.owner = now } }
            if let pairing, pairing.owner != now { self.pairing = PartnerPairing(key: pairing.key, owner: now) }
        }
        #endif
        guard Self.hasLock, let saved = state?.ledger.owner, let now = members.first(where: { $0 == saved }) else { return }
        let looks = { (rider: Rider) in rider.pair.map { "\($0.id) \($0.name) \($0.color)" } }
        if looks(now) != looks(saved) { mutate { $0.ledger.owner = now } }
    }

    /// Whose workouts earn on this phone.
    func change(owner: Rider) {
        guard var new = policy, pairing == nil || pairing?.owner == owner else { return }
        new.owner = owner
        propose(new) { [weak self] in self?.mutate { $0.ledger.owner = owner } }
    }

    #if APPLOCK
    /// What Apple's picker came back with. Removing something locked, or adding an always-open app, needs the code.
    func change(selection: LockSelection) {
        guard var new = policy, let engine = engine as? ScreenTimeEngine else { return }
        new.locked = selection.lockedSet
        new.alwaysOpen = selection.alwaysOpenSet
        propose(new) { [weak self] in
            engine.commit(selection)
            self?.enforce()
        }
    }
    var selection: LockSelection { (engine as? ScreenTimeEngine)?.selection ?? LockSelection() }
    #endif

    // MARK: Pairing

    private func setPaired(_ paired: Bool) { mutate { $0.paired = paired } }

    /// Why this invite can't be used here, or nil. A phone whose bank already earns from one person's workouts
    /// can't become the other person's phone by pairing.
    func problem(with invite: PartnerInvite) -> String? {
        let mine = invite.from.partner
        if let earner = state?.ledger.owner, earner != mine {
            return "That key was made on \(invite.from.name)’s iPhone, which makes this one \(mine.name)’s. But this iPhone’s bank earns from \(earner.name)’s workouts. Make the key on this iPhone instead."
        }
        return nil
    }

    /// This iPhone made the key: it's `invite.from`'s.
    func pair(making invite: PartnerInvite) {
        guard invite.from.hasPartner else { return }
        save(PartnerPairing(key: invite.key, owner: invite.from))
    }

    /// This iPhone scanned or typed the other phone's key: it's the other person's.
    func pair(joining invite: PartnerInvite) {
        guard problem(with: invite) == nil else { return }
        save(PartnerPairing(key: invite.key, owner: invite.from.partner))
    }

    private func save(_ new: PartnerPairing) {
        guard new.save() else { return }
        pairing = new
        setPaired(true)
        forgetShowing()
    }

    /// A new key's codes have nothing to do with what New Code made for the old one.
    private func forgetShowing() {
        showing = PartnerCodeShowing()
        Self.saveShowing(nil)
    }

    /// Forgets the pairing. While the lock is on that weakens it, so it waits for the partner's code.
    func unpair() {
        let forget = { [weak self] in
            PartnerPairing.remove()
            self?.pairing = nil
            self?.setPaired(false)
            self?.forgetShowing()
        }
        if LockPolicy.unpairingNeedsCode(lockOn: isOn, paired: isPaired) {
            approval = Approval(changes: [.unpaired], commit: forget)
        } else {
            forget()
        }
    }

    // MARK: Preview

    #if PREVIEW
    /// Sample banks for simulator screenshots: `-demoLock on|open|empty|new` (no flag: the lock was never set up).
    /// `-demoLockClock`: unlocks run by the clock (the setting switched back). `-demoLengths 10,20,60`: the "Use Now"
    /// lengths. With `open`, 8 of the unlock's 30 minutes have been used. Two weeks of samples lie behind today.
    private static func sample() -> LockState? {
        guard let mode = Demo.value("demoLock"), mode != "new" else { return nil }
        let owner = Demo.value("demoOwner").flatMap(Rider.init(rawValue:)) ?? HouseholdDirectory.savedRider("rider") ?? Rider.gallery[0]
        let now = Date()
        let calendar = Calendar.current
        let morning = max(calendar.startOfDay(for: now).addingTimeInterval(60), now.addingTimeInterval(-6 * 3600))
        var settings = EarnSettings()
        settings.countsUse = !Demo.flag("-demoLockClock")
        if let lengths = Demo.value("demoLengths") { settings.presetMinutes = EarnSettings.presets(lengths.split(separator: ",").compactMap { Int($0) }) }
        // Seconds under tension, miles and steps of the days before today, the oldest first.
        let before: [(Double, Double, Double)] = mode == "empty" ? [] : [
            (0, 11.4, 3100), (410, 0, 5200), (0, 0, 2400), (505, 8.1, 7900), (0, 14.6, 4100), (380, 0, 6600), (0, 0, 1900),
            (460, 9.8, 8200), (0, 12.2, 3600), (520, 0, 5900), (0, 0, 9100), (430, 15.4, 4700), (0, 7.7, 6800),
        ]
        var ledger = EarnedTime(owner: owner, settings: settings, now: now.addingTimeInterval(-86_400 * Double(before.count)))
        for (index, day) in before.enumerated() {
            let date = now.addingTimeInterval(-86_400 * Double(before.count - index))
            let ride = HouseholdRide(id: "sample-ride-\(index)", rider: owner, title: "Sample · Free Ride", completedAt: date, durationMs: 1_800_000,
                                     measuredMs: 1_800_000, workJoules: 300_000, distanceMeters: day.1 * Distance.metersPerMile)
            ledger.credit([.lift(id: "sample-lift-\(index)", title: "Sample · Lift", tensionSeconds: day.0, ended: date),
                           EarnedTime.Earning.ride(ride), .steps(day.2, on: date)].compactMap { $0 }, now: date)
        }
        if mode != "empty" {
            let ride = HouseholdRide(id: "sample-ride", rider: owner, title: "Sample · Free Ride", completedAt: morning.addingTimeInterval(1800),
                                     durationMs: 1_800_000, measuredMs: 1_800_000, workJoules: 300_000, distanceMeters: 9.2 * Distance.metersPerMile)
            let away = TrackedWorkout(id: "sample-cycle", title: "Sample · Outdoor Cycle", activity: .cycling,
                                      start: morning.addingTimeInterval(3600), end: morning.addingTimeInterval(3600 + 1500), seconds: 1500,
                                      source: "com.apple.health.sample")
            ledger.credit([.lift(id: "sample-lift", title: "Sample · Pull Progression", tensionSeconds: 472, ended: morning),
                           EarnedTime.Earning.ride(ride), .steps(6240, on: now), EarnedTime.Earning.workout(away)].compactMap { $0 }, now: now)
        }
        if mode == "open" {
            let began = now.addingTimeInterval(-11 * 60)
            let opened = try? ledger.unlock(seconds: 30 * 60, now: began)
            // An alarm for each of the eight minutes: one jump of eight is what the clock guard refuses.
            if let set = opened?.meter?.set {
                for minute in 1...8 { ledger.useAlarm(set: set, seconds: minute * 60, now: began.addingTimeInterval(Double(minute * 60) + 100)) }
            }
        }
        // `-demoEmergencyUsed`: today's pass is gone, so the lock screen's only way in is the partner's code.
        // `-demoCodeAsked`: the lock screen's "Enter Sam’s Code" was just pressed (Pelotonal opens on the code entry).
        if Demo.flag("-demoEmergencyUsed") { _ = try? ledger.useEmergencyPass(now: morning) }
        return LockState(enabled: true, ledger: ledger, paired: Demo.flag("-demoPaired"),
                         codeAsked: Demo.flag("-demoCodeAsked") ? now.addingTimeInterval(-3) : nil)
    }
    #endif
}

#if APPLOCK
/// "Lock My Apps Now", for Shortcuts and Siri: the action a Shortcuts automation on a locked app closing runs. Apps
/// can't create automations, so the person adds it once in Shortcuts (Profile → Earned time → Create Siri shortcut walks
/// through it).
struct LockAppsNowIntent: AppIntent {
    static let title: LocalizedStringResource = "Lock My Apps Now"
    static let description = IntentDescription("Ends the app time you opened and puts the unused minutes back in your Pelotonal bank.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        EarnedTimeStore.shared.stopForShortcut()
        return .result()
    }
}

struct HomeGymShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: LockAppsNowIntent(),
                    phrases: ["Lock my apps in \(.applicationName)", "Stop my app time in \(.applicationName)"],
                    shortTitle: "Lock my apps now", systemImageName: "lock.fill")
    }
}
#endif
