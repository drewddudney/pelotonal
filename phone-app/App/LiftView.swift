import Charts
import GymCore
import SwiftUI

struct LiftView: View {
    private enum Side { case workouts, progress }
    @Environment(GymStore.self) private var store
    @State private var side = Side.workouts
    @State private var path: [Place] = []
    @State private var isBuilding = false

    var body: some View {
        NavigationStack(path: $path) {
            Page {
                ConnectionLine()
                if let summary = store.lifting.summary {
                    Picker("Show", selection: $side) {
                        Text("Workouts").tag(Side.workouts)
                        Text("Progress").tag(Side.progress)
                    }
                    .pickerStyle(.segmented)
                    switch side {
                    case .workouts: saved; recent
                    case .progress: LiftProgress(summary: summary)
                    }
                } else if let error = store.error {
                    Text(error.localizedDescription).foregroundStyle(.secondary)
                } else {
                    ProgressView("Loading workouts…").frame(maxWidth: .infinity).padding(.top, 72)
                }
            }
            .navigationTitle("Lift")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Build a workout", systemImage: "plus") { isBuilding = true }.disabled(!store.person.canWrite)
                }
            }
            .refreshable { await store.refresh() }
            .sheet(isPresented: $isBuilding) { BuilderView() }
            .opensPlaces()
            .onChange(of: store.person) { path = []; isBuilding = false }
            #if DEBUG
            .task(id: store.lifting.lifts.isEmpty) {
                if DebugStart.takes("progress") { side = .progress }
                if let place = DebugStart.liftPlace(store) { path = [place] }
                if !store.movements.isEmpty, DebugStart.takes("builder") { isBuilding = true }
            }
            #endif
        }
    }

    @ViewBuilder private var saved: some View {
        let workouts = store.lifting.workouts ?? []
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle("Saved workouts", more: workouts.count > 3 ? ("See all", .workouts) : nil)
            ForEach(workouts.prefix(3)) { workout in
                NavigationLink(value: Place.workout(workout)) { HStack { WorkoutRow(workout: workout); Chevron() } }.buttonStyle(.plain)
                if workout.id != workouts.prefix(3).last?.id { Divider() }
            }
            if workouts.isEmpty {
                if store.person.canWrite {
                    Button("Build a workout", systemImage: "plus.circle") { isBuilding = true }.foregroundStyle(Theme.accent).frame(minHeight: 44)
                } else {
                    Text("None yet.").foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var recent: some View {
        let lifts = store.lifting.lifts
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle("Recent lifts", more: lifts.isEmpty ? nil : ("History", .lifts))
            if lifts.isEmpty { Text("Finish a workout on the trainer and it shows up here.").font(.subheadline).foregroundStyle(.secondary) }
            ForEach(lifts.prefix(5)) { lift in
                NavigationLink(value: Place.lift(lift)) { LiftRow(lift: lift) }.buttonStyle(.plain)
            }
        }
    }
}

/// One lift in a list. History and the overview share it.
struct LiftRow: View {
    let lift: GymActivity
    @Environment(GymStore.self) private var store
    var body: some View {
        ResultRow(symbol: "dumbbell.fill", color: Theme.accent, title: lift.title,
                  detail: Words.joined([store.calendar.when(lift.start), Words.minutes(lift.durationSec)]),
                  value: lift.volumeLb.flatMap { $0 > 0 ? Words.short($0) : nil }, unit: "lb")
    }
}

// MARK: - Progress

private struct LiftProgress: View {
    let summary: GymSummary
    @Environment(GymStore.self) private var store

    var body: some View {
        let charts = summary.dashboard
        thisWeek
        Figures([(Words.short(summary.totals.volumeLb), "lb all time"), (Words.number(summary.streak.currentWeeks.map(Double.init)), "weeks in a row"),
                 (Words.number(summary.totals.workouts.map(Double.init)), "workouts")])
        topSets(charts.lifts ?? [])
        if let bests = charts.bests, !bests.items.isEmpty { records(bests) }
        if let weeks = charts.trend, weeks.contains(where: { $0.volume > 0 }) { WeightLifted(weeks: weeks, average: charts.summary?.avgWeekVolume12) }
        if let days = charts.days, days.contains(where: { $0.workouts > 0 }) { Consistency(days: days) }
    }

    private var thisWeek: some View {
        let week = summary.dashboard.summary?.thisWeekVolume ?? 0, usual = summary.dashboard.summary?.avgWeekVolume12 ?? 0
        let count = ActiveWeek(store.person.key, summary: summary, book: nil, calendar: store.calendar, now: Date()).lifts.reduce(0, +)
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("This week").font(.headline).foregroundStyle(Theme.accent)
                Figure(value: Words.number(week), unit: "lb", style: .largeTitle)
                Text(Words.count(count, "workout")).font(.subheadline).foregroundStyle(.secondary)
            }
            if usual > 0 {
                Meter(share: week / usual)
                Text("\(Int((week / usual * 100).rounded()))% of a usual week, \(Words.short(usual)) lb").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func topSets(_ lifts: [GymLift]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle("Top sets", more: ("All movements", .movements))
            if lifts.isEmpty { Text("They begin with your first workout.").font(.subheadline).foregroundStyle(.secondary) }
            ForEach(lifts) { lift in
                NavigationLink(value: Place.movement(id: lift.movementId, name: lift.name)) {
                    HStack(spacing: 12) {
                        MovementPicture(store.movement[lift.movementId], size: 44)
                        Text(lift.name).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        if lift.series.count > 1 { Sparkline(values: lift.series).frame(width: 52, height: 24) }
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(Words.pounds(lift.current)).font(.body.weight(.semibold))
                            Text("Best \(Words.number(lift.best))").font(.caption).foregroundStyle(.secondary)
                        }
                        .monospacedDigit()
                        Chevron()
                    }
                    .padding(.vertical, 8).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(lift.name), \(Words.pounds(lift.current)), best \(Words.pounds(lift.best))")
            }
        }
    }

    private func records(_ bests: GymBests) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle("Records", note: "\(bests.count) in \(bests.days) days")
            ForEach(bests.items.prefix(5)) { best in
                NavigationLink(value: Place.movement(id: best.movementId, name: best.name)) {
                    HStack(spacing: 10) {
                        Text(best.name).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(Words.pounds(best.after)).font(.body.weight(.semibold))
                        if let gain = best.gain { Text("+\(Words.number(gain))").font(.footnote.weight(.semibold)).foregroundStyle(Theme.good) }
                        Chevron()
                    }
                    .monospacedDigit().padding(.vertical, 10).contentShape(.rect)
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(.plain)
                if best.id != bests.items.prefix(5).last?.id { Divider() }
            }
        }
    }
}

/// A bar for each week, the best one marked.
private struct WeightLifted: View {
    let weeks: [GymTrendPoint]
    let average: Double?
    @Environment(GymStore.self) private var store

    var body: some View {
        let points = weeks.compactMap { week in store.calendar.date(week.start).map { (start: $0, pounds: week.volume) } }
        let best = points.max { $0.pounds < $1.pounds }
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle("Weight lifted", note: "\(points.count) weeks")
            if let average { Figure(value: Words.short(average), unit: "lb a week, over the last 12", style: .title) }
            Chart(points, id: \.start) { week in
                BarMark(x: .value("Week", week.start, unit: .weekOfYear, calendar: store.calendar.calendar), y: .value("Pounds", week.pounds), width: .ratio(0.7))
                    .foregroundStyle(week.start == best?.start ? AnyShapeStyle(Color.primary)
                                     : AnyShapeStyle(LinearGradient(colors: [Theme.amber, Theme.amberDeep.opacity(0.8)], startPoint: .top, endPoint: .bottom)))
                    .cornerRadius(3)
                    .annotation(position: .top, spacing: 4, overflowResolution: .init(x: .fit(to: .chart))) {
                        if week.start == best?.start { Text("\(Words.short(week.pounds)) best").font(.caption.weight(.semibold)).fixedSize() }
                    }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 2)) { value in
                    AxisGridLine()
                    AxisValueLabel { if let pounds = value.as(Double.self) { Text(Words.short(pounds)) } }
                }
            }
            .chartXAxis { AxisMarks(values: .stride(by: .month)) { _ in AxisValueLabel(format: store.calendar.style.month()) } }
            .frame(height: 190).padding(.top, 10)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Weight lifted each week, best \(Words.short(best?.pounds)) pounds")
        }
    }
}

/// A dot for each day, larger the more was lifted. Monday is on top.
private struct Consistency: View {
    let days: [GymDay]
    var body: some View {
        let past = days.filter { $0.future != true }, active = past.suffix(30).filter { $0.workouts > 0 }.count
        let most = max(past.map(\.volume).max() ?? 1, 1)
        let weeks = stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<min($0 + 7, days.count)]) }.suffix(18)
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Consistency", note: "\(weeks.count) weeks")
            Figure(value: "\(active)", unit: "active days in the last 30", style: .title)
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                    VStack(spacing: 5) {
                        ForEach(week, id: \.date) { day in
                            let share = min(1, day.volume / most), size: CGFloat = day.workouts > 0 ? 8 + 7 * share : 5
                            Circle().fill(day.workouts > 0 ? Theme.amber.opacity(0.6 + 0.4 * share) : Theme.quiet)
                                .opacity(day.future == true ? 0 : 1)
                                .frame(width: size, height: size).frame(width: 15, height: 15)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Consistency: \(active) active days in the last 30")
    }
}
