import GymCore
import SwiftUI

@main
struct HomeGymApp: App {
    @State private var session = Session()
    @State private var health = HealthSync()
    @AppStorage("look") private var look = Look.system

    var body: some Scene {
        WindowGroup {
            Root()
                .environment(session)
                .environment(health)
                .tint(Theme.accent)
                .preferredColorScheme(look.scheme)
        }
    }
}

/// The app's name. It is set in App.xcconfig and nowhere else.
let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Gym"

enum Look: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: Self { self }
    var title: String {
        switch self {
        case .system: return "Like this phone"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

private struct Root: View {
    @Environment(Session.self) private var session

    var body: some View {
        Group {
            if let store = session.store {
                Tabs().environment(store).id(ObjectIdentifier(store))
            } else if session.login != nil {
                OpeningView()
            } else {
                WelcomeView()
            }
        }
        .task {
            await session.open()
            #if DEBUG
            await DebugStart.run(session)
            #endif
        }
    }
}

enum Tab: String, Hashable { case home, lift, ride, profile }

/// The pages behind the tabs. Every tab can open every one of them.
enum Place: Hashable {
    case lift(GymActivity), lifts
    case movement(id: String, name: String), movements
    case workout(GymCustomWorkout), workouts
    case ride(Ride), rides, challenges
    case friends, health
}

private struct Tabs: View {
    @Environment(GymStore.self) private var store
    @Environment(HealthSync.self) private var health
    @Environment(\.scenePhase) private var phase
    @State private var tab = Tab.home

    var body: some View {
        TabView(selection: $tab) {
            HomeView(tab: $tab).tabItem { Label("Home", systemImage: "house") }.tag(Tab.home)
            LiftView().tabItem { Label("Lift", systemImage: "dumbbell") }.tag(Tab.lift)
            RideView().tabItem { Label("Ride", systemImage: "bicycle") }.tag(Tab.ride)
            ProfileView().tabItem { Label("Profile", systemImage: "person.crop.circle") }.tag(Tab.profile)
        }
        .modifier(SmallerTabBar())
        .task { await store.start() }
        .task { await store.keepTrying() }
        .task { await store.watchNetwork() }
        .onChange(of: phase) { _, phase in
            if phase == .active { Task { await store.refresh(ifOlderThan: 60) } }
        }
        .onChange(of: store.updated) {
            Task { await health.sync(store) }
        }
        #if DEBUG
        .onAppear { if let start = DebugStart.tab { tab = start } }
        #endif
    }
}

private struct SmallerTabBar: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { content.tabBarMinimizeBehavior(.onScrollDown) } else { content }
    }
}

extension View {
    /// What a tab's NavigationStack can open.
    func opensPlaces() -> some View {
        navigationDestination(for: Place.self) { place in
            switch place {
            case .lift(let lift): LiftPage(lift: lift)
            case .lifts: LiftHistory()
            case .movement(let id, let name): MovementPage(id: id, name: name)
            case .movements: MovementList()
            case .workout(let workout): WorkoutPage(workout: workout)
            case .workouts: WorkoutList()
            case .ride(let ride): RidePage(ride: ride)
            case .rides: RideHistory()
            case .challenges: ChallengesPage()
            case .friends: FriendsPage()
            case .health: HealthPage()
            }
        }
    }
}
