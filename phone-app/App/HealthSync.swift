import Foundation
import GymCore
import HealthKit

/// Saves one person's finished lifts and rides in this phone's Apple Health. What may go in is decided by HealthExport.
@MainActor @Observable
final class HealthSync {
    struct Settings: Codable, Equatable {
        /// The server and the person. Looking at somebody else in the app never puts their workouts here.
        let gym: String
        let person: String
        let name: String
        let since: Date?
        /// Saved or left out for good. Nothing here is asked for again.
        var handled: Set<String> = []
    }

    private(set) var settings: Settings? {
        didSet { UserDefaults.standard.set(settings.flatMap { try? JSONEncoder().encode($0) }, forKey: "health") }
    }
    private(set) var status = ""
    private var isBusy = false
    private let health = HKHealthStore()
    private let energy = HKQuantityType(.activeEnergyBurned), distance = HKQuantityType(.distanceCycling)
    private var types: Set<HKSampleType> { [.workoutType(), energy, distance] }

    init() {
        settings = UserDefaults.standard.data(forKey: "health").flatMap { try? JSONDecoder().decode(Settings.self, from: $0) }
        if settings != nil { status = "Not yet" }
    }

    func turnOn(_ person: Person, since: Date?, _ store: GymStore) async {
        guard HKHealthStore.isHealthDataAvailable() else { status = "This device has no Apple Health."; return }
        do { try await health.requestAuthorization(toShare: types, read: [.workoutType()]) } catch { status = error.localizedDescription; return }
        guard isAllowed else { status = "Allow \(appName) to save workouts: Settings, Apps, Health, Data Access & Devices."; return }
        status = "Reading…"
        settings = Settings(gym: store.address.folderName, person: person.key, name: person.name, since: since)
        await sync(store)
    }

    func turnOff() { settings = nil; status = "" }

    /// Nil when it is off, or on for a server this phone no longer uses.
    func settings(for store: GymStore) -> Settings? { settings.flatMap { $0.gym == store.address.folderName ? $0 : nil } }

    private var isAllowed: Bool { health.authorizationStatus(for: .workoutType()) == .sharingAuthorized }

    private enum Workout {
        case lift(GymActivity), ride(Ride)
        var span: DateInterval? {
            switch self {
            case .lift(let lift): return HealthExport.span(lift)
            case .ride(let ride): return HealthExport.span(ride)
            }
        }
        func id(_ person: String) -> String {
            switch self {
            case .lift(let lift): return HealthExport.id(lift: lift.id, of: person)
            case .ride(let ride): return HealthExport.id(ride: ride.id, of: person)
            }
        }
    }

    /// Runs after every good answer of the server. It stops quietly when something is missing and goes on next time.
    func sync(_ store: GymStore) async {
        guard !isBusy, !store.isDemo, let settings = settings(for: store), isAllowed else { return }
        isBusy = true
        defer { isBusy = false }
        let person = settings.person
        do {
            let lifts = try await newLifts(of: settings, store)
            let rides = store.book?.rides(of: person) ?? []
            let open = (lifts.map(Workout.lift) + rides.map(Workout.ride)).filter { workout in
                guard let span = workout.span else { return false }
                return !settings.handled.contains(workout.id(person)) && span.end >= settings.since ?? .distantPast
            }
            // A watch needs a while to bring its own workout to the phone, and that one is better: it has the heart rate.
            let until = Date().addingTimeInterval(-3600)
            let ready = open.filter { $0.span!.end <= until }
            guard let first = ready.compactMap(\.span?.start).min() else { return finish(0, settings) }

            let known = try await workouts(from: first.addingTimeInterval(-21_600))
            let own = Set(known.compactMap { $0.metadata?[HKMetadataKeySyncIdentifier] as? String })
            let others = known.filter { workout in (workout.metadata?[HKMetadataKeySyncIdentifier] as? String).map { !$0.hasPrefix("org.homegym.") } ?? true }
            let waiting = HealthExport.waiting(ready, span: \.span, isSaved: { own.contains($0.id(person)) },
                                               existing: others.map { DateInterval(start: $0.startDate, end: $0.endDate) }, now: until)
            for (index, workout) in waiting.enumerated() {
                let item: HealthExport.Item?
                switch workout {
                case .lift(let lift): item = HealthExport.item(try await store.ask { try await $0.activity(person, id: lift.id) }, of: person)
                case .ride(let ride): item = HealthExport.item(ride)
                }
                // Turned off, or on for somebody else, while the server was answering.
                guard self.settings?.gym == settings.gym, self.settings?.person == person else { return }
                if let item { try await save(item) }
                self.settings?.handled.insert(workout.id(person))
                status = "Saving \(index + 1) of \(waiting.count)"
            }
            self.settings?.handled.formUnion(ready.map { $0.id(person) })
            finish(waiting.count, settings)
        } catch is CancellationError {
        } catch {
            status = "Stopped: \(error.localizedDescription) It goes on next time."
        }
    }

    private func finish(_ count: Int, _ settings: Settings) {
        guard self.settings != nil else { return }
        let time = Date().formatted(date: .abbreviated, time: .shortened)
        status = count > 0 ? "Saved \(Words.count(count, "workout")), \(time)" : "Nothing new, \(time)"
    }

    /// Pages back until everything on one was dealt with before.
    private func newLifts(of settings: Settings, _ store: GymStore) async throws -> [GymActivity] {
        var lifts: [GymActivity] = []
        while true {
            let offset = lifts.count, page = try await store.ask { try await $0.activities(settings.person, limit: 100, offset: offset) }
            lifts += page.items
            let isOld = page.items.allSatisfy { lift in
                settings.handled.contains(HealthExport.id(lift: lift.id, of: settings.person)) || (lift.end ?? .distantPast) < settings.since ?? .distantPast
            }
            if page.items.isEmpty || isOld || lifts.count >= page.total ?? 0 { return lifts }
        }
    }

    private func workouts(from start: Date) async throws -> [HKWorkout] {
        let query = HKSampleQueryDescriptor(predicates: [.workout(HKQuery.predicateForSamples(withStart: start, end: nil))], sortDescriptors: [])
        return try await query.result(for: health)
    }

    private func save(_ item: HealthExport.Item) async throws {
        let kind = HKWorkoutConfiguration()
        kind.activityType = item.kind == .lift ? .traditionalStrengthTraining : .cycling
        kind.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: health, configuration: kind, device: nil)
        try await builder.beginCollection(at: item.span.start)
        var samples: [HKSample] = []
        func add(_ type: HKQuantityType, _ value: Double?, _ unit: HKUnit) {
            guard let value, health.authorizationStatus(for: type) == .sharingAuthorized else { return }
            samples.append(HKQuantitySample(type: type, quantity: HKQuantity(unit: unit, doubleValue: value), start: item.span.start, end: item.span.end))
        }
        add(energy, item.calories, .kilocalorie())
        if item.kind == .ride { add(distance, item.meters, .meter()) }
        if !samples.isEmpty { try await builder.addSamples(samples) }
        var words: [String: Any] = [HKMetadataKeyIndoorWorkout: true, HKMetadataKeyWorkoutBrandName: item.title,
                                    HKMetadataKeySyncIdentifier: item.id, HKMetadataKeySyncVersion: 1]
        words["AverageHeartRate"] = item.averageHeart
        words["HighestHeartRate"] = item.maxHeart
        words["PoundsLifted"] = item.pounds
        try await builder.addMetadata(words)
        try await builder.endCollection(at: item.span.end)
        _ = try await builder.finishWorkout()
    }

    /// Everything this app ever put into Health. Other apps' entries can't be touched from here.
    func removeAll() async {
        turnOff()
        guard HKHealthStore.isHealthDataAvailable(), isAllowed else { status = "There is nothing this app may remove."; return }
        do {
            var count = 0
            for type in [.workoutType(), energy, distance] as [HKSampleType] {
                let removed = try await health.deleteObjects(of: type, predicate: HKQuery.predicateForObjects(from: .default()))
                if type == .workoutType() { count = removed }
            }
            status = "Removed \(Words.count(count, "workout"))."
        } catch let error as HKError where error.code == .errorNoData { status = "Nothing was left to remove." }
        catch { status = error.localizedDescription }
    }
}
