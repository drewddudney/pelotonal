import SwiftUI
import UIKit
import UserNotifications
import RideCore

/// Registers the notification delegate before launch finishes (so a tap that launches the app is delivered)
/// and reports push registration problems to the Notifications section.
final class PhoneAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = RideNotifications.shared
        // Here as well as when the UI comes up: a notification's button can launch the app with no UI at all.
        RideNotifications.registerCategories()
        // The watch session, now: a watch message ("Lift done" / "Ride done") can wake the app with no UI.
        _ = PhoneStore.shared
        // Restore the two state subscriptions before a scene is available.
        WatchWorkoutStarter.shared.configure()
        // Earned app time: put the lock where it should be and listen for new steps and workouts. Here, not in a view,
        // so it also runs when Apple Health wakes the app in the background.
        Task { @MainActor in
            EarnedTimeStore.shared.start()
            // The race's calories: Health wakes the app for new ones too.
            CalorieShare.shared.start()
        }
        alignLargeTitles()
        return true
    }
    /// The system sets a page's large title 16 points from the screen's edge, 20 on its widest iPhones. The words under it
    /// always begin at `Gym.margin`, so the title does, too.
    private func alignLargeTitles() {
        guard UIDevice.current.userInterfaceIdiom == .phone, UIScreen.main.bounds.width < 414 else { return }
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = Gym.margin - 16
        style.headIndent = style.firstLineHeadIndent
        UINavigationBar.appearance().largeTitleTextAttributes = [.paragraphStyle: style]
    }
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        // iCloud picks up the device token itself; nothing to store.
    }
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        RideNotifications.shared.registrationFailed(error)
    }
    /// The Ride Arcade controller's orientation while it's up (portrait pad, landscape wheel).
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        ArcadeOrientation.mask
    }
}

@main
struct RideCompanionApp: App {
    @UIApplicationDelegateAdaptor(PhoneAppDelegate.self) private var appDelegate
    @StateObject private var store = PhoneStore.shared
    @StateObject private var health = HealthSync()
    @StateObject private var tonalHealth = TonalHealthSync()
    @State private var arcade = ArcadeController()
    @StateObject private var gym = HomeGymStore(phone: .shared)
    #if PREVIEW
    @StateObject private var household = HouseholdCloud(sample: true)
    #else
    @StateObject private var household = HouseholdCloud()
    #endif
    var body: some Scene {
        WindowGroup {
            PhoneHome(household: household, health: health, tonalHealth: tonalHealth, notifications: RideNotifications.shared, gym: gym)
                .environmentObject(store).environment(arcade).preferredColorScheme(.dark).tint(Theme.accent)
        }
    }
}

struct PhoneHome: View {
    @EnvironmentObject var store: PhoneStore
    @ObservedObject var household: HouseholdCloud
    @ObservedObject var health: HealthSync
    @ObservedObject var tonalHealth: TonalHealthSync
    @ObservedObject var notifications: RideNotifications
    @ObservedObject var gym: HomeGymStore
    @ObservedObject private var earned = EarnedTimeStore.shared
    @ObservedObject private var calories = CalorieShare.shared
    @Environment(ArcadeController.self) private var arcade
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(WatchProfile.autoStartKey) private var startAutomatically = true
    @State private var choosingProfile = false
    /// From the made-up gym on the way to a real one.
    @State private var connecting = false
    /// The way to a gym, from its code in the Camera app.
    @State private var gymLink: GymLink?
    /// The workout a "Lift done" / "Ride done" notification opened.
    @State private var finished: WorkoutSummary?
    /// The coach's sheet, opened by the star on any tab or a tap on the coach's morning note.
    @State private var coachOpen = false
    @State private var showBrief = false
    /// `-demoTab lift|ride|time|profile` opens another tab in the PREVIEW build, for simulator screenshots
    /// (`-demoRideCharts` opens Ride, where History now lives).
    @State private var tab = Demo.value("demoTab").flatMap(GymTab.init(demo:)) ?? (Demo.flag("-demoRideCharts") ? .ride : .home)
    private var showsBar: Bool { EarnedTimeStore.hasLock && earned.state != nil && tab != .time }

    private var showingPicker: Bool { choosingProfile || !gym.hasProfile }
    // Screen Time is device-local. An expired gym account must never leave
    // someone unable to use their bank or enter an existing partner code.
    private var hasLocalTime: Bool { earned.state != nil || earned.isPaired }

    private var pages: some View {
        Group {
            if showingPicker && tab == .time && hasLocalTime {
                ScreenTimeView(earned: earned, gym: gym, cloud: household, close: { tab = .home })
            } else if showingPicker {
                ProfilePickerView(gym: gym, connecting: connecting, link: $gymLink, pick: { rider in
                    gym.select(rider)
                    choosingProfile = false
                    connecting = false
                }, cancel: gym.hasProfile ? { choosingProfile = false; connecting = false; gymLink = nil } : nil,
                   openTime: hasLocalTime ? { tab = .time } : nil)
            } else {
                tabs.id(store.rider.id + (store.directory?.accessID?.uuidString ?? ""))
            }
        }
        .fullScreenCover(isPresented: Binding(get: { arcade.presented }, set: { if !$0 { arcade.closeController() } })) {
            ArcadeScreen(arcade: arcade)
        }
        // Earned app time: "How long?" (the notification, the bar's Other amount, a widget's Use time…). On a view
        // of its own, so it doesn't share a presenter with the sheets above.
        .background {
            Color.clear.sheet(isPresented: $earned.wantsPicker) { UnlockPickerSheet(earned: earned) }
        }
        // A tapped "Lift done" / "Ride done": that workout's page, with the watch's figures (FinishedWorkoutSheet).
        .background {
            Color.clear.sheet(item: $finished) { summary in FinishedWorkoutSheet(summary: summary, gym: gym, household: household) }
        }
        .background {
            Color.clear.sheet(isPresented: $coachOpen) { CoachSheet(gym: gym, coach: gym.coach, section: showBrief ? .today : .chat) }
        }
        .animation(Motion.choose(.easeInOut(duration: 0.2), reduce: reduceMotion), value: showingPicker)
        .onOpenURL { url in
            // homegym://apptime opens Screen Time; homegym://apptime/use also asks how long (widgets, the Live Activity);
            // homegym://apptime/code puts up the entry for the partner's code. homegym://connect is the code of a gym's page:
            // it only shows which gym that is, because any page or message can hold such a link.
            if url.scheme == "homegym" {
                if let link = GymLink(url.absoluteString) {
                    gymLink = link
                    choosingProfile = true
                    tab = .home
                } else if url.host == "apptime" {
                    tab = .time
                    if url.path.hasPrefix("/use") { earned.wantsPicker = true }
                    if url.path.hasPrefix("/code") { earned.openCodeEntry(from: "a link") }
                }
                return
            }
            if !showingPicker { arcade.handle(url: url) }
        }
    }

    private var configuredPages: some View {
        pages
        .task {
            gym.startWatchingNetwork()
            earned.start()
            await gym.refresh()
            if let key = Demo.value("demoProfile"), let rider = store.directory?.rider(key: key) {
                gym.select(rider)
            }
            if Demo.flag("-demoPicker") { choosingProfile = true }
        }
        .onChange(of: store.directory, initial: true) { old, directory in
            let verified = gym.matches(directory)
            let current = verified ? directory : nil
            household.configure(current, client: gym.client)
            // No directory yet during the first upgrade. Keep the existing
            // opt-in until /me actually confirms or removes that owner.
            if directory != nil {
                health.configure(current)
                tonalHealth.configure(current)
                calories.configure(current)
            }
            earned.dress(store.members)
            if let summary = finished, current?.rider(id: summary.rider.id) == nil { finished = nil }
            // Somebody's new color or name closes nothing.
            if old?.footing != directory?.footing { coachOpen = false }
            if !gym.hasProfile { arcade.closeController() }
            notifications.configure(rider: store.rider, directory: current)
        }
        .task(id: gym.hasProfile ? store.directory?.footing : nil) {
            guard gym.hasProfile else { return }
            household.configure(store.directory, client: gym.client)
            await household.refresh()
        }
        .task(id: store.rider.id) {
            guard gym.hasProfile else { return }
            notifications.configure(rider: store.rider, directory: store.directory)
            arcade.start(rider: store.rider)
            openFinishedIfAsked()
            openCoachIfAsked()
            await openDemoFinished()
        }
        .task(id: scenePhase == .active && startAutomatically ? store.watchProfile : nil) {
            guard scenePhase == .active, startAutomatically else { return }
            await WatchWorkoutStarter.shared.monitorServer(gym.client, profile: store.watchProfile)
        }
    }

    private var synchronizedPages: some View {
        configuredPages
        .onChange(of: notifications.openFinished) { _, _ in openFinishedIfAsked() }
        .onChange(of: notifications.openCoach) { _, _ in openCoachIfAsked() }
        // Whether the coach wrote something new (the star's dot on every tab), quietly: on opening, for each profile, and
        // when the coach's morning note arrives with the app open.
        .task(id: store.rider.id) {
            if gym.hasProfile && gym.coach.client != nil { await gym.coach.peek(profile: gym.profileKey) }
        }
        .onChange(of: notifications.coachArrived) { _, _ in
            if gym.hasProfile && gym.coach.client != nil { Task { await gym.coach.loadToday(profile: gym.profileKey, quiet: true) } }
        }
        // Every good Tonal load (first open, pull to refresh, coming back online) saves new lifts to Apple Health.
        .onChange(of: gym.lastLoaded) { _, loaded in
            guard loaded != nil else { return }
            Task { await tonalHealth.sync(client: gym.client) }
            // A lift the watch recorded only in part becomes whole in Health.
            Task { await WholeLiftSync.shared.sync(client: gym.client, store: store) }
            // The watch's Lift complications: this week on the Tonal for the app's profile (the watch's rider).
            // Only the watch owner's week: the phone may be showing the other person's profile.
            if let summary = gym.summary, gym.rider == store.watchRider { store.sendLiftWeek(LiftWeek.make(summary, rider: gym.rider)) }
            // Earned app time: a finished lift banks its minutes under tension.
            Task { await earned.sync(gym: gym, rides: household.rides) }
        }
        .onReceive(NotificationCenter.default.publisher(for: WholeLiftSync.changed).receive(on: DispatchQueue.main)) { _ in
            Task { try? await tonalHealth.removeReplaced() }
        }
        .onChange(of: household.revoked) { _, cutoff in
            if cutoff != nil { store.sendConfiguration() }
        }
        // A finished bike ride banks its miles.
        .onChange(of: household.updated) { _, updated in
            guard updated != nil, gym.hasProfile else { return }
            store.sendStandings()
            Task {
                await earned.sync(gym: gym, rides: household.rides)
                await health.sync(rides: household.rides, owner: store.rider)
            }
        }
        // This iPhone counted its owner's calories: the race moves without another trip to iCloud.
        .onChange(of: calories.totals) { _, totals in
            household.merge(totals)
            store.sendStandings()
        }
        // Partner codes from a lock screen open the Screen Time tab.
        .onChange(of: earned.wantsCode, initial: true) { _, wants in if wants { tab = .time } }
        .onChange(of: store.watchOwner) { _, wearer in
            guard let wearer else { return }
            store.sendStandings()
            if gym.rider == wearer, let summary = gym.summary {
                store.sendLiftWeek(LiftWeek.make(summary, rider: wearer))
            }
        }
        .onChange(of: store.rider) { _, rider in
            arcade.rider = rider
            if !rider.isAssigned { finished = nil; coachOpen = false }
        }
    }

    var body: some View {
        synchronizedPages
        .background(PeopleWindow().accessibilityHidden(true))
        // A bike-game alert was tapped: this iPhone becomes the controller (pairing first, if it never has been).
        .onChange(of: notifications.openControllerRequests) { _, _ in if !showingPicker { arcade.openController() } }
        .onChange(of: arcade.presented) { _, open in notifications.controllerOpen = open }
        .onChange(of: notifications.openHouseholdRequests) { _, _ in
            tab = .home
            Task { await household.refresh() }
        }
        .onChange(of: notifications.refreshRequests) { _, _ in
            Task { await household.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            if gym.client == nil { Task { await gym.becameActive() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            guard scenePhase == .active, gym.hasProfile else { return }
            Task { await gym.becameActive() }
            Task { await household.becameActive() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                notifications.becameActive()
                WatchWorkoutStarter.shared.awake()
                Task { await gym.becameActive() }
                if gym.hasProfile, gym.coach.client != nil { Task { await gym.coach.peek(profile: gym.profileKey) } }
                if gym.hasProfile { Task { await household.becameActive() } }
                Task { await calories.count(atMost: 60) }
                earned.becameActive()
                Task { await earned.sync(gym: gym, rides: household.rides) }
            }
            if phase != .active { WatchWorkoutStarter.shared.pauseServer() }
            arcade.scenePhaseChanged(phase)
        }
        .alert("Couldn’t complete that", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
        } message: { Text(store.error ?? "") }
    }

    /// A tap on the coach's morning note: The coach's sheet, over whichever tab is showing (the picker first, if it's up).
    private func openCoachIfAsked() {
        guard notifications.openCoach, !showingPicker, gym.coach.client != nil else { return }
        notifications.openCoach = false
        finished = nil
        showBrief = true
        coachOpen = true
    }

    /// A "Lift done" / "Ride done" tap: open its summary's page.
    private func openFinishedIfAsked() {
        guard !showingPicker, let id = notifications.openFinished else { return }
        notifications.openFinished = nil
        if let summary = WorkoutFinishedNotices.shared.summary(id), store.members.contains(summary.rider) { finished = summary }
    }

    /// `-demoFinished lift|ride|waiting` (PREVIEW build): the page a "Lift done" / "Ride done" tap opens, for simulator
    /// screenshots. Sample watch figures over the newest lift from the dev companion or the newest sample ride.
    private func openDemoFinished() async {
        guard let kind = Demo.value("demoFinished") else { return }
        try? await Task.sleep(for: .seconds(1))
        switch kind {
        case "lift":
            await gym.refresh()
            guard let lift = gym.history.first(where: { $0.start != nil }), let start = lift.start else { return }
            let end = lift.end ?? start.addingTimeInterval(lift.durationSec ?? 2400)
            finished = WorkoutSummary(id: UUID(), kind: .lift, rider: gym.rider, title: "Lift on the Tonal", started: start, ended: end,
                                      duration: end.timeIntervalSince(start), activeCalories: 286, averageHeart: 124, maxHeart: 163, healthSaved: true)
        case "ride":
            guard let ride = household.rides.first(where: { $0.interval != nil }), let interval = ride.interval else { return }
            finished = WorkoutSummary(id: UUID(), kind: .ride, rider: ride.rider, title: ride.title, started: interval.start, ended: interval.end,
                                      duration: interval.duration, activeCalories: ride.activeCalories, averageHeart: 141, maxHeart: 172,
                                      averageWatts: ride.averageWatts, bikeSession: BikeSession.hash(ride.id), healthSaved: true)
        default:
            let now = Date()
            finished = WorkoutSummary(id: UUID(), kind: .lift, rider: gym.rider, title: "Lift on the Tonal", started: now.addingTimeInterval(-2538),
                                      ended: now, duration: 2538, activeCalories: 286, averageHeart: 124, maxHeart: 163, healthSaved: true)
        }
    }

    private var tabs: some View {
        tabViews
            .environment(\.coachEntry, gym.coach.client == nil ? nil : CoachEntry(gym: gym, open: { showBrief = false; coachOpen = true }))
            .environment(\.ownPage, OwnPage(rider: store.rider, open: { tab = .profile }))
    }

    private var tabViews: some View {
        TabView(selection: $tab) {
            home
                .tabItem { GymTab.home.label }.tag(GymTab.home)
                .olderBottomBar(show: showsBar) { bar }
            LiftView(gym: gym)
                .tabItem { GymTab.lift.label }.tag(GymTab.lift)
                .olderBottomBar(show: showsBar) { bar }
            RideView(cloud: household, hasBike: gym.hasBike)
                .tabItem { GymTab.ride.label }.tag(GymTab.ride)
                .olderBottomBar(show: showsBar) { bar }
            ScreenTimeView(earned: earned, gym: gym, cloud: household)
                .tabItem { GymTab.time.label }.tag(GymTab.time)
                .olderBottomBar(show: showsBar) { bar }
            ProfileView(cloud: household, health: health, tonalHealth: tonalHealth, notifications: notifications, gym: gym,
                        switchProfile: { choosingProfile = true }, openTime: { tab = .time })
                .tabItem { GymTab.profile.label }.tag(GymTab.profile)
                .olderBottomBar(show: showsBar) { bar }
        }
        // Not on Screen Time itself, whose top says the same with bigger buttons (iOS 26.1 can hide it per tab).
        .modifier(GlassTabBar(show: showsBar) { bar })
    }

    @ViewBuilder private var home: some View {
        let page = HouseholdView(cloud: household, me: store.rider, gym: gym, earned: earned,
                                 openLift: { tab = .lift }, openRide: { tab = .ride }, connect: { connecting = true; choosingProfile = true })
        #if PREVIEW
        // `-demoKit` shows the shared pieces on one page instead.
        if Demo.value("demoKit") != nil { GymKitGallery(gym: gym, cloud: household) } else { page }
        #else
        page
        #endif
    }

    private var bar: some View {
        AppTimeBar(earned: earned, open: { tab = .time })
    }
}

/// iOS 26: the tab bar shrinks while scrolling down, and the bar rides above it as the tab view's bottom accessory
/// (Liquid Glass, folding into the tab bar when it shrinks), like Music's now-playing bar.
private struct GlassTabBar<Bar: View>: ViewModifier {
    let show: Bool
    @ViewBuilder var bar: Bar
    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabBarMinimizeBehavior(.onScrollDown).tabViewBottomAccessory(isEnabled: show) { bar }
        } else if #available(iOS 26.0, *) {
            if show {
                content.tabBarMinimizeBehavior(.onScrollDown).tabViewBottomAccessory { bar }
            } else {
                content.tabBarMinimizeBehavior(.onScrollDown)
            }
        } else {
            content
        }
    }
}

private extension View {
    /// Before iOS 26 there's no bottom accessory: the bar floats over each tab's content instead.
    @ViewBuilder func olderBottomBar<Bar: View>(show: Bool, @ViewBuilder _ bar: () -> Bar) -> some View {
        if #available(iOS 26.0, *) {
            self
        } else {
            safeAreaInset(edge: .bottom, spacing: 0) {
                if show {
                    bar().padding(.horizontal, 8).frame(minHeight: 48)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.horizontal, 12).padding(.bottom, 6)
                }
            }
        }
    }
}
