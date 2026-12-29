import Foundation
import Combine
import HealthKit
import WatchConnectivity
import WatchKit
import WidgetKit
import RideCore

private struct ActiveRideState: Codable {
    var id: UUID
    var rider: Rider
    var started: Date
    var plan: RidePlan?
    var classTime: Double
    var checkpoint: Date
    var running: Bool
    /// The bike ride this workout follows (v2 link); nil for one started by hand or from the iPhone.
    var bikeSession: UInt32?
    /// A lift during which the Tonal had the wearer's workout open (it ends with that workout, TonalLiftEnd); nil for
    /// a ride, and from the oldest builds. Older builds meant that the Tonal started the lift, which implies the same.
    var tonalStarted: Bool?
    /// Since when the Tonal had the lift open, when that was well before the watch came in (`WholeLift`).
    var wholeStart: Date?
}

/// "Ride started on the bike": the moment the watch shows when a workout starts by itself.
struct StartMoment: Equatable, Identifiable {
    enum Source: Equatable { case bike, phone }
    let id = UUID()
    var rider: Rider
    var source: Source
}

/// The watch's indoor-cycling workout: HealthKit session and builder, bike samples, heart rate to the bike, the class
/// timer, the Ride complication, and the live mirror on the iPhone.
///
/// On a v2 bike (docs/WATCH-LINK.md) the workout follows the bike's ride by itself: recording starts it, paused pauses it,
/// recording again resumes it, saved ends and saves it, discarded throws it away. The rules are `BikeWorkoutRules`; the
/// bike's session id ties one workout to one ride, so a reconnect never starts a second workout. The controls then
/// ask the bike (pause, resume, end and save) and follow what it confirms. Without a v2 bike, everything is manual.
final class WorkoutManager: NSObject, ObservableObject, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    static let shared = WorkoutManager()
    @Published private(set) var rider: Rider = .unassigned
    @Published private(set) var watchProfile: WatchProfile?
    var members: [Rider] { watchProfile?.directory.riders ?? [] }
    var automatic: Bool { watchProfile?.automatic == true && watchProfile?.owner == rider }
    private lazy var phone = WatchConnection(workout: self)
    var isDemo: Bool {
        #if DEBUG
        return demo != nil
        #else
        return false
        #endif
    }
    @Published var plan: RidePlan?
    @Published var phase = "idle" {
        didSet {
            if Self.livePhase(phase) != Self.livePhase(oldValue) { updateComplication(reload: true) }
            if phase != oldValue {
                sensor.setLifting(isTonal && active)
                tonal.setRiding(!isTonal && active)
                // Back from a ride with the app still open: the home page may look for the Tonal again.
                if !active, !isTonal, WatchOwner.activePhases.contains(oldValue),
                   WKApplication.shared().applicationState == .active { resumeEquipment() }
                settle()
            }
            // The last workout's summary goes once the next one gets going.
            if summary != nil, ["recovering", "starting", "running"].contains(phase) { summary = nil }
        }
    }
    @Published var elapsed = 0.0
    @Published var scheduleElapsed = 0.0
    @Published var heartRate: Double?
    @Published var activeCalories: Double?
    @Published var message = "Start at the same moment as your class video"
    /// The workout that just ended and saved (a lift or a ride), shown over the home until Done or
    /// `WorkoutSummary.watchShowsFor`; the iPhone gets a copy for its "Lift done" / "Ride done" notification.
    @Published private(set) var summary: WorkoutSummary?
    /// Shown briefly when a workout starts by itself (the bike started recording, or the iPhone launched it).
    @Published private(set) var startMoment: StartMoment?
    /// A ride command sent to the bike that it hasn't confirmed yet.
    @Published private(set) var pending: BikeCommand?
    /// For heart-rate zones: 220 minus age, from Health; nil when Health doesn't say.
    @Published private(set) var maxHeart: Int?
    let sensor = BikeSensor()
    /// The Tonal, straight over Bluetooth (HOMEGYM): heart rate in, and its workout state out when it publishes one.
    let tonal = TonalLink()
    /// The original Tonal watch's controls on the gym's Tonal: weight, workout, music.
    lazy var controls = TonalControls(link: tonal, wearer: { [weak self] in self?.liftWearer ?? .unassigned })
    /// Pin the wearer before waiting for Health permission or recovery.
    var liftWearer: Rider { active ? workoutRider : rider }
    /// A deliberate local correction can transfer a lift, but never a ride.
    var ownerChangeable: Bool { WatchOwner.changeable(phase: phase, lift: isTonal) }
    /// A tap on each of the set's last 3 reps or seconds, when the Tonal beeps (Settings: on by default).
    var countdownTaps: Bool {
        get { UserDefaults.standard.object(forKey: "tonal.countdownTaps") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "tonal.countdownTaps"); objectWillChange.send() }
    }
    private var tonalPaused = false
    /// When the active calories last went to the Tonal (every 10 s while lifting).
    private var lastEnergySent = Date.distantPast
    private let health = HKHealthStore()
    private var requestingHealth = false
    private struct PendingStart {
        var launch: WatchLaunch?
        var cancelled = false
    }
    private var waitingForHealth: PendingStart?
    private let connectivity = WCSession.default
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var timer: Timer?
    private var lastDiagnostics = Date.distantPast
    private var clock = RideClock()
    private var collecting = false
    private var finishing = false
    private var started: Date?
    private var workoutID = UUID()
    private var workoutRider: Rider = .unassigned {
        didSet { if workoutRider != oldValue { tonal.sayHello() } }   // the Tonal's panel names whose watch it is
    }
    private var workoutPlan: RidePlan?
    private var pendingContext: [String: Any]?
    private var lastPowerDate: Date?
    private var lastCadenceDate: Date?
    private var sampleFloor = Date.distantPast
    private var powerSampleTotal = 0.0
    private var powerSampleCount = 0
    /// HOMEGYM earned time: this ride was tied to the bike at some point (the bike's ride, started from the iPhone for
    /// one, or the bike's power or cadence reached the watch). See `machineTag`.
    private var rodeBike = false
    private var lastCheckpoint = Date.distantPast
    private var recoveryRequested = false
    private var heartDate: Date?
    private var lastHeartSent = Date.distantPast
    private var lastTonalHeart = Date.distantPast
    /// Whether the Tonal has had the wearer's workout open during this lift, so the Tonal being done with it ends the
    /// lift, however it started.
    private var tonalEnd = TonalLiftEnd()
    /// How this lift started, for the link's diary: "with the Tonal", "from the iPhone" or "by hand".
    private var liftSource = "by hand"
    /// The Tonal itself said during this lift that the wearer's workout is open, not only the iPhone.
    private var heardOpen = false
    /// Spots a workout that says it's running while Health's clock for it stands still (SessionWatch).
    private var sessionWatch = SessionWatch()
    /// Spots a workout nobody is doing any more (RideIdle); nil until one runs.
    private var idle: RideIdle?
    /// When a workout that was left behind really ended, earlier than the moment the watch noticed.
    private var endedAt: Date?
    /// The rider ended this lift on the watch while the Tonal still has it open: that Tonal workout doesn't start another
    /// (for an hour at most, in case the watch never hears the Tonal close it).
    private var liftDismissed: Date?
    private var liftDismissedLately: Bool { liftDismissed.map { Date().timeIntervalSince($0) <= 3600 } ?? false }
    /// The Tonal was asked to end this lift, and whether the watch then saves its own workout; nil: it wasn't asked.
    private var endingOnTonal: Bool?
    /// Workouts let go as dead since the app launched, and why the last one (for the diagnostics the iPhone keeps).
    private var deadSessions = 0
    private var lastDead = ""
    /// The iPhone asked for a workout while an earlier one was still being recovered: start it if that one turns out dead.
    private var phoneStartWaiting: (HKWorkoutConfiguration, WatchLaunch)?
    /// When the Tonal link's diary last went to the iPhone (every 5 minutes of a lift, and when one ends).
    private var lastJournalSent = Date.distantPast
    private let powerType = HKQuantityType(.cyclingPower)
    private let cadenceType = HKQuantityType(.cyclingCadence)
    private let heartType = HKQuantityType(.heartRate)
    private let energyType = HKQuantityType(.activeEnergyBurned)
    /// The bike ride this workout follows; nil for one started by hand or from the iPhone (until the bike records).
    private(set) var bikeSession: UInt32?
    /// Bike rides the watch already ended a workout for, newest last (kept across launches).
    private var finishedSessions: [UInt32] = []
    /// Bike rides the watch already tried to start a workout for this launch (a refused Health prompt isn't repeated).
    private var attemptedSessions: Set<UInt32> = []
    private var trigger: StartTrigger = .manual
    private var pendingTimeout: DispatchWorkItem?
    private var momentDismissal: DispatchWorkItem?
    /// Added to the save message: something the rider still needs to do.
    private var afterSave: String?
    private var subscriptions: Set<AnyCancellable> = []
    /// HOMEGYM: when the lift really began, if the watch came in well after that (`WholeLift`). Its time and calories count
    /// from there: on the watch, on the Tonal and in Health.
    private var wholeStart: Date?
    /// What the watch itself measured (activeCalories has the minutes it missed in it).
    private var measuredCalories: Double?
    /// The minutes of the lift before the watch came in, seconds.
    private var missed: TimeInterval { wholeStart.flatMap { began in started.map { max(0, $0.timeIntervalSince(began)) } } ?? 0 }
    private var usualRateKey: String { "lift-kcal-per-minute-" + workoutRider.rawValue }
    private var usualRate: Double? { UserDefaults.standard.object(forKey: usualRateKey) as? Double }
    private var finishedKey: String {
        rider.isSeeded ? "bike.finishedSessions" : "bike.finishedSessions." + rider.id
    }
    #if DEBUG
    private var demo: BikeDemo?
    /// The demo workout's own clock, standing in for HealthKit's elapsed time.
    private var demoClock = RideClock()
    #endif

    private enum StartTrigger {
        case manual
        case bike(BikeRideState)
        case phone(HKWorkoutConfiguration, session: UInt32)
        /// Strength on the Tonal (HOMEGYM): a traditional strength workout whose heart rate goes straight to the Tonal
        /// over Bluetooth (TonalLink). No bike, no ride record.
        case tonal
    }
    /// The workout is strength on the Tonal, not a ride.
    var isTonal: Bool { if case .tonal = trigger { return true } else { return false } }

    var active: Bool { WatchOwner.activePhases.contains(phase) }
    var cue: RideCue? { workoutPlan?.cue(at: scheduleElapsed) }
    var effectivePlan: RidePlan? { active ? workoutPlan : plan }
    /// The bike's current rider, while connected to a v2 bike that has said who's riding.
    var bikeRider: Rider? { sensor.followsBike ? sensor.rideState?.rider : nil }
    /// The bike is set to another rider than this watch's wearer: separate profiles, so the watch stays out of that ride
    /// (no heart rate, no workout following it, no Pause/End, no bike music). Nil when it's the wearer's, or unknown.
    var otherRider: Rider? { bikeRider.flatMap { $0 == rider ? nil : $0 } }
    /// Whose ride the watch shows: the workout's, otherwise the wearer's.
    var shownRider: Rider { active ? workoutRider : rider }
    /// The workout follows the wearer's ride on a bike that takes commands: Pause, Resume and End ask the bike.
    var controlsBike: Bool {
        guard sensor.connected, sensor.takesCommands, let state = sensor.rideState, let bikeSession else { return false }
        return state.session == bikeSession && state.inProgress && state.rider == rider
    }
    /// The music page drives the bike's player: only for the wearer's own ride (otherwise the iPhone's audio).
    var playsBikeMusic: Bool { sensor.connected && sensor.takesCommands && otherRider == nil }

    override init() {
        super.init()
        tonal.wearer = { [weak self] in self?.liftWearer ?? .unassigned }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        // The bike's ride state drives the workout (after the change lands, so the sensor reads the new value).
        sensor.$rideState.receive(on: DispatchQueue.main).sink { [weak self] state in self?.follow(state) }.store(in: &subscriptions)
        tonal.$state.receive(on: DispatchQueue.main).sink { [weak self] state in self?.followTonal(state) }.store(in: &subscriptions)
        tonal.$live.receive(on: DispatchQueue.main).sink { [weak self] live in self?.followTonalPause(live) }.store(in: &subscriptions)
        tonal.cues.receive(on: DispatchQueue.main).sink { [weak self] cue in self?.countdown(cue) }.store(in: &subscriptions)
        #if DEBUG
        if let scene = BikeDemo.scene {
            let demo = BikeDemo(scene: scene, sensor: sensor)
            self.demo = demo
            sensor.demo = demo
            maxHeart = BikeDemo.maxHeart
            if scene != .unassigned { configure(BikeDemo.profile) }
            demo.start()
            if scene == .lift, let slot = BikeDemo.cyclist.tonalSlot {
                tonal.simulateLift(slot: slot, moment: BikeDemo.moment)
                if BikeDemo.moment == "note" { controls.show(note: TonalRefusal.notNow.message) }
            }
            if let act = BikeDemo.act {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                    switch act {
                    case "save" where scene == .lift:
                        if let slot = BikeDemo.cyclist.tonalSlot { self?.tonal.simulateLift(slot: slot, open: false) }
                    case "pause": self?.requestPauseOrResume()
                    case "end": self?.requestEnd()
                    case "endDiscard": self?.requestDiscard()
                    default: demo.bikeAct(act)
                    }
                }
            }
            return
        }
        #endif
        if let data = UserDefaults.standard.data(forKey: WatchProfile.contextKey),
           let cached = try? JSONDecoder().decode(WatchProfile.self, from: data) {
            configure(cached)
        }
        plan = UserDefaults.standard.data(forKey: "plan").flatMap { try? JSONDecoder().decode(RidePlan.self, from: $0) }
        _ = phone
        if rider.isAssigned { loadMaxHeart() }
        if UserDefaults.standard.data(forKey: "activeRide") != nil { recover() }
        else if LiveRide.save(nil) {
            // Nothing to recover, so a workout the complications still show (the app stopped mid-workout) is over.
            Self.reloadComplications()
        }
    }
    func recover() {
        guard session == nil, !recoveryRequested,
              let data = UserDefaults.standard.data(forKey: "activeRide"),
              let saved = try? JSONDecoder().decode(ActiveRideState.self, from: data) else { return }
        workoutRider = saved.rider   // whose it is while Health looks for it
        recoveryRequested = true; phase = "recovering"; message = "Recovering your workout…"
        health.recoverActiveWorkoutSession { recovered, error in
            DispatchQueue.main.async {
                self.recoveryRequested = false
                guard let recovered else {
                    if !self.isDemo { UserDefaults.standard.removeObject(forKey: "activeRide") }
                    self.phase = "idle"
                    self.message = error?.localizedDescription ?? "No active workout was recovered. Check Health for the earlier ride."
                    self.applyPendingContext()
                    self.startWaitingPhoneWorkout()
                    return
                }
                // Only a session that's still going is taken back. One that ended while the app was away is finished
                // off instead, and the Tonal or the bike starts a fresh one: shown as running, no time would pass and
                // no heart rate arrive (SessionWatch catches one that only looks alive).
                guard recovered.state == .running || recovered.state == .paused else {
                    self.session = recovered; self.builder = recovered.associatedWorkoutBuilder()
                    self.trigger = recovered.workoutConfiguration.activityType == .traditionalStrengthTraining ? .tonal : .manual
                    self.started = saved.started; self.bikeSession = saved.bikeSession; self.rodeBike = saved.bikeSession != nil
                    self.abandon("recovered in state \(recovered.state.rawValue)",
                                 message: "Your earlier workout had ended. Check Health for it.")
                    return
                }
                let builder = recovered.associatedWorkoutBuilder()
                let source = HKLiveWorkoutDataSource(healthStore: self.health, workoutConfiguration: recovered.workoutConfiguration)
                source.disableCollection(for: self.powerType); source.disableCollection(for: self.cadenceType)
                builder.dataSource = source; builder.delegate = self; recovered.delegate = self
                self.session = recovered; self.builder = builder; self.collecting = true; self.finishing = false
                self.phoneStartWaiting = nil; self.sessionWatch = SessionWatch()
                // A recovered strength workout is still the lift it was (Health keeps the activity): the Tonal's pages,
                // heart rate to the Tonal, ending with the Tonal.
                let lift = recovered.workoutConfiguration.activityType == .traditionalStrengthTraining
                self.trigger = lift ? .tonal : .manual
                self.tonalEnd = TonalLiftEnd(sawOpen: lift && saved.tonalStarted == true)
                self.wholeStart = lift ? saved.wholeStart : nil
                self.workoutID = saved.id; self.workoutRider = saved.rider; self.workoutPlan = saved.plan; self.started = saved.started
                self.bikeSession = saved.bikeSession; self.rodeBike = saved.bikeSession != nil
                self.clock = RideClock()
                let extra = saved.running ? max(0, Date().timeIntervalSince(saved.checkpoint)) : 0
                self.clock.seek(to: saved.classTime + extra, at: .now)
                self.phase = recovered.state == .paused ? "paused" : "running"
                if self.phase == "running" { self.clock.resume(at: .now) }
                self.sampleFloor = .now
                self.message = lift ? self.tonalMessage : "Workout recovered. Reconnect the bike if needed and check the class timer."
                if lift {
                    self.tonal.note(.lift, "recovered")
                    self.tonal.resume()
                } else {
                    self.sensor.resume()
                }
            }
        }
    }
    /// Only a deliberate change on this Watch can move a live lift to a
    /// different wearer. Phone changes wait until the current workout ends.
    func chooseRider(_ next: Rider) {
        guard ownerChangeable, var profile = watchProfile,
              let member = profile.directory.rider(id: next.id), member != rider else { return }
        let selection = WatchProfile.Selection(scope: profile.directory.scope, ownerID: member.id)
        guard profile.accept(selection) else { return }
        configure(profile)
        if active, isTonal, workoutRider != member {
            // An explicit correction on this Watch now owns the request.
            waitingForHealth?.launch = nil
            tonalEnd = TonalLiftEnd(sawOpen: tonal.state?.lifting(for: member) == true)
            workoutRider = member
            if phase == "running" || phase == "paused" { checkpoint() }
        }
        if !isDemo { phone.report(selection) }
    }

    /// For a Watch whose iPhone has no gym: its wearer takes the first or the second place on the machines. The people of a
    /// gym replace the two as soon as the iPhone sends some.
    func take(place: Rider) {
        guard !active, watchProfile?.directory.riders.isEmpty != false else { return }
        let places = HouseholdDirectory.places
        configure(WatchProfile(directory: places, selection: .init(scope: places.scope, ownerID: place.id), automatic: true))
    }

    func resumeEquipment() {
        guard rider.isAssigned, !isDemo else { return }
        // One machine at a time: the bike during a ride, the Tonal during a lift.
        if rider.bikeSlot != nil && (!active || !isTonal) { sensor.resume() }
        if rider.tonalSlot != nil && (!active || isTonal) { tonal.resume() }
    }

    private func configure(_ profile: WatchProfile) {
        guard watchProfile != profile else { return }
        let changedRoster = watchProfile?.directory != profile.directory
        let owner = profile.owner ?? .unassigned
        let reassigned = owner != rider
        let justLooks = !reassigned && watchProfile.map { profile.onlyLooksDiffer(from: $0) } == true
        watchProfile = profile
        HomeTime.use(profile.directory.timeZone)
        rider = owner
        if let summary, profile.directory.rider(id: summary.rider.id) == nil { self.summary = nil }
        if justLooks {
            // A pending name or color change can arrive just after a lift is dismissed.
            // Keep the links and the decisions about this session, including a declined ride.
            let roster = EquipmentRoster(profile.directory.riders)
            sensor.restyle(roster)
            tonal.restyle(roster)
        } else if changedRoster || reassigned {
            if !active {
                sensor.configure(profile: profile)
                tonal.configure(profile: profile)
                attemptedSessions.removeAll()
                liftDismissed = nil
            }
            if !isDemo {
                finishedSessions = (UserDefaults.standard.array(forKey: finishedKey) as? [NSNumber])?.map(\.uint32Value) ?? []
            }
        }
        guard !isDemo else { return }
        let defaults = UserDefaults.standard
        defaults.set(try? JSONEncoder().encode(profile), forKey: WatchProfile.contextKey)
        profile.directory.save()
        defaults.set(owner.isAssigned ? owner.id : nil, forKey: "rider")
        let group = UserDefaults(suiteName: WidgetSnapshot.appGroup)
        if LiftWeek.load(from: group)?.rider != owner { group?.removeObject(forKey: LiftWeek.storageKey) }
        if WeekTotals.load(from: group)?.rider != owner { group?.removeObject(forKey: WeekTotals.storageKey) }
        if let saved = WidgetSnapshot.load(), !owner.isAssigned || Set(saved.riders.map(\.rider)) != Set(members) {
            WidgetSnapshot.clear()
        } else if WidgetSnapshot.setMe(owner) { WidgetCenter.shared.reloadAllTimelines() }
        if reassigned && owner.isAssigned { WeekReader.refresh(rider: owner) }
        if owner.isAssigned && !justLooks { resumeEquipment(); tonal.sayHello() }
    }

    // MARK: Health permission

    private var shareTypes: Set<HKSampleType> { [HKObjectType.workoutType(), powerType, cadenceType, heartType, energyType] }
    /// Workout data, plus date of birth for heart-rate zones.
    private var readTypes: Set<HKObjectType> {
        var types: Set<HKObjectType> = shareTypes
        if let birth = HKObjectType.characteristicType(forIdentifier: .dateOfBirth) { types.insert(birth) }
        return types
    }

    /// Ask at setup so the first workout can begin without a permission sheet.
    func prepareHealth() {
        guard !isDemo, !requestingHealth, !active, rider.isAssigned, HKHealthStore.isHealthDataAvailable() else { return }
        health.getRequestStatusForAuthorization(toShare: shareTypes, read: readTypes) { status, _ in
            DispatchQueue.main.async {
                guard self.rider.isAssigned, !self.active else { return }
                if status == .shouldRequest { self.requestHealth() }
                else { self.loadMaxHeart() }
            }
        }
    }

    /// A session can arrive during the initial permission prompt. Share
    /// that prompt, then check the latest machine state before recording.
    private func requestHealth() {
        guard !requestingHealth else { return }
        requestingHealth = true
        health.requestAuthorization(toShare: shareTypes, read: readTypes) { success, error in
            DispatchQueue.main.async {
                self.requestingHealth = false
                if success { self.loadMaxHeart() }
                guard let pending = self.waitingForHealth, self.phase == "starting" else { return }
                self.waitingForHealth = nil
                let authorized = self.health.authorizationStatus(for: .workoutType()) == .sharingAuthorized
                self.completeStart(pending, authorized: success && authorized, error: error)
            }
        }
    }

    private func completeStart(_ pending: PendingStart, authorized: Bool, error: Error?) {
        let valid = pending.launch.map(canBegin) ?? true
        if !authorized {
            message = error?.localizedDescription ?? "Allow workout saving in Health permissions, then try again."
        } else if pending.cancelled || !valid {
            // If a ride was paused during the prompt, a later recording
            // packet for the same session can start it on resume.
            if let id = pending.launch?.bikeSession { attemptedSessions.remove(id) }
            message = "Workout or Watch profile changed before recording began."
        } else {
            beginWorkout()
            return
        }
        phase = "idle"
        applyPendingContext()
    }

    private func canBegin(_ launch: WatchLaunch) -> Bool {
        guard let watchProfile else { return false }
        return launch.canBegin(for: watchProfile, bike: sensor.rideState, tonal: tonal.state, at: Date())
    }

    private func loadMaxHeart() {
        guard let birth = try? health.dateOfBirthComponents(), let date = Calendar.current.date(from: birth),
              let age = Calendar.current.dateComponents([.year], from: date, to: Date()).year else { return }
        maxHeart = Effort.maxHeart(age: age)
    }

    // MARK: Starting

    /// Start ride: by hand, from the home screen.
    func start() { start(.manual) }

    func startFromPhone(_ configuration: HKWorkoutConfiguration) {
        guard !isDemo else { return }
        phone.opened(configuration)
    }

    func acceptPhoneStart(_ configuration: HKWorkoutConfiguration, request: WatchLaunch) {
        let sport: WatchLaunch.Sport = configuration.activityType == .cycling ? .cycling : .strength
        guard let profile = watchProfile, request.matches(profile, sport: sport, at: Date()) else { return }
        if phase == "recovering" { phoneStartWaiting = (configuration, request); return }
        guard !active, canBegin(request) else { return }
        switch sport {
        case .strength:
            guard !liftDismissedLately else { return }
            tonal.resume()
            tonalEnd = TonalLiftEnd(sawOpen: true)
            liftSource = "from the iPhone"; heardOpen = false
            start(.tonal, launch: request)
        case .cycling:
            guard let id = request.bikeSession, !finishedSessions.contains(id), !attemptedSessions.contains(id) else { return }
            attemptedSessions.insert(id)
            sensor.resume()
            start(.phone(configuration, session: id), launch: request)
        }
    }

    private func startWaitingPhoneWorkout() {
        guard let waiting = phoneStartWaiting else { return }
        phoneStartWaiting = nil
        if !active { acceptPhoneStart(waiting.0, request: waiting.1) }
    }

    /// Lift on the Tonal, by hand: records strength in Health and sends heart rate straight to the Tonal. It still ends
    /// with the Tonal once the Tonal has had the wearer's workout open during it (TonalLiftEnd); a lift off the Tonal
    /// is ended by hand.
    func startTonal() {
        guard !active else { return }
        tonalEnd = TonalLiftEnd(sawOpen: tonal.state?.lifting(for: rider) == true); liftSource = "by hand"
        start(.tonal)
    }

    /// A Tonal that publishes its workout state runs the strength workout: a workout opening for this watch's wearer
    /// starts it (a partner workout counts for both). Once the Tonal has had the wearer's workout open during a lift,
    /// the Tonal closing or saving it, or moving on to someone else's, ends and saves the lift, however it started;
    /// the first state after a reconnect counts too (TonalLiftEnd). Someone else's workout alone changes nothing.
    private func followTonal(_ state: TonalLinkState?) {
        guard let state else { return }
        if !state.lifting(for: rider) { liftDismissed = nil }
        guard active else {
            guard !liftDismissedLately, state.lifting(for: rider), let watchProfile,
                  let request = WatchLaunch(profile: watchProfile, sport: .strength, at: Date()) else { return }
            tonalEnd = TonalLiftEnd(sawOpen: true)
            liftSource = "with the Tonal"
            start(.tonal, launch: request)
            return
        }
        guard isTonal, phase != "saving" else { return }
        countFromTheStart(state)
        if state.lifting(for: workoutRider) { heardOpen = true }
        let step = tonalEnd.follow(state, wearer: workoutRider)
        if step.opened {
            tonal.note(.lift, "Tonal workout open for \(workoutRider.rawValue)")
            if phase == "running" || phase == "paused" { checkpoint() }   // a relaunch keeps it (beginWorkout saves it otherwise)
        }
        if step.over { endWithTonal("the Tonal closed it") }
    }

    /// The Tonal says since when the wearer's workout is open: a watch that came in later counts from there as well.
    private func countFromTheStart(_ state: TonalLinkState?) {
        guard wholeStart == nil, let started, let state, state.lifting(for: workoutRider),
              let began = WholeLift.missedStart(began: state.began[workoutRider], now: started) else { return }
        wholeStart = began
        activeCalories = wholeCalories
        tonal.note(.lift, "counts from the start, \(Int(missed / 60)) min before the watch came in")
    }
    /// The watch's calories, with those of the minutes it missed at the same rate.
    private var wholeCalories: Double? {
        guard isTonal, missed > 0 else { return measuredCalories }
        return WholeLift.kcal(measured: measuredCalories, over: builder?.elapsedTime ?? 0, missed: missed, usual: usualRate)
    }

    /// Lifts as the home server has them, from the iPhone: Health gets all of one the watch recorded only in part.
    /// Not during a workout, that may be the very lift; the iPhone asks again.
    func completeLifts(_ data: Data) {
        guard !active, !isDemo, let lifts = try? JSONDecoder().decode([WholeLift].self, from: data) else { return }
        let mine = lifts.filter { $0.rider == rider }, usual = UserDefaults.standard.object(forKey: "lift-kcal-per-minute-" + rider.rawValue) as? Double
        guard !mine.isEmpty else { return }
        Task { @MainActor in
            var done: [WholeLift.Done] = []
            for lift in mine {
                switch try? await LiftHealth.shared.complete(lift, usual: usual) {
                case .whole: done.append(.init(id: lift.id, kcal: nil))
                case .replaced(let kcal):
                    tonal.note(.lift, "in Health from the start now, \(Int(lift.end.timeIntervalSince(lift.start) / 60)) min")
                    done.append(.init(id: lift.id, kcal: kcal ?? 0))
                case .some(.none), nil: continue                 // nothing here yet, or Health is locked: asked again
                }
            }
            if !done.isEmpty, connectivity.activationState == .activated, let answer = try? JSONEncoder().encode(done) {
                connectivity.transferUserInfo([WholeLift.doneKey: answer])
            }
        }
    }

    /// The Tonal is done with this lift's workout: end and save the lift (a lift still starting is checked again once
    /// it runs, `settle`).
    private func endWithTonal(_ why: String) {
        guard isTonal, phase == "running" || phase == "paused" else { return }
        let discarding = endingOnTonal == false
        endingOnTonal = nil
        if discarding { discardHere(); return }        // the wearer asked for that a moment ago
        if TonalLiftEnd.neverHappened(fromPhone: liftSource == "from the iPhone", heardOpen: heardOpen, lasted: started.map { Date().timeIntervalSince($0) } ?? 0) {
            discard(note: "The Tonal’s workout was already over. Nothing was saved."); return
        }
        tonal.note(.lift, "end: \(why)")
        end(note: "The Tonal finished. Saving…")
    }

    /// The Tonal paused or resumed this wearer's workout (from its screen or this watch): the watch workout follows,
    /// so its time and calories match the Tonal's.
    private func followTonalPause(_ live: TonalLive?) {
        guard let live, live.lifting(for: workoutRider), isTonal else { tonalPaused = false; return }
        defer { tonalPaused = live.paused }
        guard live.paused != tonalPaused else { return }
        if live.paused, phase == "running" { sessionPause() } else if !live.paused, phase == "paused" { sessionResume() }
    }

    /// The Tonal's end-of-set countdown, felt (a single tap is easily missed): a burst of strong
    /// pulses at 2 and 1 left, a longer one at 0, each starting the moment the Tonal beeps. Pulses 0.35 s apart so
    /// watchOS plays each one (a seconds countdown leaves 1 s between cues).
    private func countdown(_ cue: TonalCue) {
        guard countdownTaps, isTonal, phase == "running", cue.for(workoutRider) else { return }
        let device = WKInterfaceDevice.current()
        let burst: [WKHapticType] = cue.left == 0 ? [.notification, .stop, .notification] : [.notification, .stop]
        for (i, type) in burst.enumerated() {
            if i == 0 { device.play(type); continue }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35 * Double(i)) { device.play(type) }
        }
    }

    private func start(_ how: StartTrigger, launch: WatchLaunch? = nil) {
        guard !active, rider.isAssigned else { return }
        trigger = how
        workoutRider = rider
        guard isDemo || HKHealthStore.isHealthDataAvailable() else {
            message = "Health isn’t available on this Watch."
            return
        }
        let pending = PendingStart(launch: launch)
        phase = "starting"
        if isDemo {
            completeStart(pending, authorized: true, error: nil)
            return
        }
        waitingForHealth = pending
        message = "Allow Health access to record your workout"
        requestHealth()
    }

    private func beginWorkout() {
        let configuration: HKWorkoutConfiguration
        if case .phone(let fromPhone, _) = trigger { configuration = fromPhone } else {
            configuration = HKWorkoutConfiguration()
            configuration.activityType = isTonal ? .traditionalStrengthTraining : .cycling; configuration.locationType = .indoor
        }
        started = Date(); workoutID = UUID(); workoutPlan = plan
        wholeStart = nil; measuredCalories = nil
        switch trigger {
        case .bike(let state): workoutRider = state.rider; bikeSession = state.session
        case .phone(_, let id): workoutRider = rider; bikeSession = id
        case .manual: workoutRider = rider; bikeSession = nil
        case .tonal: workoutRider = rider; bikeSession = nil
        }
        rodeBike = bikeSession != nil
        if isTonal { tonal.note(.lift, "start \(liftSource)\(tonalEnd.sawOpen ? ", Tonal workout open" : "")") }
        sampleFloor = started!
        clock = RideClock(); elapsed = 0; scheduleElapsed = 0
        heartRate = nil; activeCalories = nil
        if isTonal { countFromTheStart(tonal.state) }
        lastPowerDate = nil; lastCadenceDate = nil; powerSampleTotal = 0; powerSampleCount = 0
        collecting = false; finishing = false
        idle = nil; endedAt = nil; afterSave = nil; liftDismissed = nil; endingOnTonal = nil
        #if DEBUG
        if let demo {
            demoClock = RideClock(); demoClock.seek(to: demo.seedElapsed, at: started!)
            collecting = true; checkpoint(); applySession(.running, at: started!)
            message = "Recording your ride"
            announceStart()
            return
        }
        #endif
        do {
            let next = try HKWorkoutSession(healthStore: health, configuration: configuration)
            let nextBuilder = next.associatedWorkoutBuilder()
            let source = HKLiveWorkoutDataSource(healthStore: health, workoutConfiguration: configuration)
            source.enableCollection(for: heartType, predicate: nil)
            // Add real bike telemetry ourselves; do not collect duplicate cycling samples from elsewhere.
            source.disableCollection(for: powerType); source.disableCollection(for: cadenceType)
            nextBuilder.dataSource = source
            next.delegate = self; nextBuilder.delegate = self
            session = next; builder = nextBuilder
            let startDate = started!
            checkpoint()
            next.startActivity(with: startDate)
            announceStart()
            nextBuilder.beginCollection(withStart: startDate) { success, error in
                DispatchQueue.main.async {
                    guard self.session === next, self.builder === nextBuilder else { return }
                    if success {
                        self.collecting = true
                        if next.state == .ended {
                            self.finish(at: self.endedAt ?? next.endDate ?? Date())
                            return
                        }
                        self.message = self.isTonal ? self.tonalMessage
                            : self.sensor.connected ? "Recording your ride" : "Recording watch metrics. Connect the bike for watts and cadence."
                    } else {
                        self.failedStart(error?.localizedDescription ?? "Couldn’t start workout recording")
                    }
                }
            }
        } catch { failedStart(error.localizedDescription) }
    }

    /// A late builder callback must never start collecting into a new
    /// workout. Detach both delegates before returning to the idle screen.
    private func failedStart(_ reason: String) {
        let previous = session
        previous?.delegate = nil
        builder?.delegate = nil
        builder?.discardWorkout()
        session = nil
        builder = nil
        bikeSession = nil
        collecting = false
        if let previous, previous.state != .ended { previous.end() }
        if !isDemo { UserDefaults.standard.removeObject(forKey: "activeRide") }
        phase = "idle"
        message = reason
        applyPendingContext()
    }

    /// The "Ride started on the bike" moment, for a workout that started by itself.
    private func announceStart() {
        let source: StartMoment.Source
        switch trigger {
        case .manual, .tonal: return
        case .bike: source = .bike
        case .phone: source = .phone
        }
        #if DEBUG
        if let demo, !demo.showsStartMoment { return }
        #endif
        let moment = StartMoment(rider: workoutRider, source: source)
        startMoment = moment
        WKInterfaceDevice.current().play(.start)
        momentDismissal?.cancel()
        let dismiss = DispatchWorkItem { [weak self] in if self?.startMoment?.id == moment.id { self?.startMoment = nil } }
        momentDismissal = dismiss
        DispatchQueue.main.asyncAfter(deadline: .now() + startMomentHold, execute: dismiss)
    }
    func dismissStartMoment() { startMoment = nil }
    private var startMomentHold: TimeInterval {
        #if DEBUG
        if let demo { return demo.startMomentHold }
        #endif
        return 2.6
    }

    /// What the strength workout screen says about the Tonal.
    var tonalMessage: String {
        tonal.connected ? "Lifting. Your heart rate goes straight to the Tonal." : "Lifting. Looking for the Tonal…"
    }

    // MARK: Following the bike

    /// Applies the bike's ride state to the workout (see `BikeWorkoutRules`).
    private func follow(_ state: BikeRideState?) {
        guard let state, sensor.followsBike else { return }
        // A lift is the Tonal's, start to finish: a ride on the bike never adopts, pauses or ends it.
        if isTonal, active { return }
        if let pending, pending.isRide, pending.settled(by: state.phase) { settlePending() }
        let local: BikeWorkoutRules.Local
        switch phase {
        case "running": local = .running
        case "paused": local = .paused
        case "recovering", "starting", "saving": local = .busy
        default: local = .idle
        }
        let actions = BikeWorkoutRules.actions(for: state, local: local, tied: bikeSession,
                                               finished: Set(finishedSessions), attempted: attemptedSessions, wearer: rider)
        for action in actions {
            switch action {
            case .start(let id):
                guard let watchProfile,
                      let request = WatchLaunch(profile: watchProfile, sport: .cycling, bikeSession: id, at: Date()) else { continue }
                attemptedSessions.insert(id)
                start(.bike(state), launch: request)
            case .adopt(let id):
                bikeSession = id; workoutRider = state.rider; rodeBike = true
                message = "Following the ride on the bike"
                checkpoint()
            case .pause: sessionPause()
            case .resume: sessionResume()
            case .end: end(note: "Ride saved on the bike. Saving your workout…")
            case .discard: discard(note: "The ride was discarded, so nothing was saved to Health.")
            }
        }
        if state.session == bikeSession, active { elapsed = Double(state.elapsed) }
    }

    /// Looks at the bike's state again once the workout settles (it may have changed while starting or saving).
    private func settle() {
        DispatchQueue.main.async { [weak self] in
            guard let self, ["running", "paused", "idle", "finished", "error"].contains(self.phase) else { return }
            self.follow(self.sensor.rideState)
            // A lift that came up (started or recovered) after the Tonal's state last changed: judge the state it holds.
            if self.isTonal, self.phase == "running" || self.phase == "paused", let state = self.tonal.state { self.followTonal(state) }
        }
    }

    private func markFinished() {
        guard let id = bikeSession else { return }
        finishedSessions.removeAll { $0 == id }
        finishedSessions.append(id)
        finishedSessions = Array(finishedSessions.suffix(30))
        guard !isDemo else { return }
        UserDefaults.standard.set(finishedSessions.map { NSNumber(value: $0) }, forKey: finishedKey)
    }

    // MARK: Controls

    /// Pause or Resume: asks the bike when the workout follows its ride (the bike's state then pauses or resumes the
    /// workout); otherwise pauses or resumes the workout here.
    func requestPauseOrResume() {
        guard phase == "running" || phase == "paused", pending == nil else { return }
        if controlsBike { request(phase == "paused" ? .resume : .pause) } else { pauseOrResume() }
    }
    /// End (confirmed): asks the bike to end and save its ride, which ends and saves the workout. If the bike doesn't
    /// confirm within a few seconds, the watch saves its own workout and says so.
    func requestEnd() {
        guard phase == "running" || phase == "paused" else { return }
        dismissLift()
        if controlsBike { request(.endAndSave) } else { endOnTonal(saving: true) { [weak self] in self?.end() } }
    }
    /// End without saving (confirmed twice): the bike discards its ride, which discards the workout. A bike that doesn't
    /// confirm (away, or older than 0.36.15) keeps its ride, and the watch throws its own workout away and says so.
    func requestDiscard() {
        guard phase == "running" || phase == "paused" else { return }
        dismissLift()
        if controlsBike { request(.endAndDiscard) } else { endOnTonal(saving: false) { [weak self] in self?.discardHere() } }
    }
    /// The wearer ended their lift here: the Tonal ends it too and saves their sets, and a partner goes
    /// on. The link closes with this watch's workout, so that waits for the Tonal's answer, two seconds at most.
    private func endOnTonal(saving: Bool, then finish: @escaping () -> Void) {
        guard isTonal, endingOnTonal == nil else { if !isTonal { finish() }; return }
        guard tonal.state?.lifting(for: workoutRider) == true else { finish(); return }
        endingOnTonal = saving
        message = "Ending it on the Tonal…"
        func over(_ note: String?) {
            guard endingOnTonal != nil else { return }        // answered, or the Tonal closed it first (endWithTonal)
            endingOnTonal = nil
            if let note { tonal.note(.lift, "the Tonal did not end it"); afterSave = note }
            finish()
        }
        let late = DispatchWorkItem { over("End it on the Tonal too: it didn’t answer.") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: late)
        tonal.send(.end, wearer: workoutRider) { [weak self] result in
            late.cancel()
            switch result {
            case .success, .failure(.notInWorkout):
                // Its state says so in a moment. If that never gets here, the next workout may start after 20 s.
                if self?.liftDismissed != nil { self?.liftDismissed = Date().addingTimeInterval(20 - 3600) }
                over(nil)
            case .failure: over("End it on the Tonal too.")
            }
        }
    }
    private func dismissLift() {
        if isTonal, tonal.state?.lifting(for: workoutRider) == true { liftDismissed = Date() }
    }
    private func discardHere() {
        discard(note: bikeSession == nil ? "Workout discarded. Nothing was saved to Health."
                                         : "Workout discarded. If the bike still has the ride, discard it there too.")
    }
    /// Play/pause, next and previous on the bike's music player.
    func music(_ command: BikeCommand) {
        guard !command.isRide, playsBikeMusic, sensor.send(command, wearer: rider) else { return }
        WKInterfaceDevice.current().play(.click)
    }

    private func request(_ command: BikeCommand) {
        guard sensor.send(command, wearer: rider) else {
            switch command {
            case .endAndSave: end()
            case .endAndDiscard: discardHere()
            default: pauseOrResume()
            }
            return
        }
        WKInterfaceDevice.current().play(.click)
        pending = command
        pendingTimeout?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.pendingTimedOut(command) }
        pendingTimeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (command == .endAndSave || command == .endAndDiscard ? 6 : 4), execute: work)
    }
    private func settlePending() {
        pending = nil; pendingTimeout?.cancel(); pendingTimeout = nil
    }
    private func pendingTimedOut(_ command: BikeCommand) {
        guard pending == command else { return }
        settlePending()
        guard phase == "running" || phase == "paused" else { return }
        if command == .endAndSave {
            afterSave = "End the ride on the bike too: it didn’t confirm."
            end(note: "The bike didn’t confirm. Saving your watch workout…")
        } else if command == .endAndDiscard {
            discardHere()
        } else if !sensor.connected {
            message = "Lost the bike, so the watch \(command == .pause ? "paused" : "resumed") its workout."
            pauseOrResume()
        } else {
            message = "The bike didn’t answer. Try again, or use the bike’s own buttons."
        }
    }

    func pauseOrResume() {
        if phase == "running" { sessionPause() }
        else if phase == "paused" { sessionResume() }
    }
    func end(note: String = "Saving workout…") {
        guard phase == "running" || phase == "paused" else { return }
        phase = "saving"; message = note
        #if DEBUG
        if demo != nil { applySession(.ended, at: .now); return }
        #endif
        session?.end()
    }
    /// Ends the workout without saving it to Health: the rider's choice here, or the bike discarded the ride.
    private func discard(note: String) {
        guard phase == "running" || phase == "paused" else { return }
        settlePending()
        if isTonal { tonal.note(.lift, "end, discarded on the watch"); sendLinkJournal() }
        markFinished()
        collecting = false; finishing = true
        builder?.discardWorkout()
        session?.end()
        clock.pause(at: .now)
        if !self.isDemo { UserDefaults.standard.removeObject(forKey: "activeRide") }
        session = nil; builder = nil; bikeSession = nil
        heartRate = nil; activeCalories = nil
        phase = "idle"
        message = note
        WKInterfaceDevice.current().play(.stop)
        applyPendingContext()
    }
    /// Lets go of a workout whose session is no longer alive (SessionWatch, or one recovered already ended) and goes
    /// back to idle, so the Tonal or the bike can start a fresh one. What Health holds of it is saved if it will save;
    /// nothing here waits on that, so the watch can never hang on a dead session.
    private func abandon(_ why: String, message note: String = "That workout stopped recording, so the watch let it go.") {
        let dead = session, deadBuilder = builder
        let lift = isTonal
        let machine = machineTag
        deadSessions += 1; lastDead = why
        if lift { tonal.note(.lift, "let go: \(why)"); sendLinkJournal() }
        dead?.delegate = nil; deadBuilder?.delegate = nil
        session = nil; builder = nil; collecting = false; finishing = false
        sessionWatch = SessionWatch()
        clock.pause(at: .now)
        if !self.isDemo { UserDefaults.standard.removeObject(forKey: "activeRide") }
        settlePending()
        // Let the bike's ride start a new workout (not over and over: three tries a launch).
        if let id = bikeSession, deadSessions <= 3 { attemptedSessions.remove(id) }
        bikeSession = nil
        heartRate = nil; activeCalories = nil; elapsed = 0
        phase = "idle"   // settling looks at the bike's ride again (`follow`)
        message = note
        applyPendingContext()
        if let deadBuilder {
            if deadBuilder.elapsedTime > 0 {
                let end = deadBuilder.startDate.map { $0.addingTimeInterval(deadBuilder.elapsedTime) } ?? Date()
                Self.tag(deadBuilder, machine) {
                    deadBuilder.endCollection(withEnd: end) { ended, _ in
                        if ended { deadBuilder.finishWorkout { _, _ in } } else { deadBuilder.discardWorkout() }
                    }
                }
            } else {
                deadBuilder.discardWorkout()
            }
        }
        if let dead, dead.state != .ended { dead.end() }
        guard deadSessions <= 3 else { return }
        if phoneStartWaiting != nil { startWaitingPhoneWorkout(); return }
        // A lift whose Tonal workout is still open for this wearer starts again at once; otherwise when the Tonal says so.
        if lift { tonal.resume(); followTonal(tonal.state) }
    }
    /// Hands the iPhone the watch's diary of its Tonal link, which keeps the latest in Documents/tonal-link-journal.txt.
    /// Queued, so it arrives even if the phone is out of reach now; an older copy still waiting is dropped.
    private func sendLinkJournal() {
        guard !isDemo else { return }
        tonal.saveJournal()
        lastJournalSent = Date()
        guard connectivity.activationState == .activated, let data = tonal.journal.text.data(using: .utf8), !data.isEmpty else { return }
        for transfer in connectivity.outstandingUserInfoTransfers where transfer.userInfo["tonalLinkJournal"] != nil { transfer.cancel() }
        connectivity.transferUserInfo(["tonalLinkJournal": data])
    }
    func seekSchedule(_ offset: Double) {
        guard let workoutPlan, phase == "running" || phase == "paused" else { return }
        clock.seek(to: min(Double(workoutPlan.duration), max(0, scheduleElapsed + offset)), at: .now)
        scheduleElapsed = clock.elapsed(at: .now)
        checkpoint()
    }

    private func sessionPause() {
        #if DEBUG
        if demo != nil { applySession(.paused, at: .now); return }
        #endif
        session?.pause()
    }
    private func sessionResume() {
        #if DEBUG
        if demo != nil { applySession(.running, at: .now); return }
        #endif
        session?.resume()
    }

    // MARK: Ticking

    private func tick() {
        // Zone scoring needs the Health profile before the first heart reading.
        // BikeSensor sends once per connection and only repeats on a change.
        if sensor.connected && !isTonal { sensor.sendProfile(maxHeart: maxHeart, rider: rider) }
        let now = Date()
        // The Tonal link looks after itself: a link that stays down is restarted, then rebuilt (LinkRescue).
        tonal.tend(now: now)
        #if DEBUG
        if isTonal, active, now.timeIntervalSince(lastJournalSent) >= 300 { sendLinkJournal() }
        if !isDemo, connectivity.isReachable, now.timeIntervalSince(lastDiagnostics) >= 30 {
            lastDiagnostics = now
            let info: [String: Any] = [
                "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
                "build": Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "",
                "phase": phase, "collecting": collecting, "bikeConnected": sensor.connected,
                "followsBike": sensor.followsBike, "bikeStatus": sensor.status,
                "elapsed": elapsed, "healthElapsed": builder?.elapsedTime ?? 0,
                "hasHeartRate": heartRate != nil,
                "workoutAuthorized": health.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized,
                // Whose watch this is: the phone starts it for this person's Tonal workouts and bike rides only.
                "owner": rider.rawValue,
                "timestamp": now.timeIntervalSince1970,
                // The Tonal link: how it stands, and how often and why it dropped since the app launched.
                "lifting": isTonal && active, "tonalStatus": tonal.statusLine, "tonalControls": tonal.takesControls,
                "tonalDrops": tonal.drops, "tonalLastDrop": tonal.lastDrop?.at.timeIntervalSince1970 ?? 0,
                "tonalDropReason": tonal.lastDrop?.why ?? "",
                // Steps the watch took by itself to get a lost link back, and the link's signal strength (0 unknown).
                "tonalRescues": tonal.rescues, "tonalRSSI": tonal.rssi ?? 0,
                // Health's own word on the session (HKWorkoutSessionState; 0 none), and workouts let go as dead.
                "sessionState": session?.state.rawValue ?? 0, "deadSessions": deadSessions, "lastDead": lastDead
            ]
            connectivity.sendMessage(["watchDiagnostics": info], replyHandler: nil, errorHandler: nil)
        }
        #endif
        if phase == "running" || phase == "paused" {
            // The bike owns the cycling session. Health's collection clock can start later when the watch joins.
            if sensor.followsBike, let state = sensor.rideState, state.session == bikeSession {
                elapsed = Double(state.elapsed)
            } else {
                elapsed = builder.map { $0.elapsedTime + missed } ?? elapsed
            }
            #if DEBUG
            if let demo {
                elapsed = demoClock.elapsed(at: now)
                if phase == "running" {
                    heartRate = demo.heart(at: now); heartDate = now
                    activeCalories = (elapsed / 60 * 11.2).rounded()
                }
            }
            #endif
            scheduleElapsed = clock.elapsed(at: now)
            if now.timeIntervalSince(lastCheckpoint) >= 15 { checkpoint() }
        }
        // A workout that says it's running while Health's clock for it stands still is gone: let go of it.
        var judged = phase == "running" && collecting && session != nil
        #if DEBUG
        if demo != nil { judged = false }
        #endif
        if sessionWatch.stalled(healthElapsed: builder?.elapsedTime ?? 0, running: judged, now: now) {
            abandon("Health's clock stood still for \(Int(SessionWatch.limit)) s")
            return
        }
        endIfLeftBehind(now: now)
        if collecting && phase == "running", !isTonal, let builder, let started {   // a lift takes no bike samples
            var samples: [HKSample] = []
            if let value = sensor.reading.watts, let watts = value.fresh(at: now),
               value.timestamp >= sampleFloor,
               value.timestamp > (lastPowerDate ?? started), health.authorizationStatus(for: powerType) == .sharingAuthorized {
                let start = max(sampleFloor, value.timestamp.addingTimeInterval(-1))
                samples.append(HKQuantitySample(type: powerType, quantity: HKQuantity(unit: .watt(), doubleValue: watts), start: start, end: value.timestamp))
                lastPowerDate = value.timestamp; powerSampleTotal += watts; powerSampleCount += 1; rodeBike = true
            }
            if let value = sensor.reading.cadence, let rpm = value.fresh(at: now),
               value.timestamp >= sampleFloor,
               value.timestamp > (lastCadenceDate ?? started), health.authorizationStatus(for: cadenceType) == .sharingAuthorized {
                let start = max(sampleFloor, value.timestamp.addingTimeInterval(-1))
                samples.append(HKQuantitySample(type: cadenceType, quantity: HKQuantity(unit: HKUnit.count().unitDivided(by: .minute()), doubleValue: rpm), start: start, end: value.timestamp))
                lastCadenceDate = value.timestamp; rodeBike = true
            }
            if !samples.isEmpty {
                builder.add(samples) { success, error in
                    if !success { DispatchQueue.main.async { self.message = error?.localizedDescription ?? "Bike samples couldn’t be saved" } }
                }
            }
        }
        // Show live heart rate on the bike (only fresh readings; the bike drops stale ones too) while this watch's wearer
        // is the one riding, labelled with the wearer so the bike can tell two watches in the same room apart.
        if phase == "running", !isTonal, otherRider == nil, let bpm = heartRate, let at = heartDate, now.timeIntervalSince(at) < 10, now.timeIntervalSince(lastHeartSent) >= 2 {
            sensor.sendHeart(bpm, rider: rider); lastHeartSent = now
        }
        // HOMEGYM: the wearer's heart rate straight to the Tonal, about once a second, while it's fresh.
        if phase == "running", isTonal, let bpm = heartRate, TonalLinkProtocol.isFresh(heartDate, now: now), now.timeIntervalSince(lastTonalHeart) >= 1 {
            tonal.sendHeart(bpm, wearer: workoutRider); lastTonalHeart = now
        }
        if phase == "running", isTonal, collecting, message != tonalMessage { message = tonalMessage }
        // The Tonal's workout summary shows the watch's active calories: send the running total.
        if phase == "running", isTonal, tonal.takesControls, let kcal = activeCalories, kcal > 0,
           now.timeIntervalSince(lastEnergySent) >= 10 {
            lastEnergySent = now
            tonal.send(.energy(kcal), wearer: workoutRider)
        }
        if active && !isDemo && connectivity.isReachable {
            // A heart rate older than a few seconds isn't sent as current.
            let bpm = TonalLinkProtocol.isFresh(heartDate, now: now) ? heartRate : nil
            let snapshot = WatchSnapshot(rider: workoutRider, state: phase, elapsed: elapsed,
                                         heartRate: bpm, activeCalories: activeCalories, bike: sensor.reading, timestamp: now,
                                         activity: isTonal ? WatchSnapshot.tonalActivity : nil, maxHeart: maxHeart,
                                         bikeSession: isTonal ? nil : bikeSession)
            if let data = try? JSONEncoder().encode(snapshot) {
                connectivity.sendMessage(["snapshot": data], replyHandler: nil, errorHandler: nil)
            }
        }
    }

    /// Ends and saves a workout nobody is doing any more, as of its last sign of life (RideIdle).
    private func endIfLeftBehind(now: Date) {
        guard phase == "running" || phase == "paused", collecting else { idle = nil; return }
        var watch = idle ?? RideIdle(began: now)   // a recovered workout's earlier pedaling isn't known: count from here
        let cadence = isTonal ? nil : sensor.reading.cadence?.fresh(at: now)
        let recording = !isTonal && sensor.connected && bikeSession != nil && sensor.rideState?.session == bikeSession
            && sensor.rideState?.phase == .recording
        let ended = watch.leftBehind(onBike: !isTonal && (rodeBike || bikeSession != nil), cadence: cadence, bikeRecording: recording, now: now)
        idle = watch
        guard let ended else { return }
        endedAt = ended
        afterSave = "The watch ended it because nobody was riding."
        if isTonal { afterSave = "The watch ended it after four hours." }
        end(note: "Nobody’s been riding. Saving your workout…")
    }

    // MARK: HKWorkoutSessionDelegate

    func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                        from fromState: HKWorkoutSessionState, date: Date) {
        DispatchQueue.main.async {
            guard workoutSession === self.session else { return }
            self.applySession(toState, at: date)
        }
    }
    /// The workout session's new state, from HealthKit (or the demo workout).
    private func applySession(_ toState: HKWorkoutSessionState, at date: Date) {
        switch toState {
        case .running:
            phase = "running"; clock.resume(at: date); sampleFloor = date
            #if DEBUG
            demoClock.resume(at: date)
            #endif
            checkpoint()
        case .paused:
            phase = "paused"; clock.pause(at: date)
            #if DEBUG
            demoClock.pause(at: date)
            #endif
            checkpoint()
        case .ended:
            clock.pause(at: date)
            if collecting { finish(at: endedAt.map { min($0, date) } ?? date) }
        default: break
        }
    }
    func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        DispatchQueue.main.async {
            guard workoutSession === self.session else { return }
            self.message = error.localizedDescription
            self.clock.pause(at: .now)
            if self.collecting { self.finish(at: .now) }
            else if !self.finishing { self.failedStart(error.localizedDescription) }
        }
    }

    private func finish(at end: Date) {
        guard !finishing, let started else { return }
        #if DEBUG
        if demo != nil {
            finishing = true; collecting = false
            demoClock.pause(at: end)
            // A lift's summary as it looks when all went well. Health gets nothing either way.
            storeRecord(started: started, duration: demoClock.elapsed(at: end), saved: isTonal, heart: (heartRate, heartRate.map { $0 + 14 }))
            message = "Demo ride finished. Nothing was saved to Health."
            return
        }
        #endif
        guard let builder else { return }
        finishing = true; phase = "saving"; collecting = false
        let measured = endedAt == nil ? builder.elapsedTime : builder.elapsedTime(at: end), duration = measured + missed
        if isTonal { activeCalories = wholeCalories; learnRate(seconds: measured) }
        let whole = isTonal && missed > 0 ? wholeStart.map { WholeLift(id: "", rider: workoutRider, start: $0, end: end) } : nil
        // The whole workout's heart rate for the summary (Health keeps average and maximum for the session).
        let bpm = HKUnit.count().unitDivided(by: .minute())
        let heartStats = builder.statistics(for: heartType)
        let heart = (heartStats?.averageQuantity()?.doubleValue(for: bpm), heartStats?.maximumQuantity()?.doubleValue(for: bpm))
        Self.tag(builder, machineTag) {
            self.endCollection(of: builder, at: end) { success, error in
                guard success else {
                    DispatchQueue.main.async { self.storeRecord(started: started, duration: duration, saved: false, heart: heart); self.message = error?.localizedDescription ?? "Workout couldn’t be saved" }
                    return
                }
                builder.finishWorkout { workout, error in
                    DispatchQueue.main.async {
                        if workout != nil, let whole { self.complete(whole) }
                        self.storeRecord(started: started, duration: duration, saved: workout != nil, heart: heart)
                        self.message = (workout != nil ? "Saved to your Apple Health history" : (error?.localizedDescription ?? "Apple Health save failed"))
                            + (self.afterSave.map { ". \($0)" } ?? "")
                        self.afterSave = nil
                    }
                }
            }
        }
    }

    /// The lift just saved began before the watch came in.
    private func complete(_ whole: WholeLift) {
        let usual = usualRate
        Task { @MainActor in
            let done = try? await LiftHealth.shared.complete(whole, usual: usual)
            tonal.note(.lift, "Health from the start: \(done.map { "\($0)" } ?? "not now, the iPhone asks again")")
        }
    }
    /// What a minute of lifting costs this person, for a lift the watch hardly saw.
    private func learnRate(seconds: Double) {
        guard seconds >= 20 * 60, let rate = WholeLift.rate(kcal: measuredCalories, seconds: seconds, usual: nil) else { return }
        UserDefaults.standard.set(rate, forKey: usualRateKey)
    }

    /// Ends the workout at `end`. If Health refuses a moment before samples it already holds, it ends now instead, so the
    /// ride is never lost over it.
    private func endCollection(of builder: HKLiveWorkoutBuilder, at end: Date, then: @escaping (Bool, Error?) -> Void) {
        let early = endedAt != nil
        builder.endCollection(withEnd: end) { success, error in
            guard !success, early else { then(success, error); return }
            builder.endCollection(withEnd: Date(), completion: then)
        }
    }

    /// HOMEGYM earned time: which machine this workout was on, as the iPhone reads it from Health. A lift
    /// the Tonal had open, or a ride tied to the bike, earns there from the server or iCloud at the machine's rate; one on
    /// neither (started by hand away from both) earns as a tracked ride or lift (`TrackedWorkout`).
    private var machineTag: TrackedWorkout.Machine {
        if isTonal { return tonalEnd.sawOpen ? .tonal : .noMachine }
        return rodeBike || bikeSession != nil ? .bike : .noMachine
    }

    /// Writes `machine` into the workout's metadata, then goes on (`then`) whether or not Health took it: a workout
    /// without it is taken for a machine session, which is the safe side.
    private static func tag(_ builder: HKWorkoutBuilder, _ machine: TrackedWorkout.Machine, then: @escaping () -> Void) {
        builder.addMetadata([TrackedWorkout.machineKey: machine.rawValue]) { _, _ in then() }
    }
    private func storeRecord(started: Date, duration: Double, saved: Bool, heart: (average: Double?, max: Double?)) {
        let record = RideRecord(id: workoutID, rider: workoutRider, started: started, duration: duration,
                                title: workoutPlan?.title ?? "Indoor cycling", activeCalories: activeCalories,
                                averageWatts: powerSampleCount > 0 ? powerSampleTotal / Double(powerSampleCount) : nil,
                                healthSaved: saved)
        let finished = WorkoutSummary(id: workoutID, kind: isTonal ? .lift : .ride, rider: workoutRider,
                                      title: isTonal ? "Lift on the Tonal" : record.title, started: wholeStart ?? started, ended: Date(),
                                      duration: duration, activeCalories: activeCalories, averageHeart: heart.average,
                                      maxHeart: heart.max, averageWatts: isTonal ? nil : record.averageWatts,
                                      bikeSession: isTonal ? nil : bikeSession, healthSaved: saved)
        if isTonal { tonal.note(.lift, saved ? "end, saved" : "end, not saved"); sendLinkJournal() }
        // Strength on the Tonal is saved to Health only; the Tonal keeps the lifting history, not ride History.
        if !isDemo, !isTonal {
            var history = loadHistory(); history.removeAll { $0.id == record.id }; history.insert(record, at: 0)
            UserDefaults.standard.set(try? JSONEncoder().encode(Array(history.prefix(200))), forKey: "rides")
            if connectivity.activationState == .activated, let data = try? JSONEncoder().encode(record) {
                connectivity.transferUserInfo(["record": data])
            }
        }
        markFinished()
        settlePending()
        elapsed = duration
        phase = "finished"
        summary = finished
        guard !isDemo else { bikeSession = nil; return }
        sendSummary(finished)
        DispatchQueue.main.asyncAfter(deadline: .now() + WorkoutSummary.watchShowsFor) { [weak self] in
            if self?.summary?.id == finished.id { self?.summary = nil }
        }
        if !self.isDemo { UserDefaults.standard.removeObject(forKey: "activeRide") }
        session = nil; builder = nil; bikeSession = nil
        WKInterfaceDevice.current().play(saved ? .success : .stop)
        applyPendingContext()
        WeekReader.refresh(rider: record.rider)   // HOMEGYM: the week on the large complications
    }
    /// The summary to the iPhone, which makes "Lift done" / "Ride done" of it: straight away when it's reachable (that
    /// wakes Pelotonal there), and queued as well, for when it isn't. The iPhone keeps whichever arrives first.
    private func sendSummary(_ summary: WorkoutSummary) {
        guard connectivity.activationState == .activated, let data = try? JSONEncoder().encode(summary) else { return }
        let info: [String: Any] = [WorkoutSummary.messageKey: data]
        if connectivity.isReachable { connectivity.sendMessage(info, replyHandler: nil, errorHandler: nil) }
        connectivity.transferUserInfo(info)
    }
    /// Done on the summary.
    func dismissSummary() { summary = nil }
    /// Coming back to the app: a summary older than `WorkoutSummary.watchShowsFor` goes (the timer doesn't run asleep).
    func dropStaleSummary(now: Date = Date()) {
        if let summary, !summary.watchShows(now: now) { self.summary = nil }
    }
    func loadHistory() -> [RideRecord] {
        UserDefaults.standard.data(forKey: "rides").flatMap { try? JSONDecoder().decode([RideRecord].self, from: $0) } ?? []
    }
    private func checkpoint() {
        guard !isDemo, let started else { return }
        let now = Date()
        let state = ActiveRideState(id: workoutID, rider: workoutRider, started: started, plan: workoutPlan,
                                    classTime: clock.elapsed(at: now), checkpoint: now, running: clock.running, bikeSession: bikeSession,
                                    tonalStarted: isTonal ? tonalEnd.sawOpen : nil, wholeStart: isTonal ? wholeStart : nil)
        UserDefaults.standard.set(try? JSONEncoder().encode(state), forKey: "activeRide")
        lastCheckpoint = now
        updateComplication(reload: false)
    }

    /// The phases the Ride complication shows as a ride in progress.
    private static func livePhase(_ phase: String) -> String? { phase == "running" || phase == "paused" ? phase : nil }

    /// Hands the Ride complication the workout as it stands (running or paused, with its elapsed time), or clears it.
    /// Reloads the complication when that changes: start, pause, resume and finish. The 15-second checkpoints only
    /// renew the ride's heartbeat, since the complication's timer counts by itself.
    private func updateComplication(reload: Bool) {
        guard !isDemo else { return }
        let now = Date()
        var live: LiveRide?
        if Self.livePhase(phase) != nil {
            live = LiveRide(rider: workoutRider, elapsed: workoutElapsed(at: now), paused: phase == "paused", lifting: isTonal, at: now)
        }
        LiveRide.save(live)
        if reload { Self.reloadComplications() }
    }
    /// The Ride and Lift complications (the household race doesn't show the workout).
    private static func reloadComplications() {
        for kind in LiveRide.complicationKinds { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
    }
    private func workoutElapsed(at date: Date) -> TimeInterval {
        #if DEBUG
        if demo != nil { return demoClock.elapsed(at: date) }
        #endif
        return builder.map { $0.elapsedTime(at: date) + missed } ?? elapsed
    }
    func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
    func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let heart = workoutBuilder.statistics(for: heartType)
        let bpm = heart?.mostRecentQuantity()?.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        let at = heart?.mostRecentQuantityDateInterval()?.end
        let calories = workoutBuilder.statistics(for: energyType)?.sumQuantity()?.doubleValue(for: .kilocalorie())
        DispatchQueue.main.async {
            guard workoutBuilder === self.builder else { return }
            // Power/cadence callbacks must not erase a valid pulse reading while Health collects other types.
            if collectedTypes.contains(self.heartType), let bpm, let at { self.heartRate = bpm; self.heartDate = at }
            if let calories { self.measuredCalories = calories; self.activeCalories = self.wholeCalories }
        }
    }
    private func applyPendingContext() {
        guard let pendingContext else { return }
        self.pendingContext = nil
        apply(pendingContext)
    }

    func apply(_ context: [String: Any], launchOnly: Bool = false) {
        guard !isDemo, let data = context[WatchProfile.contextKey] as? Data,
              var next = try? JSONDecoder().decode(WatchProfile.self, from: data),
              !(next.directory.riders.isEmpty && watchProfile?.directory.isPlaces == true) else { return }
        if let cutoff = context[WidgetSnapshot.revocationKey] as? Date {
            WidgetSnapshot.revoke(next.directory.scope, at: cutoff)
        }
        let sameGym = watchProfile?.directory.scope == next.directory.scope
        // Only the same household can supply a newer local choice. An old
        // context queued before the user chose a wearer cannot undo it.
        if let local = watchProfile?.selection { _ = next.accept(local) }
        if watchProfile == nil, next.directory.isOwn, let old = HouseholdDirectory.savedRider("rider"),
           next.selection == nil || next.selection?.changed == .distantPast {
            _ = next.accept(.init(scope: next.directory.scope, ownerID: old.id))
        }
        if active {
            guard !launchOnly else { return }
            pendingContext = context
            // A live session retains its wearer. A permission prompt has no
            // recording yet, so a revoked or moved start can be withdrawn.
            if let pending = waitingForHealth, next.owner != workoutRider ||
                pending.launch.map({ !$0.matches(next, sport: $0.sport, at: Date()) }) == true {
                waitingForHealth?.cancelled = true
            }
            return
        }
        configure(next)
        // A direct launch reply deliberately omits the class schedule.
        if launchOnly && sameGym { return }
        if let data = context["plan"] as? Data,
           let decoded = try? JSONDecoder().decode(RidePlan.self, from: data), let valid = try? decoded.validated() {
            if plan != valid { plan = valid; UserDefaults.standard.set(data, forKey: "plan") }
        } else if plan != nil { plan = nil; UserDefaults.standard.removeObject(forKey: "plan") }
    }

    func receiveTonalEnd(_ info: [String: Any]) {
        guard let at = info["tonalEnded"] as? Double,
              let id = info["rider"] as? String, let wearer = watchProfile?.directory.rider(id: id) else { return }
        let until = (info["tonalOpenUntil"] as? Double).map { Date(timeIntervalSince1970: $0) }
        tonalEnded((Date(timeIntervalSince1970: at), until, wearer))
    }

    /// The iPhone saw the Tonal close its profile's workout: end this lift, however it started, if it overlapped that
    /// workout and the watch's own link didn't already (a late, queued message for an earlier workout, or another
    /// profile's, changes nothing; TonalLiftEnd).
    private func tonalEnded(_ ended: (sent: Date, openUntil: Date?, rider: Rider?)) {
        // The workout the wearer had ended here is closed on the Tonal now: the next one may start the watch again.
        if let dismissed = liftDismissed, ended.sent > dismissed, ended.rider == nil || ended.rider == rider { liftDismissed = nil }
        if let launch = waitingForHealth?.launch, launch.sport == .strength,
           TonalLiftEnd.phoneSaysOver(sent: ended.sent, openUntil: ended.openUntil, phoneRider: ended.rider,
                                      liftStarted: launch.issued, wearer: workoutRider, now: Date()) {
            waitingForHealth?.cancelled = true
            return
        }
        guard isTonal, phase == "running" || phase == "paused", let started,
              TonalLiftEnd.phoneSaysOver(sent: ended.sent, openUntil: ended.openUntil, phoneRider: ended.rider,
                                         liftStarted: started, wearer: workoutRider, now: Date()) else { return }
        endWithTonal("the iPhone saw the Tonal close it")
    }
}
