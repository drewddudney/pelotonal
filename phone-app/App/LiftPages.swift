import Charts
import GymCore
import SwiftUI

/// Every lift, newest first, by week. More come as you scroll.
struct LiftHistory: View {
    @Environment(GymStore.self) private var store

    var body: some View {
        let calendar = store.calendar, lifts = store.lifting.lifts
        let weeks = DatedGroup.by(calendar.week(of:), lifts, date: \.start)
        List {
            ForEach(weeks) { week in
                Section {
                    ForEach(week.items) { lift in
                        ZStack {
                            NavigationLink(value: Place.lift(lift)) { EmptyView() }.opacity(0)
                            LiftRow(lift: lift)
                        }
                        .listRowBackground(Color.clear)
                    }
                } header: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(calendar.week(of: Date()).start == week.start ? "This week" : calendar.range(calendar.week(of: week.start)))
                            .font(.headline).foregroundStyle(Color.primary)
                        Spacer()
                        Text("\(Words.number(week.items.reduce(0) { $0 + ($1.volumeLb ?? 0) })) lb")
                            .font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.accent)
                    }
                    .textCase(nil)
                }
            }
            if let count = store.lifting.liftCount, lifts.count < count {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear).listRowSeparator(.hidden)
                    .id(lifts.count)
                    .task { await store.loadMoreLifts() }
            }
        }
        .openList()
        .overlay { if lifts.isEmpty { ContentUnavailableView("No lifts yet", systemImage: "dumbbell", description: Text("Finish a workout on the trainer and it shows up here.")) } }
        .navigationTitle("History")
    }
}

/// One finished workout: what was moved, where the work went, and every set.
struct LiftPage: View {
    let lift: GymActivity
    @Environment(GymStore.self) private var store

    var body: some View {
        let person = store.person.key, id = lift.id
        Page(spacing: 28) {
            PageTitle(title: lift.title, over: Words.joined([
                lift.start.map { $0.formatted(store.calendar.style.weekday(.wide).month().day().hour().minute()) }, Words.area(lift.targetArea)]))
            if lift.hasSets {
                Loading("Couldn’t load the sets") { try await $0.activity(person, id: id) } content: { detail in
                    VStack(alignment: .leading, spacing: 28) {
                        totals(detail)
                        if detail.movements.count > 1 { WorkSplit(groups: detail.movements) }
                        ForEach(Array(detail.movements.enumerated()), id: \.offset) { SetTable(group: $1) }
                        Text("Weight is what the trainer shows: one handle, or the whole bar. The total counts everything you moved.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } else {
                totals(nil)
                Notice(title: "No sets", detail: "Only the totals of this workout were kept.")
            }
        }
        .navigationTitle("Workout").navigationBarTitleDisplayMode(.inline)
    }

    private func totals(_ detail: GymActivityDetail?) -> some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 0) {
                Text(Words.number(detail?.volumeLb ?? lift.volumeLb)).font(.system(size: 52, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(Theme.accent).lineLimit(1).minimumScaleFactor(0.5)
                Text("lb lifted").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .leading, spacing: 6) {
                figure("clock", Words.clock(detail?.durationSec ?? lift.durationSec), "time")
                figure("repeat", Words.number(detail?.reps ?? lift.reps), "reps")
                if let calories = detail?.calories, calories > 0 { figure("flame.fill", Words.number(calories), "kcal") }
                if let heart = detail?.heartRateSummary?.avgBpm { figure("heart.fill", Words.number(heart), "bpm average") }
            }
        }
        .accessibilityElement(children: .combine)
    }
    private func figure(_ symbol: String, _ value: String, _ unit: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.caption.weight(.semibold)).foregroundStyle(.secondary).typeWidth(16)
            Figure(value: value, unit: unit, style: .body)
        }
    }
}

private struct WorkSplit: View {
    let groups: [GymMovementGroup]
    var body: some View {
        let rows = groups.filter { ($0.volumeLb ?? 0) > 0 }.sorted { $0.volumeLb! > $1.volumeLb! }.prefix(8)
        if rows.count > 1, let most = rows.first?.volumeLb {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle("Where the work went")
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.name).font(.subheadline).lineLimit(1)
                        HStack(spacing: 8) {
                            GeometryReader { Capsule().fill(Theme.amber.gradient).frame(width: max(10, $0.size.width * row.volumeLb! / most)) }.frame(height: 10)
                            Text("\(Words.short(row.volumeLb)) lb").font(.footnote.weight(.semibold)).monospacedDigit().lineLimit(1).typeWidth(64, alignment: .trailing)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

private struct SetTable: View {
    let group: GymMovementGroup
    @Environment(GymStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NavigationLink(value: Place.movement(id: group.movementId, name: group.name)) {
                HStack(spacing: 12) {
                    MovementPicture(store.movement[group.movementId], size: 56)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.name).font(.headline).multilineTextAlignment(.leading)
                        Text(Words.joined([group.block.map { "Block \($0)" }, group.volumeLb.flatMap { $0 > 0 ? "\(Words.number($0)) lb in all" : nil }]))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 6)
                    Chevron()
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).padding(.bottom, 10)
            row("Set", "Done", group.offMachine ? "" : "Weight", group.offMachine ? "" : "Total lb").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.bottom, 4)
            ForEach(Array(group.sets.enumerated()), id: \.offset) { index, set in
                Divider()
                VStack(alignment: .leading, spacing: 2) {
                    row("\(set.round ?? index + 1)", done(set), group.offMachine ? "" : Words.pounds(set.shownWeight), group.offMachine ? "" : Words.number(set.volumeLb))
                        .monospacedDigit()
                    if !set.modes.isEmpty { Text(set.modes.joined(separator: " · ")).font(.footnote).foregroundStyle(Theme.accent).padding(.leading, 36) }
                }
                .padding(.vertical, 9)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func row(_ number: String, _ done: String, _ weight: String, _ total: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(number).foregroundStyle(.secondary).typeWidth(36, alignment: .leading)
            Text(done).typeWidth(84, alignment: .leading)
            Text(weight).fontWeight(.semibold).frame(maxWidth: .infinity, alignment: .leading)
            Text(total).foregroundStyle(.secondary).typeWidth(76, alignment: .trailing)
        }
        // Four columns don't fit beside each other in the largest sizes.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
    /// "9 of 10" when some were missing, "10" when none were, "0:45" for a held one.
    private func done(_ set: GymSet) -> String {
        guard let reps = set.reps, reps > 0 else { return Words.clock(set.durationSec) }
        guard let goal = set.repGoal, goal > reps else { return Words.number(reps) }
        return "\(Words.number(reps)) of \(Words.number(goal))"
    }
}
