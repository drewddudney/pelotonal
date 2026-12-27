import GymCore
import SwiftUI

struct RideView: View {
    @Environment(GymStore.self) private var store
    @State private var path: [Place] = []

    var body: some View {
        NavigationStack(path: $path) {
            Page {
                ConnectionLine()
                if let book = store.book, let race = store.race {
                    if book.rides.isEmpty {
                        ContentUnavailableView("No rides yet", systemImage: "figure.indoor.cycle",
                                               description: Text("Rides show up here once a bike is connected to your server."))
                            .padding(.top, 60)
                    } else {
                        monthCard(race.current)
                        week(book)
                        recent(book)
                        if let challenges = store.challenges { ChallengeSummary(challenges: challenges) }
                        totals(book)
                        if !race.past.isEmpty { pastMonths(race, book) }
                    }
                } else if let error = store.error {
                    Text(error.localizedDescription).foregroundStyle(.secondary)
                } else {
                    ProgressView("Loading rides…").frame(maxWidth: .infinity).padding(.top, 72)
                }
            }
            .navigationTitle("Ride")
            .refreshable { await store.refresh() }
            .opensPlaces()
            .onChange(of: store.person) { path = [] }
            #if DEBUG
            .task(id: store.updated) { if let place = DebugStart.ridePlace(store) { path = [place] } }
            #endif
        }
    }

    private func monthCard(_ month: RaceMonth) -> some View {
        let end = store.calendar.month(of: month.start).end
        return VStack(alignment: .leading, spacing: 18) {
            RaceTitle(month: month)
            RaceBoard(month: month)
            VStack(alignment: .leading, spacing: 4) {
                Text(month.standing(of: store.person.key)).font(.subheadline.weight(.semibold))
                Text(store.calendar.daysLeft(until: end, from: Date()) == 0 ? "The month ends tonight" : "\(store.calendar.left(until: end)) this month").font(.footnote).foregroundStyle(.secondary)
            }
            Divider()
            DisclosureGroup("How points work") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("The harder your heart works, the more a minute is worth. A ride without a heart rate sensor scores nothing here.").foregroundStyle(.secondary)
                    ForEach(Array(ZonePoints.perMinute.enumerated()), id: \.offset) { index, points in
                        HStack(spacing: 10) {
                            Circle().fill(Theme.zones[index]).frame(width: 9, height: 9)
                            Text("Zone \(index + 1)")
                            Spacer()
                            Text("\(points.formatted()) a minute").monospacedDigit()
                        }
                    }
                    if store.challenges != nil { Text("Points from the weekly challenges are added.").foregroundStyle(.secondary) }
                }
                .font(.subheadline).padding(.top, 10)
            }
            .font(.subheadline.weight(.medium)).tint(Theme.accent)
        }
        .card()
    }

    private func week(_ book: RideBook) -> some View {
        let person = store.person, goal = book.goalMinutes[person.key]
        let week = ActiveWeek(person.key, summary: nil, book: book, calendar: store.calendar, now: Date())
        return HStack(spacing: 16) {
            ZStack {
                if let goal { Ring(share: Double(week.rideMinutes) / Double(goal), color: Theme.fill(person), width: 8) }
                else { Circle().fill(Theme.fill(person).opacity(0.14)) }
                Image(systemName: "figure.indoor.cycle").font(.title3.weight(.semibold)).foregroundStyle(Theme.text(person))
            }
            .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 1) {
                Text("This week").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text(person))
                Figure(value: "\(week.rideMinutes)", unit: goal.map { "of \($0) min" } ?? "min")
                Text(Words.joined([Words.count(week.rideCount, "ride"), goal.map { week.rideMinutes >= $0 ? "goal reached" : "\($0 - week.rideMinutes) min to go" }]))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func recent(_ book: RideBook) -> some View {
        let rides = book.rides(of: store.person.key).prefix(3)
        return VStack(alignment: .leading, spacing: 4) {
            SectionTitle("Recent rides", more: ("History", .rides))
            if rides.isEmpty { Text("None by \(store.person.name) yet.").font(.subheadline).foregroundStyle(.secondary) }
            ForEach(rides) { ride in
                NavigationLink(value: Place.ride(ride)) { RideRow(ride: ride, person: store.person) }.buttonStyle(.plain)
            }
        }
    }

    private func totals(_ book: RideBook) -> some View {
        let all = RideTotals(store.person.key, in: book)
        return VStack(alignment: .leading, spacing: 12) {
            SectionTitle("All rides", note: store.person.name)
            Figures([(Distance.text(all.meters), "miles"), (Words.number(Double(all.rides)), "rides"), (Words.number(Double(all.minutes)), "minutes"),
                     (Words.short(all.calories), "kcal")])
            if let far = all.farthest, let meters = far.meters {
                NavigationLink(value: Place.ride(far)) {
                    HStack {
                        Text("Farthest: \(Distance.text(meters)) mi on \(store.calendar.day(far.completedAt))")
                        Chevron()
                    }
                    .font(.subheadline).foregroundStyle(.secondary).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func pastMonths(_ race: Race, _ book: RideBook) -> some View {
        let key = store.person.key, won = race.won(key)
        return VStack(alignment: .leading, spacing: 6) {
            SectionTitle("Past months")
            if won > 0 {
                let target = book.fundTarget[key], name = book.fundName[key]
                VStack(alignment: .leading, spacing: 6) {
                    Text(Words.joined([name ?? "Won so far", Words.dollars(won) + (target.map { " of \(Words.dollars($0))" } ?? "")])).font(.subheadline.weight(.semibold))
                    if let target { Meter(share: Double(won) / Double(target)) }
                }
                .padding(.vertical, 6)
            }
            ForEach(race.past) { month in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.calendar.monthName(month.start, year: true)).font(.body.weight(.medium))
                        Text(month.scores.map { "\($0.person.name) \(ZonePoints.text($0.total))" }.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if month.scores.count > 1, let leader = month.leaders.first {
                        Text(month.leaders.count > 1 ? "Even" : leader.name).font(.subheadline.weight(.semibold))
                            .foregroundStyle(month.leaders.count > 1 ? .secondary : Theme.text(leader))
                    }
                }
                .padding(.vertical, 6)
                .accessibilityElement(children: .combine)
                if month.id != race.past.last?.id { Divider() }
            }
        }
    }
}

// MARK: - The race, on Home and here

struct RaceTitle: View {
    let month: RaceMonth
    var opens = false
    @Environment(GymStore.self) private var store
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(store.calendar.monthName(month.start)) \(month.scores.count > 1 ? "race" : "riding")").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            if month.prize > 0 { Label(Words.dollars(month.prize), systemImage: "trophy.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent) }
            if opens { Chevron() }
        }
    }
}

struct RaceBoard: View {
    let month: RaceMonth
    /// On Home: the first three and this person.
    var shortFor: Person?

    var body: some View {
        let most = Double(max(1, month.scores.first?.total ?? 0))
        let shown = shortFor.map { me in month.scores.enumerated().filter { $0 < 3 || $1.person == me }.map(\.element) } ?? month.scores
        VStack(alignment: .leading, spacing: 14) {
            ForEach(shown, id: \.person) { score in
                HStack(spacing: 12) {
                    Avatar(person: score.person, size: 38)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(score.person.name).font(.subheadline.weight(.semibold))
                            Spacer(minLength: 8)
                            Text("\(ZonePoints.text(score.total)) pts").font(.figure(.headline)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(Theme.text(score.person))
                        }
                        if month.scores.count > 1 { Meter(share: Double(score.total) / most, color: Theme.fill(score.person)) }
                        if shortFor == nil, score.bonus > 0 {
                            Text("\(ZonePoints.text(score.riding)) riding, \(ZonePoints.text(score.bonus)) from challenges").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

struct RideRow: View {
    let ride: Ride
    let person: Person
    @Environment(GymStore.self) private var store
    var body: some View {
        ResultRow(symbol: "figure.indoor.cycle", color: Theme.text(person), title: ride.name,
                  detail: Words.joined([store.calendar.when(ride.start), Words.minutes(ride.seconds)]), value: ride.meters.map { Distance.text($0) }, unit: "mi")
    }
}

// MARK: - Challenges

private struct ChallengeSummary: View {
    let challenges: Challenges
    @Environment(GymStore.self) private var store
    var body: some View {
        let week = challenges.week(of: Date(), now: Date())
        if !week.progress.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                SectionTitle("This week’s challenges", more: ("Details", .challenges))
                ForEach(week.progress) { progress in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(progress.challenge.title).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            Text(state(progress)).font(.subheadline).monospacedDigit().foregroundStyle(progress.outcome == .done ? Theme.good : .secondary)
                        }
                        ChallengeBar(progress: progress, people: challenges.people)
                        Text(progress.line).font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// "Sam leads", "Done", or how far a shared one is.
private func state(_ progress: Challenges.Progress) -> String {
    progress.challenge.kind == .together && progress.outcome == .open ? "\(Int(progress.share * 100))%" : progress.state
}

struct ChallengeBar: View {
    let progress: Challenges.Progress
    let people: [Person]
    var height: CGFloat = 6
    var body: some View {
        if progress.challenge.kind == .together {
            Meter(share: progress.share, color: progress.outcome == .done ? Theme.good : Theme.amber, height: height)
        } else if people.count == 2 {
            SplitBar(share: progress.share, left: Theme.fill(people[0]), right: Theme.fill(people[1]), height: height)
        }
    }
}

struct ChallengesPage: View {
    @Environment(GymStore.self) private var store
    var body: some View {
        Page {
            if let challenges = store.challenges {
                let week = challenges.week(of: Date(), now: Date()), past = challenges.past(now: Date())
                PageTitle(title: "Weekly challenges", over: "\(store.calendar.range(week.days)), \(store.calendar.left(until: week.days.end))")
                ForEach(week.progress) { detail($0, challenges.people); Divider() }
                history(past, challenges.people)
                Text("The three are drawn anew every Monday from how much each of you usually rides. The points count in the monthly race.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Notice(title: "No challenges", detail: "They are for two people who ride the same bike.")
            }
        }
        .navigationTitle("Challenges").navigationBarTitleDisplayMode(.inline)
    }

    private func detail(_ progress: Challenges.Progress, _ people: [Person]) -> some View {
        let isTogether = progress.challenge.kind == .together
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(isTogether ? "Together" : "Against each other").foregroundStyle(.secondary)
                Spacer()
                Text(state(progress)).fontWeight(.semibold).monospacedDigit().foregroundStyle(progress.outcome == .done ? Theme.good : .primary)
            }
            .font(.subheadline)
            Text(progress.challenge.title).font(.title3.bold())
            Text(progress.challenge.detail).font(.subheadline).foregroundStyle(.secondary)
            ChallengeBar(progress: progress, people: people, height: 10).padding(.vertical, 4)
            ForEach(people) { person in
                HStack(alignment: .firstTextBaseline) {
                    Text(person.name).fontWeight(.semibold).foregroundStyle(Theme.text(person))
                    Spacer(minLength: 8)
                    Text(progress.figures[person.key] ?? "–").monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
            Text(isTogether ? "\(ZonePoints.text(Challenges.togetherPays)) points for each of you"
                 : "\(ZonePoints.text(Challenges.winPays)) points for the winner, \(ZonePoints.text(Challenges.tiePays)) each when it’s even")
                .font(.footnote).foregroundStyle(Theme.accent)
        }
    }

    @ViewBuilder private func history(_ weeks: [Challenges.Week], _ people: [Person]) -> some View {
        if !weeks.isEmpty {
            let record = Challenges.record(weeks)
            VStack(alignment: .leading, spacing: 14) {
                SectionTitle("Past weeks")
                Figures(people.map { ("\(record.wins[$0.key] ?? 0)", "\($0.name) won") } + [("\(record.ties)", "even"), ("\(record.done)/\(record.together)", "together")])
                ForEach(weeks) { week in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(store.calendar.range(week.days)).font(.subheadline.weight(.semibold))
                        ForEach(week.progress) { progress in
                            HStack(alignment: .firstTextBaseline) {
                                Text(progress.challenge.title).foregroundStyle(.secondary).lineLimit(1)
                                Spacer(minLength: 8)
                                Text(progress.state)
                            }
                            .font(.footnote)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

// MARK: - Rides

/// One person's rides by month. The search looks at titles and months.
struct RideHistory: View {
    @Environment(GymStore.self) private var store
    @State private var search = ""

    var body: some View {
        let calendar = store.calendar, all = store.book?.rides(of: store.person.key) ?? []
        let rides = search.isEmpty ? all : all.filter {
            $0.name.localizedCaseInsensitiveContains(search) || calendar.monthName($0.completedAt, year: true).localizedCaseInsensitiveContains(search)
        }
        List {
            ForEach(DatedGroup.by(calendar.month(of:), rides, date: \.completedAt)) { month in
                Section {
                    ForEach(month.items) { ride in
                        ZStack {
                            NavigationLink(value: Place.ride(ride)) { EmptyView() }.opacity(0)
                            RideRow(ride: ride, person: store.person)
                        }
                        .listRowBackground(Color.clear)
                    }
                } header: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(calendar.monthName(month.start, year: true)).font(.headline).foregroundStyle(Color.primary)
                        Spacer()
                        Text("\(Distance.text(month.items.reduce(0) { $0 + ($1.meters ?? 0) })) mi").font(.subheadline.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(Theme.text(store.person))
                    }
                    .textCase(nil)
                }
            }
        }
        .openList()
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Title or month")
        .overlay {
            if all.isEmpty { ContentUnavailableView("No rides by \(store.person.name) yet", systemImage: "figure.indoor.cycle") }
            else if rides.isEmpty { ContentUnavailableView.search(text: search) }
        }
        .navigationTitle("Rides of \(store.person.name)")
    }
}

struct RidePage: View {
    let ride: Ride
    @Environment(GymStore.self) private var store

    var body: some View {
        let person = store.household.people.first { $0.key == ride.rider } ?? store.person
        Page(spacing: 28) {
            PageTitle(title: ride.name, over: Words.joined([ride.start.formatted(store.calendar.style.weekday(.wide).month().day().hour().minute()), person.name]),
                      color: Theme.text(person))
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 18) {
                GridRow {
                    figure("Time", Words.clock(ride.seconds))
                    figure("Distance", ride.meters.map { Distance.text($0) }, "mi")
                    figure("Calories", ride.calories.map { Words.number($0) }, "kcal")
                }
                GridRow {
                    figure("Work", ride.work.map { Words.number($0 / 1000) }, "kJ")
                    figure("Average power", ride.averageWatts.map { Words.number($0) }, "W")
                    figure("Top power", ride.maxWatts.map { Words.number($0) }, "W")
                }
                GridRow {
                    figure("Pedaling", ride.averageCadence.map { Words.number($0) }, "rpm")
                    figure("Average heart", ride.averageHeart.map(String.init), "bpm")
                    figure("Top heart", ride.maxHeart.map(String.init), "bpm")
                }
            }
            if let zones = ride.zones, ride.points > 0 { zoneList(zones) }
            Text(ride.meters == nil ? "The bike sent no readings for this ride, only its time." : "Distance and calories are worked out from the measured power.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .navigationTitle("Ride").navigationBarTitleDisplayMode(.inline)
    }

    private func figure(_ title: String, _ value: String?, _ unit: String = "") -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.footnote).foregroundStyle(.secondary)
            Figure(value: value ?? "–", unit: value == nil ? "" : unit)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func zoneList(_ zones: [Int64]) -> some View {
        let most = Double(max(1, zones.max() ?? 1))
        return VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Heart rate zones", note: "\(ZonePoints.text(ride.points)) points")
            ForEach(Array(zones.enumerated()), id: \.offset) { index, ms in
                HStack(spacing: 12) {
                    Text("Zone \(index + 1)").font(.subheadline).typeWidth(60, alignment: .leading)
                    Meter(share: Double(ms) / most, color: Theme.zones[index], height: 10)
                    Text(ms > 0 ? Words.clock(Double(ms) / 1000) : "0:00").font(.subheadline.weight(.semibold)).monospacedDigit().typeWidth(58, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
