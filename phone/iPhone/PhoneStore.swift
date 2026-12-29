import Foundation
import Combine
import Observation
import WatchConnectivity
import WidgetKit
import RideCore

/// Only the live exercise views subscribe to changing sensor readings.
/// Plans, tabs, the household standings and the picker stay out of this path.
@Observable
final class WorkoutMirror {
    private(set) var latest: WatchSnapshot?
    @ObservationIgnored private var expiration: Task<Void, Never>?
    @ObservationIgnored private(set) var lastReceived: WatchSnapshot?

    func current(for member: Rider, at now: Date = Date()) -> WatchSnapshot? {
        guard let latest, latest.rider == member, latest.state == "running" || latest.state == "paused",
              (-2..<5).contains(now.timeIntervalSince(latest.timestamp)) else { return nil }
        return latest
    }

    /// A single expiry task while packets are arriving. Without it, the last
    /// "running" frame could leave a periodic SwiftUI timeline alive all day.
    func receive(_ snapshot: WatchSnapshot) {
        guard (-2..<5).contains(Date().timeIntervalSince(snapshot.timestamp)),
              lastReceived.map({ snapshot.timestamp > $0.timestamp }) ?? true else { return }
        lastReceived = snapshot
        latest = snapshot
        guard expiration == nil else { return }
        expiration = Task { @MainActor [weak self] in
            while let stamp = self?.latest?.timestamp {
                let remaining = stamp.addingTimeInterval(5).timeIntervalSinceNow
                guard remaining > 0 else { break }
                do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            }
            self?.latest = nil
            self?.expiration = nil
        }
    }

    func clear() {
        expiration?.cancel()
        expiration = nil
        lastReceived = nil
        latest = nil
    }
}

final class PhoneStore: NSObject, ObservableObject, WCSessionDelegate {
    private(set) var gymSession: GymSession?
    @Published private(set) var directory: HouseholdDirectory? { didSet { showPeople() } }
    @Published private(set) var rider: Rider = .unassigned { didSet { showPeople() } }
    @Published private(set) var watchOwner: Rider?
    private var watchSelection: WatchProfile.Selection?
    private(set) var requestedLaunch: WatchLaunch?
    /// The made-up gym, to look around in. Nothing of it reaches the Watch, the widgets or Apple Health.
    var isDemo: Bool { directory?.isDemo == true }
    var watchProfile: WatchProfile? {
        guard let directory, !isDemo else { return nil }
        return WatchProfile(directory: directory, selection: watchSelection,
                            automatic: defaults.object(forKey: WatchProfile.autoStartKey) as? Bool ?? true)
    }

    func setLaunch(_ request: WatchLaunch?) {
        requestedLaunch = request
        sendConfiguration()
    }

    /// Everything drawn in somebody's color follows (Person.swift).
    private func showPeople() {
        HomeTime.use(directory?.timeZone)
        People.show(directory, me: rider)
    }

    private func assignmentChanged() {
        requestedLaunch = nil
        saveWatchSelection()
        sendConfiguration()
        Task { @MainActor in WatchWorkoutStarter.shared.configure() }
    }

    var watchRider: Rider { watchOwner ?? .unassigned }
    var members: [Rider] { directory?.riders ?? [] }
    let mirror = WorkoutMirror()
    var live: WatchSnapshot? { mirror.lastReceived }

    /// A Bluetooth or Watch wake can precede the first unlock after a
    /// restart. Retry the exact stored session when its Keychain item is
    /// available again. Never fall back to a different access method.
    @MainActor
    func restoreAfterUnlock() -> GymSession? {
        guard gymSession == nil, let restored = GymSession.restore() else { return nil }
        gymSession = restored
        if let cached = HouseholdDirectory.cached() { install(cached, session: restored) }
        return restored
    }

    /// The server is authoritative. Keep existing assignments by ID only.
    func install(_ next: HouseholdDirectory, session: GymSession) {
        guard next.scope == session.address.scope, next.accessID == session.accessID else { return }
        gymSession = session
        guard directory != next else { return }
        if let directory, next.onlyLooksDiffer(from: directory) { return repaint(next) }
        let previous = directory
        let oldPlanScope = planScope
        let savedID = defaults.string(forKey: "rider")
        let selected = next.rider(id: savedID)
        let previousOwner = defaults.string(forKey: "watch.owner") ??
            (previous == nil && defaults.bool(forKey: "profileChosen") && selected?.isSeeded == true ? savedID : nil)
        let owner = next.rider(id: previousOwner)
        #if PREVIEW
        if Demo.value("demoProfile") != nil || Demo.flag("-demoPicker") {
            directory = next
            rider = .unassigned
            watchOwner = nil
            watchSelection = nil
            mirror.clear()
            return
        }
        #endif
        if previous?.scope == next.scope, previous?.accessID != next.accessID {
            WidgetSnapshot.revoke(next.scope, at: Date())
            defaults.removeObject(forKey: Self.sentWeekKey)
        }
        next.save()
        directory = next
        if oldPlanScope != planScope { loadPlans() }
        if previous?.scope != next.scope || owner != watchOwner {
            mirror.clear()
            defaults.removeObject(forKey: Self.sentWeekKey)
        }
        rider = selected ?? .unassigned
        if selected == nil {
            defaults.removeObject(forKey: "rider")
            defaults.set(false, forKey: "profileChosen")
        }
        if let owner {
            if watchSelection?.resolve(in: next) != owner {
                watchSelection = .init(scope: next.scope, ownerID: owner.id, changed: .distantPast)
            }
            watchOwner = owner
        } else {
            watchSelection = nil
            watchOwner = nil
            defaults.removeObject(forKey: "watch.owner")
        }
        assignmentChanged()
    }

    /// Somebody has a new color or name and nothing else changed: the same people with the same access and machines. Only
    /// what shows them is swapped. Every page stays open, the assignments and the live workout stay as they are.
    private func repaint(_ next: HouseholdDirectory) {
        directory = next
        rider = next.rider(id: rider.id) ?? rider
        watchOwner = watchOwner.flatMap { next.rider(id: $0.id) }
        #if PREVIEW
        // A profile named on the command line is never written down.
        if Demo.value("demoProfile") != nil || Demo.flag("-demoPicker") { return }
        #endif
        next.save()
        sendConfiguration()
        // It opens the Watch only for the profile it knows.
        Task { @MainActor in WatchWorkoutStarter.shared.configure() }
        #if !PREVIEW
        if WidgetSnapshot.restyle(next.riders) {
            WidgetCenter.shared.reloadAllTimelines()
            sendStandings()
        }
        #endif
    }

    /// Invalidate launch requests and replace the paired roster, including
    /// on a later activation. Leave saved workouts and lock pairings alone.
    func disconnect(_ empty: HouseholdDirectory) {
        gymSession = nil
        directory = empty
        rider = .unassigned
        watchSelection = nil
        watchOwner = nil
        mirror.clear()
        defaults.removeObject(forKey: Self.sentWeekKey)
        loadPlans()
        assignmentChanged()
    }

    func select(_ choice: Rider) {
        guard let verified = directory?.rider(id: choice.id) else { return }
        rider = verified
        #if PREVIEW
        if Demo.value("demoProfile") != nil || Demo.flag("-demoPicker") {
            if watchOwner == nil, !isDemo, let directory {
                watchSelection = .init(scope: directory.scope, ownerID: verified.id)
                watchOwner = verified
            }
            return
        }
        #endif
        defaults.set(verified.id, forKey: "rider")
        defaults.set(true, forKey: "profileChosen")
        if isDemo { return }
        if watchOwner == nil { assignWatch(to: verified) }
        #if !PREVIEW
        if WidgetSnapshot.setMe(verified) { WidgetCenter.shared.reloadAllTimelines() }
        #endif
    }

    func assignWatch(to rider: Rider) {
        guard let directory, !isDemo, directory.rider(id: rider.id) != nil else { return }
        adopt(.init(scope: directory.scope, ownerID: rider.id))
    }

    private func adopt(_ selection: WatchProfile.Selection) {
        guard let directory, let owner = selection.resolve(in: directory),
              selection.changed > (watchSelection?.changed ?? .distantPast) else { return }
        watchSelection = selection
        watchOwner = owner
        mirror.clear()
        assignmentChanged()
    }

    private func saveWatchSelection() {
        defaults.set(watchOwner?.id, forKey: "watch.owner")
        defaults.set(watchSelection.flatMap { try? JSONEncoder().encode($0) }, forKey: WatchProfile.selectionKey)
    }

    /// Class imports belong to one gym. Only the original account uses the
    /// old plan keys. Load both values together before sending a new context.
    private var replacingPlans = false
    private var planScope: String {
        guard let directory, !directory.riders.isEmpty else { return ".unconfigured" }
        return directory.riders.contains(where: \.isSeeded) ? "" : "." + directory.scope
    }

    private func loadPlans() {
        replacingPlans = true
        defer { replacingPlans = false }
        plans = defaults.data(forKey: "plans" + planScope).flatMap {
            try? JSONDecoder().decode([RidePlan].self, from: $0)
        } ?? []
        selectedPlanID = defaults.string(forKey: "selectedPlan" + planScope).flatMap(UUID.init(uuidString:))
    }

    @Published var plans: [RidePlan] = [] {
        didSet {
            if !replacingPlans, let data = try? JSONEncoder().encode(plans) { defaults.set(data, forKey: "plans" + planScope) }
        }
    }
    @Published private(set) var records: [RideRecord] {
        didSet {
            if let data = try? JSONEncoder().encode(records) { defaults.set(data, forKey: "rides") }
        }
    }
    @Published var selectedPlanID: UUID? {
        didSet {
            guard !replacingPlans else { return }
            defaults.set(selectedPlanID?.uuidString, forKey: "selectedPlan" + planScope)
            // Editing the selected plan can change its cues without changing the ID.
            sendConfiguration()
        }
    }
    @Published private(set) var scheduleIssue: String?
    @Published var connection = "Checking paired watch"
    @Published var error: String?
    private let defaults = UserDefaults.standard
    private let session = WCSession.default
    var selectedPlan: RidePlan? { plans.first { $0.id == selectedPlanID } }
    /// History may contain transfers for a previously connected gym.
    var allRecords: [RideRecord] {
        let visible = Set(members)
        return records.filter { visible.contains($0.rider) }
    }

    /// One store for the app, made at launch (PhoneAppDelegate) so the watch session is up when iOS wakes Pelotonal in
    /// the background for a watch message: the end of a workout ("Lift done" / "Ride done") arrives that way.
    static let shared = PhoneStore()

    override init() {
        let restored = GymSession.restore()
        gymSession = restored
        let verified = restored == nil ? HouseholdDirectory.disconnected() : HouseholdDirectory.cached()
        #if PREVIEW
        let saved: HouseholdDirectory? = Demo.value("demoProfile") != nil || Demo.flag("-demoPicker") ? nil : verified
        #else
        let saved = verified
        #endif
        directory = saved
        rider = saved?.rider(id: defaults.string(forKey: "rider")) ?? .unassigned
        watchSelection = defaults.data(forKey: WatchProfile.selectionKey).flatMap {
            try? JSONDecoder().decode(WatchProfile.Selection.self, from: $0)
        }
        watchOwner = saved?.rider(id: defaults.string(forKey: "watch.owner"))
        let savedRecords = defaults.data(forKey: "rides").flatMap { try? JSONDecoder().decode([RideRecord].self, from: $0) } ?? []
        records = RideRecord.merging(savedRecords, into: [])
        super.init()
        showPeople()
        loadPlans()
        if let saved, let owner = watchOwner, watchSelection?.resolve(in: saved) != owner {
            watchSelection = .init(scope: saved.scope, ownerID: owner.id, changed: .distantPast)
        }
        #if !PREVIEW
        session.delegate = self
        session.activate()
        #endif
    }

    func savePlan(_ plan: RidePlan) throws {
        let checked = try plan.validated()
        if let index = plans.firstIndex(where: { $0.id == checked.id }) { plans[index] = checked }
        else { plans.append(checked) }
        selectedPlanID = checked.id
    }

    func importPlan(_ url: URL) {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 1_000_000 else { throw PlanError.invalid("Use a schedule file smaller than 1 MB.") }
            try savePlan(JSONDecoder().decode(RidePlan.self, from: Data(contentsOf: url)))
        } catch { self.error = error.localizedDescription }
    }

    func sendConfiguration(force: Bool = false) {
        guard session.activationState == .activated else { return }
        // No paired watch (or no watch app yet) is a normal state, not an error to interrupt with.
        guard session.isPaired, session.isWatchAppInstalled else {
            connection = session.isPaired ? "Install Pelotonal on your watch" : "Pair an Apple Watch to this iPhone"; return
        }
        guard watchProfile != nil else { return }
        var context = makeContext()
        do {
            if force || !(session.applicationContext as NSDictionary).isEqual(to: context) {
                do {
                    try session.updateApplicationContext(context)
                    if scheduleIssue != nil { scheduleIssue = nil }
                } catch let failure as WCError where failure.code == .payloadTooLarge && context["plan"] != nil {
                    // A long imported schedule must never block assignment,
                    // automatic-start settings or a live launch request.
                    context.removeValue(forKey: "plan")
                    try session.updateApplicationContext(context)
                    scheduleIssue = "This schedule is too large for your Watch. Shorten the cue notes and send it again."
                }
            }
            let text = session.isReachable ? "Watch connected" : "Watch paired"
            if connection != text { connection = text }
        } catch { self.error = error.localizedDescription }
    }

    private func makeContext(includePlan: Bool = true) -> [String: Any] {
        guard let profile = watchProfile else { return [:] }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(profile) else { return [:] }
        var context: [String: Any] = [WatchProfile.contextKey: data]
        let cutoff = WidgetSnapshot.revokedBefore(profile.directory.scope)
        if cutoff > .distantPast { context[WidgetSnapshot.revocationKey] = cutoff }
        if let launch = requestedLaunch, launch.matches(profile, sport: launch.sport, at: Date()) {
            context[WatchLaunch.contextKey] = try? encoder.encode(launch)
        }
        if includePlan, profile.owner != nil, let selectedPlan { context["plan"] = try? encoder.encode(selectedPlan) }
        return context
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                 replyHandler: @escaping ([String: Any]) -> Void) {
        guard message[WatchLaunch.queryKey] as? Bool == true else { replyHandler([:]); return }
        DispatchQueue.main.async { replyHandler(self.makeContext(includePlan: false)) }
    }

    /// Complications can show server-fed standings without an account or a
    /// background network client on the Watch. Replace queued older results.
    func sendStandings() {
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              let wearer = watchOwner, var saved = WidgetSnapshot.load(),
              Set(saved.riders.map(\.rider)) == Set(members) else { return }
        saved.me = wearer
        guard let data = try? JSONEncoder().encode(saved) else { return }
        for transfer in session.outstandingUserInfoTransfers where transfer.userInfo[WidgetSnapshot.storageKey] != nil {
            transfer.cancel()
        }
        session.transferUserInfo([WidgetSnapshot.storageKey: data])
    }

    /// HOMEGYM: this week on the Tonal, for the watch's Lift complications. Sent only when it changed, as complication
    /// user info while a Pelotonal complication is on the watch face (that wakes the watch app; about 50 a day), else as
    /// ordinary user info, which arrives the next time the watch app runs. A newer week replaces one still waiting.
    func sendLiftWeek(_ week: LiftWeek) {
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              let data = try? JSONEncoder().encode(week) else { return }
        if let sent = defaults.data(forKey: Self.sentWeekKey).flatMap({ try? JSONDecoder().decode(LiftWeek.self, from: $0) }),
           sent.sameContent(as: week) { return }
        for transfer in session.outstandingUserInfoTransfers where transfer.userInfo["liftWeek"] != nil { transfer.cancel() }
        let info: [String: Any] = ["liftWeek": data]
        if session.isComplicationEnabled, session.remainingComplicationUserInfoTransfers > 0 {
            session.transferCurrentComplicationUserInfo(info)
        } else {
            session.transferUserInfo(info)
        }
        defaults.set(data, forKey: Self.sentWeekKey)
    }
    private static let sentWeekKey = "lift-week-sent"

    /// Lifts the watch may have recorded only in part (`WholeLiftSync`). The latest list replaces one still waiting.
    /// While a Pelotonal complication is on the watch face this wakes the watch app, otherwise it waits for its next run.
    func sendWholeLifts(_ lifts: [WholeLift]) {
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              let data = try? JSONEncoder().encode(lifts) else { return }
        guard sentLifts != lifts || Date().timeIntervalSince(sentLiftsAt) > 600 else { return }
        sentLifts = lifts; sentLiftsAt = Date()
        for transfer in session.outstandingUserInfoTransfers where transfer.userInfo[WholeLift.messageKey] != nil { transfer.cancel() }
        let info: [String: Any] = [WholeLift.messageKey: data]
        if session.isReachable { session.sendMessage(info, replyHandler: nil) }
        if session.isComplicationEnabled, session.remainingComplicationUserInfoTransfers > 0 {
            session.transferCurrentComplicationUserInfo(info)
        } else {
            session.transferUserInfo(info)
        }
    }
    private var sentLifts: [WholeLift] = []
    private var sentLiftsAt = Date.distantPast

    func requestHistory() {
        guard session.isReachable else { connection = "Open Pelotonal on your watch to sync"; return }
        session.sendMessage(["requestHistory": true], replyHandler: { reply in
            guard let data = reply["records"] as? Data,
                  let rides = try? JSONDecoder().decode([RideRecord].self, from: data) else { return }
            DispatchQueue.main.async { self.merge(rides) }
        }, errorHandler: { error in DispatchQueue.main.async { self.error = error.localizedDescription } })
    }

    private func merge(_ rides: [RideRecord]) {
        let updated = RideRecord.merging(rides, into: records)
        if updated != records { records = updated }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async {
            if let error { self.error = error.localizedDescription }
            self.connection = session.isPaired ? "Paired watch available" : "Pair an Apple Watch to this iPhone"
            self.session(session, didReceiveApplicationContext: session.receivedApplicationContext)
            self.sendConfiguration()
            self.sendStandings()
            WatchWorkoutStarter.shared.configure()
        }
    }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionWatchStateDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.sendConfiguration(); WatchWorkoutStarter.shared.configure() }
    }
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.connection = session.isReachable ? "Watch connected" : "Watch out of reach"
            if !session.isReachable { self.mirror.clear() }
        }
    }
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        // A workout just ended on the watch: "Lift done" / "Ride done" (a queued copy follows; the first one counts).
        if let summary = message[WorkoutSummary.messageKey] as? Data { WorkoutFinishedNotices.received(summary); return }
        #if DEBUG
        if let diagnostics = message["watchDiagnostics"] as? [String: Any],
           JSONSerialization.isValidJSONObject(diagnostics),
           let data = try? JSONSerialization.data(withJSONObject: diagnostics, options: [.sortedKeys]),
           let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            try? data.write(to: folder.appendingPathComponent("watch-link-diagnostics.json"), options: .atomic)
        }
        #endif
        if let data = message[WatchProfile.selectionKey] as? Data,
           let choice = try? JSONDecoder().decode(WatchProfile.Selection.self, from: data) {
            DispatchQueue.main.async { self.adopt(choice) }
        }
        guard let data = message["snapshot"] as? Data,
              let snapshot = try? JSONDecoder().decode(WatchSnapshot.self, from: data) else { return }
        DispatchQueue.main.async {
            guard self.watchOwner == snapshot.rider else { return }
            self.mirror.receive(snapshot)
            if self.connection != "Watch connected" { self.connection = "Watch connected" }
        }
    }
    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        guard let data = context[WatchProfile.selectionKey] as? Data,
              let choice = try? JSONDecoder().decode(WatchProfile.Selection.self, from: data) else { return }
        DispatchQueue.main.async { self.adopt(choice) }
    }
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        DispatchQueue.main.async { WatchWorkoutStarter.shared.awake() }   // the app is awake: look for the bike too
        if let summary = userInfo[WorkoutSummary.messageKey] as? Data { WorkoutFinishedNotices.received(summary); return }
        if let whole = userInfo[WholeLift.doneKey] as? Data { Task { @MainActor in WholeLiftSync.shared.received(whole) }; return }
        // The watch's diary of its Bluetooth link to the Tonal (LinkJournal): the latest copy, for reading off the phone.
        if let journal = userInfo["tonalLinkJournal"] as? Data {
            if let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                try? journal.write(to: folder.appendingPathComponent("tonal-link-journal.txt"), options: .atomic)
            }
            return
        }
        guard let data = userInfo["record"] as? Data,
              let record = try? JSONDecoder().decode(RideRecord.self, from: data) else { return }
        DispatchQueue.main.async { self.merge([record]) }
    }
}
