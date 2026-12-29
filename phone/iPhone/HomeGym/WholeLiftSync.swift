import Foundation
import RideCore

/// Tells the watch how long a lift really was, once the home server has it: the watch then puts the whole lift in Health
/// where it recorded only a part (`WholeLift`, the watch's `LiftHealth`). Runs after every good Tonal load.
@MainActor
final class WholeLiftSync {
    static let shared = WholeLiftSync()
    /// Posted when Health has a lift whole that it had only in part.
    static let changed = Notification.Name("WholeLiftSync.changed")
    private let defaults = UserDefaults.standard
    private static let doneKey = "whole-lifts-done", kcalKey = "whole-lifts-kcal"
    private var known: [String: WholeLift] = [:]       // read already, waiting for the watch's answer
    private var busy = false

    /// Calories of the whole lift where the server only knows the part the watch measured.
    static func kcal(_ lift: String) -> Double? { (UserDefaults.standard.dictionary(forKey: kcalKey) as? [String: Double])?[lift] }

    /// Lifts the watch replaced its part of.
    static var replaced: [String] { Array((UserDefaults.standard.dictionary(forKey: kcalKey) ?? [:]).keys) }

    func sync(client: HomeGymClient?, store: PhoneStore) async {
        let wearer = store.watchRider
        guard !busy, let client, wearer.isAssigned else { return }
        busy = true
        defer { busy = false }
        let done = Set(defaults.stringArray(forKey: Self.doneKey) ?? []), now = Date(), key = HomeGymStore.key(wearer)
        guard let recent = try? await client.activities(profile: key, limit: 12, offset: 0).items else { return }
        var lifts: [WholeLift] = []
        for lift in recent where !done.contains(lift.id) {
            guard let end = lift.end, now.timeIntervalSince(end) < WholeLift.lookBack else { continue }
            if known[lift.id]?.rider != wearer {
                guard let detail = try? await client.activity(profile: key, id: lift.id) else { continue }
                known[lift.id] = WholeLift.from(lift, detail: detail, rider: wearer, now: now)
            }
            if let whole = known[lift.id] { lifts.append(whole) }
        }
        guard !lifts.isEmpty, store.watchRider == wearer else { return }
        store.sendWholeLifts(lifts)
        // The watch may be on its charger for the night, or its app too old to know of this: then it is done from here.
        let first = lifts.filter { asked[$0.id] == nil }
        for lift in first { asked[lift.id] = now }
        let waited = lifts.filter { now.timeIntervalSince(asked[$0.id] ?? now) >= Self.patience }
        if !waited.isEmpty { await complete(waited) }
        guard !first.isEmpty else { return }
        Task {
            try? await Task.sleep(for: .seconds(Self.patience))
            let done = Set(defaults.stringArray(forKey: Self.doneKey) ?? [])
            await complete(first.filter { !done.contains($0.id) })
        }
    }
    /// The watch has this long to answer, seconds.
    private static let patience: TimeInterval = 45
    private var asked: [String: Date] = [:]

    private func complete(_ lifts: [WholeLift]) async {
        // The Preview app isn't signed for Health: only asking it what this app wrote would end the app.
        #if !PREVIEW
        var answers: [WholeLift.Done] = []
        for lift in lifts {
            switch try? await LiftHealth.shared.complete(lift, usual: nil) {
            case .whole: answers.append(.init(id: lift.id, kcal: nil))
            case .replaced(let kcal): answers.append(.init(id: lift.id, kcal: kcal ?? 0))
            case .some(.none), nil: continue
            }
        }
        if let data = try? JSONEncoder().encode(answers), !answers.isEmpty { received(data) }
        #endif
    }

    /// The watch's answer: these lifts are whole in Health now.
    func received(_ data: Data) {
        guard let answers = try? JSONDecoder().decode([WholeLift.Done].self, from: data) else { return }
        var done = defaults.stringArray(forKey: Self.doneKey) ?? []
        var kcal = defaults.dictionary(forKey: Self.kcalKey) as? [String: Double] ?? [:]
        for answer in answers where !answer.id.isEmpty {
            if !done.contains(answer.id) { done.append(answer.id) }
            if let value = answer.kcal { kcal[answer.id] = value }
        }
        done = Array(done.suffix(100))
        defaults.set(done, forKey: Self.doneKey)
        defaults.set(kcal.filter { done.contains($0.key) }, forKey: Self.kcalKey)
        if answers.contains(where: { $0.kcal != nil }) { NotificationCenter.default.post(name: Self.changed, object: nil) }
    }
}
