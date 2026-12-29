import SwiftUI
import Charts
import RideCore

// MARK: - Pieces every page with movements uses

/// A movement to open. The pages that list movements open it themselves, because they also stand in stacks that don't know
/// `LiftRoute`: a finished workout's sheet, a friend's workout on Profile.
struct MovementLink: Identifiable, Hashable {
    let id: String
    let name: String
}

extension View {
    func opensMovement(_ link: Binding<MovementLink?>, gym: HomeGymStore) -> some View {
        navigationDestination(item: link) { MovementDetailView(gym: gym, movementId: $0.id, name: $0.name) }
    }
}

extension Text {
    /// "107 lb": the number in white, its unit small and gray.
    init(pounds: Double?, font: Font = .title3.bold()) {
        self.init("\(Text(GymFormat.number(pounds)).font(font).foregroundStyle(Theme.text))\(Text(" lb").font(.footnote).foregroundStyle(Theme.secondary))")
    }
}

extension String {
    /// "Quads · Glutes · Calves", broken after a dot and never before one.
    var dotted: String { replacingOccurrences(of: " · ", with: "\u{00A0}· ") }
}

/// A movement's athlete on a dark square: in a row, on a shelf, in the picker.
struct MovementTile: View {
    let asset: String?
    let client: HomeGymClient?
    var size: CGFloat = 56

    var body: some View {
        Gym.MovementImage(asset: asset, client: client, size: size)
            .background(Theme.card)
            .clipShape(.rect(cornerRadius: min(18, size * 0.27), style: .continuous))
    }
}

/// A movement in a list: the athlete, its name, what there is to say about it, and at the right what it came to or a sign.
struct MovementLine<End: View>: View {
    let name: String
    let asset: String?
    let client: HomeGymClient?
    var words: [Text] = []
    var rule = true
    @ViewBuilder var end: End
    @RowScale private var scale

    var body: some View {
        HStack(spacing: 14) {
            MovementTile(asset: asset, client: client, size: 56 * scale)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                ForEach(Array(words.enumerated()), id: \.offset) { _, line in line.font(.footnote).foregroundStyle(Theme.secondary) }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            end
        }
        .rowShape(lead: 56 * scale, rule: rule, air: 8)
        .accessibilityElement(children: .combine)
    }
}

extension MovementLine where End == EmptyView {
    init(name: String, asset: String?, client: HomeGymClient?, words: [Text] = [], rule: Bool = true) {
        self.init(name: name, asset: asset, client: client, words: words, rule: rule) { EmptyView() }
    }
}

/// A page's picture from edge to edge: the athletes stand in the dark, not in a box. Cards are for what one can press.
struct Stage<Picture: View>: View {
    let height: CGFloat
    @ViewBuilder var picture: Picture
    /// Beside a column on an iPad there is page left, so it ends softly there too.
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        Color.clear.frame(height: height)
            .overlay { picture }
            .clipped()
            .mask { Self.fade(.black, over: 0.1, 0.1, along: (.top, .bottom)) }
            .background {
                // The pictures' own ground is a shade lighter than the page. It rises slowly from the top of the screen and goes
                // away behind the words, so that there is no edge to see.
                let up = 140.0, down = 150.0, all = up + height + down
                Self.fade(Theme.ground, over: up / all, (down + height * 0.15) / all, along: (.top, .bottom))
                    .padding(.top, -up).padding(.bottom, -down)
            }
            .mask { Self.fade(.black, over: width == .regular ? 0.1 : 0, width == .regular ? 0.1 : 0, along: (.leading, .trailing)).padding(.vertical, -300) }
            .padding(.horizontal, -Gym.margin)
            .accessibilityHidden(true)
    }

    private static func fade(_ color: Color, over first: Double, _ last: Double, along ends: (UnitPoint, UnitPoint)) -> some View {
        LinearGradient(stops: [.init(color: color.opacity(first > 0 ? 0 : 1), location: 0), .init(color: color, location: first),
                               .init(color: color, location: 1 - last), .init(color: color.opacity(last > 0 ? 0 : 1), location: 1)],
                       startPoint: ends.0, endPoint: ends.1)
    }
}

/// The name of a page in the page, what there is to say about it, and beside it the muscles it trains on the figure, as on the
/// Tonal's workout page.
struct NameWithMuscles: View {
    let name: String
    let lines: [String]
    /// Nil until they are known. The figure keeps its place meanwhile, or the name would jump into other lines when it comes.
    let muscles: [String]?
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let large = type.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
        layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.title.bold()).foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .titleWhenGone(name)
                ForEach(lines.filter { !$0.isEmpty }, id: \.self) { Text($0.dotted).font(.subheadline).foregroundStyle(Theme.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if muscles?.isEmpty != true {
                ZStack { if let muscles { Gym.BodyFigure(muscles: muscles).transition(.opacity) } }
                    .frame(width: large ? 130 : 84, height: large ? 161 : 104)
                    .animation(.easeOut(duration: 0.25), value: muscles == nil)
            }
        }
    }
}

/// "Block 2" over its movements, alike in a planned, a finished and one of the coach's workouts: a step under a section's
/// heading, as on the Tonal. `sets` stand at the right.
struct BlockHeading: View {
    let number: Int
    var sets: Int?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Block \(number)").font(.title3.weight(.semibold)).foregroundStyle(Theme.text)
            Spacer(minLength: 0)
            if let sets, sets > 0 { Text(CoachFormat.count(sets, "set")).font(.subheadline).foregroundStyle(Theme.secondary) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A movement's sets side by side, as the Tonal shows them: the weight, under it the reps of those planned, or the time of a
/// set without any, and what was switched on.
struct SetColumns: View {
    let sets: [GymSet]
    /// Done beside the Tonal: the reps or the time count. The 5 lb that come with a timed set stand for no weight.
    var offMachine = false
    /// Already said beside the movement, so not under every set again.
    var said: [String] = []
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 62

    /// What was switched on for every one of the sets that were done.
    static func shared(_ sets: [GymSet]) -> [String] {
        let done = sets.filter(\.isDone)
        return (done.first?.modes ?? []).filter { mode in done.allSatisfy { $0.modes.contains(mode) } }
    }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: width), spacing: 10, alignment: .topLeading)], alignment: .leading, spacing: 12) {
            ForEach(Array(sets.enumerated()), id: \.offset) { index, set in column(set, number: index + 1) }
        }
    }

    private func column(_ set: GymSet, number: Int) -> some View {
        let words = words(set)
        return VStack(alignment: .leading, spacing: 1) {
            Text("\(Text(words.figure).font(.body.weight(.semibold)).foregroundStyle(Theme.text))\(Text(words.unit.map { " " + $0 } ?? ""))")
            ForEach(words.lines, id: \.self) { Text($0) }
        }
        .font(.footnote).foregroundStyle(Theme.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Set \(number): " + ([[words.figure, words.unit].compactMap { $0 }.joined(separator: " ")] + words.lines).joined(separator: ", "))
    }

    private func words(_ set: GymSet) -> (figure: String, unit: String?, lines: [String]) {
        let modes = set.modes.filter { !said.contains($0) }
        guard set.isDone else { return ("—", nil, ["Not done"] + modes) }
        let reps = Int(set.reps ?? 0), goal = Int(set.repGoal ?? 0)
        let weight = set.dialLb.flatMap { $0 > 0 ? GymFormat.number($0) : nil }
        let time = set.durationSec.flatMap { $0 > 0 ? GymFormat.duration($0) : nil }
        // A timed set comes without reps. Beside the Tonal nobody counts them, so a goal says nothing there.
        if reps == 0, goal == 0 || offMachine, let time {
            if let weight, !offMachine { return (weight, "lb", [time] + modes) }
            return (time, nil, modes)
        }
        let counted = goal > 0 ? "\(reps)/\(goal)" : "\(reps)"
        if let weight, !offMachine || (set.volumeLb ?? 0) > 0 {
            return (weight, "lb", [goal > 0 ? counted : CoachFormat.count(reps, "rep")] + modes)
        }
        return (counted, "reps", [time].compactMap { $0 } + modes)
    }
}

private extension GymSet {
    /// False for one that was planned, but the workout ended before it.
    var isDone: Bool { (reps ?? 0) > 0 || (durationSec ?? 0) > 0 }
}

/// The search or the switch above it left nothing.
struct NothingMatches: View {
    let title: String
    @Binding var search: String
    @Binding var region: String

    var body: some View {
        VStack(spacing: 16) {
            Text(title).font(.title2.weight(.semibold)).foregroundStyle(Theme.text).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
            Button("Clear Filters") { search = ""; region = "All" }.buttonStyle(.pill)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 56)
    }
}

/// All, or one part of the body: as wide as the page's column, like Lift's own switch. More parts than fit there scroll.
struct RegionSwitch: View {
    let regions: [String]
    @Binding var region: String

    var body: some View {
        let parts = Picker("Part of the body", selection: $region) { ForEach(regions, id: \.self) { Text($0) } }.pickerStyle(.segmented)
        ViewThatFits(in: .horizontal) {
            // "Upper body" with some air around it.
            parts.frame(idealWidth: 82 * CGFloat(regions.count))
            ScrollView(.horizontal) { parts.fixedSize() }.scrollIndicators(.hidden).scrollClipDisabled()
        }
        .sensoryFeedback(.selection, trigger: region)
    }
}

// MARK: - All movements

/// Every movement the person has done, most done first, with the best one-rep max. Search by name or muscle; the switch
/// keeps to one part of the body.
struct MovementStatsView: View {
    @ObservedObject var gym: HomeGymStore
    @State private var search = Demo.value("demoSearch") ?? ""
    @State private var region = "All"
    @Environment(\.dynamicTypeSize) private var type

    private var all: [GymMovementStat] { gym.stats[gym.profileKey] ?? [] }
    private var regions: [String] {
        ["All"] + Array(Set(all.compactMap { GymFormat.area($0.bodyRegion) })).sorted()
    }
    private var shown: [GymMovementStat] {
        all.filter { stat in
            (region == "All" || GymFormat.area(stat.bodyRegion) == region)
                && (search.isEmpty || stat.name.localizedCaseInsensitiveContains(search)
                    || stat.muscleGroups.contains { $0.localizedCaseInsensitiveContains(search) })
        }
    }

    var body: some View {
        let regions = self.regions
        let shown = self.shown
        let heading = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
        ScrollView {
            Gym.Column(spacing: 20) {
                if regions.count > 2 { RegionSwitch(regions: regions, region: $region) }
                if !shown.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        heading {
                            Text(shown.count == 1 ? "1 movement" : "\(shown.count) movements").frame(maxWidth: .infinity, alignment: .leading)
                            Text("Best one-rep max")
                        }
                        .font(.footnote).foregroundStyle(Theme.secondary)
                        LazyVStack(spacing: 0) {
                            ForEach(shown) { stat in
                                NavigationLink(value: LiftRoute.movement(id: stat.movementId, name: stat.name)) {
                                    row(stat, last: stat.id == shown.last?.id)
                                }
                                .buttonStyle(.row)
                            }
                        }
                    }
                }
                if let failure = gym.statsError {
                    Gym.Notice(failure, retry: { Task { await gym.loadStats() } })
                } else if gym.stats[gym.profileKey] == nil {
                    ProgressView("Loading movements…").frame(maxWidth: .infinity).padding(.top, 72)
                } else if all.isEmpty {
                    Gym.Notice(title: "No Movements Yet", detail: "Finish a lift to see your movement records.", mark: .lift)
                } else if shown.isEmpty {
                    NothingMatches(title: "No Matching Movements", search: $search, region: $region)
                }
            }
        }
        .background(Theme.background)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Movement or muscle")
        .navigationTitle("Movements")
        .task { if all.isEmpty { await gym.loadStats() } }
    }

    private func row(_ stat: GymMovementStat, last: Bool) -> some View {
        let large = type.isAccessibilitySize
        let facts = [stat.totalSets == 1 ? "1 set" : "\(stat.totalSets.formatted()) sets",
                     stat.lastPerformed.map { "last \($0.formatted(.dateTime.month(.abbreviated).day()))" }].compactMap { $0 }.joined(separator: " · ")
        // Beside the Tonal nobody measured one.
        let best = stat.onMachine ? stat.best1RMLb.map { Text(pounds: $0).accessibilityLabel("Best one-rep max \(GymFormat.pounds($0))") } : nil
        return MovementLine(name: stat.name, asset: stat.imageAssetId, client: gym.client, words: [Text(facts), large ? best : nil].compactMap { $0 }, rule: !last) {
            if !large { best?.lineLimit(1).layoutPriority(1) }
            Theme.Chevron()
        }
    }
}

// MARK: - One movement

/// One movement: the athlete large, how strong the person is in it, the heaviest set of every session under a finger, and
/// the sessions with their sets. One done beside the Tonal has no weight, so there it is about the time.
struct MovementDetailView: View {
    @ObservedObject var gym: HomeGymStore
    let movementId: String
    let name: String
    @State private var detail: GymMovementDetail?
    @State private var failure: String?

    var body: some View {
        let known = detail?.movement ?? gym.catalog.byID[movementId]
        ScrollView {
            Gym.Column {
                VStack(alignment: .leading, spacing: 10) {
                    Stage(height: 300) {
                        // Dark until something is known: the muscle figure is for a movement without a picture.
                        if let known { Gym.WorkoutPicture(asset: known.imageAssetId, client: gym.client, muscles: known.muscleGroups, size: CGSize(width: 402, height: 300)) }
                    }
                    title(known)
                }
                if let detail {
                    strength(detail)
                    let points = TopSets.points(detail.sessions)
                    if detail.stat.onMachine, points.count > 1 { TopSets(points: points) }
                    sessions(detail)
                } else if let failure {
                    Gym.Notice(title: "Couldn’t Load This Movement", detail: failure, retry: { Task { await load() } })
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 30)
                }
            }
        }
        .defaultScrollAnchor(Demo.anchor)
        .background(Theme.background)
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if detail == nil { await load() }
            if detail?.movement?.imageAssetId == nil { await gym.loadCatalog() }
        }
    }

    private func title(_ movement: GymMovement?) -> some View {
        let muscles = movement?.muscleGroups ?? detail?.stat.muscleGroups ?? (failure == nil ? nil : [])
        let words = [GymFormat.area(movement?.bodyRegion ?? detail?.stat.bodyRegion)].compactMap { $0 } + (muscles ?? [])
        return NameWithMuscles(name: name, lines: [words.joined(separator: " · ")], muscles: muscles)
    }

    private func strength(_ detail: GymMovementDetail) -> some View {
        let stat = detail.stat, sets = Gym.Stat(value: stat.totalSets.formatted(), label: stat.totalSets == 1 ? "set" : "sets")
        guard stat.onMachine else {
            // The sessions go back only so far.
            let times = detail.sessions.flatMap(\.sets).compactMap(\.durationSec).filter { $0 > 0 }
            let longest = times.max().map { Gym.Stat(value: GymFormat.duration($0), label: times.count < stat.totalSets ? "longest set lately" : "longest set") }
            return Gym.Stats([longest, sets].compactMap { $0 })
        }
        let share = stat.best1RMLb.flatMap { best in stat.latest1RMLb.map { best > 0 ? Int(($0 / best * 100).rounded()) : 0 } }
        return Gym.Stats([
            .init(value: GymFormat.number(stat.best1RMLb), unit: "lb", label: "best one-rep max", spoken: "Best one-rep max \(GymFormat.pounds(stat.best1RMLb))"),
            .init(value: GymFormat.number(stat.latest1RMLb), unit: "lb", label: share.map { "latest, \($0)%" } ?? "latest",
                  spoken: "Latest one-rep max \(GymFormat.pounds(stat.latest1RMLb))" + (share.map { ", \($0) percent of the best" } ?? "")),
            sets,
        ])
    }

    @ViewBuilder private func sessions(_ detail: GymMovementDetail) -> some View {
        let shown = Array(detail.sessions.prefix(20))
        VStack(alignment: .leading, spacing: Gym.close) {
            Gym.SectionHeader(title: "Sessions", qualifier: shown.count > 1 ? "Last \(shown.count)" : nil)
            if shown.isEmpty { Text("No sessions with set detail.").font(.subheadline).foregroundStyle(Theme.secondary) }
            ForEach(Array(shown.enumerated()), id: \.offset) { index, session in
                // What was planned and not done belongs to that lift's page.
                let sets = session.sets.filter(\.isDone), modes = SetColumns.shared(sets)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(day(session.date)).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                        if best(session, detail.stat) { Text("Best").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent) }
                        if !modes.isEmpty { Text(modes.joined(separator: " · ")).font(.footnote).foregroundStyle(Theme.secondary) }
                        Spacer(minLength: 8)
                        if let total = total(session) { Text(total).font(.subheadline).foregroundStyle(Theme.secondary) }
                    }
                    .accessibilityElement(children: .combine)
                    SetColumns(sets: sets, offMachine: !detail.stat.onMachine, said: modes)
                }
                .rowShape(rule: index < shown.count - 1, air: 14)
            }
        }
    }

    /// What its sets came to: the pounds, or the time where the Tonal counts none. A single timed set says that itself.
    private func total(_ session: GymMovementSession) -> String? {
        if session.volumeLb > 0 { return GymFormat.pounds(session.volumeLb) }
        let times = session.sets.compactMap(\.durationSec).filter { $0 > 0 }
        return times.count > 1 ? GymFormat.duration(times.reduce(0, +)) : nil
    }

    /// The day of the best one-rep max.
    private func best(_ session: GymMovementSession, _ stat: GymMovementStat) -> Bool {
        guard stat.onMachine, let day = session.date, let best = stat.best1RMDate else { return false }
        return Calendar.current.isDate(day, inSameDayAs: best)
    }

    /// "Tue, Dec 8", with the year when it isn't this one.
    private func day(_ date: Date?) -> String {
        guard let date else { return "—" }
        let style = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
        return date.formatted(Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year) ? style : style.year())
    }

    private func load() async {
        guard gym.client != nil else { return }
        do { detail = try await gym.ask { try await $0.movement(profile: gym.profileKey, id: movementId) }; failure = nil }
        catch { failure = error.localizedDescription }
    }
}

/// The heaviest set of every session as a line. A finger along it reads one session after the other.
private struct TopSets: View {
    struct Point: Identifiable {
        let id: Int
        let date: Date
        let weight: Double
    }

    let points: [Point]
    @State private var finger: Date?

    /// Oldest first.
    static func points(_ sessions: [GymMovementSession]) -> [Point] {
        sessions.compactMap { session in session.date.flatMap { date in session.topDialLb.map { (date, $0) } } }
            .reversed().enumerated().map { Point(id: $0.offset, date: $0.element.0, weight: $0.element.1) }
    }

    var body: some View {
        let chosen = finger.flatMap { at in points.min { abs($0.date.timeIntervalSince(at)) < abs($1.date.timeIntervalSince(at)) } }
        let shown = chosen ?? points[points.count - 1]
        let low = (points.map(\.weight).min() ?? 0) * 0.9, high = (points.map(\.weight).max() ?? 1) * 1.05
        VStack(alignment: .leading, spacing: Gym.close) {
            Gym.SectionHeader(title: "Top Set", qualifier: "Last \(points.count) sessions")
            Gym.Headline(value: GymFormat.number(shown.weight), words: "lb on \(shown.date.formatted(.dateTime.weekday(.wide).month(.wide).day()))")
            Chart {
                if let chosen { RuleMark(x: .value("Day", chosen.date)).foregroundStyle(Theme.unlit).lineStyle(StrokeStyle(lineWidth: 2)) }
                ForEach(points) { point in
                    LineMark(x: .value("Day", point.date), y: .value("Weight", point.weight))
                        .foregroundStyle(Theme.accent).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                }
                PointMark(x: .value("Day", shown.date), y: .value("Weight", shown.weight)).foregroundStyle(Theme.accent).symbolSize(90)
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine().foregroundStyle(Theme.rowRule)
                    AxisValueLabel { if let v = value.as(Double.self) { Text("\(Int(v))").font(.caption).foregroundStyle(Theme.secondary) } }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisValueLabel {
                        if let day = value.as(Date.self) {
                            // Whole also at the right end, where the numbers at the side leave it less room.
                            Text(day.formatted(.dateTime.month(.abbreviated).day())).font(.caption).foregroundStyle(Theme.secondary).fixedSize()
                        }
                    }
                }
            }
            .chartYScale(domain: low...max(high, low + 1))
            .chartXSelection(value: $finger)
            .frame(height: 190)
            .padding(.top, 10)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
        .sensoryFeedback(.selection, trigger: chosen?.id)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Heaviest set of the last \(points.count) sessions. \(GymFormat.pounds(points.last?.weight)) last, \(GymFormat.pounds(points.map(\.weight).max())) at most.")
    }
}
