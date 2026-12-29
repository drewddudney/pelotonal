import SwiftUI
import RideCore

/// The bike's tab. A ride being recorded comes first, and the last one is the page's picture. Then this week, the month's
/// race, the week's challenges, half a year of minutes, and the way to every ride and to the statistics.
struct RideView: View {
    @ObservedObject var cloud: HouseholdCloud
    /// Whether the gym has a bike, as far as its server has said.
    var hasBike = true
    @EnvironmentObject private var store: PhoneStore
    @ObservedObject private var calories = CalorieShare.shared
    @Environment(ArcadeController.self) private var arcade
    @State private var path = NavigationPath()
    @State private var kept = RideFigures.Kept()
    @State private var showingChallenges = false
    @State private var showingScoring = false
    /// Rides may still be on their way: no page about their absence in the first moments.
    @State private var patient = true

    enum Route: Hashable { case schedule, history, statistics }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                Gym.Column {
                    LiveRideSection(mirror: store.mirror, member: store.rider, cloud: cloud)
                    if let month = cloud.month, hasBike || !cloud.rides.isEmpty || !month.move.isEmpty { // without any there's a month, too, but an empty one
                        let mine = kept.figures(of: store.rider, in: cloud)
                        lastRide(mine)
                        week(mine)
                        if cloud.settings.races(store.rider, on: month.start) { race(month) } else { own(mine, since: month.start) }
                        if CalorieNotice.needed(cloud.settings, month: month, me: store.rider, share: calories.state) {
                            CalorieNotice(settings: cloud.settings, month: month, me: store.rider)
                        }
                        if let challenges = mine.challenges { challengesSection(challenges) }
                        minutes(mine)
                        allRides(mine)
                        statistics
                    } else {
                        if !hasBike {
                            Gym.Notice(title: "No Bike Yet", detail: "Add one to My Gym on Profile, and its rides show up here.", mark: .ride)
                        } else if cloud.loading || (patient && !cloud.refreshFailed) {
                            RidesWaiting()
                        } else {
                            Gym.Notice(title: "Bike History Unavailable", detail: cloud.status, mark: .ride,
                                       retry: { Task { await cloud.refresh() } })
                        }
                        watchRides
                    }
                }
            }
            .defaultScrollAnchor(Demo.anchor)
            .background(Theme.background)
            .refreshable { await cloud.refresh() }
            .navigationTitle("Ride")
            .coachStar()
            .ownPicture()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Class Schedule", systemImage: "calendar") { path.append(Route.schedule) }
                        Button("Bike Controller", systemImage: "gamecontroller", action: arcade.openController)
                    } label: { Label("Ride options", systemImage: "ellipsis") }
                    .tint(Theme.text)
                }
            }
            .sheet(isPresented: $showingChallenges) { ChallengesView(rides: cloud.rides, settings: cloud.settings, sample: cloud.sample) }
            .sheet(isPresented: $showingScoring) {
                if let month = cloud.month {
                    ScoringSheet(month: month, before: cloud.completed, together: cloud.settings.pair(on: Date()).count == 2)
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .schedule: ClassScheduleView(club: cloud.available ? cloud.settings.club : store.directory?.ownClub)
                case .history: HistoryList(cloud: cloud) { path.append($0) }
                case .statistics: StatisticsView(cloud: cloud) { path.append($0) }
                }
            }
            .navigationDestination(for: HistoryRoute.self) { route in
                switch route {
                case .ride(let id):
                    if let ride = cloud.rides.first(where: { $0.id == id }) {
                        RideDetailView(ride: ride, rides: cloud.rides, settings: cloud.settings)
                    }
                case .watch(let id):
                    if let record = store.watchRides.first(where: { $0.id == id }) { WatchRideDetailView(record: record) }
                }
            }
            .task {
                try? await Task.sleep(for: .seconds(4))
                patient = false
            }
            .task { await openDemo() }
        }
    }

    // MARK: The last ride and its week

    private func lastRide(_ mine: RideFigures) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if cloud.refreshFailed, let date = cloud.updated {
                Gym.QuietLine(text: "Showing saved rides from \(date.formatted(date: .abbreviated, time: .shortened))")
            }
            if let ride = mine.last {
                Button { path.append(HistoryRoute.ride(ride.id)) } label: {
                    Gym.Hero(ride.shownTitle, facts: RideWords.facts(ride)) { RidePicture(ride) }
                }
                .buttonStyle(.pressable)
                .accessibilityHint("Shows the ride’s figures and charts")
            } else {
                Gym.Hero("No Rides Yet", facts: "Your first ride on the bike shows up here.", end: .none) { RidePicture(.ride) }
            }
        }
    }

    private func week(_ mine: RideFigures) -> some View {
        let minutes = mine.week.minutes, rides = mine.week.rides, miles = RideWords.miles(mine.weekMeters, in: rides)
        let goal = cloud.settings.goalMinutes[store.rider].flatMap { $0 > 0 ? Int($0) : nil }
        return VStack(alignment: .leading, spacing: 20) {
            Gym.Stats([
                .init(value: "\(minutes)", label: goal.map { "of \($0) min" } ?? "min",
                      spoken: goal.map { "\(minutes) of \($0) minutes this week" } ?? "\(minutes) minutes this week"),
                .init(value: "\(rides)", label: rides == 1 ? "ride" : "rides", spoken: "\(rides) \(rides == 1 ? "ride" : "rides") this week"),
                .init(value: miles, label: "miles", spoken: miles == "—" ? "Miles not measured this week" : "\(miles) miles this week")
            ])
            VStack(alignment: .leading, spacing: 10) {
                if let goal { Gym.Meter(fraction: Double(minutes) / Double(goal)) }
                if let goal, minutes >= goal {
                    Label { Text("Goal met this week") } icon: { Image(systemName: "checkmark").fontWeight(.bold).foregroundStyle(Theme.connected) }
                } else {
                    Text(goal.map { "\($0 - minutes) min to go this week" } ?? "This week · resets Monday")
                }
            }
            .font(.footnote).foregroundStyle(Theme.secondary)
        }
    }

    // MARK: The race

    private func race(_ month: Prize.Month) -> some View {
        let left = Prize.daysLeft(now: Date()), ends = left == 0 ? "Ends tonight" : "\(left) day\(left == 1 ? "" : "s") left"
        return VStack(alignment: .leading, spacing: Gym.under) {
            RaceHeader(month: month, prize: cloud.settings.prize(for: month.start))
            RaceBar(month: month)
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    Text("\(month.sentence(for: store.rider)) \(ends).")
                    if month.move.isEmpty, let missing = month.missing(at: Date()) { Text(missing).foregroundStyle(Theme.secondary) }
                }
                .font(.subheadline).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
                Button { showingScoring = true } label: { Gym.Row(.none, "How Scoring Works", rule: false) }
                    .buttonStyle(.row)
            }
        }
    }

    /// Without a race the month is this rider's own.
    private func own(_ mine: RideFigures, since start: Date) -> some View {
        let month = mine.month
        return VStack(alignment: .leading, spacing: Gym.under) {
            Gym.SectionHeader(title: prizeMonthName(start))
            Gym.Stats([
                .init(value: month.minutes.formatted(), label: "min", spoken: "\(month.minutes) minutes this month"),
                .init(value: "\(month.rides)", label: month.rides == 1 ? "ride" : "rides", spoken: "\(month.rides) \(month.rides == 1 ? "ride" : "rides") this month"),
                .init(value: RideWords.miles(month.meters, in: month.rides), label: "miles")
            ])
        }
    }

    private func challengesSection(_ result: Challenges.Result) -> some View {
        VStack(alignment: .leading, spacing: Gym.close) {
            Gym.SectionHeader(title: "Challenges", qualifier: ChallengeStyle.resets(result.week, now: Date()),
                              action: { showingChallenges = true }, actionTitle: "Shows this week in full, and past weeks")
            ForEach(result.progress) { p in
                Button { showingChallenges = true } label: { ChallengeLine(progress: p, members: cloud.settings.pair(on: Date())) }
                    .buttonStyle(.pressable)
                    .accessibilityHint("Opens this week’s challenges")
            }
        }
    }

    // MARK: Everything before

    private func minutes(_ mine: RideFigures) -> some View {
        VStack(alignment: .leading, spacing: Gym.close) {
            Gym.SectionHeader(title: "Minutes", qualifier: "26 weeks")
            if let best = mine.weeks.map(\.value).max(), best > 0 {
                Gym.Bars(bars: mine.weeks, headline: ("\(mine.usual)", "min a week, last 12 weeks"),
                         summary: "Minutes a week. \(mine.usual) on average over the last 12 weeks, \(Int(best)) in the best week.")
            } else {
                Text("Your first ride starts this chart.").font(.subheadline).foregroundStyle(Theme.secondary)
            }
        }
    }

    /// Every ride there is, and the last few to swipe through.
    private func allRides(_ mine: RideFigures) -> some View {
        VStack(alignment: .leading, spacing: Gym.under) {
            Gym.SectionHeader(title: "All Rides", action: { path.append(Route.history) }, actionTitle: "Shows every ride by month")
            if !mine.earlier.isEmpty {
                Gym.Shelf {
                    ForEach(mine.earlier) { ride in
                        Button { path.append(HistoryRoute.ride(ride.id)) } label: {
                            Gym.ShelfCard(title: ride.shownTitle, line: RideWords.facts(ride, watts: false)) { RidePicture(ride) }
                        }
                        .buttonStyle(.pressable)
                    }
                }
            }
        }
    }

    /// Without the bike's history the Watch's workouts stay in reach.
    private var watchRides: some View {
        Button { path.append(Route.history) } label: {
            Gym.Row(.mark(.watch), "Watch Rides", detail: "Recorded on your Apple Watch", rule: false)
        }
        .buttonStyle(.row)
    }

    private var statistics: some View {
        Button { path.append(Route.statistics) } label: {
            Gym.Row(.mark(.cup), cloud.completed.isEmpty ? "Statistics" : "Statistics and Past Months", detail: lastMonth, rule: false)
        }
        .buttonStyle(.row)
    }

    /// "Alex won November", once a month has been decided.
    private var lastMonth: String? {
        guard let month = cloud.completed.first, month.complete, month.ranked.count > 1, !month.winners.isEmpty else { return nil }
        let name = prizeMonthName(month.start)
        return month.winners.count == 1 ? "\(month.winners[0].name) won \(name)" : "\(name) was a tie"
    }

    // MARK: Preview-build demo switches (simulator screenshots only)

    private func openDemo() async {
        if Demo.flag("-demoPlan") { path.append(Route.schedule) }
        if Demo.flag("-demoStatistics") { path.append(Route.statistics) }
        if Demo.value("demoTab") == "history" || Demo.flag("-demoRideCharts") { path.append(Route.history) }
        guard Demo.flag("-demoChallenges") || Demo.flag("-demoScoringOpen") else { return }
        try? await Task.sleep(for: .seconds(1.2))
        showingScoring = Demo.flag("-demoScoringOpen")
        showingChallenges = !showingScoring && cloud.settings.pair(on: Date()).count == 2
    }
}

// MARK: - What the tab shows of one person's rides

/// The last ride, this week, 26 weeks and the challenges. It goes through every ride there is, so it is worked out once for
/// a person, a list and a day (`Kept`), not for every redraw of the page.
private struct RideFigures {
    /// Newest first: the page's picture, then the shelf.
    private(set) var last: HouseholdRide?
    private(set) var earlier: [HouseholdRide] = []
    let week: RideWeek
    private(set) var weekMeters = 0.0
    /// This month, for whoever isn't in a race.
    private(set) var month = (minutes: 0, rides: 0, meters: 0.0)
    /// Minutes in each of the last 26 weeks, this one at the end.
    let weeks: [Gym.Bar]
    /// Minutes a week over the last twelve, this one included, as the Tonal counts pounds.
    let usual: Int
    let challenges: Challenges.Result?

    private init(_ source: Kept.Source, now: Date) {
        let calendar = LiftWeek.calendar(HomeTime.zone), monday = RideWeek.start(containing: now)
        let starts = (0..<26).map { calendar.date(byAdding: .day, value: 7 * ($0 - 25), to: monday) ?? monday }
        var spent = [Int64](repeating: 0, count: starts.count)
        let since = Prize.monthStart(containing: now)
        var seen = Set<String>(), monthMs: Int64 = 0
        for ride in source.rides where ride.rider == source.rider && ride.countable(now: now) && seen.insert(ride.id).inserted {
            if last == nil { last = ride } else if earlier.count < 8 { earlier.append(ride) }
            if let date = ride.completedAt, date >= since {
                month.rides += 1
                monthMs += ride.durationMs
                if ride.hasMeasuredDistance { month.meters += ride.distanceMeters }
            }
            guard let date = ride.completedAt, let index = starts.lastIndex(where: { $0 <= date }) else { continue }
            spent[index] += ride.durationMs
            if index == starts.count - 1, ride.hasMeasuredDistance { weekMeters += ride.distanceMeters }
        }
        month.minutes = RideWeek.minutes(for: monthMs)
        let current = RideWeek(source.rider, rides: source.rides, now: now)
        week = current
        usual = Int((Double(spent.suffix(12).reduce(0, +)) / 60_000 / 12).rounded())
        let style = Date.FormatStyle(timeZone: HomeTime.zone)
        weeks = zip(starts, spent).enumerated().map { index, item in
            let minutes = index == 25 ? current.minutes : RideWeek.minutes(for: item.1)
            return Gym.Bar(id: index, value: Double(minutes), figure: "\(minutes)",
                           words: index == 25 ? "min this week" : index == 24 ? "min last week" : "min, week of \(item.0.formatted(style.month(.wide).day()))",
                           tick: Gym.Bar.month(of: item.0, calendar))
        }
        let result = source.pair.count == 2 ? Challenges.current(rides: source.rides, now: now, race: source.race, members: source.pair) : nil
        challenges = result.flatMap { $0.progress.isEmpty ? nil : $0 }
    }

    /// Holds the figures between redraws. Not observed: whoever asks gets them in the same pass.
    final class Kept {
        fileprivate struct Source: Equatable {
            let rider: Rider
            /// The two with weekly challenges.
            let pair: [Rider]
            let race: RaceRules
            let rides: [HouseholdRide]
            let day: Date
        }
        private var known: (source: Source, figures: RideFigures)?

        @MainActor func figures(of rider: Rider, in cloud: HouseholdCloud) -> RideFigures {
            let now = Date()
            let source = Source(rider: rider, pair: cloud.settings.pair(on: now), race: cloud.settings.race, rides: cloud.rides,
                                day: LiftWeek.calendar(HomeTime.zone).startOfDay(for: now))
            if let known, known.source == source { return known.figures }
            let figures = RideFigures(source, now: now)
            known = (source, figures)
            return figures
        }
    }
}

/// A ride in few words, the same on every page of the tab.
enum RideWords {
    /// "Today", "Yesterday", "Tuesday" for the days before that, then "Dec 3", with the year once it is another one.
    static func day(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "Date not recorded" }
        let calendar = Calendar.current
        let ago = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? .max
        switch ago {
        case 0: return "Today"
        case 1: return "Yesterday"
        case 2...6: return date.formatted(.dateTime.weekday(.wide))
        default:
            let style = Date.FormatStyle.dateTime.month(.abbreviated).day()
            return date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? style : style.year())
        }
    }

    /// "15.4": one decimal is enough beside other words. A ride's own page has the hundredths that the bike shows. Rides of
    /// which none has measured its distance are "—", not 0.
    static func miles(_ meters: Double, in rides: Int = 0) -> String {
        guard meters > 0 else { return rides > 0 ? "—" : "0" }
        return (meters / Distance.metersPerMile).formatted(.number.precision(.fractionLength(1)))
    }

    /// "Yesterday · 46 min · 15.4 mi · 174 W", without what the bike didn't measure.
    static func facts(_ ride: HouseholdRide, watts: Bool = true) -> String {
        var parts = [day(ride.completedAt), shortDuration(Double(ride.durationMs) / 1000)]
        if ride.hasMeasuredDistance, ride.distanceMeters > 0 { parts.append(miles(ride.distanceMeters) + " mi") }
        if watts, let power = ride.averageWatts, power > 0 { parts.append("\(Int(power.rounded())) W") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Waiting

/// The first load: the places of the picture, its words and the week's figures.
private struct RidesWaiting: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Gym.gap) {
            Gym.HeroWaiting(label: "Loading rides")
            HStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { _ in
                    SkeletonBlock(width: 64, height: 40, fill: Theme.card).frame(maxWidth: .infinity)
                }
            }
            .shimmering()
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Scoring

/// "How Scoring Works": what this month is raced on, as a picture first and in a few sentences under it. Then the months
/// that were raced on something else, so that an old result can still be looked up.
private struct ScoringSheet: View {
    let month: Prize.Month
    /// The finished months, newest first.
    let before: [Prize.Month]
    /// Two people have challenges this week. They pay into a race for points or miles.
    let together: Bool
    @Environment(\.dynamicTypeSize) private var type

    /// The finished months by their rule, without this month's and without those nobody scored in.
    private var others: [[Prize.Month]] {
        let scored = before.filter { month in month.scoring != self.month.scoring && month.ranked.contains { month.total($0) > 0 } }
        return [RaceRules.Counts.move, .points, .distance, .calories, .time, .rides].map { rule in scored.filter { $0.scoring == rule } }.filter { !$0.isEmpty }
    }

    var body: some View {
        let bonus = together && month.rule.paysBonus
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("How Scoring Works").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text(prizeMonthName(month.start)).font(.subheadline).foregroundStyle(Theme.secondary)
                }
                switch month.scoring {
                case .points:
                    ZonePoints()
                    words("Points for each minute in a heart zone, counted to the second once the ride is saved.",
                          bonus ? "Weekly challenges add a bonus, also for a ride without heart rate." : nil, shares)
                case .move:
                    Gym.Ring(fraction: 0.78, color: Theme.live, lineWidth: 14)
                        .overlay { Image(systemName: "flame.fill").font(.system(size: 32, weight: .semibold)).foregroundStyle(Theme.live) }
                        .frame(width: 112, height: 112)
                        .frame(maxWidth: .infinity)
                    words(CalorieNotice.words(month.rule, month.ranked),
                          "Your watch does the counting, so wear it. Each iPhone shares its own total about once an hour, and again when you open Pelotonal.",
                          "The month is final once \(month.ranked.count == 2 ? "both iPhones have" : "every iPhone has") counted it on the 1st.",
                          together && before.contains(where: \.rule.paysBonus) ? "Weekly challenges no longer add to the race." : nil)
                case .distance:
                    words("The measured miles of every saved ride\(bonus ? ", and what the weekly challenges add" : "").", shares)
                case .calories: words("The calories of every saved ride, worked out from the bike’s measured power.", shares)
                case .time: words("Every minute of every saved ride.", shares)
                case .rides: words("One for every saved ride, however long.", shares)
                }
                ForEach(others, id: \.first?.id) { earlier($0) }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .presentationDetents(type >= .xxLarge ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
    }

    /// Whose score is adjusted, outside the Move months, which say so themselves.
    private var shares: String? {
        let lines = month.ranked.compactMap { rider in month.rule.multiplier(rider).map { "\(rider.name)’s score counts\u{00A0}×\u{00A0}\($0) to make it a fair race." } }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }

    /// How the months before counted: their names, the picture of their rule, one sentence.
    @ViewBuilder private func earlier(_ months: [Prize.Month]) -> some View {
        let bonus = months[0].rule.paysBonus ? ", and what the weekly challenges added" : ""
        VStack(alignment: .leading, spacing: 14) {
            Text(names(months)).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            switch months[0].scoring {
            case .points:
                ZonePoints(height: 72)
                words("Points for each minute in a heart zone\(bonus).")
            case .move: words("The active calories on the red Move ring.")
            case .distance: words("The measured miles of every saved ride\(bonus).")
            case .calories: words("The calories of every saved ride.")
            case .time: words("Every minute of every saved ride.")
            case .rides: words("One for every saved ride.")
            }
        }
        .padding(.top, 16)
    }

    /// "October – November", with the year once it is another one.
    private func names(_ months: [Prize.Month]) -> String {
        guard let last = months.first?.start, let first = months.last?.start else { return "" }
        func year(_ date: Date) -> Int { LiftWeek.calendar(HomeTime.zone).component(.year, from: date) }
        let end = prizeMonthName(last, year: year(last) != year(month.start))
        return first == last ? end : prizeMonthName(first, year: year(first) != year(last)) + " – " + end
    }

    private func words(_ lines: String?...) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(lines.compactMap { $0 }, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
        }
        .font(.subheadline).foregroundStyle(Theme.soft)
    }
}

/// What a minute in each zone is worth, as five bars. As rows once the letters are too large for the names to fit under them.
private struct ZonePoints: View {
    var height: CGFloat = 112
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let points = ZoneScore.pointsPerMinute, top = points.max() ?? 1
        Group {
            if type >= .xxLarge {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(points.indices, id: \.self) { index in
                        HStack(spacing: 12) {
                            Theme.Dot(color: Theme.zone(index + 1), size: 14)
                            VStack(alignment: .leading, spacing: 0) { name(index) }
                            Spacer(minLength: 8)
                            Text(points[index].formatted()).fontWeight(.bold)
                        }
                    }
                }
            } else {
                HStack(alignment: .bottom, spacing: 10) {
                    ForEach(points.indices, id: \.self) { index in
                        VStack(spacing: 8) {
                            Text(points[index].formatted()).font(.title3.bold())
                            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.zone(index + 1))
                                .frame(height: height * points[index] / top)
                            VStack(spacing: 1) { name(index) }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Points a minute")
        .accessibilityValue(points.indices.map { "zone \($0 + 1), \(Effort.zoneNames[$0]), \(points[$0].formatted())" }.joined(separator: "; "))
    }

    /// "Zone 3" and "Tempo": challenges use the number, a ride's page both.
    @ViewBuilder private func name(_ index: Int) -> some View {
        Text("Zone \(index + 1)").font(.footnote.weight(.semibold)).foregroundStyle(Theme.text)
        Text(Effort.zoneNames[index]).font(.caption2).foregroundStyle(Theme.secondary).lineLimit(1).minimumScaleFactor(0.8)
    }
}
