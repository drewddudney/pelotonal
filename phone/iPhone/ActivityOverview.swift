import SwiftUI
import Charts
import HealthKitUI
import RideCore

private typealias Entry = ActivityMix.Workout
private typealias Group = ActivityMix.Activity

struct ActivityOverview: View {
    @ObservedObject var gym: HomeGymStore
    let rides: [HouseholdRide]?
    let steps: Double?
    let refreshes: Int
    let openLift: (GymActivity) -> Void
    let openRide: (HouseholdRide) -> Void
    @EnvironmentObject private var phone: PhoneStore
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.coachEntry) private var coach
    @Environment(\.ownPage) private var profile
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("home.activity.owner") private var optIn = ""
    @State private var now = Date()
    @State private var period = 7
    @State private var selected: String?
    @State private var list: String?
    @State private var detail: Entry?
    @State private var showingToday = false
    @State private var requesting = false
    @State private var requestFailed = false
    @State private var health = ActivityHealth.Snapshot()
    @State private var loadedFor: String?
    @State private var setCounts: [String: Int] = [:]

    private var calendar: Calendar { LiftWeek.calendar(gym.timeZone) }
    private var example: Bool { phone.isDemo && Demo.flag("-demoActivityMix") }
    private var owner: String? {
        guard ActivityHealth.available, gym.hasProfile, !phone.isDemo, phone.watchOwner == gym.rider,
              let directory = phone.directory, directory.rider(id: gym.rider.id) != nil else { return nil }
        return [directory.scope, directory.accessID?.uuidString ?? "", gym.rider.id].joined(separator: "/")
    }
    private var connected: Bool { owner == optIn }
    private var readings: ActivityHealth.Snapshot {
        #if PREVIEW
        if example { return ActivityHealth.example(now: now, calendar: calendar) }
        #endif
        return connected && loadedFor == owner ? health : .init()
    }
    private var firstDay: Date { ActivityMix.days(ending: now, count: period, calendar: calendar).first ?? now }

    var body: some View {
        let snapshot = readings
        let mix = ActivityMix(machines: example ? [] : machines, health: snapshot.workouts,
                              now: now, count: period, calendar: calendar, unscopedExports: gym.rider.isSeeded)
        let active = mix.activities.first { $0.id == selected } ?? mix.activities.first
        VStack(alignment: .leading, spacing: 16) {
            header
            periodPicker
            if let active {
                arrangement(spacing: 12) {
                    wheel(mix)
                        .frame(maxWidth: size >= .xxLarge ? 245 : .infinity)
                        .frame(maxWidth: .infinity)
                    legend(mix, active: active)
                }
                .padding(.bottom, 6)
                breakdown(active, days: mix.days)
            } else if gym.loading || (connected && loadedFor == nil) {
                ProgressView().frame(maxWidth: .infinity, minHeight: 100)
            } else {
                Text("No workouts in the last \(period) days.")
                    .font(.headline).foregroundStyle(.secondary).padding(.vertical, 22)
            }
            today(snapshot)
            if !mix.workouts.isEmpty {
                latest(mix).padding(.top, 10)
            }
        }
        .foregroundStyle(.primary)
        .buttonStyle(.plain)
        .task(id: ReadKey(owner: connected ? owner : nil, date: now, refreshes: refreshes, zone: gym.timeZone)) {
            guard let owner, connected else {
                loadedFor = nil
                health = .init()
                return
            }
            let start = ActivityMix.days(ending: now, count: 30, calendar: calendar).first ?? now
            let response = await ActivityHealth.read(owner: gym.rider, since: start, now: now)
            guard !Task.isCancelled, self.owner == owner, connected else { return }
            loadedFor = owner
            health = response
        }
        .task(id: liftsInPeriod) { await loadLiftDetails() }
        .onChange(of: owner) { _, _ in
            detail = nil
            showingToday = false
            list = nil
            loadedFor = nil
            health = .init()
        }
        .onChange(of: phase) { _, phase in if phase == .active { now = Date() } }
        .onChange(of: refreshes) { _, _ in now = Date() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in now = Date() }
        .navigationDestination(item: $list) { name in
            workoutList(mix, filter: name)
        }
        .sheet(item: $detail) { entry in
            recordSheet(entry)
        }
        .sheet(isPresented: $showingToday) { todaySheet(readings) }
    }

    private struct ReadKey: Equatable {
        let owner: String?
        let date: Date
        let refreshes: Int
        let zone: TimeZone
    }

    private var liftsInPeriod: [String] {
        let since = firstDay
        return gym.history.filter { ($0.start ?? $0.end ?? .distantPast) >= since }.map(\.id)
    }

    private func loadLiftDetails() async {
        guard !example, let client = gym.client else { return }
        let key = gym.profileKey
        if let last = gym.history.last?.start, last >= firstDay, gym.history.count < (gym.historyTotal ?? .max) {
            await gym.loadMoreActivities()
        }
        let ids = Set(liftsInPeriod)
        for lift in gym.history where ids.contains(lift.id) && lift.hasSets && setCounts[lift.id] == nil {
            guard key == gym.profileKey, !Task.isCancelled else { return }
            guard let details = try? await client.activity(profile: key, id: lift.id) else { break }
            guard key == gym.profileKey, !Task.isCancelled else { return }
            let count = details.movements.reduce(0) { $0 + $1.sets.count }
            if count > 0 { setCounts[lift.id] = count }
        }
    }

    private var machines: [Entry] {
        let since = firstDay
        let lifts: [Entry] = gym.history.compactMap { lift in
            let duration = max(0, lift.durationSec ?? 0)
            guard let start = lift.start ?? lift.end?.addingTimeInterval(-duration), start >= since else { return nil }
            let end = lift.end ?? start.addingTimeInterval(duration)
            return Entry(id: "tonal/" + lift.id, kind: "Strength", source: "Tonal", title: lift.title,
                         start: start, end: end, seconds: duration > 0 ? duration : end.timeIntervalSince(start),
                         pounds: lift.volumeLb, reps: lift.reps, sets: setCounts[lift.id])
        }
        let bike: [Entry] = (rides ?? []).compactMap { ride in
            guard ride.rider == gym.rider, ride.countable(now: now), let span = ride.interval, span.start >= since else { return nil }
            return Entry(id: "bike/" + ride.id, kind: "Cycling", source: "Bike", title: ride.title,
                         start: span.start, end: span.end, seconds: span.duration,
                         meters: ride.hasMeasuredDistance ? ride.distanceMeters : nil, watts: ride.averageWatts, calories: ride.activeCalories)
        }
        let extras: [Entry] = (gym.week?.beyond(gym.readSources(rides, now: now)).recent ?? []).compactMap { item in
            guard let start = item.date(in: gym.timeZone) else { return nil }
            let mark = gym.week?.marks[item.kind] ?? item.kind
            let kind = ["lift": "Strength", "ride": "Cycling", "walk": "Walking", "run": "Running", "row": "Rowing",
                        "tonal": "Strength", "peloton-bike": "Cycling", "rower": "Rowing", "treadmill": "Running"][mark]
                ?? item.kind.replacingOccurrences(of: "-", with: " ").capitalized
            let seconds = Double(item.minutes) * 60
            let prefix = ["peloton-bike": "bike"][item.kind] ?? item.kind
            return Entry(id: prefix + "/" + item.id, kind: kind, source: item.title, title: item.title,
                         start: start, end: start.addingTimeInterval(seconds), seconds: seconds, facts: item.facts)
        }
        return lifts + bike + extras
    }

    private func open(_ entry: Entry) {
        if let lift = gym.history.first(where: { "tonal/" + $0.id == entry.id }) { openLift(lift) }
        else if let ride = rides?.first(where: { $0.rider == gym.rider && "bike/" + $0.id == entry.id }) { openRide(ride) }
        else { detail = entry }
    }

    private func arrangement<Content: View>(spacing: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(spacing: spacing)) : AnyLayout(HStackLayout(spacing: spacing))
        return layout { content() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(now.formatted(Date.FormatStyle(timeZone: gym.timeZone).weekday(.wide).month(.wide).day()))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Text("Overview").font(.largeTitle.bold()).minimumScaleFactor(0.75).accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            if let coach {
                HStack(spacing: 0) {
                    CoachButton(coach: gym.coach, profile: gym.profileKey, open: coach.open).frame(width: 44, height: 44)
                    AwayButton(gym: gym, coach: gym.coach).frame(width: 44, height: 44)
                }
                .padding(.horizontal, 3).background(Color(uiColor: .secondarySystemBackground), in: Capsule())
            }
            if let profile {
                Button(action: profile.open) { RiderAvatar(rider: profile.rider, size: 42, ring: false) }
                    .accessibilityLabel("Profile for \(profile.rider.name)")
            }
        }
    }

    private var periodPicker: some View {
        HStack {
            Menu {
                Picker("Date range", selection: $period) {
                    ForEach([7, 14, 30], id: \.self) { days in Text("Last \(days) days").tag(days) }
                }
            } label: {
                HStack(spacing: 6) {
                    Text("Last \(period) days").font(.headline)
                    Image(systemName: "chevron.down").font(.footnote.bold()).foregroundStyle(.secondary)
                }
                .frame(minHeight: 40)
            }
            Spacer()
            Text((firstDay..<now).formatted(Date.IntervalFormatStyle(timeZone: gym.timeZone).month(.abbreviated).day()))
                .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
        }
    }

    private func wheel(_ mix: ActivityMix) -> some View {
        let minutes = Int((mix.seconds / 60).rounded())
        let time = minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
        return ZStack {
            Circle().strokeBorder(.quaternary, lineWidth: 13)
            Chart(mix.activities) { item in
                SectorMark(angle: .value("Time", item.seconds), innerRadius: .ratio(0.79),
                           angularInset: mix.activities.count > 1 ? 1.5 : 0)
                    .foregroundStyle(appearance(item.id).color)
            }
            .accessibilityHidden(true)
            GeometryReader { proxy in
                VStack(spacing: 3) {
                    Text(time).font(.title.bold()).tracking(-0.8)
                    Text("\(mix.workouts.count) \(mix.workouts.count == 1 ? "workout" : "workouts")")
                        .font(.subheadline.weight(.semibold))
                    Text("\(mix.activeDays) active \(mix.activeDays == 1 ? "day" : "days")")
                        .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.54)
                .frame(width: proxy.size.width * 0.69, height: proxy.size.height * 0.65)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .combine)
    }

    private func legend(_ mix: ActivityMix, active: Group) -> some View {
        VStack(spacing: 2) {
            ForEach(mix.activities) { item in
                let look = appearance(item.id)
                let chosen = active.id == item.id
                Button {
                    withAnimation(reduced ? nil : .snappy(duration: 0.25)) { selected = item.id }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: look.icon).frame(width: 20).foregroundStyle(look.color)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.id).font(.subheadline.weight(.semibold))
                                .lineLimit(item.id.contains(" ") ? 2 : 1).minimumScaleFactor(0.76)
                            Text(metric(item).summary).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Text(minutesText(item.seconds)).font(.subheadline.weight(.semibold)).foregroundStyle(look.color)
                            .lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .padding(.horizontal, 8).frame(minHeight: 44)
                    .background(chosen ? look.color.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 13))
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func breakdown(_ activity: Group, days: [Date]) -> some View {
        let look = appearance(activity.id)
        let result = metric(activity)
        return VStack(spacing: 14) {
            Button { list = activity.id } label: {
                HStack {
                    Label(activity.id, systemImage: look.icon).labelStyle(ActivityLabel(color: look.color)).font(.title3.bold())
                    Spacer()
                    Text("Daily minutes").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    chevron
                }
                .contentShape(Rectangle())
            }
            arrangement(spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    bigFigure(result, color: look.color)
                    Text(result.note).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                minutesGraph(activity, days: days)
            }
            if let entry = activity.workouts.first {
                Divider()
                Button { open(entry) } label: {
                    let result = metric(entry)
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(entry.source).font(.headline)
                            Text(dayWords(entry.start, zone: gym.timeZone) + "  ·  " + minutesText(entry.seconds))
                                .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 6)
                        VStack(alignment: .trailing, spacing: 5) {
                            Text(result.summary).font(.headline)
                            if !result.note.isEmpty {
                                Text(result.note).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                            }
                        }.multilineTextAlignment(.trailing)
                    }
                    .contentShape(Rectangle())
                }
            }
        }
        .activityPanel()
    }

    private func minutesGraph(_ group: Group, days: [Date]) -> some View {
        let maximum = max(1, group.dailySeconds.max() ?? 1)
        let compact = days.count > 7
        let color = appearance(group.id).color
        return HStack(alignment: .bottom, spacing: compact ? 1 : 4) {
            ForEach(days.indices, id: \.self) { index in
                let day = days[index]
                let seconds = group.dailySeconds[index]
                VStack(spacing: 3) {
                    if !compact && seconds > 0 {
                        Text(String(Int((seconds / 60).rounded()))).font(.caption2.weight(.medium))
                            .lineLimit(1).minimumScaleFactor(0.5)
                    }
                    RoundedRectangle(cornerRadius: 3)
                        .fill(seconds > 0 ? color : Color.secondary.opacity(0.55))
                        .frame(maxWidth: 12).frame(height: max(3, seconds / maximum * (compact ? 53 : 40)))
                    if !compact {
                        Text(day.formatted(Date.FormatStyle(timeZone: gym.timeZone).weekday(.narrow)))
                            .font(.caption2.bold()).foregroundStyle(seconds > 0 ? .primary : .secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(day.formatted(Date.FormatStyle(timeZone: gym.timeZone).month(.abbreviated).day()))
                .accessibilityValue(minutesText(seconds))
            }
        }
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .bottom)
    }

    private func latest(_ mix: ActivityMix) -> some View {
        VStack(spacing: 12) {
            HStack {
                Text("Latest workouts").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("See all") { list = "" }.foregroundStyle(Theme.accent).font(.subheadline.bold())
            }
            arrangement(spacing: 12) {
                ForEach(mix.workouts.prefix(2)) { entry in
                    let look = appearance(entry.kind)
                    let result = metric(entry)
                    Button { open(entry) } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Label(entry.kind, systemImage: look.icon).labelStyle(ActivityLabel(color: look.color))
                                    .font(.headline).minimumScaleFactor(0.8)
                                Spacer(minLength: 3)
                                chevron
                            }
                            bigFigure(result, color: look.color).padding(.top, 5)
                            if !result.note.isEmpty { Text(result.note).font(.footnote.weight(.medium)) }
                            Text(entry.source + "  ·  " + minutesText(entry.seconds))
                                .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                        }
                        .lineLimit(size.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.75)
                        .activityPanel()
                    }
                }
            }
        }
    }

    private func workoutList(_ mix: ActivityMix, filter: String) -> some View {
        List(mix.workouts.filter { filter.isEmpty || $0.kind == filter }) { entry in
            let look = appearance(entry.kind)
            Button { open(entry) } label: {
                HStack {
                    Image(systemName: look.icon).foregroundStyle(look.color).frame(width: 24)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.title).font(.headline)
                        Text(dayWords(entry.start, zone: gym.timeZone) + " · " + entry.source)
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(minutesText(entry.seconds)).foregroundStyle(look.color)
                    chevron
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .navigationTitle(filter.isEmpty ? "Workouts" : filter)
        .toolbar(.visible, for: .navigationBar)
    }

    private func recordSheet(_ entry: Entry) -> some View {
        let result = metric(entry)
        return NavigationStack {
            List {
                LabeledContent("Source", value: entry.source)
                LabeledContent("Date", value: entry.start.formatted(Date.FormatStyle(timeZone: gym.timeZone).month().day().hour().minute()))
                LabeledContent("Duration", value: durationText(entry.seconds))
                if result.unit != "min" {
                    LabeledContent(entry.kind, value: result.summary)
                }
                if !result.note.isEmpty { Text(result.note) }
                if let calories = entry.calories, result.unit != "cal" {
                    LabeledContent("Active energy", value: GymFormat.number(calories) + " cal")
                }
                ForEach(entry.facts.indices, id: \.self) { Text(entry.facts[$0]) }
            }
            .navigationTitle(entry.title)
            .toolbar { Button("Done") { detail = nil } }
        }
        .presentationDetents([.medium, .large])
    }

    private func today(_ snapshot: ActivityHealth.Snapshot) -> some View {
        let rings = snapshot.rings
        let count = snapshot.steps ?? steps
        return VStack(spacing: 6) {
            if owner != nil || count != nil || example {
                Button {
                    if owner != nil && !connected { connect() }
                    else { showingToday = true }
                } label: {
                    HStack(spacing: 16) {
                        if let rings {
                            ActivityRings(summary: rings).frame(width: 82, height: 82).accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text("Today").font(.headline)
                                Spacer()
                                if requesting { ProgressView() } else { chevron }
                            }
                            if let rings {
                                let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 14))
                                layout {
                                    ForEach(ringFigures(rings)) { stat in
                                        Text(stat.value).foregroundStyle(stat.color)
                                            .accessibilityLabel(stat.id + ", " + stat.value)
                                    }
                                }
                                .lineLimit(1).minimumScaleFactor(0.7).font(.headline.bold())
                            }
                            if let count {
                                Text(GymFormat.number(count) + " steps").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                            }
                            if owner != nil && !connected {
                                Label("Connect Apple Health", systemImage: "heart.fill").font(.subheadline.bold()).foregroundStyle(Theme.accent)
                            } else if rings == nil && connected {
                                Text(snapshot.failed ? "Couldn’t load Apple Health" : "Manage Apple Health")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .activityPanel()
                }
                .disabled(requesting)
            }
            if requestFailed { Text("Couldn’t request Health access. Try again.").font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private func connect() {
        guard let owner, !requesting else { return }
        requesting = true
        requestFailed = false
        Task { @MainActor in
            defer { requesting = false }
            do {
                try await ActivityHealth.request()
                guard self.owner == owner else { return }
                now = Date()
                optIn = owner
            } catch { requestFailed = true }
        }
    }

    private func todaySheet(_ snapshot: ActivityHealth.Snapshot) -> some View {
        NavigationStack {
            List {
                if let rings = snapshot.rings {
                    ActivityRings(summary: rings).frame(height: 138).frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                    ForEach(ringFigures(rings)) { stat in
                        LabeledContent(stat.id, value: stat.goal.map { stat.value + " / " + $0 } ?? stat.value)
                            .foregroundStyle(stat.color)
                    }
                }
                if let count = snapshot.steps ?? steps {
                    LabeledContent("Steps", value: GymFormat.number(count))
                }
                if connected {
                    Section {
                        Button("Stop showing Apple Health on Home") {
                            showingToday = false
                            optIn = ""
                        }
                    } footer: {
                        Text("Home shows workouts, steps and rings for \(gym.rider.name) on this iPhone. Manage read access in Health under your profile’s Apps and Services. Other Health settings in this app are separate.")
                    }
                }
            }
            .navigationTitle("Today")
            .toolbar { Button("Done") { showingToday = false } }
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary).accessibilityHidden(true)
    }

    private func bigFigure(_ result: Metric, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(result.figure).font(.title.bold()).tracking(-0.7)
            Text(result.unit).font(.subheadline.weight(.semibold))
        }
        .foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.65)
    }
}

private struct ActivityLabel: LabelStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.foregroundStyle(color)
            configuration.title
        }
    }
}

private extension View {
    func activityPanel() -> some View {
        padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 23, style: .continuous))
            .contentShape(Rectangle())
    }
}

private struct ActivityRings: UIViewRepresentable {
    let summary: HKActivitySummary
    func makeUIView(context: Context) -> HKActivityRingView { HKActivityRingView() }
    func updateUIView(_ view: HKActivityRingView, context: Context) { view.setActivitySummary(summary, animated: false) }
}

private struct RingFigure: Identifiable {
    let id: String
    let color: Color
    let value: String
    let goal: String?

    init(_ id: String, _ color: Color, _ quantity: HKQuantity, _ goal: HKQuantity?, _ unit: HKUnit, _ suffix: String) {
        self.id = id
        self.color = color
        self.value = GymFormat.number(quantity.doubleValue(for: unit)) + " " + suffix
        self.goal = goal.map { GymFormat.number($0.doubleValue(for: unit)) + " " + suffix }
    }
}

private func ringFigures(_ summary: HKActivitySummary) -> [RingFigure] {
    [RingFigure("Move", .pink, summary.activeEnergyBurned, summary.activeEnergyBurnedGoal, .kilocalorie(), "cal"),
     RingFigure("Exercise", Color(red: 0.69, green: 0.99, blue: 0.05), summary.appleExerciseTime, summary.exerciseTimeGoal, .minute(), "min"),
     RingFigure("Stand", .cyan, summary.appleStandHours, summary.standHoursGoal, .count(), "hr")]
}

private func minutesText(_ seconds: Double) -> String {
    seconds > 0 && seconds < 30 ? "<1 min" : "\(Int((seconds / 60).rounded())) min"
}

private struct Metric {
    let figure: String
    let unit: String
    let note: String
    var summary: String { figure + " " + unit.prefix(while: { $0 != " " }) }
}

private func metric(_ item: Group) -> Metric {
    let sessions = "\(item.workouts.count) " + (item.workouts.count == 1 ? "session" : "sessions")
    if item.pounds > 0 {
        let note = item.sets.map { "\($0) sets" } ?? (item.reps > 0 ? GymFormat.number(item.reps) + " reps" : sessions)
        return Metric(figure: GymFormat.number(item.pounds), unit: "lb lifted", note: note)
    }
    if item.meters > 0 {
        let verb = ["Cycling": " ridden", "Walking": " walked", "Running": " run"][item.id] ?? ""
        let note = item.watts.map { GymFormat.number($0) + " W avg" } ?? sessions
        return Metric(figure: milesText(item.meters), unit: "mi" + verb, note: note)
    }
    return Metric(figure: "\(item.workouts.count)", unit: item.workouts.count == 1 ? "session" : "sessions",
                  note: item.calories > 0 ? GymFormat.number(item.calories) + " cal" : minutesText(item.seconds))
}

private func milesText(_ meters: Double) -> String {
    (meters / Distance.metersPerMile).formatted(.number.precision(.fractionLength(1)))
}

private func metric(_ entry: Entry) -> Metric {
    if let pounds = entry.pounds, pounds > 0 {
        let note = [entry.sets.map { "\($0) sets" }, entry.reps.map { GymFormat.number($0) + " reps" }].compactMap { $0 }
        return Metric(figure: GymFormat.number(pounds), unit: "lb", note: note.joined(separator: " · "))
    }
    if let meters = entry.meters, meters > 0 {
        var note = ""
        if let watts = entry.watts { note = GymFormat.number(watts) + " W avg" }
        else if ["Walking", "Running", "Hiking"].contains(entry.kind) {
            let pace = Int((entry.seconds * Distance.metersPerMile / meters).rounded())
            note = String(format: "%d′%02d″ per mile", pace / 60, pace % 60)
        }
        return Metric(figure: milesText(meters), unit: "mi", note: note)
    }
    if let calories = entry.calories { return Metric(figure: GymFormat.number(calories), unit: "cal", note: "") }
    return Metric(figure: "\(Int((entry.seconds / 60).rounded()))", unit: "min", note: entry.facts.dropFirst().first ?? "")
}

private func appearance(_ kind: String) -> (icon: String, color: Color) {
    switch kind {
    case "Strength": ("dumbbell.fill", Color(red: 0.36, green: 0.73, blue: 1))
    case "Cycling": ("figure.indoor.cycle", Color(red: 0.35, green: 0.87, blue: 0.79))
    case "Walking": ("figure.walk", Color(red: 0.75, green: 0.91, blue: 0.34))
    case "Running": ("figure.run", Color(red: 1, green: 0.72, blue: 0.32))
    case "Yoga": ("figure.yoga", Color(red: 0.76, green: 0.60, blue: 1))
    case "Swimming": ("figure.pool.swim", .cyan)
    case "Rowing": ("figure.rower", .pink)
    case "Hiking": ("figure.hiking", .yellow)
    case "HIIT": ("figure.highintensity.intervaltraining", .orange)
    case "Tennis": ("figure.tennis", .green)
    case "Pickleball": ("figure.pickleball", .teal)
    case "Pilates": ("figure.pilates", .indigo)
    default: ("figure.mixed.cardio", Color(hue: Double(kind.utf8.reduce(0) { $0 + Int($1) } % 360) / 360,
                                           saturation: 0.48, brightness: 1))
    }
}
