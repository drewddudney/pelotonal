import CloudKit
import CryptoKit
import Foundation
import HealthKit
import RideCore

/// This phone owner's month on the red Move ring, for a race that goes by it (RideCore's MoveMonths): reads the month's
/// active calories from Apple Health and shares that one number with the riders of the home, through its server. Single
/// days, workouts and heart rate stay on the phone. A household this build came with, whose server has no race, shares it
/// as an Event record in the build's own iCloud container.
///
/// The owner is fixed when it's turned on, so switching the app to someone else's profile never counts this phone's
/// calories as theirs. Health wakes the app about once an hour for new calories; opening the app counts again.
@MainActor
final class CalorieShare: ObservableObject {
    static let shared = CalorieShare()

    enum State: Equatable {
        /// Not turned on on this iPhone.
        case off
        /// On, but Health has nothing to read: a new month's first minutes, or reading isn't allowed.
        case nothing
        /// Counted and shared.
        case shared
        /// Counted, but not with the others yet, and why. Tried again on the next count.
        case waiting(String)
    }
    @Published private(set) var state: State
    @Published private(set) var owner: Rider?
    /// Everything this phone knows about these months after a count: its own numbers and the other riders' newest.
    @Published private(set) var totals: [MoveMonths.Total] = []
    @Published private(set) var working = false

    private let reader = MoveReader()
    private let defaults = UserDefaults.standard
    private static let ownerKey = "calorie-share-owner"
    private var directory: HouseholdDirectory?
    private var requesting: Rider?
    private var lastCount = Date.distantPast
    private var again = false

    private init() {
        let owner = HouseholdDirectory.savedRider(Self.ownerKey)
        self.owner = owner
        state = owner == nil ? .off : .nothing
        // A Health wake can precede the first scene. Keep the old opt-in while the directory loads.
        checkSavedAccess()
    }

    /// At launch, in the background too, so Health can wake the app for new calories.
    func start() {
        guard owner != nil else { return }
        reader.observe { await CalorieShare.shared.count(atMost: 600) }
    }

    /// PhoneApp skips a still-loading directory. An explicit disconnect passes nil here.
    func configure(_ directory: HouseholdDirectory?) {
        self.directory = directory
        guard let id = (requesting ?? owner)?.id ?? defaults.string(forKey: Self.ownerKey) else { return }
        guard let rider = eligibleRider(id) else { turnOff(); return }
        // Their server may know the same person under another key now.
        if owner == rider, owner?.profileKey != rider.profileKey { owner = rider }
        // A locked phone may have hidden the saved directory when Health woke the app.
        if requesting == nil, owner == nil, HouseholdDirectory.savedRider(Self.ownerKey) == rider {
            owner = rider
            state = .nothing
            start()
        }
    }

    private func eligibleRider(_ id: String) -> Rider? {
        guard let rider = directory?.rider(id: id), rider.isAssigned else { return nil }
        return rider
    }

    // Account changes reach storage before the scene observer. A missing cache can be temporary.
    private func checkSavedAccess() {
        #if !PREVIEW
        if let known = HouseholdDirectory.cached() ?? HouseholdDirectory.disconnected() {
            configure(known)
        }
        #endif
    }

    // The working flag keeps a new opt-in from overlapping this one, even for the same rider.
    private func stillAllowed(_ rider: Rider) -> Bool {
        checkSavedAccess()
        return (requesting ?? owner) == rider
    }

    /// Asks Health for permission (its sheet shows once), then counts straight away.
    func turnOn(_ rider: Rider) async {
        guard !working, owner == nil || owner == rider, let rider = eligibleRider(rider.id) else { return }
        requesting = rider
        working = true
        await reader.request()
        working = false
        guard stillAllowed(rider) else { return }
        requesting = nil
        defaults.set(rider.rawValue, forKey: Self.ownerKey)
        owner = rider
        state = .nothing
        start()
        await count()
    }

    func turnOff() {
        requesting = nil
        again = false
        defaults.removeObject(forKey: Self.ownerKey)
        owner = nil
        totals = []
        state = .off
        reader.stop()
    }

    /// Counts the month and shares it. `atMost` leaves out a count that comes sooner than this many seconds after the last.
    func count(atMost seconds: TimeInterval = 0) async {
        guard let owner, Date().timeIntervalSince(lastCount) >= seconds, stillAllowed(owner) else { return }
        if working { again = true; return }
        working = true; defer { working = false }
        repeat {
            again = false
            lastCount = Date()
            await share(owner)
        } while again && self.owner == owner
    }

    private func share(_ owner: Rider) async {
        // Whole milliseconds, as every store of them keeps them, so a number compares equal to its own record.
        let now = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 * 1000).rounded() / 1000)
        let current = Challenges.YearMonth(containing: now), last = current.plusMonths(-1)
        let place = await place()
        guard stillAllowed(owner) else { return }
        guard let place else { state = .waiting("Will sync when your gym answers"); return }
        let seen = await place.totals()
        guard stillAllowed(owner) else { return }
        totals = MoveMonths(totals + (seen ?? [])).totals
        let known = MoveMonths(totals), race = place.race
        // Nobody is asked for a month that doesn't go by the Move ring, and none is sent.
        var months = race.rule(in: current).counts == .move ? [current.description] : []
        // The month that just ended needs one more count, taken once the Watch has handed everything over. That one decides
        // the month and is never written twice, so it waits until it's known what's already there.
        if seen != nil, race.rule(in: last).counts == .move, known.total(owner, in: last.description)?.isFinal != true {
            months.insert(last.description, at: 0)
        }
        guard !months.isEmpty else {
            // The race went over to something else: no more waking up for it. Opening the app looks again.
            guard race.first(.move, from: current) != nil else { return reader.stop() }
            // It begins later. Whether Health can be read shows now already.
            if let reading = try? await reader.calories(in: current.description), stillAllowed(owner) { state = reading > 0 ? .shared : .nothing }
            return
        }
        var fresh: [MoveMonths.Total] = []
        do {
            for month in months {
                let reading = try await reader.calories(in: month)
                guard stillAllowed(owner) else { return }
                guard let calories = reading,
                      let total = MoveMonths.Total(rider: owner, month: month, calories: calories, read: now) else { continue }
                fresh.append(total)
            }
        } catch {
            return // Health can't be read while the phone is locked. The last count stands.
        }
        guard !fresh.isEmpty else {
            // A new month starts empty. On its first day last month's count is proof enough that Health can be read.
            let firstDay = now < Challenges.date(Challenges.startMs(current.firstDay)).addingTimeInterval(86_400)
            let before = known.total(owner, in: current.description) ?? (firstDay ? known.total(owner, in: last.description) : nil)
            state = before == nil ? .nothing : .shared
            return
        }
        // Only confirmed uploads advance the shared timestamp. Frequent unchanged counts must still
        // be sent again after an hour. If the second upload fails, keep the first one's receipt.
        var confirmed: [MoveMonths.Total] = []
        defer {
            if !confirmed.isEmpty, stillAllowed(owner) {
                totals = MoveMonths(totals + confirmed).totals
            }
        }
        do {
            for total in fresh where Self.isNews(total, after: known.total(owner, in: total.month)) {
                let kept = try await place.save(total, self)
                guard stillAllowed(owner) else { return }
                if kept { confirmed.append(total) }
            }
            state = .shared
            // The household this build came with hears of it through its own iCloud, wherever the months are.
            if directory?.isOwn == true, let database = HouseholdCloud.database, let mine = confirmed.last,
               let alert = known.overtaking(mine, riders: race.racers(in: owner.pair), race: race) {
                await announce(alert, by: owner, at: now, in: database)
            }
        } catch {
            guard stillAllowed(owner) else { return }
            state = .waiting(place.note(for: error, owner))
        }
    }

    /// Worth a write: another number, the month's final count, or the same number an hour on (so it doesn't look stale).
    private static func isNews(_ total: MoveMonths.Total, after shared: MoveMonths.Total?) -> Bool {
        guard let shared else { return true }
        guard total.read > shared.read else { return false }
        return total.calories != shared.calories || total.isFinal != shared.isFinal || total.read.timeIntervalSince(shared.read) >= 3600
    }

    // MARK: Where it goes

    /// Where this home keeps its riders' months, and the race's rules as they are there.
    private enum Place {
        case server(HomeGymClient, CompanionRides)
        case cloud(CKDatabase, RaceRules)
        #if PREVIEW
        case nowhere(RaceRules)
        #endif

        var race: RaceRules {
            switch self {
            case .server(_, let answer): return answer.settings.race
            case .cloud(_, let race): return race
            #if PREVIEW
            case .nowhere(let race): return race
            #endif
            }
        }
        /// Everybody's months there; nil when they can't be read now.
        func totals() async -> [MoveMonths.Total]? {
            switch self {
            case .server(_, let answer): return answer.settings.move.totals
            case .cloud(let database, _): return try? await HouseholdCloud.fetchMoveMonths(database)
            #if PREVIEW
            case .nowhere: return []
            #endif
            }
        }
        /// False when the server had no use for it.
        @MainActor func save(_ total: MoveMonths.Total, _ share: CalorieShare) async throws -> Bool {
            switch self {
            case .server(let client, _): return try await client.share(total)
            case .cloud(let database, _): try await share.save(total, in: database)
            #if PREVIEW
            case .nowhere: break
            #endif
            }
            return true
        }
        @MainActor func note(for error: Error, _ owner: Rider) -> String {
            switch self {
            case .server:
                guard let problem = error as? HomeGymError else { return "Will sync when your gym answers" }
                if problem.isDenied { return "This account may not send \(owner.name)’s calories" }
                return problem.status.map { 400..<500 ~= $0 } == true ? "Your gym didn’t take it" : "Will sync when your gym answers"
            default: return RiderPhotos.note(for: error)
            }
        }
    }

    /// Nil while the home can't be asked.
    private func place() async -> Place? {
        guard let directory else { return nil }
        #if PREVIEW
        if let made = HouseholdCloud.demoRace(directory.riders) { return .nowhere(made) }
        #endif
        var answer: CompanionRides?
        if !directory.ridesFromCloud, let client = PhoneStore.shared.gymSession?.client {
            guard let now = try? await client.race(for: directory) else { return nil }
            if now.raceIsShared { return .server(client, now) }
            answer = now
        }
        // Only a household this build came with has months in iCloud, for as long as its server says nothing about a race.
        if directory.isOwn, answer?.settings.race.isOn ?? directory.ownRace.isOn, let database = HouseholdCloud.database { return .cloud(database, directory.ownRace) }
        guard let answer, let client = PhoneStore.shared.gymSession?.client else { return nil }
        return .server(client, answer)
    }

    // MARK: iCloud

    /// One record per rider, month and iCloud account, updated in place: only its creator may change it.
    private func save(_ total: MoveMonths.Total, in database: CKDatabase) async throws {
        guard let user = try await HouseholdCloud.container?.userRecordID() else { return }
        let digest = SHA256.hash(data: Data(user.recordName.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        try await write("calories-\(total.month)-\(total.rider.rawValue)-\(digest)", kind: MoveMonths.eventKind, rider: total.rider,
                        title: total.month, body: String(total.calories), at: total.read, policy: .allKeys, in: database)
    }

    /// "Sam takes the lead", for everyone who asked for lead alerts. The name is the day's, so a second try is refused.
    private func announce(_ alert: (id: String, title: String, body: String), by rider: Rider, at date: Date, in database: CKDatabase) async {
        try? await write(alert.id, kind: "lead", rider: rider, title: alert.title, body: alert.body, at: date,
                         policy: .ifServerRecordUnchanged, in: database)
    }

    private func write(_ name: String, kind: String, rider: Rider, title: String, body: String, at date: Date,
                       policy: CKModifyRecordsOperation.RecordSavePolicy, in database: CKDatabase) async throws {
        // The account lookup may have finished after the owner turned sharing off.
        guard stillAllowed(rider) else { return }
        let record = CKRecord(recordType: "Event", recordID: CKRecord.ID(recordName: name))
        record["kind"] = kind
        record["rider"] = rider.rawValue
        record["title"] = title
        record["body"] = body
        record["at"] = date
        record["rideId"] = ""
        let result = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: policy, atomically: false)
        guard let saved = result.saveResults[record.recordID] else { throw URLError(.badServerResponse) }
        _ = try saved.get()
    }
}

#if PREVIEW
/// The preview build may not open Apple Health, so its iPhone has counted a made-up month. `-demoCaloriesDenied` is Health
/// with nothing to read.
private final class MoveReader {
    func request() async {}
    func calories(in month: String) async throws -> Int64? {
        ProcessInfo.processInfo.arguments.contains("-demoCaloriesDenied") ? nil : 9_925
    }
    func observe(_ changed: @escaping @Sendable () async -> Void) {}
    func stop() {}
}
#else
/// Active calories from Apple Health: the Activity rings' own daily numbers, which count each calorie once however many
/// devices and apps recorded it.
private final class MoveReader {
    private let store = HKHealthStore()
    private let energy = HKQuantityType(.activeEnergyBurned)
    private var observer: HKObserverQuery?

    /// Shows Health's sheet for the rings and active energy (once; after that it returns at once). Health never says
    /// whether reading was allowed: a month without calories looks the same as "no".
    func request() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        try? await store.requestAuthorization(toShare: [], read: [energy, HKObjectType.activitySummaryType()])
    }

    /// The month's calories so far ("2027-01"), nil when Health shows none. Throws when Health can't be read right now.
    func calories(in month: String) async throws -> Int64? {
        guard HKHealthStore.isHealthDataAvailable(), let month = Challenges.YearMonth(month) else { return nil }
        // The rings go by the date on the wearer's wrist, so days are asked for by name, not by the moment they began.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        guard let first = calendar.date(from: DateComponents(year: month.year, month: month.month, day: 1)),
              let next = calendar.date(byAdding: .month, value: 1, to: first),
              let final = calendar.date(byAdding: .day, value: -1, to: next) else { return nil }
        func day(_ date: Date) -> DateComponents {
            var parts = calendar.dateComponents([.era, .year, .month, .day], from: date)
            parts.calendar = calendar
            return parts
        }
        let days = try await HKActivitySummaryQueryDescriptor(
            predicate: HKQuery.predicate(forActivitySummariesBetweenStart: day(first), end: day(final))).result(for: store)
        let rings = days.reduce(0) { $0 + $1.activeEnergyBurned.doubleValue(for: .kilocalorie()) }
        if rings >= 1 { return Int64(rings.rounded()) }
        // No rings (never set up, or only active energy was allowed): Health's own merged total.
        do {
            let span = HKQuery.predicateForSamples(withStart: first, end: next, options: .strictStartDate)
            let sum = try await HKStatisticsQueryDescriptor(predicate: .quantitySample(type: energy, predicate: span), options: .cumulativeSum)
                .result(for: store)?.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? 0
            return sum >= 1 ? Int64(sum.rounded()) : nil
        } catch let error as HKError where error.code == .errorNoData {
            return nil
        }
    }

    /// Calls `changed` whenever Health has new active calories, waking the app about once an hour in the background.
    func observe(_ changed: @escaping @Sendable () async -> Void) {
        guard HKHealthStore.isHealthDataAvailable(), observer == nil else { return }
        let query = HKObserverQuery(sampleType: energy, predicate: nil) { _, finished, _ in
            Task {
                await changed()
                finished()
            }
        }
        observer = query
        store.execute(query)
        store.enableBackgroundDelivery(for: energy, frequency: .hourly) { _, _ in }
    }

    func stop() {
        if let observer { store.stop(observer) }
        observer = nil
        store.disableBackgroundDelivery(for: energy) { _, _ in }
    }
}
#endif
