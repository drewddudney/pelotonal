import Foundation

/// A made-up home, for looking around without a server. Alex and Sam don't exist, and nothing they lift or ride was ever
/// recorded. It answers the same requests as a server, so the app has no special pages for it. Workouts built in it stay
/// until the app closes.
public final class DemoGym: CompanionTransport, @unchecked Sendable {
    /// No server can ever have this address.
    public static let address = try! CompanionAddress("https://demo.invalid")
    public static let shared = DemoGym()

    private typealias Fields = [String: Any]
    private struct Move {
        let id: String, name: String, muscles: [String], region: String, accessory: String?, start: [Double], counted: Bool
        init(_ name: String, _ muscles: [String], _ region: String, _ accessory: String?, _ alex: Double, _ sam: Double, counted: Bool = true) {
            id = "demo-" + name.lowercased().replacingOccurrences(of: " ", with: "-")
            self.name = name; self.muscles = muscles; self.region = region; self.accessory = accessory
            start = [alex, sam]; self.counted = counted
        }
        var isBar: Bool { accessory == "StraightBar" }
    }
    private struct Plan {
        let id: String, title: String, area: String
        var blocks: [(rounds: Int, rest: Int, items: [(move: Move, amount: Int)])]
        var mine = false
        var seconds: Double {
            blocks.reduce(0) { sum, block in
                sum + Double(block.rounds) * block.items.reduce(0) { $0 + 20 + Double($1.move.counted ? 4 * $1.amount : $1.amount) + Double(block.rest) }
            }
        }
    }
    private struct Work {
        let round: Int, reps: Double, goal: Int, pounds: Double, volume: Double, seconds: Double, warmUp: Bool
    }
    private struct Lift {
        let id: String, person: Int, plan: Plan, start: Date, end: Date
        let groups: [(move: Move, block: Int, sets: [Work])]
        var volume: Double { groups.reduce(0) { $0 + $1.sets.reduce(0) { $0 + $1.volume } } }
        var seconds: Double { end.timeIntervalSince(start) }
        var reps: Double { groups.reduce(0) { $0 + $1.sets.reduce(0) { $0 + $1.reps } } }
    }

    private static let moves = [
        Move("Bench Press", ["Chest", "Triceps"], "UPPER BODY", "Handles", 42, 24),
        Move("Seated Row", ["Back", "Biceps"], "UPPER BODY", "Handles", 48, 30),
        Move("Standing Shoulder Press", ["Shoulders", "Triceps"], "UPPER BODY", "Handles", 26, 15),
        Move("Kneeling Pulldown", ["Back", "Biceps"], "UPPER BODY", "Handles", 44, 28),
        Move("Lateral Raise", ["Shoulders"], "UPPER BODY", "Handles", 11, 7),
        Move("Biceps Curl", ["Biceps"], "UPPER BODY", "Handles", 21, 12),
        Move("Triceps Pressdown", ["Triceps"], "UPPER BODY", "Rope", 34, 21),
        Move("Goblet Squat", ["Quads", "Glutes"], "LOWER BODY", "Rope", 38, 30),
        Move("Bar Deadlift", ["Glutes", "Hamstrings", "Back"], "LOWER BODY", "StraightBar", 118, 82),
        Move("Hip Thrust", ["Glutes", "Hamstrings"], "LOWER BODY", "StraightBar", 110, 96),
        Move("Split Squat", ["Quads", "Glutes"], "LOWER BODY", "Handles", 20, 17),
        Move("Calf Raise", ["Calves"], "LOWER BODY", "StraightBar", 90, 66),
        Move("Pallof Press", ["Obliques", "Abs"], "CORE", "Handles", 16, 11),
        Move("Kneeling Crunch", ["Abs"], "CORE", "Rope", 32, 22),
        Move("Plank", ["Abs"], "CORE", nil, 0, 0, counted: false),
    ]
    private static func plan(_ number: Int, _ title: String, _ area: String, _ blocks: [(Int, [(Int, Int)])]) -> Plan {
        Plan(id: "demo-plan-\(number)", title: title, area: area,
             blocks: blocks.map { block in (block.0, 30, block.1.map { (moves[$0.0], $0.1) }) })
    }
    private static let plans = [
        plan(1, "Push, Pull, Repeat", "UPPER BODY", [(3, [(0, 10), (1, 10)]), (3, [(2, 8), (3, 10)]), (2, [(4, 12)])]),
        plan(2, "Strong Legs, Steady Core", "LOWER BODY", [(3, [(8, 6), (12, 10)]), (3, [(9, 8), (11, 14)]), (2, [(7, 12), (14, 40)])]),
        plan(3, "Arms and Shoulders at Home", "UPPER BODY", [(3, [(2, 10), (5, 10)]), (3, [(6, 12), (4, 12)]), (2, [(13, 14)])]),
        plan(4, "Whole Body in Half an Hour", "FULL BODY", [(3, [(7, 10), (1, 10), (0, 10)]), (2, [(10, 10), (12, 12)])]),
    ]
    private static let people = [(key: "alex", name: "Alex", color: "#38EF97"), (key: "sam", name: "Sam", color: "#FFA416")]
    private static let weeks = 26

    private let now: Date
    private let calendar: Calendar
    private let race: Fields?
    private let lifts: [Lift]
    private let rides: [HouseholdRide]
    private let lock = NSLock()
    private var built: [(person: Int, plan: Plan)] = []

    /// `race` as a server sends it, for tests and pictures: like every new home the demo has none.
    public init(now: Date = Date(), zone: TimeZone = .current, race: Data? = nil) {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = zone
        self.now = now; self.calendar = calendar
        self.race = race.flatMap { try? JSONSerialization.jsonObject(with: $0) as? Fields }
        var random = Challenges.Rng(7)
        func chance(_ percent: Int) -> Bool { random.pick(100) < percent }
        func between(_ low: Double, _ high: Double) -> Double { low + (high - low) * Double(random.pick(1000)) / 999 }
        let monday = calendar.dateInterval(of: .weekOfYear, for: now)!.start
        func day(_ weekday: Int, _ week: Int, _ hour: Double) -> Date {
            calendar.date(byAdding: .day, value: weekday - 7 * week, to: monday)!.addingTimeInterval(hour * 3600)
        }
        var lifts: [Lift] = [], rides: [HouseholdRide] = []
        for week in (0..<Self.weeks - 1).reversed() {
            let age = Double(Self.weeks - 2 - week) / Double(Self.weeks - 2)
            for (person, days) in [[0, 2, 4], [1, 3, 5]].enumerated() {
                for (index, weekday) in days.enumerated() where week < 2 || chance(88) {
                    let start = day(weekday, week, person == 0 ? 6.6 : 17.7).addingTimeInterval(between(0, 2400))
                    let plan = Self.plans[(Self.weeks - week + index + person) % Self.plans.count]
                    // Strength grows quickly at first and slowly later.
                    let grown = 1 + 0.32 * age.squareRoot() + between(-0.02, 0.02)
                    var clock = start.addingTimeInterval(60), groups: [(move: Move, block: Int, sets: [Work])] = []
                    for (number, block) in plan.blocks.enumerated() {
                        for item in block.items {
                            groups.append((item.move, number + 1, (1...block.rounds).map { round in
                                let warm = number == 0 && round == 1 && item.move.accessory != nil
                                let pounds = (item.move.start[person] * grown * (warm ? 0.6 : 1 + 0.025 * Double(round - 1))).rounded()
                                let reps = item.move.counted ? Double(item.amount - (round == block.rounds && chance(30) ? 1 : 0)) : 0
                                clock += 75
                                return Work(round: round, reps: reps, goal: item.amount, pounds: pounds, volume: pounds * reps * (item.move.isBar ? 1 : 2),
                                            seconds: item.move.counted ? reps * 3.5 : Double(item.amount), warmUp: warm)
                            }))
                        }
                    }
                    if clock <= now { lifts.append(Lift(id: "demo-lift-\(week)-\(person)-\(index)", person: person, plan: plan, start: start, end: clock, groups: groups)) }
                }
            }
            for (person, days) in [[1, 5], [0, 2, 6]].enumerated() {
                for weekday in days where week < 1 || chance(82) {
                    let minutes = between(4, 9).rounded() * 5, watts = between(118, 152) - Double(person) * 22 + age * 18
                    let end = day(weekday, week, person == 0 ? 18.2 : 7.4).addingTimeInterval(minutes * 60), ms = Int64(minutes * 60_000)
                    var zones = [between(0.08, 0.16), between(0.24, 0.34), between(0.28, 0.36), between(0.08, 0.16)].map { Int64($0 * Double(ms)) }
                    zones.append(max(0, ms - zones.reduce(0, +) - 60_000) / 4)
                    let heart = Int(between(134, 148)), top = heart + Int(between(18, 30))
                    let title = ["Steady Climb", "Rolling Hills", "Easy Miles", "Four Hard Songs", "Long and Flat"][random.pick(5)]
                    let cadence = between(78, 92).rounded(), most = (watts * between(1.4, 1.8)).rounded()
                    guard end <= now else { continue }
                    rides.append(HouseholdRide(id: "demo-ride-\(week)-\(person)-\(weekday)", rider: Self.rider(person), title: title, completedAt: end,
                                               durationMs: ms, measuredMs: ms, workJoules: watts * minutes * 60,
                                               distanceMeters: minutes * 60 * Distance.speedMph(watts: watts) * 0.44704,
                                               averageCadence: cadence, maxWatts: most, averageHeart: heart, maxHeart: top, zoneMs: zones, zoneMax: 186, trace: true))
                }
            }
        }
        self.lifts = lifts.sorted { $0.start > $1.start }
        self.rides = rides.sorted { $0.completedAt! > $1.completedAt! }
    }

    private static func rider(_ person: Int) -> Rider {
        Rider(.init(id: people[person].key, key: people[person].key, name: people[person].name, color: 0, bikeSlot: UInt8(person), tonalSlot: nil), peer: nil)
    }

    // MARK: Answers

    public func companionData(for request: URLRequest) async throws -> (Data, URLResponse) {
        let url = request.url ?? Self.address.url
        let (fields, status) = answer(url.path.split(separator: "/").map(String.init), URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [], request)
        let data = status == 204 ? Data() : try JSONSerialization.data(withJSONObject: fields ?? ["error": "Not in the demo"])
        return (data, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    private func answer(_ path: [String], _ query: [URLQueryItem], _ request: URLRequest) -> (Fields?, Int) {
        func number(_ name: String, _ usual: Int) -> Int { max(0, query.first { $0.name == name }?.value.flatMap(Int.init) ?? usual) }
        func page<Item>(_ all: [Item], _ row: (Item) -> Fields) -> Fields {
            let from = min(number("offset", 0), all.count), limit = max(1, number("limit", 30))
            return ["total": all.count, "offset": from, "limit": limit, "items": all[from..<min(from + limit, all.count)].map(row)]
        }
        func found(_ fields: Fields?) -> (Fields?, Int) { (fields, fields == nil ? 404 : 200) }
        guard path.first == "v1", path.count > 1 else { return found(nil) }
        switch (path[1], path.count) {
        case ("me", 2):
            return found(["version": 1, "user": ["name": "Demo"], "rideFeed": true, "timeZone": calendar.timeZone.identifier,
                          "profiles": Self.people.map { ["key": $0.key, "name": $0.name, "color": $0.color, "canWrite": true] }])
        case ("status", 2): return found(["calendar": ["timeZone": calendar.timeZone.identifier]])
        case ("movements", 2): return found(["items": Self.moves.map(movement)])
        case ("rides", 2):
            var settings: Fields = ["goalMinutes": ["alex": 90, "sam": 100]]
            settings["race"] = race
            return found(page(rides, ride).merging(["settings": settings]) { first, _ in first })
        case ("rides", 4) where path[3] == "trace":
            let bytes = rides.first { $0.id == path[2] }.flatMap { try? TraceCodec.encode(SampleTrace.make(for: $0)) }
            return found(bytes.map { ["trace": $0.base64EncodedString()] })
        case ("profiles", 4...):
            guard let person = Self.people.firstIndex(where: { $0.key == path[2] }) else { return found(nil) }
            let mine = lifts.filter { $0.person == person }, id = path.count > 4 ? path[4] : nil
            switch (path[3], id) {
            case ("summary", nil): return found(summary(mine))
            case ("activities", nil): return found(page(mine, row))
            case ("activities", let id?): return found(mine.first { $0.id == id }.map(detail))
            case ("movements", nil):
                let stats = Self.moves.compactMap { stat($0, mine) }.sorted { $0["totalSets"] as! Int > $1["totalSets"] as! Int }
                return found(["items": stats])
            case ("movements", let id?):
                guard let move = Self.moves.first(where: { $0.id == id }), let stat = stat(move, mine) else { return found(nil) }
                return found(["stat": stat, "movement": movement(move), "sessions": Array(sessions(move, mine).prefix(max(1, number("limit", 30))))])
            case ("custom-workouts", nil) where request.httpMethod == "POST": return build(request, for: person)
            case ("custom-workouts", nil):
                let own = lock.withLock { built }.filter { $0.person == person }.map(\.plan)
                return found(["items": (own + Self.plans).map { plan in
                    let last = mine.first { $0.plan.id == plan.id }
                    return fields(plan).merging(["completed": last != nil, "lastCompletedAt": last.map { text($0.end) } as Any? ?? NSNull()]) { first, _ in first }
                }])
            case ("custom-workouts", let id?) where request.httpMethod == "DELETE":
                lock.withLock { built.removeAll { $0.plan.id == id } }
                return (nil, 204)
            case ("custom-workouts", let id?):
                return found((lock.withLock { built }.map(\.plan) + Self.plans).first { $0.id == id }.map { fields($0).merging(["blocks": blocks($0)]) { first, _ in first } })
            case ("daily-lift", nil):
                let today = name(now), done = mine.first { name($0.start) == today }
                let plan = done?.plan ?? Self.plans[calendar.component(.weekday, from: now) % Self.plans.count]
                return found(["today": today, "timeZone": calendar.timeZone.identifier,
                              "items": [["date": today, "workoutId": plan.id, "title": plan.title, "durationSec": plan.seconds, "live": true,
                                         "status": done == nil ? "planned" : "completed", "activityId": done?.id as Any? ?? NSNull()]]])
            default: return found(nil)
            }
        default: return found(nil)
        }
    }

    private func build(_ request: URLRequest, for person: Int) -> (Fields?, Int) {
        guard let body = request.httpBody, let draft = try? JSONDecoder().decode(GymWorkoutDraft.self, from: body) else { return (nil, 400) }
        let plan = Plan(id: "demo-built-" + UUID().uuidString.lowercased(), title: draft.title, area: "FULL BODY", blocks: draft.blocks.map { block in
            (block.rounds, block.restSec, block.items.compactMap { item in
                Self.moves.first { $0.id == item.movementId }.map { ($0, item.reps ?? item.seconds ?? 10) }
            })
        }, mine: true)
        lock.withLock { built.insert((person, plan), at: 0) }
        return (["workoutId": plan.id, "title": plan.title, "durationSec": plan.seconds, "sets": draft.setCount], 201)
    }

    // MARK: Figures

    private func text(_ date: Date) -> String { date.formatted(.iso8601) }
    private func name(_ date: Date) -> String { date.formatted(Date.ISO8601FormatStyle(timeZone: calendar.timeZone).year().month().day()) }

    private func ride(_ ride: HouseholdRide) -> Fields {
        ["id": ride.id, "rider": ride.rider.id, "title": ride.title, "completedAt": text(ride.completedAt!), "durationMs": ride.durationMs,
         "measuredMs": ride.measuredMs, "workJoules": ride.workJoules, "distanceMeters": ride.distanceMeters, "averageCadence": ride.averageCadence,
         "maxWatts": ride.maxWatts, "averageHeart": ride.averageHeart!, "maxHeart": ride.maxHeart!, "zoneMs": ride.zoneMs!, "zoneMax": ride.zoneMax!, "trace": true]
    }

    private func movement(_ move: Move) -> Fields {
        ["id": move.id, "name": move.name, "muscleGroups": move.muscles, "bodyRegion": move.region, "onMachine": move.accessory != nil,
         "countReps": move.counted, "twoSided": false, "accessory": move.accessory as Any? ?? NSNull()]
    }

    private func row(_ lift: Lift) -> Fields {
        ["id": lift.id, "workoutId": lift.plan.id, "title": lift.plan.title, "start": text(lift.start), "end": text(lift.end),
         "durationSec": lift.seconds, "volumeLb": lift.volume, "reps": lift.reps, "targetArea": lift.plan.area, "hasSets": true]
    }

    private func detail(_ lift: Lift) -> Fields {
        let minutes = lift.seconds / 60
        return row(lift).merging([
            "calories": (minutes * (lift.person == 0 ? 6.1 : 4.8)).rounded(), "heartRate": ["avg": lift.person == 0 ? 118 : 124, "max": lift.person == 0 ? 151 : 158],
            "movements": lift.groups.map { group -> Fields in
                ["movementId": group.move.id, "name": group.move.name, "block": group.block, "offMachine": group.move.accessory == nil,
                 "volumeLb": group.sets.reduce(0) { $0 + $1.volume }, "reps": group.sets.reduce(0) { $0 + $1.reps },
                 "topWeightLb": group.sets.map(\.pounds).max() ?? 0, "sets": group.sets.map(work)]
            }
        ]) { first, _ in first }
    }

    private func work(_ set: Work) -> Fields {
        var fields: Fields = ["round": set.round, "durationSec": set.seconds, "warmUp": set.warmUp, "dropSet": false, "burnout": false, "spotter": false,
                              "eccentric": false, "chains": false]
        if set.reps > 0 { fields["reps"] = set.reps; fields["repGoal"] = set.goal }
        if set.pounds > 0 { fields["weightLb"] = set.pounds; fields["volumeLb"] = set.volume; fields["oneRepMaxLb"] = once(set) }
        return fields
    }

    /// The usual estimate: every repetition is worth a thirtieth.
    private func once(_ set: Work) -> Double { (set.pounds * (1 + set.reps / 30)).rounded() }

    private func sessions(_ move: Move, _ lifts: [Lift]) -> [Fields] {
        lifts.compactMap { lift in
            let sets = lift.groups.filter { $0.move.id == move.id }.flatMap(\.sets)
            guard !sets.isEmpty else { return nil }
            return ["date": text(lift.start), "topWeightLb": sets.map(\.pounds).max()!, "reps": sets.reduce(0) { $0 + $1.reps },
                    "volumeLb": sets.reduce(0) { $0 + $1.volume }, "sets": sets.map(work)]
        }
    }

    private func stat(_ move: Move, _ lifts: [Lift]) -> Fields? {
        let done = lifts.compactMap { lift -> (date: Date, sets: [Work])? in
            let sets = lift.groups.filter { $0.move.id == move.id }.flatMap(\.sets)
            return sets.isEmpty ? nil : (lift.start, sets)
        }
        guard let last = done.first else { return nil }
        var fields: Fields = ["movementId": move.id, "name": move.name, "muscleGroups": move.muscles, "bodyRegion": move.region,
                              "onMachine": move.accessory != nil, "totalSets": done.reduce(0) { $0 + $1.sets.count }, "lastPerformed": text(last.date)]
        let tops = done.compactMap { session in session.sets.map(once).max().map { (session.date, $0) } }.filter { $0.1 > 0 }
        if let best = tops.max(by: { $0.1 < $1.1 }) { fields["best1RMLb"] = best.1; fields["best1RMDate"] = text(best.0); fields["latest1RMLb"] = tops[0].1 }
        return fields
    }

    private func summary(_ mine: [Lift]) -> Fields {
        let monday = calendar.dateInterval(of: .weekOfYear, for: now)!.start
        func daysAgo(_ count: Int) -> Date { calendar.date(byAdding: .day, value: -count, to: now)! }
        let byDay = Dictionary(grouping: mine) { name($0.start) }
        var days: [GymDay] = [], weeks: [GymWeek] = []
        for week in 0..<Self.weeks {
            var sum: GymWeek?
            for weekday in 0..<7 {
                let date = calendar.date(byAdding: .day, value: weekday + (week + 1 - Self.weeks) * 7, to: monday)!, name = name(date)
                let lifts = byDay[name] ?? [], volume = lifts.reduce(0) { $0 + $1.volume }, seconds = lifts.reduce(0) { $0 + $1.seconds }
                days.append(GymDay(date: name, volume: volume, workouts: lifts.count, future: date > now))
                sum = GymWeek(start: sum?.start ?? name, volume: (sum?.volume ?? 0) + volume, workouts: (sum?.workouts ?? 0) + lifts.count,
                              minutes: (sum?.minutes ?? 0) + (seconds / 60).rounded())
            }
            weeks.append(sum!)
        }
        // The charts count one arm, as a server does; the bar is doubled where it is shown.
        var tops: [(move: Move, points: [(date: Date, pounds: Double)])] = []
        for move in Self.moves {
            let points = mine.reversed().compactMap { lift -> (date: Date, pounds: Double)? in
                let most = lift.groups.filter { $0.move.id == move.id }.flatMap(\.sets).map(\.pounds).max() ?? 0
                return most > 0 ? (lift.start, move.isBar ? most / 2 : most) : nil
            }
            if points.count > 2 { tops.append((move, points)) }
        }
        tops.sort { $0.points.count > $1.points.count }
        let since = daysAgo(60)
        let bests = tops.compactMap { top -> GymBest? in
            guard let before = top.points.filter({ $0.date < since }).map(\.pounds).max(),
                  let after = top.points.filter({ $0.date >= since }).max(by: { $0.pounds < $1.pounds }), after.pounds > before else { return nil }
            return GymBest(movementId: top.move.id, name: top.move.name, before: before, after: after.pounds, gain: after.pounds - before, date: name(after.date))
        }.sorted { $0.gain! > $1.gain! }
        let lifts = tops.prefix(6).map { top in
            GymLift(movementId: top.move.id, name: top.move.name, current: top.points.last!.pounds, best: top.points.map(\.pounds).max()!,
                    sessions: top.points.count, series: top.points.suffix(20).map(\.pounds))
        }
        let mix = Dictionary(grouping: mine.filter { $0.start > daysAgo(90) }, by: \.plan.area).map { area, lifts in
            GymMix(label: area.prefix(1) + area.dropFirst().lowercased(), workouts: lifts.count, volume: lifts.reduce(0) { $0 + $1.volume })
        }.sorted { ($0.workouts, $1.label) > ($1.workouts, $0.label) }
        let recent = mine.prefix(4).map { lift in
            GymRecent(name: lift.plan.title, date: name(lift.start), minutes: (lift.seconds / 60).rounded(), volume: lift.volume, reps: lift.reps, area: lift.plan.area)
        }
        let volume = mine.reduce(0) { $0 + $1.volume }, month = name(daysAgo(30)), last = weeks.suffix(12)
        let figures = GymDashboardSummary(thisWeekVolume: last.last!.volume, lastWeekVolume: last.dropLast().last!.volume, bestWeekVolume: weeks.map(\.volume).max()!,
                                          activeDays30: days.filter { $0.workouts > 0 && $0.date > month }.count, totalWorkouts: mine.count, totalVolume: volume,
                                          avgWeekVolume12: last.reduce(0) { $0 + $1.volume } / 12)
        let streak = weeks.reversed().drop { $0.workouts == 0 }.prefix { $0.workouts > 0 }.count
        let totals = GymTotals(volumeLb: volume, workouts: mine.count, durationSec: mine.reduce(0) { $0 + $1.seconds },
                               movements: Set(mine.flatMap { $0.groups.map(\.move.id) }).count)
        let trend = weeks.map { GymTrendPoint(start: $0.start, volume: $0.volume, workouts: $0.workouts) }
        let dashboard: Fields = ["weeks": plain(Array(last)), "days": plain(days), "trend": plain(trend), "lifts": plain(lifts), "mix": plain(mix),
                                 "bests": plain(GymBests(days: 60, count: bests.count, items: Array(bests.prefix(4)))), "recent": plain(recent), "summary": plain(figures)]
        return ["dashboard": dashboard, "streak": plain(GymStreak(currentWeeks: streak, maxWeeks: max(17, streak))), "totals": plain(totals)]
    }

    private func plain(_ value: some Encodable) -> Any {
        (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(value))) ?? NSNull()
    }

    // MARK: Plans

    private func fields(_ plan: Plan) -> Fields {
        ["workoutId": plan.id, "title": plan.title, "durationSec": plan.seconds, "targetArea": plan.area, "madeHere": plan.mine]
    }
    private func blocks(_ plan: Plan) -> [Fields] {
        plan.blocks.enumerated().map { index, block in
            ["number": index + 1, "rounds": block.rounds, "items": block.items.map { item -> Fields in
                ["movementId": item.move.id, "name": item.move.name, item.move.counted ? "reps" : "seconds": item.amount, "restSec": block.rest,
                 "warmUp": false, "eccentric": false, "chains": false, "burnout": false, "spotter": false, "dropSet": false]
            }]
        }
    }
}

extension HouseholdDirectory {
    /// The made-up home. Nothing of it may reach Apple Health, the Watch, the widgets or the Screen Time bank.
    public var isDemo: Bool { scope == DemoGym.address.scope }
}

extension Rider {
    public var isDemo: Bool { id.hasPrefix("hg.\(DemoGym.address.scope).") }
}
