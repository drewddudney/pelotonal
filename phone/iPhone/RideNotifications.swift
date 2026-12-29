import Foundation
import UIKit
import CloudKit
import UserNotifications
import RideCore

/// Household push notifications. The bike writes "Event" records (kind, rider, title, body, at, rideId) to the
/// household's public iCloud database after it syncs. This iPhone keeps one CKQuerySubscription per switched-on
/// toggle, and iCloud turns each new matching record into an alert whose title and body come from the record.
/// iOS mirrors them to the paired Apple Watch.
///
/// Every subscription filters on the Event type's QUERYABLE `kind` and `rider` fields, which are deployed to Production.
/// A new kind of event (such as "challenge") is a new `kind` value, not a schema change, so its subscription uses the
/// same fields and the same notification shape as the "ride" ones. iCloud rejects a subscription that duplicates one
/// still saved under another ID, so `reconcile` deletes stale IDs before saving new ones.
@MainActor
final class RideNotifications: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = RideNotifications()

    enum Kind: String, CaseIterable, Identifiable {
        case otherRide, myRide, lead, month, goal
        /// Weekly challenges, for both riders: new week, lead change, co-op done, head-to-head result
        /// (the bike's Event records `event-challenge-new-<week>`, `-lead-`, `-done-`, `-result-`).
        case challenge
        /// The bike posts one live-class reminder for each rider who opted in on the bike.
        case live
        /// HOMEGYM: a game started on the bike for this rider ("You've started a bike ride" / "Use your phone as a
        /// controller?", CloudSync.postGameStarted on the bike). Tapping it opens the controller. On by default.
        case game
        /// The coach's morning note for this rider: today's lift and which version, sent once the coach has
        /// today's Oura scores (or by 8:00 without them), plus one update if the version changes later that morning.
        /// It is an Event record (rider, title, body), written beside the coach. Tapping it opens the coach. On by default.
        case coach
        var id: String { rawValue }
        /// On until switched off (the others start off).
        var onByDefault: Bool { self == .game || self == .coach || self == .live }
        var defaultsKey: String { "notify.\(self == .coach ? CoachKeys.note : rawValue)" }
    }

    @Published private(set) var enabled: Set<Kind>
    @Published private(set) var status = ""
    @Published private(set) var permissionDenied = false
    @Published private(set) var working = false
    @Published private(set) var testResult: String?
    /// Bumped when a notification is tapped: show the Household tab and refresh it.
    @Published private(set) var openHouseholdRequests = 0
    /// Bumped when one arrives while the app is open: refresh the Household tab.
    @Published private(set) var refreshRequests = 0
    /// Bumped when a bike-game alert is tapped: open the Ride Arcade controller.
    @Published private(set) var openControllerRequests = 0
    /// Set when a "Lift done" / "Ride done" notification is tapped: the summary to open (PhoneHome clears it).
    @Published var openFinished: UUID?
    /// Set when the coach's morning note is tapped: open the coach (PhoneHome clears it; it may be set before PhoneHome is up).
    @Published var openCoach = false
    /// Bumped when the coach's note arrives while the app is open: The coach has news (the star's dot).
    @Published private(set) var coachArrived = 0
    /// The controller is already up (a game alert then stays quiet).
    var controllerOpen = false

    private(set) var rider: Rider
    private var syncing = false, again = false, needsRetry = false
    private let defaults = UserDefaults.standard
    private static let offText = "Off. Choose what you’d like to hear about."

    override init() {
        let defaults = UserDefaults.standard
        enabled = Set(Kind.allCases.filter { defaults.object(forKey: $0.defaultsKey) as? Bool ?? $0.onByDefault })
        rider = HouseholdDirectory.savedRider("rider") ?? .unassigned
        super.init()
        status = enabled.isEmpty ? Self.offText : "Checking iCloud…"
    }

    /// The status line, with notification permission taking priority.
    var statusLine: String {
        permissionDenied && !enabled.isEmpty ? "Notifications are off for Pelotonal in Settings, so nothing will appear." : status
    }

    // MARK: - Subscriptions (one per toggle, stable IDs)

    static func other(than me: Rider) -> Rider { me.partner }

    /// Stable per toggle and rider, so saving never duplicates and changing profiles replaces only rider-specific subscriptions.
    static func subscriptionID(_ kind: Kind, me: Rider) -> String {
        switch kind {
        case .otherRide: return "ride-other-\(other(than: me).rawValue)"
        case .myRide: return "ride-me-\(me.rawValue)"
        case .lead: return "lead"
        case .month: return "month"
        case .goal: return "goal"
        case .challenge: return "challenge"
        case .live: return "live-me-\(me.rawValue)"
        case .game: return "game-me-\(me.rawValue)"
        case .coach: return CoachKeys.subscriptions + me.rawValue
        }
    }
    static func predicate(_ kind: Kind, me: Rider) -> NSPredicate {
        switch kind {
        case .otherRide: return NSPredicate(format: "kind == %@ AND rider == %@", "ride", other(than: me).rawValue)
        case .myRide: return NSPredicate(format: "kind == %@ AND rider == %@", "ride", me.rawValue)
        case .lead: return NSPredicate(format: "kind == %@", "lead")
        case .month: return NSPredicate(format: "kind == %@", "month")
        case .goal: return NSPredicate(format: "kind == %@", "goal")
        case .challenge: return NSPredicate(format: "kind == %@", Challenges.eventKind)
        case .live: return NSPredicate(format: "kind == %@ AND rider == %@", "live", me.rawValue)
        case .game: return NSPredicate(format: "kind == %@ AND rider == %@", "game", me.rawValue)
        case .coach: return NSPredicate(format: "kind == %@ AND rider == %@", CoachKeys.note, me.rawValue)
        }
    }
    private static let seeded = HouseholdSeed.current?.members ?? []
    /// Subscriptions earlier versions created for alerts that no longer exist (the retired Ride Arcade results,
    /// "arcade-other-<rider>"), so `reconcile` deletes any still saved in iCloud.
    static let retiredIDs: Set<String> = Set(seeded.map { "arcade-other-\($0.rawValue)" })
    /// Every ID this app could have created for either rider, so stale ones can be removed.
    static var managedIDs: Set<String> {
        Set(seeded.flatMap { me in Kind.allCases.map { subscriptionID($0, me: me) } }).union(retiredIDs)
    }
    static func subscription(_ kind: Kind, me: Rider) -> CKQuerySubscription {
        let subscription = CKQuerySubscription(recordType: "Event", predicate: predicate(kind, me: me),
                                               subscriptionID: subscriptionID(kind, me: me), options: [.firesOnRecordCreation])
        let info = CKSubscription.NotificationInfo()
        info.titleLocalizationKey = "%1$@"
        info.titleLocalizationArgs = ["title"]
        info.alertLocalizationKey = "%1$@"
        info.alertLocalizationArgs = ["body"]
        info.soundName = "default"
        info.shouldBadge = false
        if kind == .game { info.category = Self.gameCategory }
        if kind == .coach { info.category = Self.coachCategory }
        subscription.notificationInfo = info
        return subscription
    }

    /// The bike-game alert's category: its button opens the controller.
    nonisolated static let gameCategory = "homegym.game"
    /// The coach's morning note (a tap opens the coach).
    nonisolated static let coachCategory = CoachKeys.category
    static let controllerAction = "homegym.controller"
    /// `presets`: the person's "Use Now" lengths in minutes. Left out, they are read from the saved lock (15 and 30
    /// when there is none). Called at launch, and again by the earned-time store whenever the lengths change.
    static func registerCategories(presets: [Int]? = nil) {
        let open = UNNotificationAction(identifier: controllerAction, title: "Use my phone as the controller", options: [.foreground])
        var categories: Set<UNNotificationCategory> = [UNNotificationCategory(identifier: gameCategory, actions: [open], intentIdentifiers: [], options: []),
                                                       UNNotificationCategory(identifier: coachCategory, actions: [], intentIdentifiers: [], options: [])]
        // Earned app time: the lock screen's "How long?" notification. Held, it offers the person's lengths that fit
        // the bank (a set of buttons per size of bank, registered ahead of time as iOS requires); they answer
        // without opening the app.
        let lengths = presets ?? LockFile.load()?.ledger.settings.presetMinutes ?? EarnSettings.defaultPresets
        for quick in UnlockChoices.quickSets(presets: lengths) {
            var actions = quick.minutes.map { UNNotificationAction(identifier: UnlockChoices.useAction($0), title: UnlockChoices.words(minutes: $0), options: []) }
            if quick.all { actions.append(UNNotificationAction(identifier: UnlockChoices.useAllAction, title: "Use All of It", options: [])) }
            if !quick.minutes.isEmpty {
                actions.append(UNNotificationAction(identifier: UnlockChoices.otherAction, title: "Other Amount…", options: [.foreground]))
            }
            categories.insert(UNNotificationCategory(identifier: UnlockChoices.category(quick), actions: actions, intentIdentifiers: [], options: []))
        }
        UNUserNotificationCenter.current().setNotificationCategories(categories)
    }

    // MARK: - Lifecycle

    /// The bike's alerts come through this build's own iCloud container, so only its own household has them. Another server
    /// can retire subscriptions made here before, and never reads that database otherwise.
    private var connected = false
    var supportsBikePush: Bool { connected && rider.isSeeded && rider.partner.isSeeded }
    func configure(rider: Rider, directory: HouseholdDirectory?) {
        guard directory != nil || connected else { return }
        let wasConnected = connected
        let old = self.rider
        self.rider = rider
        connected = HouseholdCloud.container != nil && directory?.isOwn == true && directory?.rider(id: rider.id) != nil
        guard connected != wasConnected || old != rider || !connected && defaults.bool(forKey: "notify.created") else { return }
        guard supportsBikePush else {
            status = "This server doesn’t publish bike alerts."
            if defaults.bool(forKey: "notify.created") || syncing { sync() }
            return
        }
        Task {
            await updateAlertPermission()
            if !enabled.isEmpty || defaults.bool(forKey: "notify.created") { sync() }
        }
    }
    /// Back from Settings or the background: re-read permission and retry anything that failed.
    func becameActive() {
        Task {
            await updateAlertPermission()
            if needsRetry { sync() }
        }
    }

    func set(_ kind: Kind, on: Bool) {
        if on { enabled.insert(kind) } else { enabled.remove(kind) }
        defaults.set(on, forKey: kind.defaultsKey)
        Task {
            if on { await requestPermission() }
            sync()
        }
    }

    // MARK: - Permission

    /// A background launch can configure the gym before iOS can show the alert prompt.
    private func updateAlertPermission() async {
        #if !PREVIEW
        if supportsBikePush, enabled.contains(.live), defaults.object(forKey: Kind.live.defaultsKey) == nil,
           UIApplication.shared.applicationState == .active {
            defaults.set(true, forKey: Kind.live.defaultsKey)
            await requestPermission()
            return
        }
        #endif
        await refreshPermission()
    }

    private func requestPermission() async {
        let center = UNUserNotificationCenter.current()
        if await center.notificationSettings().authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
        await refreshPermission()
    }
    private func refreshPermission() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        permissionDenied = status == .denied
        // iCloud needs this device's push token; registering doesn't depend on alert permission.
        #if !PREVIEW
        if supportsBikePush && !enabled.isEmpty { UIApplication.shared.registerForRemoteNotifications() }
        #endif
    }
    func registrationFailed(_ error: Error) {
        status = "This iPhone couldn’t register for push notifications (\(error.localizedDescription))."
        needsRetry = true
    }

    // MARK: - iCloud

    /// Serialised: rapid toggling runs one more pass after the current one instead of overlapping.
    private func sync() {
        guard !syncing else { again = true; return }
        syncing = true
        Task {
            repeat { again = false; await reconcile() } while again
            syncing = false
        }
    }

    private func reconcile() async {
        #if PREVIEW
        status = enabled.isEmpty ? Self.offText : "Preview build: notifications aren’t connected to iCloud."
        #else
        let me = rider
        guard supportsBikePush || defaults.bool(forKey: "notify.created") else { return }
        let active: Set<Kind> = supportsBikePush ? enabled : []
        let desired = Dictionary(uniqueKeysWithValues: active.map { (Self.subscriptionID($0, me: me), $0) })
        working = true; defer { working = false }
        if !enabled.isEmpty { status = "Setting up notifications in iCloud…" }
        do {
            guard let container = HouseholdCloud.container else { return }
            switch try await container.accountStatus() {
            case .available: break
            case .noAccount: return failed("Sign in to iCloud in Settings to get notifications from the bike.")
            case .restricted: return failed("iCloud is restricted on this iPhone, so notifications can’t be set up.")
            default: return failed("iCloud isn’t available right now. Notifications will finish setting up later.")
            }
            let database = container.publicCloudDatabase
            let existing = Set(try await database.allSubscriptions().map(\.subscriptionID))
            // Delete first: iCloud rejects a new subscription that duplicates one still present under another ID.
            let stale = existing.filter { Self.managedIDs.contains($0) && desired[$0] == nil }
            if !stale.isEmpty {
                let (_, deleted) = try await database.modifySubscriptions(saving: [], deleting: Array(stale))
                for result in deleted.values {
                    if case .failure(let error) = result, (error as? CKError)?.code != .unknownItem { throw error }
                }
            }
            let missing = desired.filter { !existing.contains($0.key) }.map { Self.subscription($0.value, me: me) }
            if !missing.isEmpty {
                let (saved, _) = try await database.modifySubscriptions(saving: missing, deleting: [])
                for result in saved.values { if case .failure(let error) = result { throw error } }
                defaults.set(true, forKey: "notify.created")
            }
            defaults.set(!desired.isEmpty, forKey: "notify.created")
            needsRetry = false
            guard supportsBikePush else { status = "This server doesn’t publish bike alerts."; return }
            status = enabled.isEmpty ? Self.offText : "On. Alerts arrive shortly after the bike syncs, on this iPhone and your Apple Watch."
        } catch {
            failed(Self.describe(error))
        }
        #endif
    }
    private func failed(_ text: String) {
        status = text; needsRetry = true
    }
    private static func describe(_ error: Error) -> String {
        guard let ck = error as? CKError else { return "Couldn’t set up notifications (\(error.localizedDescription))." }
        switch ck.code {
        case .notAuthenticated:
            return "Sign in to iCloud in Settings to get notifications from the bike."
        case .networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy:
            return "Offline. Notifications will finish setting up when you’re back online."
        case .badContainer, .missingEntitlement, .permissionFailure:
            return "iCloud isn’t set up for this build, so notifications can’t be turned on."
        case .partialFailure:
            if let first = ck.partialErrorsByItemID?.values.first { return describe(first) }
        default: break
        }
        return "Couldn’t set up notifications: \(ck.localizedDescription)"
    }

    /// A local notification, so the rider can check alerts (and the watch mirror) work without riding.
    func sendTest() async {
        let center = UNUserNotificationCenter.current()
        if await center.notificationSettings().authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
        let allowed = await center.notificationSettings().authorizationStatus
        permissionDenied = allowed == .denied
        guard allowed == .authorized || allowed == .provisional || allowed == .ephemeral else {
            testResult = "Allow notifications for Pelotonal in Settings first."; return
        }
        let content = UNMutableNotificationContent()
        content.title = "Pelotonal test"
        content.body = supportsBikePush ? "Ride results, weekly challenges and live class reminders will appear here."
            : "Your Watch’s workout summaries will appear here."
        content.sound = .default
        let request = UNNotificationRequest(identifier: "test-\(UUID().uuidString)", content: content,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3, repeats: false))
        do {
            try await center.add(request)
            testResult = "Sent. It appears in about 3 seconds. Lock your iPhone to see it on your Apple Watch."
        } catch {
            testResult = "Couldn’t send a test (\(error.localizedDescription))."
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// Show banners while the app is open, and refresh the household data the event came from.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        if notification.request.trigger is UNPushNotificationTrigger, !Self.allowPush {
            return completionHandler([])
        }
        // "Apps locked" while Pelotonal is in front says nothing its Screen Time tab doesn't.
        if Self.isLocked(notification) { return completionHandler([]) }
        // "Enter Sam’s Code" while Pelotonal is in front: the code entry itself, not a banner about it.
        if Self.isCodeAsk(notification) {
            completionHandler([])
            Task { @MainActor in EarnedTimeStore.shared.openCodeEntry(from: "the code notification, Pelotonal in front") }
            return
        }
        // "Lift done" / "Ride done" from the watch: a banner like any other, with nothing of the household's to refresh.
        if Self.isFinished(notification) { return completionHandler([.banner, .list, .sound]) }
        // The coach's morning note: a banner, and the star gets its dot (nothing of the household's to refresh).
        if Self.isCoach(notification) {
            completionHandler([.banner, .list, .sound])
            Task { @MainActor in self.coachArrived += 1 }
            return
        }
        let game = Self.isGame(notification)
        let unlock = Self.isUnlock(notification)
        Task { @MainActor in
            // A game alert while the controller is already up says nothing new.
            completionHandler(game && self.controllerOpen ? [] : [.banner, .list, .sound])
            if !game && !unlock { self.refreshRequests += 1 }
        }
    }
    /// Tapping a notification opens the Household tab and refreshes it; a bike-game alert opens the controller.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.notification.request.trigger is UNPushNotificationTrigger, !Self.allowPush {
            return completionHandler()
        }
        let game = Self.isGame(response.notification)
        let dismissed = response.actionIdentifier == UNNotificationDismissActionIdentifier
        if Self.isUnlock(response.notification) {
            // Earned app time's "How long?": a length opens the locked apps (possibly in a background launch, so the
            // system is told we're done only after the lock is down); a tap brings up the picker.
            let action = response.actionIdentifier
            Task { @MainActor in
                if !dismissed { EarnedTimeStore.shared.answerNotice(action) }
                completionHandler()
            }
            return
        }
        if Self.isCodeAsk(response.notification) {
            // The lock screen's "Enter Sam’s Code" (before iOS 26.5, or when the lock screen couldn't open Home
            // Gym): a tap opens the code entry.
            completionHandler()
            Task { @MainActor in if !dismissed { EarnedTimeStore.shared.openCodeEntry(from: "the code notification") } }
            return
        }
        if Self.isFinished(response.notification) {
            // "Lift done" / "Ride done": a tap opens that workout's page (the Tonal's sets or the bike's charts).
            let id = (response.notification.request.content.userInfo[WorkoutSummary.idKey] as? String).flatMap(UUID.init(uuidString:))
            completionHandler()
            Task { @MainActor in if !dismissed, let id { self.openFinished = id } }
            return
        }
        if Self.isCoach(response.notification) {
            // The coach's morning note: a tap opens the coach on today.
            completionHandler()
            Task { @MainActor in if !dismissed { self.openCoach = true } }
            return
        }
        if Self.isLocked(response.notification) {
            // "Apps locked": a tap opens the Screen Time tab, where the bank is.
            completionHandler()
            Task { @MainActor in if !dismissed { await UIApplication.shared.open(AppTime.pageURL) } }
            return
        }
        completionHandler()
        Task { @MainActor in
            if game { if !dismissed { self.openControllerRequests += 1 } } else { self.openHouseholdRequests += 1 }
        }
    }
    /// The watch's "Lift done" / "Ride done" (`WorkoutFinishedNotices`).
    nonisolated private static var allowPush: Bool {
        HouseholdCloud.container != nil && HouseholdDirectory.cached()?.isOwn == true && HouseholdDirectory.savedRider("rider")?.partner.isSeeded == true
    }

    nonisolated static func isFinished(_ notification: UNNotification) -> Bool {
        notification.request.identifier.hasPrefix(WorkoutSummary.notificationPrefix)
    }
    /// Earned app time's "Apps locked" notification (`LockedNotice`), sent when the apps lock again by themselves.
    nonisolated static func isLocked(_ notification: UNNotification) -> Bool {
        notification.request.identifier.hasPrefix(LockedNotice.idPrefix)
    }
    /// Earned app time's "Enter Sam’s Code" notification, sent by the lock screen's button (`PartnerCodeAsk`).
    nonisolated static func isCodeAsk(_ notification: UNNotification) -> Bool {
        notification.request.content.categoryIdentifier == PartnerCodeAsk.category
    }
    /// Earned app time's "How long?" notification, sent by the lock screen's "Use Now".
    nonisolated static func isUnlock(_ notification: UNNotification) -> Bool {
        notification.request.content.categoryIdentifier.hasPrefix(UnlockChoices.categoryPrefix)
    }
    /// The coach's morning note: its category, or its subscription ID.
    nonisolated static func isCoach(_ notification: UNNotification) -> Bool {
        if notification.request.content.categoryIdentifier == coachCategory { return true }
        let id = CKNotification(fromRemoteNotificationDictionary: notification.request.content.userInfo)?.subscriptionID
        return id?.hasPrefix(CoachKeys.subscriptions) == true
    }
    /// A bike-game alert: its category, or (from an older subscription) its subscription ID.
    nonisolated static func isGame(_ notification: UNNotification) -> Bool {
        if notification.request.content.categoryIdentifier == gameCategory { return true }
        let id = CKNotification(fromRemoteNotificationDictionary: notification.request.content.userInfo)?.subscriptionID
        return id?.hasPrefix("game-me-") == true
    }
}

/// The watch's end-of-workout summaries on this iPhone (`WorkoutSummary`). Each one that arrives soon enough after the
/// workout (`noticeDue`) becomes "Lift done · 42:18" / "Ride done · 45:02" with the watch's figures, and a tap opens the
/// workout's page (`FinishedWorkoutSheet`). The watch sends each summary twice (straight away and queued): the first
/// copy counts. The last 20 are kept so a tap on an older notification still finds its summary.
@MainActor
final class WorkoutFinishedNotices {
    static let shared = WorkoutFinishedNotices()
    private static let key = "finished.summaries"
    private let defaults = UserDefaults.standard
    private(set) var recent: [WorkoutSummary]

    private init() {
        recent = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([WorkoutSummary].self, from: $0) } ?? []
    }

    func summary(_ id: UUID) -> WorkoutSummary? { recent.first { $0.id == id } }

    /// From the watch session's delegate (any queue).
    nonisolated static func received(_ data: Data) {
        guard let summary = try? JSONDecoder().decode(WorkoutSummary.self, from: data) else { return }
        Task { @MainActor in await shared.received(summary) }
    }

    func received(_ summary: WorkoutSummary, now: Date = Date()) async {
        guard HouseholdDirectory.cached()?.rider(id: summary.rider.id) != nil, !recent.contains(where: { $0.id == summary.id }) else { return }
        recent.insert(summary, at: 0)
        recent = Array(recent.prefix(20))
        defaults.set(try? JSONEncoder().encode(recent), forKey: Self.key)
        guard summary.noticeDue(now: now) else { return }
        // The app may have been woken just for this message: finish adding the notification before it's suspended.
        let background = UIApplication.shared.beginBackgroundTask(withName: "workout-finished")
        let center = UNUserNotificationCenter.current()
        let allowed = await center.notificationSettings().authorizationStatus
        if allowed == .authorized || allowed == .provisional || allowed == .ephemeral {
            let content = UNMutableNotificationContent()
            content.title = summary.notificationTitle
            content.body = summary.notificationBody
            content.sound = .default
            content.categoryIdentifier = WorkoutSummary.category
            content.threadIdentifier = WorkoutSummary.category
            content.userInfo = [WorkoutSummary.idKey: summary.id.uuidString]
            try? await center.add(UNNotificationRequest(identifier: summary.notificationID, content: content, trigger: nil))
        }
        UIApplication.shared.endBackgroundTask(background)
    }
}
