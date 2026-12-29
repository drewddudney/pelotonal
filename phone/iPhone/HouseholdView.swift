import SwiftUI
import RideCore

/// Home is the day: what is on, what came of the week, and the race. Lift, Ride, Screen Time and Profile own the rest.
struct HouseholdView: View {
    @ObservedObject var cloud: HouseholdCloud
    let me: Rider
    @ObservedObject var gym: HomeGymStore
    @ObservedObject var earned: EarnedTimeStore
    var openLift: () -> Void
    var openRide: () -> Void
    /// Leads from the made-up gym to one's own.
    var connect: () -> Void = {}
    @EnvironmentObject private var phone: PhoneStore
    @ObservedObject private var calories = CalorieShare.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var space
    @State private var path = NavigationPath()
    @State private var selectedRide: HouseholdRide?
    @State private var building = false
    /// A workout runs right now and stands where today's plan or result was.
    @State private var recording = false
    @State private var celebrations = 0
    @State private var prizePoint = ScreenPoint()
    @State private var refreshes = 0

    var body: some View {
        let ways = HomeWays(lift: openLift, ride: openRide, build: { building = true }, sheet: { selectedRide = $0 }, space: space) { route, picture in
            if let picture { path.append(RouteFromPicture(route: route, picture: picture)) } else { path.append(route) }
        }
        let rides = cloud.available ? cloud.rides : nil
        NavigationStack(path: $path) {
            ScrollView {
                Gym.Column {
                    if phone.isDemo { DemoLine(connect: connect) }
                    HomeToday(gym: gym, rides: rides, steps: earned.owner == me ? earned.stepsToday : nil,
                              mirror: phone.mirror, recording: $recording, ways: ways)
                    if let month = cloud.month, cloud.settings.races(me, on: month.start), gym.hasBike || !cloud.rides.isEmpty || !month.move.isEmpty { race(month) }
                    if let friends = gym.friends, friends.on { FriendsRow(friends: friends, rider: me) }
                    HomeRecent(gym: gym, coach: gym.coach, rides: rides, recording: recording, ways: ways)
                }
            }
            .defaultScrollAnchor(Demo.anchor)
            .background(Theme.background)
            .navigationTitle("Home")
            .navigationBarTitleDisplayMode(.inline)
            .coachStar()
            .ownPicture()
            .refreshable {
                async let rides: Void = cloud.refresh()
                async let plan: Void? = gym.coach.client == nil ? nil : gym.coach.loadToday(profile: gym.profileKey, quiet: true)
                await gym.refresh()
                await rides
                _ = await plan
                refreshes += 1
            }
            .sensoryFeedback(trigger: refreshes) { _, _ in gym.error == nil ? .success : .warning }
            .sensoryFeedback(.success, trigger: celebrations)
            .onChange(of: cloud.updated, initial: true) { _, _ in celebrateNewWins() }
            .task {
                guard Demo.flag("-motionRide") else { return }
                try? await Task.sleep(for: .seconds(1.5))
                selectedRide = cloud.rides.first { $0.rider == me }
            }
            .navigationDestination(for: LiftRoute.self) { page($0) }
            .navigationDestination(for: RouteFromPicture.self) { page($0.route).zoomTarget($0.picture, in: space) }
            .sheet(item: $selectedRide) { ride in
                NavigationStack {
                    RideDetailView(ride: ride, rides: cloud.rides, settings: cloud.settings)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { selectedRide = nil } } }
                }
            }
            // On a view of its own, so it doesn't share a presenter with the ride.
            .background { Color.clear.sheet(isPresented: $building) { WorkoutBuilderView(gym: gym) } }
        }
        .overlay { ConfettiBurst(shots: celebrations, origin: { prizePoint.point }).ignoresSafeArea() }
    }

    @ViewBuilder private func page(_ route: LiftRoute) -> some View {
        switch route {
        case .activity(let activity): ActivityDetailView(gym: gym, activity: activity)
        case .movement(let id, let name): MovementDetailView(gym: gym, movementId: id, name: name)
        case .custom(let workout): CustomWorkoutView(gym: gym, workout: workout)
        case .friends: FriendsPage(gym: gym)
        default: LiftView(gym: gym)
        }
    }

    private func race(_ month: Prize.Month) -> some View {
        VStack(alignment: .leading, spacing: Gym.under) {
            RaceHeader(month: month, prize: cloud.settings.prize(for: month.start), action: openRide)
                .onGeometryChange(for: CGPoint.self) { proxy in
                    let frame = proxy.frame(in: .global)
                    return CGPoint(x: frame.midX, y: frame.midY)
                } action: { prizePoint.point = $0 }
            Button(action: openRide) {
                VStack(alignment: .leading, spacing: 16) {
                    RaceBar(month: month, compactFor: me)
                    Text(month.sentence(for: me)).font(.subheadline).foregroundStyle(Theme.soft)
                    if CalorieNotice.needed(cloud.settings, month: month, me: me, share: calories.state), calories.state == .off || calories.state == .nothing {
                        Text(month.scoring == .move ? "Your calories don’t count yet. Tap to set up this iPhone."
                                : "From \(CalorieNotice.day(month.end)) this race counts calories. Tap to set up this iPhone.")
                            .font(.subheadline).foregroundStyle(Theme.accent)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .multilineTextAlignment(.leading).buttonStyle(.pressable)
            .accessibilityHint("Opens Ride for scoring details")
        }
    }

    private func celebrateNewWins() {
        guard cloud.available, !cloud.sample, !Demo.flag("-motionSkeleton") else { return }
        let wins = cloud.completed.filter { $0.winners.contains(me) && ($0.dollars[me] ?? 0) > 0 }
        let fresh = wins.filter { !WinCelebrations.seen($0.start, rider: me) }
        fresh.forEach { WinCelebrations.markSeen($0.start, rider: me) }
        guard let latest = fresh.first, latest.end == cloud.month?.start,
              Date().timeIntervalSince(latest.end) < 7 * 86_400 else { return }
        if !reduceMotion { celebrations += 1 }
        AccessibilityNotification.Announcement("You won \(prizeMonthName(latest.start)).").post()
    }
}

/// Says that nothing here is real, and leads to what is.
private struct DemoLine: View {
    let connect: () -> Void
    var body: some View {
        HStack(spacing: 14) {
            Text("This gym is made up.").font(.subheadline).foregroundStyle(Theme.secondary).frame(maxWidth: .infinity, alignment: .leading)
            Button("Connect Yours", action: connect).buttonStyle(.pill)
        }
    }
}

// MARK: - Where Home leads

/// Everything that opens from Home.
private struct HomeWays {
    let lift: () -> Void
    let ride: () -> Void
    let build: () -> Void
    let sheet: (HouseholdRide) -> Void
    let space: Namespace.ID
    /// A page of Home's own, and the large picture it was opened from (`zoomSource`), if it was one.
    let page: (LiftRoute, String?) -> Void

    func open(_ session: Session, from picture: String? = nil) {
        switch session {
        case .lift(let lift): page(.activity(lift), picture)
        case .ride(let ride): sheet(ride)
        case .other: break
        }
    }
}

// MARK: - One workout

/// A finished workout from the source that knows it best: the Tonal's history, the bike's rides, and the server's summary
/// for the gym's other machines, which have no page of their own on the phone. The summary also stands in for a source the
/// phone hasn't read yet (`readSources`), so `rides` is nil while the bike's rides aren't there.
private enum Session: Identifiable {
    case lift(GymActivity)
    case ride(HouseholdRide)
    case other(MachineWeek.Session, GymMark)

    var id: String {
        switch self {
        case .lift(let lift): return lift.id
        case .ride(let ride): return ride.id
        case .other(let session, _): return session.id
        }
    }
    var title: String {
        switch self {
        case .lift(let lift): return lift.title
        case .ride(let ride): return ride.shownTitle
        case .other(let session, let mark): return mark == .ride ? RideTitle.shown(session.title) : session.title
        }
    }
    func date(in zone: TimeZone) -> Date? {
        switch self {
        case .lift(let lift): return lift.start
        case .ride(let ride): return ride.completedAt
        case .other(let session, _): return session.date(in: zone)
        }
    }
    var opens: Bool { if case .other = self { return false } else { return true } }

    /// "46 min", "15.4 mi", "174 W": the time first.
    var facts: [String] {
        switch self {
        case .lift(let lift):
            return [lift.durationSec.flatMap { $0 > 0 ? GymFormat.minutes($0) : nil }, lift.volumeLb.flatMap { $0 > 0 ? GymFormat.pounds($0) : nil }].compactMap { $0 }
        case .ride(let ride):
            let miles = ride.hasMeasuredDistance ? ride.distanceMeters / Distance.metersPerMile : 0
            return [shortDuration(Double(ride.durationMs) / 1000), miles > 0 ? miles.formatted(.number.precision(.fractionLength(1))) + " mi" : nil,
                    ride.averageWatts.flatMap { $0 > 0 ? "\(Int($0.rounded())) W" : nil }].compactMap { $0 }
        case .other(let session, _):
            return session.facts.isEmpty && session.minutes > 0 ? [shortDuration(Double(session.minutes) * 60)] : session.facts
        }
    }
    /// "Yesterday · 46 min · 15.4 mi · 174 W"
    func line(_ zone: TimeZone) -> String {
        ([date(in: zone).map { dayWords($0, zone: zone) }].compactMap { $0 } + facts).joined(separator: " · ")
    }
    /// What it came to, in two parts for the end of a row: the second fact, or the time where there is no other.
    var result: (figure: String, unit: String)? {
        let facts = facts
        guard let fact = facts.dropFirst().first ?? facts.first, let space = fact.lastIndex(of: " ") else { return nil }
        return (String(fact[..<space]), String(fact[fact.index(after: space)...]))
    }

    var lead: Gym.Lead {
        switch self {
        case .lift: return .mark(.lift)
        case .ride(let ride): return .ride(ride.scene)
        case .other(let session, .ride): return .ride(RideScene(title: session.title, mode: ""))
        case .other(_, let mark): return .mark(mark)
        }
    }
    @MainActor @ViewBuilder func picture(_ gym: HomeGymStore) -> some View {
        switch self {
        case .lift(let lift):
            Gym.WorkoutPicture(asset: gym.workouts.first { $0.workoutId == lift.workoutId }?.assetId, client: gym.client, muscles: [lift.targetArea ?? "FULL BODY"])
        case .ride(let ride):
            RidePicture(ride)
        case .other(let session, .ride):
            RidePicture(RideScene(title: session.title, mode: ""))
        case .other(_, .lift):
            Gym.WorkoutPicture(asset: nil, client: nil, muscles: ["FULL BODY"])
        case .other(_, let mark):
            Gym.Light().overlay { Gym.Mark(mark, size: 84, grows: false).foregroundStyle(Theme.text) }
        }
    }

    // MARK: Finding them

    @MainActor private static func others(_ gym: HomeGymStore, rides: [HouseholdRide]?) -> [Session] {
        guard let week = gym.week else { return [] }
        let recent = week.beyond(gym.readSources(rides)).recent
        // Last week's local history can overlap the server list while this week's dashboard is on its way.
        return recent.filter { session in
            session.kind != "tonal" || !gym.history.contains { $0.id == session.id }
        }.map { .other($0, GymMark(machine: week.marks[$0.kind])) }
    }

    /// The last workout on every machine, the newest first, without the one the page shows large already (`but`).
    @MainActor static func latest(_ gym: HomeGymStore, rides: [HouseholdRide]?, but shown: String? = nil) -> [Session] {
        let zone = gym.timeZone, now = Date()
        var found: [Session] = []
        if let lift = gym.history.first(where: { $0.id != shown }) { found.append(.lift(lift)) }
        if let ride = rides?.first(where: { $0.rider == gym.rider && $0.id != shown && $0.countable(now: now) }) { found.append(.ride(ride)) }
        var kinds = Set<String>()
        for case .other(let session, let mark) in others(gym, rides: rides) where session.id != shown && kinds.insert(session.kind).inserted {
            found.append(.other(session, mark))
        }
        return found.sorted { ($0.date(in: zone) ?? .distantPast) > ($1.date(in: zone) ?? .distantPast) }
    }

    /// Everything of one day: lifts, then rides, then the rest.
    @MainActor static func on(_ day: Date, _ gym: HomeGymStore, rides: [HouseholdRide]?) -> [Session] {
        let zone = gym.timeZone, calendar = LiftWeek.calendar(zone), now = Date()
        let mine = (rides ?? []).filter { $0.rider == gym.rider && $0.countable(now: now) }
        let all = gym.history.map(Session.lift) + mine.map(Session.ride) + others(gym, rides: rides)
        return all.filter { $0.date(in: zone).map { calendar.isDate($0, inSameDayAs: day) } ?? false }
    }
}

/// What today is about, decided in one place: the page shows it large, and Recent leaves it out.
private enum Today {
    /// The coach's workout with a gym's ordinary equipment, for the days away.
    case travel(CoachPlan)
    case away(CoachAway)
    case planned(DailyLiftDay)
    case done(Session)
    /// The Tonal says the lift is done, but its results aren't here yet.
    case ticked(DailyLiftDay)
    case asking
    /// The Tonal answered: nothing for today.
    case free
    /// No Tonal here, or no answer from it: the last workout. Nobody can say that the day is free.
    case last(Session)
    case trouble(HomeGymError)
    case empty

    @MainActor init(_ gym: HomeGymStore, _ coach: CoachStore, rides: [HouseholdRide]?) {
        let key = gym.profileKey, zone = gym.timeZone, list = gym.dailyLift[key]?.today.value, plan = list?.todayItem
        let latest = Session.latest(gym, rides: rides), calendar = LiftWeek.calendar(zone)
        let lift = plan?.activityId.flatMap { id in gym.history.first { $0.id == id } } ?? gym.history.first { $0.start.map(calendar.isDateInToday) ?? false }
        let done = lift.map(Session.lift) ?? latest.first { $0.date(in: zone).map(calendar.isDateInToday) ?? false }
        if let travel = coach.today[key]?.value?.plan, travel.isGym {
            self = .travel(travel)
        } else if let away = coach.away[key]?.value?.away, away.away {
            // The Tonal can still hold a lift from before the trip.
            self = done.map(Today.done) ?? .away(away)
        } else if gym.asking {
            self = .asking
        } else if let plan, !plan.completed, plan.live != false {
            self = .planned(plan)
        } else if let plan, plan.completed, lift == nil {
            self = .ticked(plan)
        } else if let done {
            self = .done(done)
        } else if list != nil, gym.hasTonal {
            self = .free
        } else if let last = latest.first {
            self = .last(last)
        } else {
            self = gym.error.map(Today.trouble) ?? .empty
        }
    }

    /// The workout the page shows large.
    var session: Session? {
        switch self {
        case .done(let session), .last(let session): return session
        default: return nil
        }
    }
    /// A change of this cross-fades; new figures for the same thing don't.
    var kind: String {
        switch self {
        case .travel: return "travel"
        case .away: return "away"
        case .planned: return "planned"
        case .done(let session), .last(let session): return session.id
        case .ticked: return "ticked"
        case .asking: return "asking"
        case .free: return "free"
        case .trouble: return "trouble"
        case .empty: return "empty"
        }
    }
}

private extension HomeGymStore {
    /// Not a word yet about today.
    var asking: Bool { hasTonal && error == nil && (summary == nil || dailyLift[profileKey] == nil) }
}

/// "Today", "Yesterday", "Tuesday", "Nov 12", by the gym's calendar.
private func dayWords(_ date: Date, zone: TimeZone, now: Date = Date()) -> String {
    let calendar = LiftWeek.calendar(zone), style = Date.FormatStyle(timeZone: zone)
    let ago = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
    switch ago {
    case ...0: return "Today"
    case 1: return "Yesterday"
    case 2...6: return date.formatted(style.weekday(.wide))
    default: return date.formatted(style.month(.abbreviated).day())
    }
}

// MARK: - The top of the page

/// The greeting, the week, the one big thing and three figures. In a view of its own, because it goes through the rides.
private struct HomeToday: View {
    @ObservedObject var gym: HomeGymStore
    /// Nil while the bike's rides aren't there.
    let rides: [HouseholdRide]?
    let steps: Double?
    let mirror: WorkoutMirror
    @Binding var recording: Bool
    let ways: HomeWays
    /// A day of this week that was tapped, nil for today.
    @State private var day: Date?
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let now = Date(), week = PersonWeek(gym, rides: rides, now: now)
        let past = day.flatMap { day in week.days.contains { $0.date == day } ? Session.on(day, gym, rides: rides) : nil } ?? []
        VStack(alignment: .leading, spacing: 18) {
            Gym.PageHeader(name: gym.rider.name, zone: gym.timeZone).titleWhenGone("Home")
            Gym.WeekRow(week: week, zone: gym.timeZone, now: now, chosen: $day)
            // With nothing to show at all the notice in the hero's place says it.
            if let error = gym.error, gym.summary != nil || !Session.latest(gym, rides: rides).isEmpty {
                // The last known plan and figures stay; this says why they are old.
                Gym.QuietLine(text: error.title, systemImage: error.isConnectivity ? "wifi.slash" : "exclamationmark.circle",
                              action: ("Try Again", { Task { await gym.refresh() } }))
                    .disabled(gym.loading)
            }
            ZStack(alignment: .topLeading) {
                if past.isEmpty {
                    HomeRecording(mirror: mirror, member: gym.rider, recording: $recording, openRide: ways.ride, openLift: ways.lift) {
                        let plan = gym.dailyLift[gym.profileKey]?.today.value?.todayItem
                        let workout = plan.flatMap { plan in gym.workouts.first { $0.workoutId == plan.workoutId } }
                        Gym.WorkoutPicture(asset: workout?.assetId, client: gym.client, muscles: [workout?.targetArea ?? "FULL BODY"])
                    } otherwise: {
                        TodayHero(gym: gym, coach: gym.coach, rides: rides, ways: ways)
                    }
                    .transition(.opacity)
                } else {
                    PastDay(sessions: past, gym: gym, ways: ways).id(day).transition(.opacity)
                }
            }
            figures(week, now: now).padding(.top, 12)
        }
        // Whoever comes back to the app wants to see today.
        .onChange(of: phase) { _, phase in if phase == .background { day = nil } }
    }

    /// The two machines used most, as the server and every other device say it, and the days anything was done. Lifts and
    /// rides are counted by the phone itself, which hears of them first; the server's number stands in while it hasn't. What
    /// the phone counts stays, too, when the server doesn't know the machine yet.
    private func figures(_ week: PersonWeek, now: Date) -> some View {
        let zone = gym.timeZone
        let summary = gym.summary.flatMap { $0.dashboard.coversWeek(of: now, calendar: LiftWeek.calendar(zone)) ? Demo.fullWeek($0) : nil }
        let lifting = summary.map { LiftWeek.make($0, rider: gym.rider, now: now, calendar: LiftWeek.calendar(zone)) }
        // An answer from before Monday morning says nothing about this week.
        let monday = week.days.first?.date.formatted(Date.ISO8601FormatStyle(timeZone: zone).year().month().day())
        let server = gym.week.flatMap { $0.days.first?.date == monday ? $0 : nil }
        let own = Set((gym.history.isEmpty ? [] : ["tonal"]) + (rides?.isEmpty == false ? ["peloton-bike"] : []))
        var stats: [Gym.Stat] = MachineWeek.figured(server, own: own).compactMap { kind in
            switch kind {
            case "tonal":
                let pounds = lifting?.volume ?? server?.reportedValue(for: kind)
                return .init(value: pounds.map(Self.short) ?? "—", label: "lb lifted", mark: .dot,
                             spoken: pounds.map { "\(GymFormat.number($0)) pounds lifted this week" } ?? "Pounds lifted this week, unknown", action: ways.lift)
            case "peloton-bike":
                let minutes = rides.map { RideWeek(gym.rider, rides: $0, now: now, zone: zone).minutes } ?? server?.reportedValue(for: kind).flatMap { Int(exactly: $0) }
                return .init(value: minutes?.formatted() ?? "—", label: "min ridden", mark: .ring,
                             spoken: minutes.map { "\($0) minutes ridden this week" } ?? "Minutes ridden this week, unknown", action: ways.ride)
            default:
                return server?.figures.first { $0.kind == kind }.map { .init(value: $0.text, label: $0.word, mark: server?.mark(kind)) }
            }
        }
        let active = summary == nil && rides == nil && server == nil ? nil : week.activeDays
        stats.append(.init(value: active.map(String.init) ?? "—", label: active == 1 ? "active day" : "active days",
                           spoken: active.map { "\($0) active day\($0 == 1 ? "" : "s") this week" }))
        let streak = gym.hasTonal ? lifting?.streakWeeks ?? 0 : 0
        let line = [streak > 1 ? "\(streak)-week lifting streak" : nil, steps.map { "\(Int($0).formatted()) steps today" }]
            .compactMap { $0 }.joined(separator: type.isAccessibilitySize ? "\n" : " · ")
        return VStack(spacing: 16) {
            Gym.Stats(stats)
            // Its place is kept while the gym is asked.
            if !line.isEmpty || (gym.asking && gym.summary == nil) {
                Text(line.isEmpty ? " " : line).font(.footnote).foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, alignment: type.isAccessibilitySize ? .leading : .center)
                    .accessibilityHidden(line.isEmpty)
            }
        }
    }

    /// "8,980", "26.8K": the server's rule.
    private static func short(_ value: Double) -> String {
        value < 10_000 ? GymFormat.number(value) : (value / 1000).formatted(.number.precision(.fractionLength(0...1))) + "K"
    }
}

// MARK: - The one big thing

/// Today's one big thing. A free day offers one thing to do.
private struct TodayHero: View {
    @ObservedObject var gym: HomeGymStore
    @ObservedObject var coach: CoachStore
    let rides: [HouseholdRide]?
    let ways: HomeWays
    @Environment(\.coachEntry) private var entry
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let today = Today(gym, coach, rides: rides)
        ZStack(alignment: .topLeading) {
            switch today {
            case .travel(let plan): travelling(plan)
            case .away(let trip): AwayHero(coach: coach, profile: gym.profileKey, trip: trip)
            case .planned(let day): PlannedLift(gym: gym, day: day, workout: workout(day), ways: ways)
            case .done(let session): finished(session, facts: Self.tick("Done today", session.facts))
            case .ticked(let day): ticked(day)
            case .asking: Gym.HeroWaiting(label: "Loading today’s workout")
            case .free: free
            case .last(let session): finished(session, facts: Text(session.line(gym.timeZone)))
            case .trouble(let error):
                Gym.Notice(error, retry: { Task { await gym.refresh() } })
            case .empty:
                Gym.Notice(title: "Nothing Yet", detail: "Your first workout shows up here.", mark: .lift)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: today.kind)
    }

    private func workout(_ day: DailyLiftDay) -> GymCustomWorkout? { gym.workouts.first { $0.workoutId == day.workoutId } }

    private static func tick(_ words: String, _ more: [String] = []) -> Text {
        let tick = Text("\(Image(systemName: "checkmark.circle.fill")) \(words)").foregroundStyle(Theme.connected)
        return more.isEmpty ? tick : Text("\(tick) · \(more.joined(separator: " · "))")
    }

    private func finished(_ session: Session, facts: Text) -> some View {
        Button { ways.open(session, from: session.id) } label: {
            Gym.Hero(title: session.title, facts: facts, end: session.opens ? .arrow : .none) { session.picture(gym).zoomSource(session.id, in: ways.space, corner: 24) }
        }
        .buttonStyle(.pressable)
        .disabled(!session.opens)
    }

    private func ticked(_ day: DailyLiftDay) -> some View {
        Button(action: ways.lift) {
            Gym.Hero(title: day.title ?? "Today’s Lift", facts: Self.tick("Done today")) {
                Gym.WorkoutPicture(asset: workout(day)?.assetId, client: gym.client, muscles: [workout(day)?.targetArea ?? "FULL BODY"])
            }
        }
        .buttonStyle(.pressable)
    }

    // MARK: Away

    private func travelling(_ plan: CoachPlan) -> some View {
        let done = plan.status == CoachPlan.Status.completed
        let time = plan.minutes.flatMap { $0 > 0 ? [shortDuration(Double($0) * 60)] : nil } ?? []
        let words = plan.equipment.map { time + [$0] } ?? ["At the gym"] + time
        return Button(action: ways.lift) {
            Gym.Hero(title: plan.title ?? "Gym Workout", facts: done ? Self.tick("Done today", time) : Text(words.joined(separator: " · ")), end: .pill("Details")) {
                Gym.WorkoutPicture(asset: plan.blocks.flatMap(\.items).lazy.compactMap(\.imageAssetId).first, client: gym.client, muscles: ["FULL BODY"])
            }
        }
        .buttonStyle(.pressable)
        .accessibilityHint("Opens Lift with the movements")
    }

    // MARK: A free day

    private var free: some View {
        let last = gym.history.first
        return Gym.OpenHero(title: "Nothing Planned", facts: last?.start.map { Text("Last lift \(dayWords($0, zone: gym.timeZone).lowercasedDay)") }) {
            Gym.WorkoutPicture(asset: nil, client: nil, muscles: [last?.targetArea ?? "FULL BODY"])
        } end: {
            if let entry {
                Button("Plan with \(Coach.name)", action: entry.open).buttonStyle(.filledPill)
            } else if gym.profile?.canWrite == true {
                Button("Build a Workout", action: ways.build).buttonStyle(.filledPill)
            }
        }
    }
}

private extension String {
    /// Inside a sentence: "today" and "yesterday", but "Tuesday" and "Nov 12".
    var lowercasedDay: String { ["Today", "Yesterday"].contains(self) ? lowercased() : self }
}

/// Today's lift as the Tonal has it ready. How many movements it has only the workout itself knows, which is asked for here.
private struct PlannedLift: View {
    let gym: HomeGymStore
    let day: DailyLiftDay
    let workout: GymCustomWorkout?
    let ways: HomeWays
    /// Movements by workout, kept for the next time the page shows it: its line shouldn't grow again.
    @State private var counted = Self.known
    private static var known: [String: Int] = [:]
    @Environment(\.coachEntry) private var entry

    var body: some View {
        let movements = day.workoutId.flatMap { counted[$0] }
        Button {
            if let workout { ways.page(.custom(workout), workout.id) } else { ways.lift() }
        } label: {
            Gym.Hero(day.title ?? workout?.title ?? "Today’s Lift",
                     facts: [(workout?.durationSec ?? day.durationSec).map { GymFormat.minutes($0) }, GymFormat.area(workout?.targetArea),
                             movements.map { "\($0) movement\($0 == 1 ? "" : "s")" }].compactMap { $0 }.joined(separator: " · "),
                     end: .pill("Details")) {
                Gym.WorkoutPicture(asset: workout?.assetId, client: gym.client, muscles: [workout?.targetArea ?? "FULL BODY"])
                    .zoomSource(workout?.id ?? "", in: ways.space, corner: 24)
            }
        }
        .buttonStyle(.pressable)
        .accessibilityHint("Shows the movements in this workout")
        // A little more than the hero itself, or the round corner cuts off the first letters.
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 34, style: .continuous).inset(by: -10))
        .contextMenu {
            if let entry { Button("Adjust with \(Coach.name)", systemImage: "sparkles", action: entry.open) }
            if gym.profile?.canWrite == true { Button("Build a Workout", systemImage: "plus", action: ways.build) }
        }
        .task(id: day.workoutId) {
            guard let id = day.workoutId, let detail = try? await gym.client?.customWorkout(profile: gym.profileKey, id: id), !Task.isCancelled else { return }
            // As the workout's own page counts them.
            let count = detail.blocks.flatMap(\.items).count
            guard count > 0, counted[id] != count else { return }
            Self.known[id] = count
            withAnimation(.easeOut(duration: 0.2)) { counted[id] = count }
        }
    }
}

/// A day of the week that was tapped: its workout with the picture, and whatever else was done that day in rows under it.
private struct PastDay: View {
    let sessions: [Session]
    let gym: HomeGymStore
    let ways: HomeWays

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let first = sessions.first {
                Button { ways.open(first, from: first.id) } label: {
                    Gym.Hero(first.title, facts: first.line(gym.timeZone), end: first.opens ? .arrow : .none) { first.picture(gym).zoomSource(first.id, in: ways.space, corner: 24) }
                }
                .buttonStyle(.pressable).disabled(!first.opens)
            }
            ForEach(sessions.dropFirst()) { session in
                SessionRow(session: session, gym: gym, ways: ways, dated: false, rule: session.id != sessions.last?.id)
                    .padding(.top, session.id == sessions[1].id ? 8 : 0)
            }
        }
    }
}

// MARK: - Recent

private struct HomeRecent: View {
    @ObservedObject var gym: HomeGymStore
    @ObservedObject var coach: CoachStore
    let rides: [HouseholdRide]?
    let recording: Bool
    let ways: HomeWays

    var body: some View {
        let sessions = Session.latest(gym, rides: rides, but: recording ? nil : Today(gym, coach, rides: rides).session?.id)
        if !sessions.isEmpty {
            VStack(alignment: .leading, spacing: Gym.close) {
                Gym.SectionHeader(title: "Recent")
                VStack(spacing: 0) {
                    ForEach(sessions) { SessionRow(session: $0, gym: gym, ways: ways, dated: true, rule: $0.id != sessions.last?.id) }
                }
            }
        }
    }
}

/// What it was, when or how long, and what it came to: "Free Ride", "Yesterday · 46 min", "15.4 mi".
private struct SessionRow: View {
    let session: Session
    let gym: HomeGymStore
    let ways: HomeWays
    /// Under a day that was tapped, the day needs no second word: "46 min · 174 W".
    let dated: Bool
    let rule: Bool

    var body: some View {
        let facts = session.facts, result = session.result
        let day = session.date(in: gym.timeZone).map { dayWords($0, zone: gym.timeZone) }
        // The second fact, or the only one, stands at the right.
        let time = facts.count > 1 ? facts.first : nil
        let detail = ([dated ? day : nil, time].compactMap { $0 } + (dated ? [] : facts.dropFirst(2))).joined(separator: " · ")
        let row = Gym.Row(session.lead, session.title, detail: detail.isEmpty ? nil : detail,
                          figure: result?.figure, unit: result?.unit, chevron: session.opens, rule: rule)
        if session.opens {
            Button { ways.open(session) } label: { row }.buttonStyle(.row)
        } else {
            row
        }
    }
}

/// Which won months this phone has already celebrated, per rider, so the confetti shows once per month.
private enum WinCelebrations {
    static func key(_ month: Date, _ rider: Rider) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = HomeTime.zone
        let parts = calendar.dateComponents([.year, .month], from: month)
        return "household.celebrated.\(rider.rawValue).\(parts.year ?? 0)-\(String(format: "%02d", parts.month ?? 0))"
    }
    static func seen(_ month: Date, rider: Rider) -> Bool { UserDefaults.standard.bool(forKey: key(month, rider)) }
    static func markSeen(_ month: Date, rider: Rider) { UserDefaults.standard.set(true, forKey: key(month, rider)) }
}
