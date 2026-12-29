import Foundation
import HealthKit
import RideCore
import WatchConnectivity
import WidgetKit

/// WCSession callbacks arrive on a private queue. Hand off only decoded data
/// and apply every profile decision on the same queue as workout transitions.
final class WatchConnection: NSObject, WCSessionDelegate {
    private weak var workout: WorkoutManager?
    private let session = WCSession.default
    private var waiting: (activity: HKWorkoutConfiguration, until: Date)?
    private var lastHandled: UUID?
    private var asking = false

    init(workout: WorkoutManager) {
        self.workout = workout
        super.init()
        session.delegate = self
        session.activate()
    }

    /// A Watch choice is an explicit assignment. The last one replaces older
    /// undelivered choices. A live message also updates a nearby phone now.
    func report(_ selection: WatchProfile.Selection) {
        guard session.activationState == .activated,
              let data = try? JSONEncoder().encode(selection) else { return }
        let info = [WatchProfile.selectionKey: data]
        guard session.applicationContext[WatchProfile.selectionKey] as? Data != data else { return }
        try? session.updateApplicationContext(info)
        if session.isReachable { session.sendMessage(info, replyHandler: nil) }
    }

    /// HealthKit can open the app before WCSession activates. Wait for a
    /// matching, unexpired request from the phone, in either delivery order.
    func opened(_ activity: HKWorkoutConfiguration) {
        guard activity.activityType == .cycling || activity.activityType == .traditionalStrengthTraining else { return }
        waiting = (activity, Date().addingTimeInterval(WatchLaunch.lifetime))
        if session.activationState == .activated { receive(session.receivedApplicationContext) }
    }

    private func receive(_ context: [String: Any], canAsk: Bool = true) {
        guard let workout else { return }
        workout.apply(context, launchOnly: !canAsk)
        if let choice = workout.watchProfile?.selection { report(choice) }
        guard let waiting else { return }
        guard Date() < waiting.until else { self.waiting = nil; return }
        let sport: WatchLaunch.Sport = waiting.activity.activityType == .cycling ? .cycling : .strength
        if let data = context[WatchLaunch.contextKey] as? Data,
           let request = try? JSONDecoder().decode(WatchLaunch.self, from: data),
           let profile = workout.watchProfile, request.id != lastHandled,
           request.matches(profile, sport: sport, at: Date()) {
            lastHandled = request.id
            self.waiting = nil
            workout.acceptPhoneStart(waiting.activity, request: request)
            return
        }
        // The context transfer can trail the launch. A direct reply avoids
        // relying on the phone's screen being awake or on a timer.
        guard canAsk, session.isReachable, !asking else { return }
        asking = true
        session.sendMessage([WatchLaunch.queryKey: true]) { [weak self] reply in
            DispatchQueue.main.async {
                self?.asking = false
                self?.receive(reply, canAsk: false)
            }
        } errorHandler: { [weak self] _ in DispatchQueue.main.async { self?.asking = false } }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        guard state == .activated else { return }
        DispatchQueue.main.async { self.receive(session.receivedApplicationContext) }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            if session.isReachable && self.waiting != nil { self.receive(session.receivedApplicationContext) }
        }
    }

    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        DispatchQueue.main.async { self.receive(context) }
    }

    func session(_ session: WCSession, didReceiveUserInfo info: [String: Any]) {
        DispatchQueue.main.async {
            guard let workout = self.workout, let profile = workout.watchProfile else { return }
            if let data = info[WidgetSnapshot.storageKey] as? Data,
               let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data),
               snapshot.updated > WidgetSnapshot.revokedBefore(profile.directory.scope),
               snapshot.me == profile.owner, Set(snapshot.riders.map(\.rider)) == Set(profile.directory.riders) {
                if snapshot.saveIfNewer() { WidgetCenter.shared.reloadAllTimelines() }
            } else if let data = info["liftWeek"] as? Data, let week = try? JSONDecoder().decode(LiftWeek.self, from: data),
                      week.rider == profile.owner {
                if week.save(to: UserDefaults(suiteName: WidgetSnapshot.appGroup)) {
                    WidgetCenter.shared.reloadTimelines(ofKind: LiveRide.liftKind)
                    WeekReader.refresh(rider: week.rider)
                }
            } else if let data = info[WholeLift.messageKey] as? Data { workout.completeLifts(data) } else { workout.receiveTonalEnd(info) }
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        DispatchQueue.main.async {
            if let data = message[WholeLift.messageKey] as? Data { self.workout?.completeLifts(data) } else { self.workout?.receiveTonalEnd(message) }
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                 replyHandler: @escaping ([String: Any]) -> Void) {
        DispatchQueue.main.async {
            guard message["requestHistory"] as? Bool == true, let workout = self.workout else { replyHandler([:]); return }
            let members = Set(workout.members)
            let history = workout.loadHistory().filter { members.contains($0.rider) }
            if let data = try? JSONEncoder().encode(Array(history.prefix(200))) { replyHandler(["records": data]) }
            else { replyHandler([:]) }
        }
    }
}
