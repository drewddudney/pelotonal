import SwiftUI
import RideCore

/// "All Rides": the selected person's bike rides and Watch workouts together, by month, with a search.
/// The Ride tab owns navigation, including the Watch-only offline case.
struct HistoryList: View {
    @ObservedObject var cloud: HouseholdCloud
    let push: (HistoryRoute) -> Void
    @EnvironmentObject private var store: PhoneStore
    @State private var query = ""
    @State private var history: RideHistory?
    @State private var demoOpened = false
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone

    private struct Source: Equatable {
        let rider: Rider
        let rides: [HouseholdRide]
        let records: [RideRecord]
        let locale: Locale
        let timeZone: TimeZone
    }

    var body: some View {
        let source = Source(rider: store.rider, rides: cloud.rides, records: store.watchRides, locale: locale, timeZone: timeZone)
        let current = history?.rider == source.rider ? history : nil
        let groups = current?.groups(matching: query) ?? []
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if current != nil && groups.isEmpty { empty }
                ForEach(groups) { group in
                    header(group).padding(.top, group.id == groups.first?.id ? 0 : Gym.gap - 8)
                    ForEach(group.entries) { entry in
                        Button { open(entry) } label: { HistoryRow(entry: entry, rule: entry.id != group.entries.last?.id) }
                            .buttonStyle(.row)
                            .accessibilityHint(entry.isWatch ? "Shows workout details" : "Shows the ride’s details and charts")
                    }
                }
            }
            .padding(.horizontal, Gym.margin).padding(.top, 8).padding(.bottom, 32)
            .readableColumn()
        }
        .background(Theme.background)
        .scrollDismissesKeyboard(.immediately)
        .onChange(of: source, initial: true) {
            history = RideHistory(rides: source.rides, records: source.records, rider: source.rider)
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search rides")
        .navigationTitle(cloud.available ? "All Rides" : "Watch Rides")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Sync Watch", systemImage: "arrow.triangle.2.circlepath") { store.requestHistory() }
                    .tint(Theme.text)
                    .accessibilityHint("Fetches workouts recorded on your Apple Watch")
            }
        }
        .task { await openDemo() }
    }

    // MARK: Entries

    private func open(_ entry: RideEntry) {
        switch entry {
        case .bike(let ride): push(.ride(ride.id))
        case .watch(let record): push(.watch(record.id))
        }
    }

    private func header(_ group: RideHistory.Month) -> some View {
        let count = group.entries.count, miles = group.meters
        return Gym.SectionHeader(title: group.title,
                                 qualifier: "\(count) ride\(count == 1 ? "" : "s")" + (miles > 0 ? " · \(RideWords.miles(miles)) mi" : ""))
            .padding(.bottom, Gym.close)
    }

    private var empty: some View {
        Gym.Notice(title: query.isEmpty ? "No Rides Yet" : "No Rides Found",
                   detail: query.isEmpty ? "Rides on the bike and workouts from your Apple Watch show up here." : "Try a ride’s name, a month or a day.",
                   mark: .ride)
    }

    // MARK: Preview-build demo switches (simulator screenshots only)

    /// `-demoRideChartsOpen` opens the newest bike ride; `-demoWatchRide` the newest watch workout; `-demoSearch coast` looks
    /// for something. Once: the way back from that ride leads here.
    private func openDemo() async {
        guard !demoOpened else { return }
        demoOpened = true
        if let words = Demo.value("demoSearch") { query = words }
        if Demo.flag("-demoRideChartsOpen") {
            try? await Task.sleep(for: .seconds(0.8))
            for group in history?.groups(matching: "") ?? [] {
                for case .bike(let ride) in group.entries {
                    push(.ride(ride.id))
                    return
                }
            }
        } else if Demo.flag("-demoWatchRide") {
            try? await Task.sleep(for: .seconds(0.8))
            if let record = store.watchRides.first { push(.watch(record.id)) }
        }
    }
}

/// Where All Rides goes: a bike ride by its ID, or a watch workout.
enum HistoryRoute: Hashable {
    case ride(String)
    case watch(UUID)
}

/// One ride of a list: its picture, name, day and length, and the miles (or the watch's calories) as its figure.
struct HistoryRow: View {
    let entry: RideEntry
    var rule = true

    var body: some View {
        switch entry {
        case .bike(let ride):
            let far = ride.hasMeasuredDistance && ride.distanceMeters > 0
            Gym.Row(.ride(ride.scene), ride.shownTitle, detail: rideWhen(ride.completedAt, seconds: Double(ride.durationMs) / 1000),
                    figure: far ? RideWords.miles(ride.distanceMeters) : nil, unit: "mi", words: far ? nil : "No readings", rule: rule)
        case .watch(let record):
            Gym.Row(.mark(.watch), record.title, detail: "Apple Watch · " + rideWhen(record.started, seconds: record.duration),
                    figure: record.activeCalories.map { "\(Int($0.rounded()))" }, unit: "cal",
                    words: record.healthSaved ? "In Health" : "Not saved", rule: rule)
        }
    }
}

// MARK: - Statistics and past months

/// Everything the rides add up to: the miles by month, this month, the best rides, the prize fund and the finished races.
/// It goes through every ride there is, so it is worked out when somebody opens it and not before.
struct StatisticsView: View {
    @ObservedObject var cloud: HouseholdCloud
    let push: (HistoryRoute) -> Void
    @EnvironmentObject private var store: PhoneStore
    @State private var totals: RideTotals?

    var body: some View {
        ScrollView {
            Gym.Column {
                if let totals {
                    miles(totals)
                    month(totals)
                    if !totals.best.isEmpty { best(totals.best) }
                    if cloud.settings.race.hasPrizes, !cloud.settings.race.racers(in: cloud.settings.riders).isEmpty { fund }
                    if !finished.isEmpty { months }
                }
            }
        }
        .background(Theme.background)
        .navigationTitle("Statistics")
        .onChange(of: RideTotals.Source(rider: store.rider, rides: cloud.rides), initial: true) { _, source in totals = RideTotals(source) }
    }

    /// The months whose race is over, newest first.
    private var finished: [Prize.Month] { cloud.completed }

    private func miles(_ totals: RideTotals) -> some View {
        let rides = totals.life.summary.rides, all = RideWords.miles(totals.life.summary.totalMeters, in: rides)
        return VStack(alignment: .leading, spacing: Gym.close) {
            Gym.SectionHeader(title: "Miles", qualifier: "12 months")
            if rides > 0 {
                Gym.Bars(bars: totals.months, headline: (all, "mi in \(rides) ride\(rides == 1 ? "" : "s"), all time"), height: 132, lit: nil,
                         summary: all == "—" ? "Miles by month. None were measured." : "Miles by month. \(all) miles in all.")
            } else {
                Text("Your first ride starts this chart.").font(.subheadline).foregroundStyle(Theme.secondary)
            }
        }
    }

    private func month(_ totals: RideTotals) -> some View {
        let now = totals.month
        return VStack(alignment: .leading, spacing: Gym.under) {
            Gym.SectionHeader(title: "This Month")
            Gym.Stats([.init(value: now.summary.totalMeters > 0 ? RideWords.miles(now.summary.totalMeters) : "—", label: "miles"),
                       .init(value: "\(now.summary.rides)", label: now.summary.rides == 1 ? "ride" : "rides"),
                       .init(value: now.calories.map { Int($0.rounded()).formatted() } ?? "—", label: "calories")])
        }
    }

    private func best(_ best: [RideTotals.Best]) -> some View {
        VStack(alignment: .leading, spacing: Gym.close) {
            Gym.SectionHeader(title: "Best Rides")
            ForEach(best) { one in
                Button { push(.ride(one.ride.id)) } label: {
                    Gym.Row(.ride(one.ride.scene), one.name, detail: "\(one.ride.shownTitle) · \(RideWords.day(one.ride.completedAt))",
                            figure: one.figure, unit: one.unit, rule: one.id != best.last?.id)
                }
                .buttonStyle(.row)
            }
        }
    }

    /// What the won months have brought toward this person's wish.
    private var fund: some View {
        let me = store.rider, won = Prize.totals(finished)[me] ?? 0
        let target = cloud.settings.fundTarget[me].flatMap { $0 > 0 ? Int($0) : nil }
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: Gym.close) {
                Gym.SectionHeader(title: "\(cloud.settings.name(for: me)) Fund") {
                    Gym.Mark(.cup, size: 20).foregroundStyle(Theme.gold)
                }
                Gym.Headline(value: dollars(won), words: target.map { "of \(dollars($0))" } ?? "won so far")
            }
            if let target { Gym.Meter(fraction: Double(won) / Double(target), color: Theme.gold) }
        }
        .accessibilityElement(children: .combine)
    }

    private var months: some View {
        VStack(alignment: .leading, spacing: Gym.close) {
            Gym.SectionHeader(title: "Past Months")
            ForEach(finished) { MonthLine(month: $0, me: store.rider, rule: $0.id != finished.last?.id) }
        }
    }
}

/// A finished race: who won it, by their face, what everybody had, and what it brought.
private struct MonthLine: View {
    let month: Prize.Month
    let me: Rider
    let rule: Bool
    @RowScale private var scale
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        HStack(spacing: 14) {
            if month.ranked.count > 1 { faces }
            VStack(alignment: .leading, spacing: 2) {
                Text(prizeMonthName(month.start, year: !Calendar.current.isDate(month.start, equalTo: Date(), toGranularity: .year)))
                    .font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                Text(month.ranked.map { month.ranked.count > 1 ? "\($0.name) \(month.totalText($0))" : month.totalText($0) }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(Theme.secondary)
                if type.isAccessibilitySize { ending }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !type.isAccessibilitySize { ending.multilineTextAlignment(.trailing) }
        }
        .rowShape(lead: month.ranked.count > 1 ? 42 * scale : 0, rule: rule)
        .accessibilityElement(children: .combine)
    }

    private var ending: some View {
        let won = month.winners.contains(me)
        return Text(result).font(.subheadline.weight(won ? .semibold : .regular)).foregroundStyle(won ? Theme.gold : Theme.secondary)
    }

    /// The winner's; nobody's when nobody won, and two halves of the room for a tie.
    @ViewBuilder private var faces: some View {
        switch month.winners.count {
        case 0:
            Gym.Mark(.cup, size: 26 * scale, grows: false).foregroundStyle(Theme.secondary)
                .frame(width: 42 * scale, height: 42 * scale).background(Theme.card, in: .circle)
        case 1: RiderAvatar(rider: month.winners[0], size: 42 * scale, ring: false)
        default:
            ZStack(alignment: .leading) {
                ForEach(Array(month.winners.prefix(2).enumerated()), id: \.element) { index, rider in
                    RiderAvatar(rider: rider, size: 28 * scale, ring: false)
                        .padding(2).background(Theme.background, in: .circle)
                        .offset(x: CGFloat(index) * 12 * scale)
                }
            }
            .frame(width: 42 * scale, alignment: .leading)
        }
    }

    private var result: String {
        if month.ranked.count == 1 { return "" }
        if !month.complete { return month.missing(at: Date()) ?? "" }
        if month.winners.isEmpty { return month.nothing }
        let earned = month.dollars[me] ?? 0
        if month.winners.count > 1 {
            if !month.winners.contains(me) { return "Tie for first" }
            return earned > 0 ? "Tied · +\(dollars(earned))" : "Tied"
        }
        if month.winners[0] == me { return earned > 0 ? "Won · +\(dollars(earned))" : "Won" }
        return "\(month.winners[0].name) won"
    }
}

/// One person's rides added up.
private struct RideTotals {
    struct Source: Equatable {
        let rider: Rider
        let rides: [HouseholdRide]
    }
    struct Best: Identifiable {
        let name: String
        let ride: HouseholdRide
        let figure: String
        let unit: String?
        var id: String { name }
    }

    let month: RiderTotals
    let life: RiderTotals
    let months: [Gym.Bar]
    let best: [Best]

    init(_ source: Source) {
        let now = Date(), calendar = LiftWeek.calendar(HomeTime.zone), current = Prize.monthStart(containing: now)
        month = RiderTotals.of(source.rider, rides: source.rides, since: current, now: now)
        life = RiderTotals.of(source.rider, rides: source.rides, now: now)

        let starts = (0..<12).map { calendar.date(byAdding: .month, value: $0 - 11, to: current) ?? current }
        var meters = [Double](repeating: 0, count: starts.count), counts = [Int](repeating: 0, count: starts.count)
        var seen = Set<String>()
        for ride in source.rides where ride.rider == source.rider && ride.countable(now: now) && seen.insert(ride.id).inserted {
            guard let date = ride.completedAt, let index = starts.lastIndex(where: { $0 <= date }) else { continue }
            if ride.hasMeasuredDistance { meters[index] += ride.distanceMeters }
            counts[index] += 1
        }
        let style = Date.FormatStyle(timeZone: HomeTime.zone)
        months = starts.enumerated().map { index, start in
            Gym.Bar(id: index, value: meters[index], figure: RideWords.miles(meters[index], in: counts[index]),
                    words: "mi in \(start.formatted(style.month(.wide))), \(counts[index]) ride\(counts[index] == 1 ? "" : "s")",
                    tick: start.formatted(style.month(.narrow)))
        }
        best = [life.farthest.map { Best(name: "Farthest", ride: $0, figure: RideWords.miles($0.distanceMeters), unit: "mi") },
                life.longest.map { Best(name: "Longest", ride: $0, figure: shortDuration(Double($0.durationMs) / 1000), unit: nil) },
                life.strongest.map { Best(name: "Strongest", ride: $0, figure: "\(Int(($0.averageWatts ?? 0).rounded()))", unit: "W") }].compactMap { $0 }
    }
}

// MARK: - A Watch workout

/// A workout this phone's watch recorded: when, how long, and what the watch measured. Heart rate lives in Apple Health.
struct WatchRideDetailView: View {
    let record: RideRecord

    var body: some View {
        RidePage(scene: .room, title: record.title, rider: record.rider, date: record.started, end: record.started.addingTimeInterval(record.duration),
                 kind: "Apple Watch") {
            Gym.Results(large: [.init(value: durationText(record.duration), label: "Time"),
                                .init(value: record.activeCalories.map { "\(Int($0.rounded()))" } ?? "—", unit: "cal", label: "Calories"),
                                .init(value: record.averageWatts.map { "\(Int($0.rounded()))" } ?? "—", unit: "W", label: "Average power")])
            Gym.Row(.sign(.heart), record.healthSaved ? "Saved in Apple Health" : "Not Saved in Apple Health",
                    detail: record.healthSaved ? "With its heart rate" : "Your watch couldn’t save it", chevron: false, rule: false)
        }
    }
}

extension PhoneStore {
    /// The workouts recorded on the Watch. In the Preview build `-demoWatchRide` adds one: a simulator has no Watch.
    var watchRides: [RideRecord] {
        #if PREVIEW
        if Demo.flag("-demoWatchRide") {
            return [RideRecord(id: UUID(uuidString: "0C0A1B5E-0000-4000-8000-000000000001")!, rider: rider, started: Self.demoStart,
                               duration: 1938, title: "Indoor Ride", activeCalories: 318, averageWatts: 162, healthSaved: true)] + allRecords
        }
        #endif
        return allRecords
    }

    #if PREVIEW
    /// Read once: a sample that began at another moment every time would never let the list come to rest.
    private static let demoStart = Date().addingTimeInterval(-50 * 3600)
    #endif
}
