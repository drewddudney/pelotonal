import SwiftUI
import Charts
import RideCore

/// Where the Lift tab can go.
enum LiftRoute: Hashable {
    case activity(GymActivity)
    case allActivity
    case movement(id: String, name: String)
    case allMovements
    case custom(GymCustomWorkout)
    case allCustom
    /// Friends in other homes.
    case friends
}

/// A page and the picture it opens out of (`zoomSource`). The path carries both: the page has to know it while it is made.
struct RouteFromPicture: Hashable {
    let route: LiftRoute
    let picture: String
}

/// Lift opens on the one lift of the day. The saved workouts and the last lifts follow it; the long view (weeks, records, every
/// movement) waits behind Progress and is only built when asked for.
struct LiftView: View {
    private enum Section { case workouts, progress }

    @ObservedObject var gym: HomeGymStore
    @EnvironmentObject private var phone: PhoneStore
    @State private var section: Section = Demo.value("demoLiftRoute") == "progress" ? .progress : .workouts
    @State private var path = NavigationPath()
    @State private var building = false
    @State private var dailyLiftSettings = false
    @State private var refreshes = 0
    @State private var demoOpened = false
    @Namespace private var space
    @Environment(\.coachEntry) private var coach

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                Gym.Column {
                    LiveLiftSection(mirror: phone.mirror, member: gym.rider)
                    if gym.summary == nil && section == .workouts { today(onlyTravel: true) }
                    content
                }
            }
            .defaultScrollAnchor(Demo.anchor)
            .background(Theme.background)
            .navigationTitle("Lift")
            .coachStar()
            .ownPicture()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { building = true } label: { Image(systemName: "plus") }
                        .tint(Theme.text)
                        .disabled(gym.profile?.canWrite != true || !gym.hasTonal)
                        .accessibilityLabel("Build a workout")
                }
            }
            .refreshable {
                async let plan: Void = gym.coach.loadToday(profile: gym.profileKey, quiet: true)
                await gym.refresh()
                _ = await plan
                refreshes += 1
            }
            .sensoryFeedback(trigger: refreshes) { _, _ in gym.error == nil ? .success : .warning }
            .task(id: gym.profileKey) {
                if gym.summary == nil { await gym.refresh() }
            }
            .onChange(of: gym.profileKey) {
                path = NavigationPath()
                building = false
                dailyLiftSettings = false
            }
            .navigationDestination(for: LiftRoute.self) { page($0) }
            .navigationDestination(for: RouteFromPicture.self) { page($0.route).zoomTarget($0.picture, in: space) }
            .sheet(isPresented: $building) { WorkoutBuilderView(gym: gym) }
            // On a view of its own, so it doesn't share a presenter with the builder.
            .background { Color.clear.sheet(isPresented: $dailyLiftSettings) { DailyLiftSettingsView(gym: gym) } }
            .task { await openDemoRoute() }
        }
    }

    @ViewBuilder private func page(_ route: LiftRoute) -> some View {
        switch route {
        case .activity(let activity): ActivityDetailView(gym: gym, activity: activity)
        case .allActivity: ActivityListView(gym: gym)
        case .movement(let id, let name): MovementDetailView(gym: gym, movementId: id, name: name)
        case .allMovements: MovementStatsView(gym: gym)
        case .custom(let workout): CustomWorkoutView(gym: gym, workout: workout)
        case .allCustom: CustomWorkoutsView(gym: gym, space: space, build: { building = true })
        case .friends: FriendsPage(gym: gym)
        }
    }

    private func open(_ route: LiftRoute, from picture: String? = nil) {
        if let picture { path.append(RouteFromPicture(route: route, picture: picture)) } else { path.append(route) }
    }

    @ViewBuilder private var content: some View {
        if let summary = gym.summary {
            VStack(alignment: .leading, spacing: 16) {
                if let error = gym.error, error.isConnectivity { Gym.QuietLine(error) }
                Picker("Lift", selection: $section) {
                    Text("Workouts").tag(Section.workouts)
                    Text("Progress").tag(Section.progress)
                }
                .pickerStyle(.segmented)
                .sensoryFeedback(.selection, trigger: section)
            }
            .padding(.bottom, -10)
            switch section {
            case .workouts:
                today()
                saved
                recent
            case .progress:
                LiftProgress(gym: gym, summary: Demo.fullWeek(summary), space: space, open: open)
            }
        } else if let error = gym.error {
            Gym.Notice(error, mark: .lift, retry: { Task { await gym.refresh() } })
        } else if !gym.hasTonal {
            Gym.Notice(title: "No Tonal Yet", detail: "Once your gym has one, its workouts show up here by themselves.", mark: .lift)
        } else {
            Gym.HeroWaiting(label: "Loading workouts")
        }
    }

    private func today(onlyTravel: Bool = false) -> some View {
        LiftToday(gym: gym, coach: gym.coach, space: space, settings: { dailyLiftSettings = true }, build: { building = true },
                  open: open, onlyTravel: onlyTravel)
    }

    /// Today's plan is one of them too. It stands above, so the shelf begins with the others; the library has them all.
    private var saved: some View {
        let today = gym.dailyLift[gym.profileKey]?.today.value?.todayItem?.workoutId
        let others = Array(gym.workouts.lazy.filter { $0.workoutId != today }.prefix(12))
        return VStack(alignment: .leading, spacing: Gym.under) {
            Gym.SectionHeader(title: "Custom Workouts", action: gym.workouts.isEmpty ? nil : { open(.allCustom) }, actionTitle: "Library")
            if !others.isEmpty {
                Gym.Shelf {
                    ForEach(others) { workout in
                        let card = "saved-" + workout.id
                        Button { open(.custom(workout), from: card) } label: {
                            Gym.ShelfCard(title: workout.title, line: workout.facts.isEmpty ? nil : workout.facts) {
                                SavedPicture(workout: workout, client: gym.client).zoomSource(card, in: space, corner: 16)
                            }
                        }
                        .buttonStyle(.pressable)
                        // The picture has only a tick for it.
                        .accessibilityValue(workout.completed ? "Done before" : "")
                    }
                }
            } else {
                Text(gym.workouts.isEmpty ? "No workouts saved yet." : "No other workouts saved.").font(.subheadline).foregroundStyle(Theme.secondary)
            }
        }
    }

    private var recent: some View {
        let lifts = Array(gym.history.prefix(3))
        return VStack(alignment: .leading, spacing: Gym.close) {
            Gym.SectionHeader(title: "Recent Lifts", action: lifts.isEmpty ? nil : { open(.allActivity) }, actionTitle: "History")
            if lifts.isEmpty { Text("Lifts you finish on the Tonal show up here.").font(.subheadline).foregroundStyle(Theme.secondary) }
            ForEach(lifts) { lift in
                Button { open(.activity(lift)) } label: { ActivityRow(activity: lift, rule: lift.id != lifts.last?.id) }
                    .buttonStyle(.row)
                    .contextMenu {
                        if let workout = gym.workouts.first(where: { $0.workoutId == lift.workoutId }) {
                            Button("Show the Workout", systemImage: "list.bullet") { open(.custom(workout)) }
                        }
                    }
            }
        }
    }

    /// `-demoLiftRoute progress|activity|movement|custom|builder|movements|activities|customs|dailylift|coach` opens a screen for simulator
    /// screenshots (`dailylift`: the Daily Lift settings, once they've loaded; see `DailyLiftSettingsView.applyDemo`;
    /// `coach`: The coach's sheet, see `CoachSheet.demo`). `-demoSearch TEXT` fills the search field of a list or of the picker.
    private func openDemoRoute() async {
        // Once: the task runs again whenever one comes back to this page.
        guard !demoOpened, let route = Demo.value("demoLiftRoute") else { return }
        demoOpened = true
        for _ in 0..<40 where gym.summary == nil { try? await Task.sleep(for: .milliseconds(250)) }
        switch route {
        case "activity":
            if let first = gym.history.first(where: { $0.hasSets && ($0.volumeLb ?? 0) > 0 }) { open(.activity(first)) }
        case "movement":
            if let lift = gym.summary?.dashboard.lifts?.first { open(.movement(id: lift.movementId, name: lift.name)) }
        case "custom":
            if let first = gym.workouts.first(where: { Demo.flag("-demoDone") ? $0.completed : true }) { open(.custom(first)) }
        case "movements": open(.allMovements)
        case "activities": open(.allActivity)
        case "customs": open(.allCustom)
        case "builder": building = true
        case "coach": coach?.open()
        case "dailylift":
            for _ in 0..<40 where gym.dailyLift[gym.profileKey]?.settings.value == nil { try? await Task.sleep(for: .milliseconds(250)) }
            dailyLiftSettings = true
        default: break
        }
    }
}

extension GymCustomWorkout {
    /// "39 min · Lower body".
    var facts: String {
        [durationSec.flatMap { $0 > 0 ? GymFormat.minutes($0) : nil }, GymFormat.area(targetArea)].compactMap { $0 }.joined(separator: " · ")
    }
}

/// A saved workout's picture on a card, with the Tonal's tick on what has been done before.
struct SavedPicture: View {
    let workout: GymCustomWorkout
    let client: HomeGymClient?

    var body: some View {
        Gym.WorkoutPicture(asset: workout.assetId, client: client, muscles: [workout.targetArea ?? "FULL BODY"], size: Gym.card)
            .overlay(alignment: .topTrailing) {
                if workout.completed {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 24, height: 24).background(.black.opacity(0.6), in: .circle).padding(10)
                }
            }
    }
}

// MARK: - Progress

private struct LiftProgress: View {
    @ObservedObject var gym: HomeGymStore
    let summary: GymSummary
    let space: Namespace.ID
    let open: (LiftRoute, String?) -> Void
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let week = LiftWeek.make(summary, rider: gym.rider, calendar: LiftWeek.calendar(gym.timeZone))
        if (summary.totals.workouts ?? 0) > 0 || !gym.history.isEmpty || week.hasLifts || (week.lastWeekVolume ?? 0) > 0 {
            sections(summary.dashboard, week: week)
        } else {
            Gym.Notice(title: "No Lifts Yet", detail: "Your week, your records and your top sets show up here after the first lift on the Tonal.", mark: .lift)
        }
    }

    @ViewBuilder private func sections(_ dashboard: GymDashboard, week: LiftWeek) -> some View {
        ThisWeek(dashboard: dashboard, zone: gym.timeZone, week: week)
        totals(streak: dashboard.coversWeek(of: week.updated, calendar: LiftWeek.calendar(gym.timeZone)) ? summary.streak.currentWeeks : nil)
        if let bests = dashboard.bests, !bests.items.isEmpty { records(bests) }
        if let lifts = dashboard.lifts, !lifts.isEmpty { topSets(lifts) }
        else { Button { open(.allMovements, nil) } label: { Gym.Row(.mark(.lift), "All Movements", rule: false) }.buttonStyle(.row) }
        if let weeks = WeeklyPounds.weeks(summary) {
            VStack(alignment: .leading, spacing: Gym.close) {
                Gym.SectionHeader(title: "Weight Lifted", qualifier: "\(weeks.count) weeks")
                WeeklyPounds(weeks: weeks, average: dashboard.summary?.avgWeekVolume12)
            }
        }
        if let days = dashboard.days, days.count > 14 { Consistency(days: days) }
    }

    private func totals(streak: Int?) -> some View {
        let volume = summary.totals.volumeLb ?? summary.dashboard.summary?.totalVolume
        return Gym.Stats([
            .init(value: GymFormat.compact(volume), label: "lb all time", spoken: "\(GymFormat.number(volume)) pounds all time"),
            .init(value: streak.map(String.init) ?? "—", label: streak == 1 ? "week in a row" : "weeks in a row"),
            .init(value: summary.totals.workouts.map { $0.formatted() } ?? "—", label: "workouts"),
        ])
        .task { await gym.loadCatalog() }
    }

    /// The athletes in the lifts that got heavier lately.
    private func records(_ bests: GymBests) -> some View {
        VStack(alignment: .leading, spacing: Gym.under) {
            Gym.SectionHeader(title: "Personal Records", qualifier: "\(bests.count) in \(bests.days) days")
            Gym.Shelf {
                ForEach(bests.items) { best in
                    let card = "record-" + best.movementId
                    Button { open(.movement(id: best.movementId, name: best.name), card) } label: {
                        RecordCard(best: best, movement: gym.catalog.byID[best.movementId], client: gym.client, card: card, space: space)
                    }
                    .buttonStyle(.pressable)
                }
                if bests.count > bests.items.count {
                    Button { open(.allMovements, nil) } label: {
                        Theme.card.frame(width: RecordCard.side, height: RecordCard.side)
                            .overlay {
                                VStack(spacing: 0) {
                                    Text("+\(bests.count - bests.items.count)").font(.title.bold()).foregroundStyle(Theme.text)
                                    Text("more").font(.footnote).foregroundStyle(Theme.secondary)
                                }
                            }
                            .clipShape(.rect(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("\(bests.count - bests.items.count) more records")
                    .accessibilityHint("Shows all movements")
                }
            }
        }
    }

    private func topSets(_ lifts: [GymLift]) -> some View {
        let shown = Array(lifts.prefix(8)), large = type.isAccessibilitySize
        return VStack(alignment: .leading, spacing: Gym.close) {
            Gym.SectionHeader(title: "Top Sets", action: { open(.allMovements, nil) }, actionTitle: "All movements")
            ForEach(shown) { lift in
                Button { open(.movement(id: lift.movementId, name: lift.name), nil) } label: {
                    MovementLine(name: lift.name, asset: gym.catalog.byID[lift.movementId]?.imageAssetId, client: gym.client,
                                 words: [Text("Best \(GymFormat.pounds(lift.best))")] + (large ? [Text(pounds: lift.current)] : []), rule: lift.id != shown.last?.id) {
                        if !large {
                            if lift.series.count > 1 { Sparkline(values: lift.series).frame(width: 62, height: 30) }
                            Text(pounds: lift.current).lineLimit(1).frame(minWidth: 52, alignment: .trailing)
                        }
                        Theme.Chevron()
                    }
                }
                .buttonStyle(.row)
                .accessibilityLabel("\(lift.name), \(GymFormat.pounds(lift.current)), best \(GymFormat.pounds(lift.best))")
            }
        }
    }

}

/// The week in pounds, a bar for each day, and how far it is along an average week. Until its first lift the last week stands
/// there, under its own name, and after Sunday until the gym has answered.
private struct ThisWeek: View {
    let dashboard: GymDashboard
    let zone: TimeZone
    let week: LiftWeek

    var body: some View {
        let calendar = LiftWeek.calendar(zone), now = week.updated
        let monday = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        let this = days(from: monday, calendar)
        let before = days(from: calendar.date(byAdding: .day, value: -7, to: monday) ?? monday, calendar)
        // A weekly total can be present even when the companion couldn't supply the daily chart.
        let answered = dashboard.coversWeek(of: now, calendar: calendar) &&
            (dashboard.summary?.thisWeekVolume != nil || dashboard.weeks?.last?.start == week.weekStart || this.contains { $0.day != nil })
        let last = week.lastWeekVolume ?? 0
        let none = answered ? "Nothing lifted yet this week." : "This week’s lifts aren’t loaded yet."
        VStack(alignment: .leading, spacing: 18) {
            if !week.hasLifts, last > 0 {
                chart(before, headline: (GymFormat.number(last), "lb last week"), summary: "\(GymFormat.number(last)) pounds last week.")
                Text(none).font(.subheadline).foregroundStyle(Theme.secondary)
            } else if answered || week.hasLifts {
                let volume = week.volume
                chart(this, headline: (GymFormat.number(volume), "lb this week"), summary: "\(GymFormat.number(volume)) pounds this week.")
                average(volume, lifts: week.workouts)
            } else {
                Text(none).font(.subheadline).foregroundStyle(Theme.secondary)
            }
        }
    }

    @ViewBuilder private func chart(_ days: [(date: Date, day: GymDay?)], headline: (value: String, words: String), summary: String) -> some View {
        if days.contains(where: { $0.day != nil }) {
            Gym.Bars(bars: days.enumerated().map { index, entry in
                let name = entry.date.formatted(Date.FormatStyle(timeZone: zone).weekday(.wide))
                return Gym.Bar(id: index, value: entry.day?.volume ?? 0, figure: GymFormat.number(entry.day?.volume ?? 0), words: "lb on \(name)",
                               tick: entry.date.formatted(Date.FormatStyle(timeZone: zone).weekday(.abbreviated)))
            }, headline: headline, height: 116, summary: summary)
        } else {
            Gym.Headline(value: headline.value, words: headline.words).accessibilityLabel(summary)
        }
    }

    @ViewBuilder private func average(_ volume: Double, lifts: Int) -> some View {
        let words = lifts == 0 && volume > 0 ? nil : LiftWeek.lifts(lifts)
        if let average = dashboard.summary?.avgWeekVolume12, average > 0 {
            let share = Int((volume / average * 100).rounded())
            VStack(alignment: .leading, spacing: 8) {
                Gym.Meter(fraction: volume / average)
                HStack {
                    Text("\(share)% of an average week")
                    Spacer(minLength: 8)
                    if let words { Text(words) }
                }
                .font(.footnote).foregroundStyle(Theme.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(share) percent of an average week, \(GymFormat.number(average)) pounds." + (words.map { " \($0)." } ?? ""))
        } else if let words {
            Text(words).font(.footnote).foregroundStyle(Theme.secondary)
        }
    }

    private func days(from monday: Date, _ calendar: Calendar) -> [(date: Date, day: GymDay?)] {
        let style = Date.ISO8601FormatStyle(timeZone: zone).year().month().day()
        return (0..<7).map { offset in
            let date = calendar.date(byAdding: .day, value: offset, to: monday) ?? monday
            let name = date.formatted(style)
            return (date, dashboard.days?.first { $0.date == name })
        }
    }
}

/// A record: the athlete, the new weight and what it gained.
private struct RecordCard: View {
    static let side: CGFloat = 156
    let best: GymBest
    let movement: GymMovement?
    let client: HomeGymClient?
    let card: String
    let space: Namespace.ID
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Theme.card
                .overlay {
                    if let movement {
                        Gym.WorkoutPicture(asset: movement.imageAssetId, client: client, muscles: movement.muscleGroups, size: CGSize(width: Self.side, height: Self.side))
                    }
                }
                .frame(width: Self.side, height: Self.side)
                .clipShape(.rect(cornerRadius: 18, style: .continuous))
                .zoomSource(card, in: space, corner: 18)
                .padding(.bottom, 8)
            let gain = Text(best.gain.map { "  +\(Int($0.rounded()))" } ?? "").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
            Text("\(Text(pounds: best.after))\(gain)")
            Text(best.name).font(.footnote).foregroundStyle(Theme.secondary)
                .lineLimit(type.isAccessibilitySize ? 3 : 2, reservesSpace: true)
        }
        .multilineTextAlignment(.leading)
        .frame(width: Self.side, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(best.name), \(GymFormat.pounds(best.after))" + (best.gain.map { ", up \(GymFormat.pounds($0))" } ?? ""))
    }
}

/// A lift's last sessions as a line, the newest one marked (the Tonal's lift sparklines).
private struct Sparkline: View {
    let values: [Double]
    var body: some View {
        Chart {
            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                LineMark(x: .value("Session", index), y: .value("Weight", value))
                    .foregroundStyle(Theme.accent).interpolationMethod(.linear)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            if let last = values.last {
                PointMark(x: .value("Session", values.count - 1), y: .value("Weight", last)).foregroundStyle(Theme.accent).symbolSize(36)
            }
        }
        .chartXAxis(.hidden).chartYAxis(.hidden)
        .chartYScale(domain: (values.min() ?? 0) * 0.9...max((values.max() ?? 1) * 1.05, 1))
        .accessibilityHidden(true)
    }
}

/// Pounds a week as bars, the best week lit. A finger along them reads one week after the other.
struct WeeklyPounds: View {
    let weeks: [(start: Date, volume: Double)]
    /// Of the last twelve weeks, as the gym counts it. Without it the bars' own average stands there.
    var average: Double?

    /// The half year the gym sends, oldest first.
    static func weeks(_ summary: GymSummary?) -> [(start: Date, volume: Double)]? {
        let dashboard = summary?.dashboard
        let points = dashboard?.trend?.map { ($0.start, $0.volume) } ?? dashboard?.weeks?.map { ($0.start, $0.volume) } ?? []
        let dated = points.compactMap { point in GymFormat.day(point.0).map { (start: $0, volume: point.1) } }
        return dated.count > 1 ? dated : nil
    }

    var body: some View {
        let calendar = LiftWeek.calendar()
        let now = calendar.dateInterval(of: .weekOfYear, for: Date())?.start
        // The week that is still going on would pull the average down.
        let whole = weeks.filter { $0.start != now }
        let usual = average ?? (whole.isEmpty ? 0 : whole.reduce(0) { $0 + $1.volume } / Double(whole.count))
        Gym.Bars(bars: weeks.enumerated().map { index, week in
            Gym.Bar(id: index, value: week.volume, figure: GymFormat.number(week.volume),
                    words: week.start == now ? "lb this week" : "lb, week of \(week.start.formatted(.dateTime.month(.wide).day()))",
                    tick: Gym.Bar.month(of: week.start, calendar), short: GymFormat.compact(week.volume))
        }, headline: (GymFormat.compact(usual), "lb a week, last \(average == nil ? weeks.count : 12) weeks"), height: 128,
                 summary: "Pounds a week. \(GymFormat.number(usual)) on average, \(GymFormat.number(weeks.map(\.volume).max())) in the best week.")
    }
}

/// Half a year of days: the more was lifted, the fuller the dot. A tap on a day says what it was.
private struct Consistency: View {
    private static let line: CGFloat = 18
    /// Whole weeks, Monday first.
    let days: [GymDay]
    /// Its date, because the days move on with the next answer.
    @State private var chosen: String?

    var body: some View {
        let past = days.filter { $0.future != true }
        let active = past.suffix(30).filter { $0.workouts > 0 }.count
        let top = max(past.map(\.volume).max() ?? 1, 1)
        let columns = stride(from: 0, to: days.count, by: 7).map { Array($0..<min($0 + 7, days.count)) }
        let day = days.first { $0.date == chosen }
        VStack(alignment: .leading, spacing: Gym.close) {
            Gym.SectionHeader(title: "Consistency", qualifier: "\(columns.count) weeks")
            Gym.Headline(value: day.map { $0.workouts > 0 ? GymFormat.number($0.volume) : "Rest" } ?? "\(active)",
                         words: day.map { ($0.workouts > 0 ? "lb on " : "on ") + name($0) } ?? "active days of the last 30")
            HStack(alignment: .top, spacing: 0) {
                ForEach(columns, id: \.first) { week in
                    VStack(spacing: 0) {
                        ForEach(week, id: \.self) { index in dot(days[index], share: min(1, days[index].volume / top), chosen: chosen == days[index].date) }
                        Color.clear.frame(height: 22).overlay(alignment: .bottomLeading) {
                            if let month = month(week) { Text(month).font(.caption).foregroundStyle(Theme.secondary).fixedSize() }
                        }
                    }
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .overlay {
                GeometryReader { space in
                    Color.clear.contentShape(Rectangle()).onTapGesture { point in
                        let week = Int(point.x / space.size.width * CGFloat(columns.count)), row = Int(point.y / Self.line)
                        guard columns.indices.contains(week), columns[week].indices.contains(row) else { return }
                        let day = days[columns[week][row]]
                        chosen = day.future == true || chosen == day.date ? nil : day.date
                    }
                }
            }
            .padding(.top, 10)
        }
        .sensoryFeedback(.selection, trigger: chosen)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Consistency: \(active) active days in the last 30")
    }

    private func dot(_ day: GymDay, share: Double, chosen: Bool) -> some View {
        let size = day.workouts > 0 ? 7 + 4.5 * share : 4
        return Circle()
            .fill(day.future == true ? Color.clear : day.workouts > 0 ? Theme.accent.opacity(0.45 + 0.55 * share) : Theme.unlit)
            .frame(width: size, height: size)
            .overlay { if chosen { Circle().stroke(Theme.text, lineWidth: 2).frame(width: 16, height: 16) } }
            .frame(maxWidth: .infinity).frame(height: Self.line)
    }

    /// The month that begins in this week, unless its name would run out of the page.
    private func month(_ week: [Int]) -> String? {
        guard let first = week.first(where: { days[$0].date.hasSuffix("-01") }), first < days.count - 7 else { return nil }
        return GymFormat.day(days[first].date)?.formatted(.dateTime.month(.abbreviated))
    }

    private func name(_ day: GymDay) -> String {
        GymFormat.day(day.date)?.formatted(.dateTime.weekday(.wide).month(.wide).day()) ?? day.date
    }
}
