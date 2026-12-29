import HealthKit
import RideCore
import UIKit
import WatchConnectivity

/// Owns the phone's launch lifecycle, including Core Bluetooth restoration
/// before the first scene appears. The display profile is never an input.
@MainActor
final class WatchWorkoutStarter: ObservableObject {
    static let shared = WatchWorkoutStarter()
    private let health = HKHealthStore()
    private var profile: WatchProfile?
    private var gate: WatchLaunchGate?
    private var bike: WorkoutStateLink?
    private var tonal: TonalEar?
    private var configuration = UUID()
    private var asking = false
    private var lastLaunch: Date?
    private var monitoring = false
    private var scheduledCheck: (date: Date, work: DispatchWorkItem, release: () -> Void)?

    static let listening = "Listening for your workout"
    @Published private(set) var status = "Choose a Watch profile"
    @Published private(set) var bikeStatus = "Off"
    @Published private(set) var tonalStatus = "Off"
    @Published private(set) var needsPermission = false
    @Published var enabled: Bool {
        didSet {
            guard oldValue != enabled else { return }
            UserDefaults.standard.set(enabled, forKey: WatchProfile.autoStartKey)
            PhoneStore.shared.sendConfiguration()
            configure()
            if enabled && needsPermission { Task { await authorize() } }
        }
    }

    private static var mayStartWorkouts: Bool {
        #if PREVIEW || targetEnvironment(simulator)
        return false
        #else
        return true
        #endif
    }

    private init() {
        enabled = UserDefaults.standard.object(forKey: WatchProfile.autoStartKey) as? Bool ?? true
    }

    private var authorized: Bool {
        HKHealthStore.isHealthDataAvailable() && health.authorizationStatus(for: .workoutType()) == .sharingAuthorized
    }

    private var paired: Bool {
        guard WCSession.isSupported() else { return false }
        let session = WCSession.default
        return session.activationState == .activated && session.isPaired && session.isWatchAppInstalled
    }

    /// Also called by WCSession delegates on a background wake. A switch-off,
    /// removal or reassignment invalidates retries and both live subscriptions.
    func configure() {
        let store = PhoneStore.shared
        let next = store.watchProfile
        // Let iOS restore a subscription while WCSession is activating.
        // Tear it down if activation later reports no supported Watch.
        let canMonitor = WCSession.isSupported() &&
            (WCSession.default.activationState != .activated || paired) &&
            enabled && next?.automatic == true && next?.owner != nil
        defer { refreshStatus(); prepareIfNeeded(); considerStart() }
        if let next { TonalPhoneLinkEnd.run(directory: next.directory) }
        guard next != profile || monitoring != canMonitor else { return }
        if let next, let profile, monitoring == canMonitor, next.onlyLooksDiffer(from: profile) {
            self.profile = next
            return
        }
        monitoring = canMonitor
        configuration = UUID()
        scheduleCheck(nil)
        lastLaunch = nil
        bike?.stop()
        bike = nil
        tonal?.stop()
        tonal = nil
        gate = nil
        bikeStatus = "Off"
        tonalStatus = "Off"
        profile = next
        if store.requestedLaunch != nil { store.setLaunch(nil) }
        guard canMonitor, let next, let owner = next.owner else { return }
        let token = configuration
        let roster = EquipmentRoster(next.directory.riders)
        gate = WatchLaunchGate(profile: next)
        if owner.bikeSlot != nil {
            bikeStatus = "Looking for bike"
            bike = WorkoutStateLink(directory: next.directory) { [weak self] text in
                if let self, bikeStatus != text { bikeStatus = text }
            } receive: { [weak self] packet in
                guard let self, configuration == token else { return }
                let state = packet.flatMap { try? BikePackets.rideState($0, roster: roster) }
                gate?.bike(state)
                if let launch = store.requestedLaunch, launch.sport == .cycling,
                   state?.phase != .recording || state?.session != launch.bikeSession || state?.rider != owner {
                    store.setLaunch(nil)
                }
                considerStart()
            }
            bike?.start()
        } else { bikeStatus = "No bike assignment" }

        // The Watch finds the Tonal by itself while Pelotonal is open on it. The phone only hears that it's called, and opens it.
        if let slot = owner.tonalSlot {
            tonalStatus = Self.listening
            tonal = TonalEar(slot: slot, directory: next.directory) { [weak self] text in
                if let self, tonalStatus != text { tonalStatus = text }
            } called: { [weak self] in
                guard let self, configuration == token else { return }
                gate?.called(at: Date())
                considerStart()
            }
            tonal?.start()
        } else { tonalStatus = "From gym while open" }
    }

    /// Companions can report the active lift even if this profile doesn't
    /// have a hardware slot. This fallback runs only in the foreground.
    func monitorServer(_ client: HomeGymClient?, profile expected: WatchProfile?) async {
        guard let expected, expected.automatic, let owner = expected.owner, owner.tonalSlot == nil,
              let client, (try? CompanionAddress(client.baseURL.absoluteString).scope) == expected.directory.scope else { return }
        while !Task.isCancelled && PhoneStore.shared.watchProfile == expected {
            if paired, gate != nil {
                let status = try? await client.status()
                guard !Task.isCancelled, profile == expected else { return }
                let open = status?.lifting(profile: owner.profileKey)
                let text = open == nil ? "No live workout status" : "From gym while open"
                if tonalStatus != text { tonalStatus = text }
                observeLift(open)
            }
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
        }
    }

    func pauseServer() {
        if profile?.owner?.tonalSlot == nil { observeLift(nil) }
    }

    private func observeLift(_ open: Bool?) {
        // Only a workout that ended takes the request back. The watch may still be on its way up when the link goes.
        if open == false, PhoneStore.shared.requestedLaunch?.sport == .strength { PhoneStore.shared.setLaunch(nil) }
        if let until = gate?.tonal(open: open, at: Date()), let wearer = profile?.owner {
            tellWatchEnded(wearer: wearer, openUntil: until)
        }
        considerStart()
    }

    func awake() {
        configure()
        bike?.awake()
    }

    func refreshStatus() {
        let need = enabled && paired && HKHealthStore.isHealthDataAvailable() && !authorized
        if needsPermission != need { needsPermission = need }
        let text: String
        if !enabled { text = "Start workouts manually on your Watch" }
        else if profile?.owner == nil { text = "Choose who wears this Watch" }
        else if !paired { text = "Pair a Watch and install Pelotonal" }
        else if !HKHealthStore.isHealthDataAvailable() { text = "Apple Health isn’t available on this device" }
        else if !authorized { text = "Allow Pelotonal to start workouts in Health" }
        else if let lastLaunch { text = "Last start requested at \(lastLaunch.formatted(date: .omitted, time: .shortened))" }
        else { text = "Ready for \(profile?.owner?.name ?? "your workouts")" }
        if status != text { status = text }
    }

    func authorize() async {
        guard !asking, HKHealthStore.isHealthDataAvailable() else { return }
        asking = true
        defer { asking = false }
        try? await health.requestAuthorization(toShare: [HKObjectType.workoutType()], read: [])
        refreshStatus()
        if authorized { considerStart() }
    }

    /// Request on the foreground phone before the first workout. No permission
    /// prompt from a background launch or from a preview build.
    func prepareIfNeeded() {
        guard Self.mayStartWorkouts else { return }
        guard enabled, profile?.owner != nil, paired, !asking, UIApplication.shared.applicationState == .active,
              HKHealthStore.isHealthDataAvailable(), health.authorizationStatus(for: .workoutType()) == .notDetermined else { return }
        Task { await authorize() }
    }

    /// One cancellable deadline for a pending response, a retry, or a
    /// previous workout finishing on the Watch. An unchanged deadline
    /// never creates a new background task on a bike heartbeat.
    private func scheduleCheck(_ date: Date?) {
        guard date != scheduledCheck?.date else { return }
        scheduledCheck?.work.cancel()
        scheduledCheck?.release()
        scheduledCheck = nil
        guard let date else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, scheduledCheck?.date == date else { return }
            scheduleCheck(nil)
            considerStart()
        }
        scheduledCheck = (date, work, BackgroundWindow.hold())
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, date.timeIntervalSinceNow) + 0.05, execute: work)
    }

    private func considerStart() {
        guard Self.mayStartWorkouts else { return }
        let phone = PhoneStore.shared
        guard gate != nil, paired, authorized, enabled, let profile, profile == phone.watchProfile else {
            scheduleCheck(nil)
            return
        }
        let now = Date()
        let request = gate?.next(at: now, live: phone.live)
        scheduleCheck(gate?.recheckAt)
        guard let request else {
            if let old = phone.requestedLaunch, now.timeIntervalSince(old.issued) >= WatchLaunch.lifetime {
                phone.setLaunch(nil)
            }
            return
        }
        let token = configuration
        phone.setLaunch(request)
        let activity = HKWorkoutConfiguration()
        activity.activityType = request.sport == .cycling ? .cycling : .traditionalStrengthTraining
        activity.locationType = .indoor
        health.startWatchApp(with: activity) { [weak self] started, _ in
            Task { @MainActor in
                guard let self, self.configuration == token, self.gate?.pending?.id == request.id else { return }
                self.scheduleCheck(nil)
                self.gate?.answered(request, started: started)
                if started {
                    self.lastLaunch = Date()
                    self.refreshStatus()
                } else {
                    PhoneStore.shared.setLaunch(nil)
                    self.status = "Watch didn’t answer. You can start manually."
                    self.considerStart()
                }
            }
        }
    }

    private func tellWatchEnded(wearer: Rider, openUntil: Date) {
        guard paired else { return }
        let watch = WCSession.default
        let message: [String: Any] = ["tonalEnded": Date().timeIntervalSince1970,
                                      "tonalOpenUntil": openUntil.timeIntervalSince1970, "rider": wearer.id]
        if watch.isReachable {
            watch.sendMessage(message, replyHandler: nil) { _ in watch.transferUserInfo(message) }
        } else {
            watch.transferUserInfo(message)
        }
    }
}
