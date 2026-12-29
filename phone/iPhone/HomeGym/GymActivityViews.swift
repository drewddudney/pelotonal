import SwiftUI
import RideCore

// MARK: - Every lift

/// One finished lift: its day at the left as on a calendar, what it was, and the pounds. The Lift page and the history share it.
struct ActivityRow: View {
    let activity: GymActivity
    /// It stands under its week, so the weekday says enough. Alone, an older one shows its month.
    var inWeek = false
    var rule = true
    @Environment(\.dynamicTypeSize) private var type
    @RowScale private var scale

    var body: some View {
        let large = type.isAccessibilitySize
        HStack(spacing: 14) {
            day.frame(width: 42 * scale)
            VStack(alignment: .leading, spacing: 2) {
                Text(activity.title).font(.body.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(large ? nil : 2)
                if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(Theme.secondary) }
                if large { pounds }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            if !large { pounds.layoutPriority(1) }
            Theme.Chevron()
        }
        .rowShape(lead: 42 * scale, rule: rule)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var day: some View {
        if let start = activity.start {
            let recent = inWeek || Date().timeIntervalSince(start) < 6 * 86_400
            VStack(spacing: 0) {
                Text(recent ? start.formatted(.dateTime.weekday(.abbreviated)) : start.formatted(.dateTime.month(.abbreviated)))
                    .font(.caption).foregroundStyle(Theme.secondary)
                Text(start.formatted(.dateTime.day())).font(.title3.weight(.semibold)).foregroundStyle(Theme.text)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(start.formatted(.dateTime.weekday(.wide).month(.wide).day()))
        } else {
            Gym.Mark(.lift, size: 26 * scale, grows: false).foregroundStyle(Theme.secondary)
        }
    }

    private var detail: String {
        [activity.start?.formatted(date: .omitted, time: .shortened), activity.durationSec.flatMap { $0 > 0 ? GymFormat.minutes($0) : nil }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder private var pounds: some View {
        if let volume = activity.volumeLb, volume > 0 {
            Text(pounds: volume).lineLimit(1)
        }
    }
}

/// "Your Activity": every lift, newest first, week by week with the week's pounds, as on the Tonal's page of that name. Above
/// them the last 16 weeks as bars. Fifty more load at the end.
struct ActivityListView: View {
    @ObservedObject var gym: HomeGymStore

    private struct Week: Identifiable {
        let start: Date
        var items: [GymActivity]
        var id: Date { start }
        var volume: Double { items.reduce(0) { $0 + ($1.volumeLb ?? 0) } }
    }

    private var weeks: [Week] {
        let calendar = LiftWeek.calendar()
        var out: [Week] = []
        for activity in gym.history {
            guard let start = activity.start, let week = calendar.dateInterval(of: .weekOfYear, for: start)?.start else { continue }
            if out.last?.start == week { out[out.count - 1].items.append(activity) } else { out.append(Week(start: week, items: [activity])) }
        }
        return out
    }

    var body: some View {
        let weeks = self.weeks
        let more = gym.historyTotal.map { gym.history.count < $0 } ?? false
        ScrollView {
            Gym.Column(spacing: 32) {
                if gym.history.isEmpty {
                    Gym.Notice(title: "No Lifts Yet", detail: "Lifts you finish on the Tonal show up here.", mark: .lift)
                } else {
                    let bars = WeeklyPounds.weeks(gym.summary) ?? weeks.dropLast(more ? 1 : 0).reversed().map { (start: $0.start, volume: $0.volume) }
                    if bars.count > 1 { WeeklyPounds(weeks: Array(bars.suffix(16))) }
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(weeks) { week in
                            // The oldest week loaded so far may still be missing some of its lifts.
                            Gym.SectionHeader(title: title(for: week.start), qualifier: more && week.id == weeks.last?.id ? nil : GymFormat.pounds(week.volume))
                                .padding(.top, week.id == weeks.first?.id ? 0 : Gym.gap - 8).padding(.bottom, Gym.close)
                            ForEach(week.items) { activity in
                                NavigationLink(value: LiftRoute.activity(activity)) {
                                    ActivityRow(activity: activity, inWeek: true, rule: activity.id != week.items.last?.id)
                                }
                                .buttonStyle(.row)
                                .onAppear { if activity.id == gym.history.last?.id { Task { await gym.loadMoreActivities() } } }
                            }
                        }
                        if more {
                            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
                                .task { await gym.loadMoreActivities() }
                        }
                    }
                }
            }
        }
        .defaultScrollAnchor(Demo.anchor)
        .background(Theme.background)
        .longTitle("Your Activity")
    }

    /// "Dec 7 – 13", as on the Tonal; this week and the last one by name.
    private func title(for start: Date) -> String {
        let calendar = LiftWeek.calendar()
        if calendar.isDate(start, equalTo: Date(), toGranularity: .weekOfYear) { return "This Week" }
        let end = calendar.date(byAdding: .day, value: 6, to: start) ?? start
        let sameMonth = calendar.isDate(start, equalTo: end, toGranularity: .month)
        return start.formatted(.dateTime.month(.abbreviated).day()) + " – "
            + (sameMonth ? end.formatted(.dateTime.day()) : end.formatted(.dateTime.month(.abbreviated).day()))
    }
}

// MARK: - One lift

/// One finished lift, results first: the pounds, the time, the calories and the reps large, then what they went into, then
/// every movement with its sets.
struct ActivityDetailView: View {
    @ObservedObject var gym: HomeGymStore
    let activity: GymActivity
    /// Opened from "Lift done": the watch's own figures, under the Tonal's.
    var watch: WorkoutSummary? = nil
    @State private var detail: GymActivityDetail?
    @State private var failure: String?
    @State private var movement: MovementLink?

    var body: some View {
        ScrollView {
            Gym.Column {
                VStack(alignment: .leading, spacing: 24) {
                    title
                    Gym.Results(large: large, small: small)
                }
                if let watch { WatchFiguresCard(summary: watch) }
                if let detail, !detail.movements.isEmpty {
                    WorkSplit(groups: detail.movements, catalog: gym.catalog, area: activity.targetArea)
                    movements(detail.movements)
                } else if let failure {
                    Gym.Notice(title: "Couldn’t Load the Sets", detail: failure, retry: { Task { await load() } })
                } else if detail == nil && activity.hasSets {
                    ProgressView("Loading the sets…").frame(maxWidth: .infinity).padding(.top, 30)
                } else {
                    Gym.Notice(title: "No Sets to Show", detail: "The Tonal’s cloud kept only the totals of this lift.")
                }
            }
        }
        .defaultScrollAnchor(Demo.anchor)
        .background(Theme.background)
        .navigationTitle(activity.title)
        .navigationBarTitleDisplayMode(.inline)
        .opensMovement($movement, gym: gym)
        .task { if detail == nil && activity.hasSets { await load() } }
        .task { if activity.hasSets { await gym.loadCatalog() } }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let start = activity.start {
                Text(start.formatted(.dateTime.weekday(.wide).month(.wide).day())).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary)
            }
            Text(activity.title).font(.title.bold()).foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .titleWhenGone(activity.title)
            Text([hours, GymFormat.area(activity.targetArea)].compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(Theme.secondary)
        }
    }

    /// "1:49 – 3:09 PM".
    private var hours: String? {
        guard let start = activity.start else { return nil }
        guard let end = activity.end, end > start else { return start.formatted(date: .omitted, time: .shortened) }
        return (start..<end).formatted(date: .omitted, time: .shortened)
    }

    private var large: [Gym.Stat] {
        let calories = max(detail?.calories ?? 0, WholeLiftSync.kcal(activity.id) ?? 0)
        var all = [Gym.Stat(value: GymFormat.number(activity.volumeLb), unit: "lb", label: "Volume"),
                   Gym.Stat(value: GymFormat.duration(activity.durationSec), label: "Time")]
        if calories > 0 { all.append(.init(value: GymFormat.number(calories), unit: "cal", label: "Calories")) }
        all.append(.init(value: GymFormat.number(activity.reps), label: "Reps"))
        return all
    }

    /// One line of what else the Tonal measured, the heart first: the time under tension is what earns Screen Time.
    private var small: [Gym.Stat] {
        guard let detail else { return [] }
        var all: [Gym.Stat] = []
        if let bpm = detail.pulse?.avg { all.append(.init(value: GymFormat.number(bpm), unit: "bpm", label: "Heart rate")) }
        if let bpm = detail.pulse?.max { all.append(.init(value: GymFormat.number(bpm), unit: "bpm", label: "Highest")) }
        let tension = EarnedTime.tensionSeconds(detail)
        if tension > 0 { all.append(.init(value: GymFormat.duration(tension), label: "Under tension")) }
        if let work = detail.workJ, work > 0 { all.append(.init(value: String(format: "%.1f", work / 1000), unit: "kJ", label: "Work")) }
        return Array(all.prefix(3))
    }

    private struct Block: Identifiable {
        let id: Int
        let number: Int?
        var groups: [GymMovementGroup]
    }

    private func movements(_ groups: [GymMovementGroup]) -> some View {
        var blocks: [Block] = []
        for group in groups {
            if let last = blocks.indices.last, blocks[last].number == group.block { blocks[last].groups.append(group) }
            else { blocks.append(Block(id: blocks.count, number: group.block, groups: [group])) }
        }
        let sets = groups.reduce(0) { $0 + $1.sets.count }
        return VStack(alignment: .leading, spacing: Gym.under) {
            Gym.SectionHeader(title: "Movements", qualifier: sets == 1 ? "1 set" : "\(sets) sets")
            ForEach(blocks) { block in
                VStack(alignment: .leading, spacing: 18) {
                    if blocks.count > 1, let number = block.number {
                        BlockHeading(number: number)
                    }
                    ForEach(block.groups) { group in
                        LiftedMovement(group: group, asset: gym.catalog.byID[group.movementId]?.imageAssetId, client: gym.client) {
                            movement = MovementLink(id: group.movementId, name: group.name)
                        }
                    }
                }
                .padding(.bottom, 6)
            }
        }
    }

    private func load() async {
        guard gym.client != nil else { return }
        do { detail = try await gym.ask { try await $0.activity(profile: gym.profileKey, id: activity.id) }; failure = nil }
        catch { failure = error.localizedDescription }
    }
}

/// What a lift's pounds went into: the trained muscles, and a bar for every movement, as long as its share. A tap on one leaves
/// only its own muscles lit.
private struct WorkSplit: View {
    let groups: [GymMovementGroup]
    let catalog: MovementCatalog
    let area: String?
    @State private var chosen: String?

    private struct Share: Identifiable {
        let id: String
        let name: String
        var volume: Double
    }

    /// The same movement in two blocks is one bar.
    private var shares: [Share] {
        var all: [Share] = []
        for group in groups {
            guard let volume = group.volumeLb, volume > 0 else { continue }
            if let known = all.firstIndex(where: { $0.id == group.movementId }) { all[known].volume += volume }
            else { all.append(Share(id: group.movementId, name: group.name, volume: volume)) }
        }
        return all.sorted { $0.volume > $1.volume }
    }

    var body: some View {
        let shares = self.shares
        let top = max(shares.first?.volume ?? 1, 1)
        let trained = chosen.map { [$0] } ?? groups.map(\.movementId)
        let muscles = trained.flatMap { catalog.byID[$0]?.muscleGroups ?? [] }
        VStack(alignment: .leading, spacing: Gym.under) {
            Gym.SectionHeader(title: "Where the Work Went")
            Gym.BodyFigure(muscles: muscles.isEmpty ? [area ?? "FULL BODY"] : muscles, close: true).id(chosen).transition(.opacity)
                .frame(height: 220).frame(maxWidth: .infinity)
                .background {
                    EllipticalGradient(colors: [Theme.accent.opacity(0.2), Theme.accent.opacity(0)], startRadiusFraction: 0, endRadiusFraction: 0.5)
                        .padding(.horizontal, -Gym.margin).padding(.vertical, -10)
                }
                .accessibilityHidden(true)
            if shares.count > 1 {
                VStack(spacing: 0) {
                    ForEach(shares.prefix(8)) { share in
                        Button {
                            withAnimation(.easeOut(duration: 0.2)) { chosen = chosen == share.id ? nil : share.id }
                        } label: { bar(share, top: top) }
                            .buttonStyle(.row)
                            .accessibilityAddTraits(chosen == share.id ? .isSelected : [])
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: chosen)
    }

    private func bar(_ share: Share, top: Double) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(share.name).font(.subheadline.weight(.medium)).foregroundStyle(Theme.text).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Text(pounds: share.volume, font: .subheadline.weight(.semibold))
            }
            Gym.Meter(fraction: share.volume / top)
        }
        .padding(.vertical, 8)
        .opacity(chosen == nil || chosen == share.id ? 1 : 0.4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A movement of a finished lift and its sets. The movement leads to its page.
private struct LiftedMovement: View {
    let group: GymMovementGroup
    let asset: String?
    let client: HomeGymClient?
    let open: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    @RowScale private var scale

    var body: some View {
        let shared = SetColumns.shared(group.sets)
        VStack(alignment: .leading, spacing: 10) {
            Button(action: open) {
                HStack(spacing: 14) {
                    MovementTile(asset: asset, client: client, size: 56 * scale)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.name).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                        Text(([group.volumeLb.flatMap { $0 > 0 ? GymFormat.pounds($0) : nil }, group.offMachine ? "Off the Tonal" : nil].compactMap { $0 } + shared)
                            .joined(separator: " · "))
                            .font(.footnote).foregroundStyle(Theme.secondary)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Theme.Chevron()
                }
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.row)
            SetColumns(sets: group.sets, offMachine: group.offMachine, said: shared)
                .padding(.leading, type.isAccessibilitySize ? 0 : 56 * scale + 14)
        }
    }
}

// MARK: - After a workout (the watch's "Lift done" / "Ride done")

/// The watch's own figures for a workout that just ended: time, calories, heart rate (average and highest), a ride's
/// average power, and whether Apple Health has it. Under the Tonal's or the bike's figures on the page a "Lift done" /
/// "Ride done" notification opens.
struct WatchFiguresCard: View {
    let summary: WorkoutSummary

    var body: some View {
        VStack(alignment: .leading, spacing: Gym.under) {
            Gym.SectionHeader(title: "From Your Apple Watch", qualifier: summary.healthSaved ? "In Health" : "Not in Health")
            Gym.Figures(items: items, columns: items.count == 4 ? 2 : 3, small: true)
        }
    }

    private var items: [Gym.Stat] {
        var all = [Gym.Stat(value: WorkoutSummary.clock(summary.duration), label: "Time"),
                   Gym.Stat(value: number(summary.activeCalories), unit: "cal", label: "Active calories"),
                   Gym.Stat(value: number(summary.averageHeart), unit: "bpm", label: "Heart rate"),
                   Gym.Stat(value: number(summary.maxHeart), unit: "bpm", label: "Highest")]
        if summary.kind == .ride, let watts = summary.averageWatts { all.append(.init(value: number(watts), unit: "W", label: "Average power")) }
        return all
    }

    private func number(_ value: Double?) -> String { value.map { Int($0.rounded()).formatted() } ?? "—" }
}

/// What a "Lift done" / "Ride done" notification opens: that workout's own page (the Tonal's set-by-set breakdown, or
/// the bike's ride with its charts) with the watch's figures under the totals. The server gets a lift as the Tonal ends
/// it and a ride after the bike saves it, so until then this shows the watch's figures and looks again every 5 seconds
/// for a minute.
struct FinishedWorkoutSheet: View {
    let summary: WorkoutSummary
    @ObservedObject var gym: HomeGymStore
    @ObservedObject var household: HouseholdCloud
    @Environment(\.dismiss) private var dismiss
    @State private var looking = true

    private var lift: GymActivity? { summary.matchingLift(in: gym.history) }
    private var ride: HouseholdRide? { summary.matchingRide(in: household.rides) }
    /// A lift on the other person's watch-owner profile: the app shows one profile's Tonal at a time.
    private var otherProfile: Bool { summary.kind == .lift && gym.rider != summary.rider }
    private var found: Bool { summary.kind == .lift ? (!otherProfile && lift != nil) : ride != nil }

    var body: some View {
        NavigationStack {
            Group {
                if summary.kind == .lift, !otherProfile, let lift {
                    ActivityDetailView(gym: gym, activity: lift, watch: summary)
                } else if summary.kind == .ride, let ride {
                    RideDetailView(ride: ride, rides: household.rides, settings: household.settings, watch: summary)
                } else {
                    waiting
                }
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task { await look() }
    }

    private var waiting: some View {
        ScrollView {
            Gym.Column {
                VStack(alignment: .leading, spacing: 2) {
                    Text(summary.ended.formatted(.dateTime.weekday(.wide).hour().minute()))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary)
                    Text(summary.headline).font(.title.bold()).foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .titleWhenGone(summary.headline)
                        .accessibilityAddTraits(.isHeader)
                }
                WatchFiguresCard(summary: summary)
                if otherProfile {
                    Gym.Notice(title: "\(summary.rider.name)’s Lift",
                               detail: "Switch to \(summary.rider.name)’s profile to see this workout’s sets.")
                } else if looking {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(summary.kind == .lift ? "Getting the sets from the Tonal…" : "Waiting for the bike to sync the ride…")
                            .font(.subheadline).foregroundStyle(Theme.secondary)
                    }
                } else if summary.kind == .lift {
                    Gym.Notice(title: "The Sets Aren’t In Yet",
                               detail: "They appear when the Tonal finishes syncing this workout.",
                               retry: { Task { await look() } }, openTailscale: gym.error?.needsTailscale ?? false)
                } else {
                    Gym.Notice(title: "The Ride Isn’t Synced Yet",
                               detail: "Your bike’s readings appear here when ride history finishes syncing.",
                               retry: { Task { await look() } })
                }
            }
        }
        .background(Theme.background)
        .navigationTitle(summary.headline)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func look() async {
        guard !otherProfile else { looking = false; return }
        looking = true
        for attempt in 0..<12 {
            if found || Task.isCancelled { break }
            if summary.kind == .lift { await gym.refresh() } else { await household.refresh() }
            if found || attempt == 11 { break }
            try? await Task.sleep(for: .seconds(5))
        }
        looking = false
    }
}
