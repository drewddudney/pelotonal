import HealthKit
import RideCore

/// Read-only. Tapping Connect opts this profile in to Home, separately from exporting lifts or sharing race totals.
enum ActivityHealth {
    struct Snapshot {
        var workouts: [ActivityMix.Workout] = []
        var rings: HKActivitySummary?
        var steps: Double?
        var failed = false
    }

    static var available: Bool {
        #if PREVIEW
        false
        #else
        HKHealthStore.isHealthDataAvailable()
        #endif
    }

    static func request() async throws {
        let types: Set<HKObjectType> = [
            HKObjectType.workoutType(), HKObjectType.activitySummaryType(), HKQuantityType(.stepCount),
            HKQuantityType(.activeEnergyBurned), HKQuantityType(.distanceWalkingRunning),
            HKQuantityType(.distanceCycling), HKQuantityType(.distanceSwimming),
            HKQuantityType(.distanceWheelchair), HKQuantityType(.cyclingPower)
        ]
        try await HKHealthStore().requestAuthorization(toShare: [], read: types)
    }

    static func read(owner: Rider, since: Date, now: Date) async -> Snapshot {
        let store = HKHealthStore()
        var snapshot = Snapshot()
        let range = HKQuery.predicateForSamples(withStart: since, end: now, options: .strictStartDate)
        let workouts = HKSampleQueryDescriptor(predicates: [.workout(range)], sortDescriptors: [])
        do {
            let samples = try await workouts.result(for: store)
            snapshot.workouts = samples.compactMap { record($0, owner: owner) }
        } catch {
            snapshot.failed = true
        }
        // Apple's rings and steps use the phone's local day even when away from the gym.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let today = calendar.dateComponents([.calendar, .era, .year, .month, .day], from: now)
        let summary = HKActivitySummaryQueryDescriptor(predicate: HKQuery.predicateForActivitySummary(with: today))
        snapshot.rings = try? await summary.result(for: store).first
        let day = HKQuery.predicateForSamples(withStart: calendar.startOfDay(for: now), end: now, options: .strictStartDate)
        let steps = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(.stepCount), predicate: day),
                                                options: .cumulativeSum)
        snapshot.steps = try? await steps.result(for: store)?.sumQuantity()?.doubleValue(for: .count())
        return snapshot
    }

    private static func record(_ workout: HKWorkout, owner: Rider) -> ActivityMix.Workout? {
        let metadata = workout.metadata ?? [:]
        let lift = metadata[TonalHealthExport.activityKey] as? String
        let ride = metadata["RideTogetherRideID"] as? String
        var exportedID: String?
        if let key = lift ?? ride {
            guard let id = ActivityMix.machineID(from: key, scopedOwner: owner.isSeeded ? nil : owner.id) else { return nil }
            exportedID = (lift == nil ? "bike/" : "tonal/") + id
        }
        let kind = name(workout.workoutActivityType)
        let source = workout.sourceRevision.productType?.hasPrefix("Watch") == true ? "Watch" : workout.sourceRevision.source.name
        let title = metadata["HomeGymTitle"] as? String ?? metadata["RideTogetherTitle"] as? String ?? kind
        let calories = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
        let watts = workout.statistics(for: HKQuantityType(.cyclingPower))?.averageQuantity()?.doubleValue(for: .watt())
        return .init(id: "health/" + workout.uuid.uuidString, kind: kind, source: source, title: title,
                     start: workout.startDate, end: workout.endDate, seconds: workout.duration,
                     pounds: metadata["HomeGymVolumeLb"] as? Double, reps: metadata["HomeGymReps"] as? Double,
                     meters: workout.totalDistance?.doubleValue(for: .meter()), watts: watts, calories: calories,
                     exportedID: exportedID)
    }

    private static func name(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .traditionalStrengthTraining, .functionalStrengthTraining: "Strength"
        case .cycling: "Cycling"
        case .walking: "Walking"
        case .running: "Running"
        case .yoga: "Yoga"
        case .swimming: "Swimming"
        case .hiking: "Hiking"
        case .rowing: "Rowing"
        case .elliptical: "Elliptical"
        case .highIntensityIntervalTraining: "HIIT"
        case .pilates: "Pilates"
        case .coreTraining: "Core"
        case .stairClimbing, .stairs: "Stairs"
        case .mixedCardio, .mixedMetabolicCardioTraining: "Mixed cardio"
        case .tennis: "Tennis"
        case .pickleball: "Pickleball"
        case .snowboarding: "Snowboarding"
        case .downhillSkiing: "Skiing"
        case .crossCountrySkiing: "Cross-country skiing"
        case .americanFootball: "Football"
        case .archery: "Archery"
        case .australianFootball: "Australian football"
        case .badminton: "Badminton"
        case .barre: "Barre"
        case .baseball: "Baseball"
        case .basketball: "Basketball"
        case .bowling: "Bowling"
        case .boxing: "Boxing"
        case .cardioDance, .dance, .danceInspiredTraining, .socialDance: "Dance"
        case .climbing: "Climbing"
        case .cooldown: "Cooldown"
        case .cricket: "Cricket"
        case .crossTraining: "Cross training"
        case .curling: "Curling"
        case .discSports: "Disc sports"
        case .equestrianSports: "Equestrian"
        case .fencing: "Fencing"
        case .fishing: "Fishing"
        case .fitnessGaming: "Fitness gaming"
        case .flexibility: "Flexibility"
        case .golf: "Golf"
        case .gymnastics: "Gymnastics"
        case .handCycling: "Hand cycling"
        case .handball: "Handball"
        case .hockey: "Hockey"
        case .hunting: "Hunting"
        case .jumpRope: "Jump rope"
        case .kickboxing: "Kickboxing"
        case .lacrosse: "Lacrosse"
        case .martialArts: "Martial arts"
        case .mindAndBody: "Mind and body"
        case .paddleSports: "Paddling"
        case .play: "Play"
        case .preparationAndRecovery: "Recovery"
        case .racquetball: "Racquetball"
        case .rugby: "Rugby"
        case .sailing: "Sailing"
        case .skatingSports: "Skating"
        case .snowSports: "Snow sports"
        case .soccer: "Soccer"
        case .softball: "Softball"
        case .squash: "Squash"
        case .stepTraining: "Step training"
        case .surfingSports: "Surfing"
        case .swimBikeRun: "Multisport"
        case .tableTennis: "Table tennis"
        case .taiChi: "Tai chi"
        case .trackAndField: "Track and field"
        case .transition: "Transition"
        case .underwaterDiving: "Diving"
        case .volleyball: "Volleyball"
        case .waterFitness: "Water fitness"
        case .waterPolo: "Water polo"
        case .waterSports: "Water sports"
        case .wheelchairRunPace: "Wheelchair run"
        case .wheelchairWalkPace: "Wheelchair walk"
        case .wrestling: "Wrestling"
        default: "Other"
        }
    }

    #if PREVIEW
    static func example(now: Date, calendar: Calendar) -> Snapshot {
        let days = ActivityMix.days(ending: now, count: 7, calendar: calendar)
        func sample(_ kind: String, _ source: String, _ day: Int, _ hour: Int, _ minutes: Double,
                    pounds: Double? = nil, reps: Double? = nil, sets: Int? = nil,
                    miles: Double? = nil, watts: Double? = nil) -> ActivityMix.Workout {
            let date = days[day].addingTimeInterval(Double(hour) * 3600)
            return .init(id: kind + String(day), kind: kind, source: source, title: kind, start: date,
                         end: date.addingTimeInterval(minutes * 60), seconds: minutes * 60,
                         pounds: pounds, reps: reps, sets: sets, meters: miles.map { $0 * Distance.metersPerMile }, watts: watts)
        }
        let rings = HKActivitySummary()
        rings.activeEnergyBurned = HKQuantity(unit: .kilocalorie(), doubleValue: 532)
        rings.activeEnergyBurnedGoal = HKQuantity(unit: .kilocalorie(), doubleValue: 800)
        rings.appleExerciseTime = HKQuantity(unit: .minute(), doubleValue: 54)
        rings.exerciseTimeGoal = HKQuantity(unit: .minute(), doubleValue: 45)
        rings.appleStandHours = HKQuantity(unit: .count(), doubleValue: 10)
        rings.standHoursGoal = HKQuantity(unit: .count(), doubleValue: 12)
        return Snapshot(workouts: [
            sample("Cycling", "Bike", 0, 10, 45, miles: 14.5, watts: 155),
            sample("Running", "Watch", 1, 8, 32, miles: 3.4),
            sample("Strength", "Tonal", 3, 10, 40, pounds: 7340, reps: 152, sets: 15),
            sample("Yoga", "Watch", 4, 9, 30),
            sample("Walking", "Watch", 4, 15, 20, miles: 1),
            sample("Cycling", "Bike", 5, 7, 30, miles: 9.6, watts: 175),
            sample("Walking", "Watch", 6, 0, 20, miles: 1.1),
            sample("Strength", "Tonal", 6, 1, 45, pounds: 5502, reps: 198, sets: 18)
        ], rings: rings, steps: 8462)
    }
    #endif
}
