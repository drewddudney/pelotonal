#if DEBUG
import GymCore
import SwiftUI

/// Opens a page right at launch, for pictures from the simulator. Not in a release build.
///
///     simctl launch <device> org.homegym.phone -start demo -tab lift -page builder -at bottom
@MainActor
enum DebugStart {
    private static func word(_ name: String) -> String? { UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[name] as? String }
    private static var taken: Set<String> = []

    static var tab: Tab? { word("tab").flatMap(Tab.init) }
    static var anchor: UnitPoint? { word("at") == "bottom" ? .bottom : word("at") == "middle" ? .center : nil }
    static var isFilled: Bool { word("filled") != nil }
    static var isSaved: Bool { word("save") != nil }
    /// `-address … -key …` are typed into the connect page and tried.
    static var typed: (String, String)? { word("address").flatMap { address in word("key").map { (address, $0) } } }

    /// Once for each launch.
    static func takes(_ page: String) -> Bool { word("page") == page && taken.insert(page).inserted }

    /// `-page friends`, and `add-friend` or `sharing` for what opens on it.
    static var opensFriends: Bool { takes("friends") || ["add-friend", "sharing"].contains(word("page")) }

    static func run(_ session: Session) async {
        switch word("start") {
        case "demo": await session.startDemo()
        case "welcome": session.leave()
        default: break
        }
        if let name = word("person"), let store = session.store, let person = store.household.people.first(where: { $0.name == name }) { await store.show(person) }
    }

    static func liftPlace(_ store: GymStore) -> Place? {
        guard !store.lifting.lifts.isEmpty else { return nil }
        if takes("lift") { return store.lifting.lifts.first.map(Place.lift) }
        if takes("lifts") { return .lifts }
        if takes("movements") { return .movements }
        if takes("movement") { return store.lifting.summary?.dashboard.lifts?.first.map { .movement(id: $0.movementId, name: $0.name) } }
        if takes("workout") { return store.lifting.workouts?.first.map(Place.workout) }
        if takes("workouts") { return .workouts }
        return nil
    }
    static func ridePlace(_ store: GymStore) -> Place? {
        guard store.updated != nil else { return nil }
        if takes("ride") { return store.book?.rides(of: store.person.key).first.map(Place.ride) }
        if takes("rides") { return .rides }
        if takes("challenges") { return .challenges }
        return nil
    }
    static func draft(_ store: GymStore) -> WorkoutDraft {
        let moves = store.movements.filter { $0.isPlannable && $0.onMachine }
        guard moves.count > 3 else { return WorkoutDraft() }
        var first = WorkoutDraft.Item(moves[0])
        first.set(.warmUp, true)
        return WorkoutDraft(title: "Thursday", blocks: [.init(items: [first, .init(moves[1])]), .init(rounds: 2, restSec: 45, items: [.init(moves[3])])])
    }
}
#endif
