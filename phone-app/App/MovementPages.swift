import Charts
import GymCore
import SwiftUI

/// Every movement somebody has done, with its best estimated one-rep maximum.
struct MovementList: View {
    @Environment(GymStore.self) private var store
    var body: some View {
        let person = store.person.key
        Loading("Couldn’t load the movements") { try await $0.movementStats(person) } content: { MovementStats(stats: $0) }
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.page)
            .navigationTitle("Movements").navigationBarTitleDisplayMode(.inline)
    }
}

private struct MovementStats: View {
    let stats: [GymMovementStat]
    @State private var search = MovementSearch()
    @Environment(GymStore.self) private var store

    var body: some View {
        let shown = stats.filter { search.finds($0.name, $0.muscleGroups, $0.bodyRegion) }
        List {
            RegionPicker(search: $search, regions: stats.map(\.bodyRegion))
            ForEach(shown) { stat in
                NavigationLink(value: Place.movement(id: stat.movementId, name: stat.name)) {
                    HStack(spacing: 12) {
                        MovementPicture(store.movement[stat.movementId], size: 52)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(stat.name).font(.body.weight(.medium))
                            Text(Words.joined([Words.count(stat.totalSets, "set"), stat.lastPerformed.map(store.calendar.day)])).font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 6)
                        if let best = stat.best1RMLb, best > 0 {
                            VStack(alignment: .trailing, spacing: 0) {
                                Text(Words.number(best)).font(.figure(.title3)).monospacedDigit().foregroundStyle(Theme.accent)
                                Text("best 1RM").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                .listRowBackground(Color.clear)
            }
        }
        .openList()
        .searchable(text: $search.text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Movement or muscle")
        .overlay {
            if stats.isEmpty { ContentUnavailableView("No movements yet", systemImage: "dumbbell", description: Text("They begin with your first workout.")) }
            else if shown.isEmpty { NothingFound(search: $search) }
        }
    }
}

/// What the two movement lists look for.
struct MovementSearch: Equatable {
    var text = ""
    var region: String?
    func finds(_ name: String, _ muscles: [String], _ place: String?) -> Bool {
        (region == nil || Words.area(place) == region)
            && (text.isEmpty || name.localizedCaseInsensitiveContains(text) || muscles.contains { $0.localizedCaseInsensitiveContains(text) })
    }
}

struct RegionPicker: View {
    @Binding var search: MovementSearch
    let regions: [String?]
    var body: some View {
        let names = Set(regions.compactMap(Words.area)).sorted()
        if names.count > 1 {
            Picker("Part of the body", selection: $search.region) {
                Text("All").tag(String?.none)
                ForEach(names, id: \.self) { Text($0).tag(String?.some($0)) }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
        }
    }
}

struct NothingFound: View {
    @Binding var search: MovementSearch
    var body: some View {
        ContentUnavailableView { Label("Nothing found", systemImage: "magnifyingglass") } actions: { Button("Show all") { search = MovementSearch() } }
    }
}

/// One movement: how strong, how it went over time, and every session.
struct MovementPage: View {
    let id: String
    let name: String
    @Environment(GymStore.self) private var store

    var body: some View {
        let person = store.person.key, id = id, movement = store.movement[id]
        Page(spacing: 28) {
            HStack(spacing: 14) {
                MovementPicture(movement, size: 92)
                VStack(alignment: .leading, spacing: 4) {
                    PageTitle(title: name, over: Words.area(movement?.bodyRegion), color: Theme.accent)
                    if let muscles = movement?.muscleGroups, !muscles.isEmpty { Text(muscles.joined(separator: ", ")).font(.subheadline).foregroundStyle(.secondary) }
                }
            }
            Loading("Couldn’t load this movement") { try await $0.movement(person, id: id) } content: { detail in
                VStack(alignment: .leading, spacing: 28) {
                    if (detail.stat.best1RMLb ?? 0) > 0 { strength(detail.stat) }
                    TopSets(sessions: detail.sessions)
                    sessions(detail.sessions)
                }
            }
        }
        .navigationTitle("Movement").navigationBarTitleDisplayMode(.inline)
    }

    private func strength(_ stat: GymMovementStat) -> some View {
        let best = stat.best1RMLb ?? 0, latest = stat.latest1RMLb ?? 0
        return HStack(spacing: 20) {
            Ring(share: best > 0 ? latest / best : 0, color: Theme.amber).overlay {
                VStack(spacing: 0) {
                    Text(Words.number(latest)).font(.figure(.title2)).monospacedDigit()
                    Text("latest").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(width: 104, height: 104)
            VStack(alignment: .leading, spacing: 4) {
                Text("Best one-rep maximum").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                Figure(value: Words.number(best), unit: "lb", style: .title)
                Text("Worked out from your sets, \(Words.count(stat.totalSets, "set")) so far").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func sessions(_ sessions: [GymMovementSession]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle("Sessions")
            if sessions.isEmpty { Text("None with sets.").font(.subheadline).foregroundStyle(.secondary) }
            ForEach(Array(sessions.enumerated()), id: \.offset) { index, session in
                if index > 0 { Divider() }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(session.date.map { $0.formatted(store.calendar.style.weekday().month().day().year()) } ?? "–").font(.body.weight(.medium))
                        Spacer()
                        if let top = session.shownWeight, top > 0 { Text(Words.pounds(top)).font(.body.weight(.semibold)).foregroundStyle(Theme.accent) }
                    }
                    Text(session.sets.map(sets).joined(separator: "   ")).font(.footnote).foregroundStyle(.secondary)
                }
                .monospacedDigit().padding(.vertical, 10)
                .accessibilityElement(children: .combine)
            }
        }
    }
    /// "10 × 45", or the time of a set that isn't counted.
    private func sets(_ set: GymSet) -> String {
        guard let reps = set.reps, reps > 0 else { return Words.clock(set.durationSec) }
        return set.shownWeight.flatMap { $0 > 0 ? "\(Words.number(reps)) × \(Words.number($0))" : nil } ?? "\(Words.number(reps)) reps"
    }
}

private struct TopSets: View {
    let sessions: [GymMovementSession]
    @Environment(GymStore.self) private var store

    var body: some View {
        let points = sessions.compactMap { session in session.date.flatMap { date in session.shownWeight.flatMap { $0 > 0 ? (date: date, weight: $0) : nil } } }.reversed()
        if points.count > 1 {
            let low = (points.map(\.weight).min() ?? 0) * 0.9, high = max((points.map(\.weight).max() ?? 1) * 1.05, low + 1)
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle("Heaviest set", note: "last \(points.count) times")
                Chart(Array(points), id: \.date) { point in
                    AreaMark(x: .value("Day", point.date), yStart: .value("Base", low), yEnd: .value("Pounds", point.weight))
                        .foregroundStyle(LinearGradient(colors: [Theme.amber.opacity(0.35), Theme.amber.opacity(0)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Day", point.date), y: .value("Pounds", point.weight)).foregroundStyle(Theme.amber).lineStyle(StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                    PointMark(x: .value("Day", point.date), y: .value("Pounds", point.weight)).foregroundStyle(Theme.amber).symbolSize(18)
                }
                .chartYScale(domain: low...high)
                .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: store.calendar.style.month().day()) } }
                .frame(height: 170)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Heaviest set over time, now \(Words.pounds(points.last?.weight))")
            }
        }
    }
}
