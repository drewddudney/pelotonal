import Foundation

/// A made-up household, for looking around without a server. Alex and Sam don't exist, and nothing they lift or ride was
/// ever recorded. It answers the same requests as a server, so the app has no special pages for it. Workouts built in demo
/// mode stay until the app closes.
public final class DemoGym: GymTransport, @unchecked Sendable {
    public static let address = try! ServerAddress("demo.invalid")

    private struct Move {
        let id: String, name: String, muscles: [String], region: String, accessory: String?, start: (Double, Double), counted: Bool
        init(_ name: String, _ muscles: [String], _ region: String, _ accessory: String?, _ alex: Double, _ sam: Double, counted: Bool = true) {
            id = "demo-" + name.lowercased().replacingOccurrences(of: " ", with: "-")
            self.name = name; self.muscles = muscles; self.region = region; self.accessory = accessory
            start = (alex, sam); self.counted = counted
        }
        var isBar: Bool { accessory == "StraightBar" }
    }

    private struct Plan { let id: String, title: String, area: String, blocks: [(rounds: Int, items: [(move: Int, amount: Int)])] }

    private static let moves: [Move] = [
        Move("Bench Press", ["Chest", "Triceps"], "UPPER BODY", "Handles", 42, 24),
        Move("Seated Row", ["Back", "Biceps"], "UPPER BODY", "Handles", 48, 30),
        Move("Standing Shoulder Press", ["Shoulders", "Triceps"], "UPPER BODY", "Handles", 26, 15),
        Move("Kneeling Pulldown", ["Back", "Biceps"], "UPPER BODY", "Handles", 44, 28),
        Move("Lateral Raise", ["Shoulders"], "UPPER BODY", "Handles", 11, 7),
        Move("Biceps Curl", ["Biceps", "Forearms"], "UPPER BODY", "Handles", 21, 12),
        Move("Triceps Pressdown", ["Triceps"], "UPPER BODY", "Rope", 34, 21),
        Move("Goblet Squat", ["Quads", "Glutes"], "LOWER BODY", "Rope", 38, 30),
        Move("Bar Deadlift", ["Glutes", "Hamstrings", "Back"], "LOWER BODY", "StraightBar", 118, 82),
        Move("Hip Thrust", ["Glutes", "Hamstrings"], "LOWER BODY", "StraightBar", 110, 96),
        Move("Split Squat", ["Quads", "Glutes"], "LOWER BODY", "Handles", 20, 17),
        Move("Calf Raise", ["Calves"], "LOWER BODY", "StraightBar", 90, 66),
        Move("Pallof Press", ["Obliques", "Abs"], "CORE", "Handles", 16, 11),
        Move("Kneeling Crunch", ["Abs"], "CORE", "Rope", 32, 22),
        Move("Plank", ["Abs"], "CORE", nil, 0, 0, counted: false),
        Move("Dead Bug", ["Abs"], "CORE", nil, 0, 0),
    ]
    private static let plans: [Plan] = [
        Plan(id: "demo-plan-1", title: "Push, Pull, Repeat", area: "UPPER BODY",
             blocks: [(3, [(0, 10), (1, 10)]), (3, [(2, 8), (3, 10)]), (2, [(4, 12)])]),
        Plan(id: "demo-plan-2", title: "Strong Legs, Steady Core", area: "LOWER BODY",
             blocks: [(3, [(8, 6), (12, 10)]), (3, [(9, 8), (11, 14)]), (2, [(7, 12), (14, 40)])]),
        Plan(id: "demo-plan-3", title: "Arms and Shoulders at Home", area: "UPPER BODY",
             blocks: [(3, [(2, 10), (5, 10)]), (3, [(6, 12), (4, 12)]), (2, [(13, 14)])]),
        Plan(id: "demo-plan-4", title: "Whole Body in Half an Hour", area: "FULL BODY",
             blocks: [(3, [(7, 10), (1, 10), (0, 10)]), (2, [(10, 10), (12, 12)])]),
    ]
    private static let people = [("alex", "Alex", "#59D7AE"), ("sam", "Sam", "#FCA65B")]

    private struct Lift { let id: String, person: Int, plan: Plan, start: Date, end: Date, groups: [(move: Move, block: Int, sets: [GymSet])] }

    private let calendar: HouseholdCalendar
    private let now: Date
    private let lifts: [Lift]
    private let rides: [Ride]
    private let lock = NSLock()
    private var built: [(person: String, id: String, request: WorkoutDraft.Request)] = []
    private var friends: [String: GymFriends] = [:]

    public init(now: Date = Date(), zone: TimeZone = .current) {
        let calendar = HouseholdCalendar(zone: zone)
        self.now = now; self.calendar = calendar
        var random = Challenges.Draw(state: 7)
        func chance(_ percent: UInt64) -> Bool { random.next() % 100 < percent }
        func between(_ low: Double, _ high: Double) -> Double { low + (high - low) * Double(random.next() % 1000) / 999 }
        var lifts: [Lift] = [], rides: [Ride] = []
        let monday = calendar.week(of: now).start
        for week in (0..<24).reversed() {
            for (person, days) in [[0, 2, 4], [1, 3, 5]].enumerated() {
                for (index, weekday) in days.enumerated() where week < 2 || chance(88) {
                    let day = calendar.adding(weekday - 7 * week, .day, to: monday)
                    let start = day.addingTimeInterval((person == 0 ? 6.6 : 17.7) * 3600 + between(0, 2400))
                    let plan = Self.plans[(23 - week + index + person) % Self.plans.count]
                    // Strength grows quickly at first and slowly later.
                    let grown = 1 + 0.32 * (Double(23 - week) / 23).squareRoot() + between(-0.02, 0.02)
                    var clock = start.addingTimeInterval(60), groups: [(move: Move, block: Int, sets: [GymSet])] = []
                    for (number, block) in plan.blocks.enumerated() {
                        for item in block.items {
                            let move = Self.moves[item.move], base = person == 0 ? move.start.0 : move.start.1
                            let sets = (1...block.rounds).map { round -> GymSet in
                                let warm = number == 0 && round == 1 && move.accessory != nil
                                let weight = (base * grown * (warm ? 0.6 : 1 + 0.025 * Double(round - 1))).rounded()
                                let reps = Double(move.counted ? item.amount - (round == block.rounds && chance(30) ? 1 : 0) : 0)
                                let volume = weight * reps * (move.isBar ? 1 : 2)
                                clock += 75
                                return GymSet(round: round, reps: move.counted ? reps : nil, repGoal: move.counted ? Double(item.amount) : nil,
                                              weightLb: weight > 0 ? weight : nil, volumeLb: weight > 0 ? volume : nil,
                                              durationSec: move.counted ? reps * 3.5 : Double(item.amount), warmUp: warm,
                                              dropSet: false, burnout: false, spotter: false, eccentric: false, chains: false)
                            }
                            groups.append((move, number + 1, sets))
                        }
                    }
                    guard clock <= now else { continue }
                    lifts.append(Lift(id: "demo-lift-\(week)-\(person)-\(index)", person: person, plan: plan, start: start, end: clock, groups: groups))
                }
            }
            for (person, days) in [[1, 5], [0, 2, 6]].enumerated() {
                for weekday in days where week < 1 || chance(82) {
                    let minutes = (between(4, 9).rounded() * 5), watts = between(118, 152) - Double(person) * 22 + Double(23 - week) * 0.8
                    let end = calendar.adding(weekday - 7 * week, .day, to: monday).addingTimeInterval((person == 0 ? 18.2 : 7.4) * 3600 + minutes * 60)
                    guard end <= now else { continue }
                    let ms = Int64(minutes * 60_000), parts = [between(0.08, 0.16), between(0.24, 0.34), between(0.28, 0.36), between(0.08, 0.16)]
                    var zones = parts.map { Int64($0 * Double(ms)) }
                    zones.append(max(0, ms - zones.reduce(0, +) - 60_000) / 4)
                    let heart = Int(between(134, 148))
                    let titles = ["Steady Climb", "Rolling Hills", "Easy Miles", "Four Hard Songs", "Long and Flat"]
                    let milesPerHour = watts / 10 + 4.4
                    var ride = Ride(id: "demo-ride-\(week)-\(person)-\(weekday)", rider: Self.people[person].0, completedAt: end, durationMs: ms, measuredMs: ms,
                                    workJoules: watts * minutes * 60, distanceMeters: minutes / 60 * milesPerHour * Distance.metersPerMile,
                                    averageHeart: heart, maxHeart: heart + Int(between(18, 30)), zoneMs: zones,
                                    title: titles[Int(random.next() % UInt64(titles.count))])
                    ride.averageCadence = between(78, 92).rounded()
                    ride.maxWatts = (watts * between(1.4, 1.8)).rounded()
                    rides.append(ride)
                }
            }
        }
        self.lifts = lifts.sorted { $0.start > $1.start }
        self.rides = rides.sorted { $0.completedAt > $1.completedAt }
    }

    // MARK: Answers

    public func answer(to request: URLRequest) async throws -> (data: Data, status: Int) {
        let parts = (request.url?.path ?? "").split(separator: "/").map(String.init)
        let query = URLComponents(url: request.url ?? Self.address.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func number(_ name: String) -> Int { query.first { $0.name == name }?.value.flatMap(Int.init) ?? 0 }
        guard parts.first == "v1" else { return Self.missing }
        switch parts.dropFirst().first {
        case "me":
            return try Self.good(GymMe(user: .init(name: "Demo", profile: "alex", via: "token"),
                                       profiles: Self.people.map { .init(key: $0.0, name: $0.1, color: $0.2, canWrite: true) }, version: 1, friends: true))
        case "status": return try Self.good(["calendar": ["timeZone": calendar.zone.identifier]])
        case "movements": return try Self.good(["items": Self.moves.map(movement)])
        case "rides":
            struct Page: Encodable { let total: Int, offset: Int, settings: Settings, items: [Ride] }
            struct Settings: Encodable {
                let monthlyDollars: Int, prizeStartMonth: String, goalMinutes: [String: Int], fundName: [String: String], fundTarget: [String: Int]
            }
            let from = min(number("offset"), rides.count), settings = Settings(
                monthlyDollars: 20, prizeStartMonth: String(calendar.name(calendar.adding(-4, .month, to: now)).prefix(7)),
                goalMinutes: ["alex": 90, "sam": 100], fundName: ["alex": "New shoes", "sam": "Concert"], fundTarget: ["alex": 120, "sam": 90])
            return try Self.good(Page(total: rides.count, offset: from, settings: settings,
                                      items: Array(rides[from..<min(from + max(1, number("limit")), rides.count)])))
        case "profiles":
            guard parts.count >= 4, let person = Self.people.firstIndex(where: { $0.0 == parts[2] }) else { return Self.missing }
            if parts[3] == "friends" { return try lock.withLock { try friends(person, Array(parts[4...]), request) } }
            return try answer(person, parts[3], parts.count > 4 ? parts[4] : nil, number, request)
        default: return Self.missing
        }
    }

    private func answer(_ person: Int, _ what: String, _ id: String?, _ number: (String) -> Int, _ request: URLRequest) throws -> (data: Data, status: Int) {
        let mine = lifts.filter { $0.person == person }, key = Self.people[person].0
        switch (what, id) {
        case ("summary", nil): return try Self.good(summary(mine))
        case ("activities", nil):
            let from = min(number("offset"), mine.count), to = min(from + max(1, number("limit")), mine.count)
            return try Self.good(GymActivityPage(total: mine.count, offset: from, limit: number("limit"), items: mine[from..<to].map(row)))
        case ("activities", let id?):
            guard let lift = mine.first(where: { $0.id == id }) else { return Self.missing }
            let row = row(lift), minutes = lift.end.timeIntervalSince(lift.start) / 60
            return try Self.good(GymActivityDetail(
                id: row.id, title: row.title, start: row.start, end: row.end, durationSec: row.durationSec, volumeLb: row.volumeLb, reps: row.reps,
                calories: (minutes * (person == 0 ? 6.1 : 4.8)).rounded(), heartRateSummary: .init(avgBpm: person == 0 ? 118 : 124, maxBpm: person == 0 ? 151 : 158),
                movements: lift.groups.map { group in
                    GymMovementGroup(movementId: group.move.id, name: group.move.name, block: group.block, volumeLb: group.sets.compactMap(\.volumeLb).reduce(0, +),
                                     reps: group.sets.compactMap(\.reps).reduce(0, +), offMachine: group.move.accessory == nil, sets: group.sets)
                }))
        case ("movements", nil): return try Self.good(["items": Self.moves.compactMap { stat($0, mine) }.sorted { $0.totalSets > $1.totalSets }])
        case ("movements", let id?):
            guard let move = Self.moves.first(where: { $0.id == id }), let stat = stat(move, mine) else { return Self.missing }
            return try Self.good(GymMovementDetail(stat: stat, movement: movement(move), sessions: Array(sessions(move, mine).prefix(max(1, number("limit"))))))
        case ("custom-workouts", nil) where request.httpMethod == "POST":
            guard let body = request.httpBody, let draft = try? JSONDecoder().decode(WorkoutDraft.Request.self, from: body) else { return Self.missing }
            let id = "demo-built-" + UUID().uuidString.lowercased()
            lock.withLock { built.insert((key, id, draft), at: 0) }
            return (try Self.encoder.encode(GymCreated(workoutId: id, title: draft.title, durationSec: seconds(draft))), 201)
        case ("custom-workouts", nil):
            let own = lock.withLock { built }.filter { $0.person == key }.map {
                GymCustomWorkout(workoutId: $0.id, title: $0.request.title, durationSec: seconds($0.request), completed: false, madeHere: true)
            }
            let ready = Self.plans.map { plan in
                let last = mine.first { $0.plan.id == plan.id }
                return GymCustomWorkout(workoutId: plan.id, title: plan.title, durationSec: seconds(blocks(of: plan)), targetArea: plan.area,
                                        completed: last != nil, lastCompletedAt: last?.end, madeHere: false)
            }
            return try Self.good(["items": own + ready])
        case ("custom-workouts", let id?):
            let own = lock.withLock { built }.first { $0.id == id }
            if request.httpMethod == "DELETE" {
                guard own != nil else { return Self.missing }
                lock.withLock { built.removeAll { $0.id == id } }
                return (Data(), 204)
            }
            guard let plan = own?.request ?? Self.plans.first(where: { $0.id == id }).map(blocks(of:)) else { return Self.missing }
            return try Self.good(detail(id, plan, area: Self.plans.first { $0.id == id }?.area, madeHere: own != nil))
        case ("daily-lift", nil):
            let today = calendar.name(now), done = mine.first.map { calendar.name($0.start) == today } ?? false
            let plan = Self.plans[calendar.weekday(now) % Self.plans.count]
            return try Self.good(GymPlan(today: today, items: [.init(date: today, workoutId: plan.id, status: done ? "completed" : "planned")]))
        default: return Self.missing
        }
    }

    // MARK: Friends

    private static let codes = [
        "alex": "npub18j6ldencjvhefkvx6m5xpg38anl82x9el6sm4w7as458xvtskngq4ad9fq",
        "sam": "npub1f9gwmat7dpjpgz2syfgg6scxslcll5srjh2v2hlntz5x9au3hxzq9zr79x",
        "Robin": "npub1h5s9ys5h20g4v3jtr37f0n2wmzvc4tnr44kxvz3hpq3n34x2fwpqlvzjge",
        "Casey": "npub1cztyrp4yr3yuw436p4pkptj3qzc9u5ddlgk4dp68kaxjqznsyf8s49csnf",
    ]
    private static let emoji = ["💪", "🔥", "🏆"]

    /// Alex shares and follows two made-up people in other homes. Sam didn't turn it on.
    private func firstFriends(_ person: Int) -> GymFriends {
        guard person == 0 else { return GymFriends() }
        func signs(_ names: [[String]]) -> [GymFriends.Reaction] { zip(Self.emoji, names).map { .init(emoji: $0, count: $1.count, names: $1) } }
        func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }
        var page = GymFriends(nickname: "Alex")
        page.on = true; page.workouts = true; page.rides = true; page.code = Self.codes["alex"]!; page.unseen = 2
        page.friends = [.init(code: Self.codes["Robin"]!, name: "Robin", lastAt: ago(0.7)), .init(code: Self.codes["Casey"]!, name: "Casey", lastAt: ago(4))]
        page.posts = [
            .init(id: "demo-post-1", kind: .workout, name: "Robin", at: ago(0.7), title: "Push and Pull", reactions: signs([[], ["Casey"], []]),
                  seconds: 2520, pounds: 9240, sets: 20, bests: ["Bench Press"]),
            .init(id: "demo-post-2", kind: .plan, name: "Casey", at: ago(4), title: "Quick Full Body", reactions: signs([[], [], []]),
                  moves: ["Bench Press", "Seated Row", "Goblet Squat", "Plank"]),
        ]
        if let lift = lifts.first(where: { $0.person == 0 }) {
            page.posts.append(.init(id: "demo-post-3", kind: .workout, name: "Alex", mine: true, at: lift.end, title: lift.plan.title,
                                    reactions: signs([["Casey"], ["Robin", "Casey"], []]), seconds: lift.end.timeIntervalSince(lift.start),
                                    pounds: volume(lift).rounded(), sets: lift.groups.reduce(0) { $0 + $1.sets.count }, bests: []))
        }
        page.posts.append(.init(id: "demo-post-4", kind: .ride, name: "Casey", at: ago(27), title: "Long Hill", reactions: signs([[], [], ["Robin"]]),
                                seconds: 2700, bests: [], miles: 13.9, watts: 171))
        page.posts.append(.init(id: "demo-post-5", kind: .workout, name: "Robin", app: "Swonal", at: ago(51), title: "Leg Day", reactions: signs([[], [], []]),
                                seconds: 3060, pounds: 14890, sets: 25, bests: ["Goblet Squat", "Romanian Deadlift"]))
        page.posts.sort { $0.at > $1.at }
        return page
    }

    private func friends(_ person: Int, _ path: [String], _ request: URLRequest) throws -> (data: Data, status: Int) {
        struct Wish: Decodable { var on: Bool?, nickname: String?, workouts: Bool?, rides: Bool?, code: String?, post: String?, emoji: String?, workoutId: String? }
        let key = Self.people[person].0, wish = request.httpBody.flatMap { try? JSONDecoder().decode(Wish.self, from: $0) }
        var page = friends[key] ?? firstFriends(person)
        func refused(_ words: String) throws -> (data: Data, status: Int) { (try Self.encoder.encode(["error": words]), 400) }
        switch (request.httpMethod ?? "GET", path.first) {
        case ("GET", nil): break
        case ("PUT", nil):
            page.on = wish?.on ?? page.on
            page.nickname = wish?.nickname ?? page.nickname
            page.workouts = page.on && wish?.workouts ?? page.workouts
            page.rides = page.on && wish?.rides ?? page.rides
            page.code = Self.codes[key]!
        case ("POST", "seen"): page.unseen = 0
        case ("POST", "follow"):
            guard let code = wish?.code.flatMap(FriendCode.find) else { return try refused("This is not a friend code. It begins with npub1") }
            guard code != page.code else { return try refused("This is your own code") }
            let name = Self.codes.first { $0.value == code }?.key.capitalized ?? "Friend \(code.suffix(4))"
            if !page.friends.contains(where: { $0.code == code }) { page.friends.append(.init(code: code, name: name)) }
        case ("DELETE", "follow"):
            guard let gone = page.friends.first(where: { $0.code == path.last }) else { break }
            page.friends.removeAll { $0 == gone }
            page.posts.removeAll { !$0.mine && $0.name == gone.name }
        case ("POST", "reactions"):
            guard let post = page.posts.firstIndex(where: { $0.id == wish?.post }), let wanted = wish?.on,
                  let sign = page.posts[post].reactions.firstIndex(where: { $0.emoji == wish?.emoji }) else { return Self.missing }
            if page.posts[post].reactions[sign].mine != wanted {
                page.posts[post].reactions[sign].mine = wanted
                page.posts[post].reactions[sign].count += wanted ? 1 : -1
            }
        case ("POST", "share"):
            guard let plan = built.first(where: { $0.id == wish?.workoutId })?.request ?? Self.plans.first(where: { $0.id == wish?.workoutId }).map(blocks(of:)) else { return Self.missing }
            let names = plan.blocks.flatMap(\.items).compactMap { item in Self.moves.first { $0.id == item.movementId }?.name }
            page.posts.insert(.init(id: "demo-shared-" + (wish?.workoutId ?? ""), kind: .plan, name: page.nickname, mine: true, at: Date(), title: plan.title, moves: names), at: 0)
        case ("POST", "save"):
            guard let post = page.posts.first(where: { $0.id == wish?.post && $0.kind == .plan }) else { return Self.missing }
            let id = "demo-built-" + UUID().uuidString.lowercased(), moves = Self.moves.filter { (post.moves ?? []).contains($0.name) }
            let plan = WorkoutDraft.Request(title: "\(post.title) (from \(post.name))", blocks: [.init(rounds: 3, restSec: 30, items: moves.map {
                .init(movementId: $0.id, reps: $0.counted ? 10 : nil, seconds: $0.counted ? nil : 45, warmUpSet: nil)
            })])
            built.insert((key, id, plan), at: 0)
            return (try Self.encoder.encode(SavedFromFriend(workoutId: id, title: plan.title)), 201)
        case ("DELETE", "posts"): page.posts.removeAll { $0.mine && (path.count < 2 || $0.id == path.last) }
        default: return Self.missing
        }
        page.nearby = friends.filter { $0.key != key && $0.value.on && !page.friends.map(\.code).contains($0.value.code) }
            .map { .init(code: $0.value.code, name: $0.value.nickname) }
        friends[key] = page
        return try Self.good(page)
    }

    private static let missing = (data: Data(#"{"error": "Not in the demo"}"#.utf8), status: 404)
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
    private static func good(_ value: some Encodable) throws -> (data: Data, status: Int) { (try encoder.encode(value), 200) }

    // MARK: Figures

    private func movement(_ move: Move) -> GymMovement {
        GymMovement(id: move.id, name: move.name, muscleGroups: move.muscles, bodyRegion: move.region, onMachine: move.accessory != nil,
                    countReps: move.counted, accessory: move.accessory)
    }

    private func volume(_ lift: Lift) -> Double { lift.groups.flatMap(\.sets).compactMap(\.volumeLb).reduce(0, +) }

    private func row(_ lift: Lift) -> GymActivity {
        GymActivity(id: lift.id, workoutId: lift.plan.id, title: lift.plan.title, start: lift.start, end: lift.end,
                    durationSec: lift.end.timeIntervalSince(lift.start), volumeLb: volume(lift),
                    reps: lift.groups.flatMap(\.sets).compactMap(\.reps).reduce(0, +), targetArea: lift.plan.area, hasSets: true)
    }

    private func sessions(_ move: Move, _ lifts: [Lift]) -> [GymMovementSession] {
        lifts.compactMap { lift in
            let sets = lift.groups.filter { $0.move.id == move.id }.flatMap(\.sets)
            guard !sets.isEmpty else { return nil }
            return GymMovementSession(date: lift.start, topWeightLb: sets.compactMap(\.weightLb).max(), volumeLb: sets.compactMap(\.volumeLb).reduce(0, +), sets: sets)
        }
    }

    private func stat(_ move: Move, _ lifts: [Lift]) -> GymMovementStat? {
        let sessions = sessions(move, lifts)
        guard let last = sessions.first else { return nil }
        /// The usual estimate: every repetition is worth a thirtieth.
        let once = sessions.compactMap { session in session.sets.compactMap { set in set.weightLb.map { $0 * (1 + (set.reps ?? 0) / 30) } }.max()?.rounded() }
        return GymMovementStat(movementId: move.id, name: move.name, muscleGroups: move.muscles, bodyRegion: move.region,
                               totalSets: sessions.reduce(0) { $0 + $1.sets.count }, lastPerformed: last.date, best1RMLb: once.max(), latest1RMLb: once.first)
    }

    private func summary(_ mine: [Lift]) -> GymSummary {
        let monday = calendar.week(of: now).start, weekCount = 26
        var byDay: [String: (pounds: Double, count: Int)] = [:]
        for lift in mine {
            let day = calendar.name(lift.start)
            byDay[day] = ((byDay[day]?.pounds ?? 0) + volume(lift), (byDay[day]?.count ?? 0) + 1)
        }
        let days = (0..<weekCount * 7).map { index -> GymDay in
            let date = calendar.adding(index - (weekCount - 1) * 7, .day, to: monday), name = calendar.name(date)
            return GymDay(date: name, volume: byDay[name]?.pounds ?? 0, workouts: byDay[name]?.count ?? 0, future: date > now)
        }
        let weeks = stride(from: 0, to: days.count, by: 7).map { index -> GymWeek in
            let week = days[index..<index + 7]
            return GymWeek(start: days[index].date, volume: week.reduce(0) { $0 + $1.volume }, workouts: week.reduce(0) { $0 + $1.workouts })
        }
        let since = calendar.adding(-60, .day, to: now)
        // The charts count one arm, as a server does; the bar is doubled where it is shown.
        let tops = Self.moves.compactMap { move -> (move: Move, points: [(date: Date, weight: Double)])? in
            let points = sessions(move, mine).reversed().compactMap { session in
                session.date.flatMap { date in session.topWeightLb.map { (date, move.isBar ? $0 / 2 : $0) } }
            }
            return points.count > 2 ? (move, points) : nil
        }
        let lifts = tops.sorted { $0.points.count > $1.points.count }.prefix(6).map { top in
            GymLift(movementId: top.move.id, name: top.move.name, current: top.points.last?.weight, best: top.points.map(\.weight).max(),
                    series: top.points.suffix(20).map(\.weight))
        }
        let bests = tops.compactMap { top -> GymBest? in
            guard let before = top.points.filter({ $0.date < since }).map(\.weight).max(),
                  let after = top.points.filter({ $0.date >= since }).max(by: { $0.weight < $1.weight }), after.weight > before else { return nil }
            return GymBest(movementId: top.move.id, name: top.move.name, before: before, after: after.weight, gain: after.weight - before, date: calendar.name(after.date))
        }.sorted { $0.gain! > $1.gain! }
        let total = mine.reduce(0) { $0 + volume($1) }
        let areas = Dictionary(grouping: mine.filter { $0.start > calendar.adding(-90, .day, to: now) }, by: \.plan.area)
        return GymSummary(
            dashboard: GymDashboard(
                weeks: Array(weeks.suffix(12)), days: days, trend: weeks.map { .init(start: $0.start, volume: $0.volume, workouts: $0.workouts) }, lifts: Array(lifts),
                bests: GymBests(days: 60, count: bests.count, items: Array(bests.prefix(4))),
                mix: areas.map { GymMix(label: $0.key.capitalized, workouts: $0.value.count, volume: $0.value.reduce(0) { $0 + volume($1) }) }.sorted { $0.workouts > $1.workouts },
                summary: GymDashboardSummary(
                    thisWeekVolume: weeks.last?.volume, lastWeekVolume: weeks.dropLast().last?.volume,
                    activeDays30: days.filter { $0.workouts > 0 && $0.date > calendar.name(calendar.adding(-30, .day, to: now)) }.count,
                    totalWorkouts: mine.count, totalVolume: total, avgWeekVolume12: weeks.suffix(12).reduce(0) { $0 + $1.volume } / 12)),
            streak: GymStreak(currentWeeks: weeks.reversed().prefix { $0.workouts > 0 }.count, maxWeeks: 17),
            totals: GymTotals(volumeLb: total, workouts: mine.count, durationSec: mine.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) },
                              movements: Set(mine.flatMap { $0.groups.map(\.move.id) }).count))
    }

    // MARK: Plans

    private func blocks(of plan: Plan) -> WorkoutDraft.Request {
        WorkoutDraft.Request(title: plan.title, blocks: plan.blocks.map { block in
            .init(rounds: block.rounds, restSec: 30, items: block.items.enumerated().map { index, item in
                let move = Self.moves[item.move]
                return .init(movementId: move.id, reps: move.counted ? item.amount : nil, seconds: move.counted ? nil : item.amount,
                             warmUpSet: index == 0 && block.rounds > 2 && block.items.count == 2 ? true : nil)
            })
        })
    }

    private func seconds(_ plan: WorkoutDraft.Request) -> Double {
        plan.blocks.reduce(0) { sum, block in
            sum + Double(block.rounds) * block.items.reduce(0.0) { $0 + 20 + Double($1.seconds ?? 4 * ($1.reps ?? 0)) + Double(block.restSec) }
        }
    }

    private func detail(_ id: String, _ plan: WorkoutDraft.Request, area: String?, madeHere: Bool) -> GymCustomWorkoutDetail {
        GymCustomWorkoutDetail(workoutId: id, title: plan.title, description: plan.description, durationSec: seconds(plan), targetArea: area,
                               blocks: plan.blocks.enumerated().map { index, block in
            GymBlock(number: index + 1, rounds: block.rounds, items: block.items.map { item in
                GymBlockItem(movementId: item.movementId, name: Self.moves.first { $0.id == item.movementId }?.name, reps: item.reps, seconds: item.seconds,
                             restSec: block.restSec, eccentric: item.eccentric, chains: item.chains, spotter: item.spotter,
                             warmUpSet: item.warmUpSet, lastSet: item.lastSet)
            })
        }, madeHere: madeHere)
    }
}
