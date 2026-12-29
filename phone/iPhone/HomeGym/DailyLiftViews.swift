import SwiftUI
import RideCore

// Daily Lift: a planner makes the day's Tonal workout, and the person chooses how. The split (push / pull / legs, upper /
// lower, full body, body-part days or a rotation of their own), the goal (the Tonal's own, or strength, muscle or calorie
// burn), the length, and whether every move in a block keeps one setup. Lift opens on today's plan, or on the muscles that
// come next; the sliders beside its name open the sheet below. The settings live on the server; on an older one Lift says
// so and offers no controls.

// MARK: - Lift's section

/// Today's one lift. While away it is the coach's workout for the gym at hand, else the plan on the Tonal. The trip belongs to the
/// shown person; the server may still hold a lift made before it began.
struct LiftToday: View {
    @ObservedObject var gym: HomeGymStore
    @ObservedObject var coach: CoachStore
    let space: Namespace.ID
    let settings: () -> Void
    let build: () -> Void
    /// Where to, and the card it opens out of (`zoomSource`).
    let open: (LiftRoute, String?) -> Void
    var onlyTravel = false

    var body: some View {
        let profile = gym.profileKey
        let today = coach.today[profile]?.value
        let plan = Demo.flag("-demoGymPlan") ? AwayLift.sample(gym.catalog) : today?.plan
        if let plan, plan.isGym {
            AwayLift(plan: plan, line: plan.cardId == nil ? today?.brief?.line : nil, gym: gym)
        } else if let trip = coach.away[profile]?.value?.away, trip.away {
            VStack(alignment: .leading, spacing: Gym.under) {
                Gym.SectionHeader(title: "Today at the Gym")
                AwayHero(coach: coach, profile: profile, trip: trip)
            }
        } else if !onlyTravel {
            DailyLiftSection(gym: gym, plan: today?.plan, last: today?.lastWorkout, space: space, settings: settings, build: build, open: open)
        }
    }
}

/// Away, and the coach has no workout for the gym at hand yet: until when, how it stands, and the way to ask again. On Home and on Lift.
struct AwayHero: View {
    @ObservedObject var coach: CoachStore
    let profile: String
    let trip: CoachAway

    var body: some View {
        let slot = coach.today[profile], loading = slot?.loading == true
        // Within a week the day's name says it, later the date.
        let title = trip.backDay.map { "Away Until " + $0.formatted(trip.days < 7 ? .dateTime.weekday(.wide) : .dateTime.month(.wide).day()) } ?? "Away"
        let state = loading ? "Getting today’s gym workout…" : slot?.error == nil ? "No gym workout for today yet." : "Today’s gym workout didn’t load."
        Gym.OpenHero(title: title, facts: Text(state)) {
            Gym.WorkoutPicture(asset: nil, client: nil, muscles: ["FULL BODY"])
        } end: {
            Button("Try Again") { Task { await coach.loadToday(profile: profile) } }.buttonStyle(.pill).disabled(loading)
        }
    }
}

/// The plan on the Tonal as the page's one large picture, the movements it asks for, and the coach to change it. Once done it
/// shows what came of it. Without a plan: the muscles that come next and the two ways to get one.
private struct DailyLiftSection: View {
    @ObservedObject var gym: HomeGymStore
    /// The coach's plan for today. It knows the movements of a workout it made itself, with a word about the weight.
    var plan: CoachPlan?
    /// The last lift the coach wrote a report about.
    var last: CoachLastWorkout?
    let space: Namespace.ID
    let settings: () -> Void
    let build: () -> Void
    let open: (LiftRoute, String?) -> Void
    @Environment(\.coachEntry) private var coach
    @State private var detail: GymCustomWorkoutDetail?

    var body: some View {
        let status = gym.dailyLift[gym.profileKey] ?? DailyLiftStatus()
        // A server with no Daily Lift at all (no plans, no settings) gets no section.
        if !status.unavailable {
            let day = status.today.value?.todayItem
            VStack(alignment: .leading, spacing: 14) {
                heading(status)
                today(status)
                if case .ready(let list) = status.today, list.todayItem == nil {} else if let coach {
                    if let day, day.completed {
                        let report = last?.activityId == day.activityId ? last?.report?.headline : nil
                        CoachLine(title: report ?? "Ask \(Coach.name)", detail: report == nil ? nil : "\(Coach.name)’s report", open: coach.open)
                    } else {
                        CoachLine(title: day == nil ? "Plan with \(Coach.name)" : "Adjust with \(Coach.name)", open: coach.open)
                    }
                }
                notes(status)
            }
            .task(id: day?.workoutId) { await load(day) }
            .task { await gym.loadCatalog() }
        }
    }

    private func heading(_ status: DailyLiftStatus) -> some View {
        HStack(spacing: 8) {
            Gym.SectionHeader(title: "Today’s Lift")
            Spacer(minLength: 0)
            if case .ready = status.settings {
                Button(action: settings) {
                    Gym.Mark(.controls, size: 24).foregroundStyle(Theme.secondary)
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .padding(.vertical, -8)
                .accessibilityLabel("Daily Lift settings")
            }
        }
    }

    @ViewBuilder private func today(_ status: DailyLiftStatus) -> some View {
        switch status.today {
        case .loading: Gym.HeroWaiting(label: "Loading today’s plan")
        case .ready(let list): if let day = list.todayItem { planned(day) } else { nothing(status.settings.value) }
        case .missing: EmptyView()
        case .failed(let error):
            Gym.Notice(error, retry: { Task { await gym.loadDailyLift() } })
        }
    }

    // MARK: Planned, or done

    @ViewBuilder private func planned(_ day: DailyLiftDay) -> some View {
        let workout = day.workoutId.flatMap { id in gym.workouts.first { $0.workoutId == id } }
        let finished = day.completed ? gym.history.first { $0.id == day.activityId } : nil
        // Done, it leads to the lift; its workout stays in the library and under a long press.
        let route: LiftRoute? = finished.map { .activity($0) } ?? workout.map { .custom($0) }
        let moves = moves(day)
        let muscles = moves.compactMap(\.link).flatMap { gym.catalog.byID[$0.id]?.muscleGroups ?? [] }
        let hero = Gym.Hero(title: day.title ?? workout?.title ?? "Daily Lift", facts: facts(day, workout, finished, moves: moves.count),
                            end: route == nil ? .none : finished == nil ? .pill("Details") : .arrow) {
            Gym.WorkoutPicture(asset: workout?.assetId, client: gym.client, muscles: muscles.isEmpty ? [workout?.targetArea ?? detail?.targetArea ?? "FULL BODY"] : muscles)
                .zoomSource("today", in: space, corner: 24)
        }
        if let route {
            Button { open(route, "today") } label: { hero }
                .buttonStyle(.pressable)
                // A little more than the hero itself, or the round corner cuts off the first letters.
                .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 34, style: .continuous).inset(by: -10))
                .contextMenu {
                    if finished != nil, let workout { Button("Show the Workout", systemImage: "list.bullet") { open(.custom(workout), nil) } }
                    if let coach { Button(day.completed ? "Ask \(Coach.name)" : "Adjust with \(Coach.name)", systemImage: "sparkles", action: coach.open) }
                    Button("Daily Lift Settings", systemImage: "slider.horizontal.3", action: settings)
                }
        } else {
            hero
        }
        if !day.completed, !moves.isEmpty {
            Gym.Shelf {
                ForEach(moves) { move in
                    Button { if let link = move.link { open(.movement(id: link.id, name: link.name), move.card) } } label: {
                        MoveCard(move: move, hints: moves.contains { $0.hint != nil }, client: gym.client, space: space)
                    }
                    .buttonStyle(.pressable).disabled(move.link == nil)
                }
            }
            .padding(.top, 6)
        }
    }

    private func facts(_ day: DailyLiftDay, _ workout: GymCustomWorkout?, _ finished: GymActivity?, moves: Int) -> Text {
        let length = day.durationSec ?? workout?.durationSec
        let planned = [length.map { GymFormat.minutes($0) }, GymFormat.area(workout?.targetArea ?? detail?.targetArea),
                       moves > 0 ? "\(moves) movement\(moves == 1 ? "" : "s")" : nil]
        guard day.completed else { return Text(planned.compactMap { $0 }.joined(separator: " · ")) }
        let came = finished.map { [GymFormat.minutes($0.durationSec), $0.volumeLb.map { GymFormat.pounds($0) }] } ?? planned
        return Text("\(Text("\(Image(systemName: "checkmark.circle.fill")) Done").foregroundStyle(Theme.connected).fontWeight(.semibold))\(Text(([""] + came.compactMap { $0 }).joined(separator: " · ")))")
    }

    private func moves(_ day: DailyLiftDay) -> [Move] {
        var all: [Move] = []
        if let plan, plan.cardId != nil, plan.workoutId == day.workoutId {
            for block in plan.blocks {
                for item in block.items {
                    let known = gym.catalog.ordered.first { $0.name == item.name }
                    all.append(Move(id: all.count, name: item.name, line: Move.line(rounds: block.rounds, reps: item.reps, seconds: nil), hint: item.loadHint,
                                    asset: item.imageAssetId ?? known?.imageAssetId, link: known.map { MovementLink(id: $0.id, name: $0.name) }))
                }
            }
        } else if let detail, detail.workoutId == day.workoutId {
            for block in detail.blocks {
                for item in block.items {
                    let known = gym.catalog.byID[item.movementId], name = item.name ?? known?.name ?? "Movement"
                    all.append(Move(id: all.count, name: name, line: Move.line(rounds: block.rounds, reps: item.reps, seconds: item.seconds),
                                    asset: known?.imageAssetId, link: MovementLink(id: item.movementId, name: name)))
                }
            }
        }
        return all
    }

    private func load(_ day: DailyLiftDay?) async {
        guard let day, !day.completed, let id = day.workoutId, detail?.workoutId != id, let client = gym.client else { return }
        detail = try? await client.customWorkout(profile: gym.profileKey, id: id)
    }

    // MARK: Nothing planned

    private func nothing(_ answer: DailyLiftSettingsAnswer?) -> some View {
        let next = answer?.effective?.nextDay, options = answer?.options ?? DailyLiftOptions()
        let name = next.flatMap { $0.label ?? $0.type.map(options.dayLabel) }
        let muscles = next.map { $0.muscleGroups.isEmpty ? ($0.type.map(options.muscleGroups) ?? []) : $0.muscleGroups } ?? []
        let facts = name.map { Text("Next up: \(Text($0).fontWeight(.semibold).foregroundStyle(Theme.text))\(muscles.isEmpty ? "" : (" · " + options.musclesText(muscles)).dotted)") }
        return VStack(alignment: .leading, spacing: 14) {
            Gym.Hero(title: "Nothing Planned", facts: facts, end: .none) { Gym.WorkoutPicture(asset: nil, client: nil, muscles: muscles) }
            if let reason = next?.reason, !reason.isEmpty {
                Text(DailyLiftNextUp.reasonText(reason, name: name ?? "")).font(.subheadline).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
            }
            let ways = Group {
                if let coach { Button("Plan with \(Coach.name)", action: coach.open).buttonStyle(.filledPill) }
                if gym.profile?.canWrite == true { Button("Build a Workout", action: build).buttonStyle(PillStyle(filled: coach == nil)) }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { ways }
                VStack(alignment: .leading, spacing: 10) { ways }
            }
            .padding(.top, 4)
            if let answer { Text(Self.splitSummary(answer)).font(.footnote).foregroundStyle(Theme.secondary) }
        }
    }

    /// "Push → Pull → Legs" for a custom rotation, else the split's name.
    static func splitSummary(_ answer: DailyLiftSettingsAnswer) -> String {
        let split = answer.settings.split, options = answer.options
        if split.type == DailyLiftSettings.SplitType.custom, !split.rotation.isEmpty {
            return split.rotation.map(options.dayLabel).joined(separator: " → ")
        }
        let name = options.splitLabel(split.type)
        let bare = split.type == DailyLiftSettings.SplitType.auto && !name.localizedCaseInsensitiveContains("split")
        return bare ? "\(name) split" : name
    }

    @ViewBuilder private func notes(_ status: DailyLiftStatus) -> some View {
        switch status.settings {
        case .loading, .ready: EmptyView()
        case .missing:
            if !gym.isDemo { Text("Update your Gym Server to edit your plan.").font(.footnote).foregroundStyle(Theme.secondary) }
        case .failed(let error):
            // Where today's plan didn't come either, its own notice above tries both again.
            if case .failed = status.today {} else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Couldn’t load the settings: \(error.title).").font(.footnote).foregroundStyle(Theme.secondary)
                    Button("Try Again") { Task { await gym.loadDailyLift() } }.buttonStyle(.pill)
                }
            }
        }
    }
}

/// One movement of today's lift.
private struct Move: Identifiable {
    let id: Int
    let name: String
    /// "4 × 8".
    let line: String
    var hint: String?
    let asset: String?
    let link: MovementLink?
    var card: String { "move-\(id)" }

    static func line(rounds: Int?, reps: Int?, seconds: Int?) -> String {
        let work = reps.map { "\($0)" } ?? seconds.map { "\($0) sec" }
        return [rounds.map { "\($0)" }, work].compactMap { $0 }.joined(separator: " × ")
    }
}

private struct MoveCard: View {
    let move: Move
    /// Some of the day's movements come with a word about the weight.
    let hints: Bool
    let client: HomeGymClient?
    let space: Namespace.ID
    @RowScale private var scale
    @ScaledMetric(relativeTo: .footnote) private var line: CGFloat = 18

    var body: some View {
        let side = 104 * scale
        VStack(alignment: .leading, spacing: 8) {
            MovementTile(asset: move.asset, client: client, size: side).zoomSource(move.card, in: space, corner: 18)
            VStack(alignment: .leading, spacing: 0) {
                Text(move.name).font(.footnote.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(2)
                if !move.line.isEmpty { Text(move.line).font(.footnote).foregroundStyle(Theme.secondary) }
                if let hint = move.hint { Text(hint).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(2) }
            }
            // The shelf is as high as its first card, so every card keeps room for a name of two lines.
            .frame(minHeight: line * (hints ? 5 : 3), alignment: .top)
        }
        .multilineTextAlignment(.leading)
        .frame(width: side, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The coach's own figure, and what a tap asks it for.
private struct CoachLine: View {
    let title: String
    var detail: String?
    let open: () -> Void
    @RowScale private var scale

    var body: some View {
        Button(action: open) {
            HStack(spacing: 14) {
                Image("Coach").resizable().scaledToFit().frame(width: 42 * scale, height: 42 * scale).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                    if let detail { Text(detail).font(.footnote).foregroundStyle(Theme.secondary) }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Theme.Chevron()
            }
            .rowShape(rule: false, air: 5, height: 52)
        }
        .buttonStyle(.row)
    }
}

/// The coach's workout for another gym. It exists only on the phone, so all of it stands here, to be read beside the weights.
private struct AwayLift: View {
    let plan: CoachPlan
    let line: String?
    @ObservedObject var gym: HomeGymStore
    @Environment(\.coachEntry) private var coach

    var body: some View {
        let items = plan.blocks.flatMap(\.items)
        let facts = [plan.minutes.flatMap { $0 > 0 ? GymFormat.minutes(Double($0) * 60) : nil }, items.isEmpty ? nil : CoachFormat.count(items.count, "movement"), plan.equipment]
        VStack(alignment: .leading, spacing: Gym.under) {
            Gym.SectionHeader(title: "Today at the Gym")
            Gym.Hero(plan.title ?? "Gym Workout", facts: facts.compactMap { $0 }.joined(separator: " · "), end: .none) { picture }
            if let line { Text(line).font(.subheadline).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true) }
            GymExercises(plan: plan, gym: gym).padding(.top, 4)
            if let coach { CoachLine(title: "Adjust with \(Coach.name)", open: coach.open) }
        }
        .task { await gym.loadCatalog() }
    }

    /// Its first movements, as on the coach's Today. For movements the Tonal doesn't have, the muscles it knows.
    @ViewBuilder private var picture: some View {
        let assets = gym.catalog.stage(of: plan)
        if assets.isEmpty {
            let names = Set(plan.blocks.flatMap(\.items).map { $0.name.lowercased() })
            let muscles = gym.catalog.ordered.filter { names.contains($0.name.lowercased()) }.flatMap(\.muscleGroups)
            Gym.WorkoutPicture(asset: nil, client: nil, muscles: muscles.isEmpty ? ["FULL BODY"] : muscles)
        } else {
            MovementStage(assets: assets, client: gym.client)
        }
    }

    /// `-demoGymPlan`: a made-up workout, because the coach's stand-in has none for another gym.
    static func sample(_ catalog: MovementCatalog) -> CoachPlan? {
        func item(_ name: String, _ reps: Int, _ hint: String) -> CoachPlan.Item {
            var item = CoachPlan.Item(name: name, reps: reps)
            item.imageAssetId = catalog.ordered.first { $0.name == name }?.imageAssetId
            item.loadHint = hint
            item.basis = "Recent median on the Tonal: 48 lb"
            return item
        }
        var plan = CoachPlan(status: CoachPlan.Status.planned, title: "Hotel Gym Push", minutes: 40, sets: 12, blocks: [
            .init(rounds: 3, items: [item("Bench Press", 12, "Try 25 lb")]), .init(rounds: 3, items: [item("Goblet Squat", 12, "Try 30 lb")]),
            .init(rounds: 3, items: [item("Bent-Over Row", 12, "Try 25 lb")]), .init(rounds: 3, items: [item("Biceps Curl", 15, "Try 10 lb")]),
        ])
        plan.kind = "gym"
        plan.equipment = "Dumbbells and a bench"
        plan.restSec = 60
        return plan
    }
}

/// The training day that comes next: its muscles on the figure, and the one sentence that says why.
struct DailyLiftNextUp: View {
    let next: DailyLiftEffective.NextDay
    let options: DailyLiftOptions
    var body: some View {
        let name = next.label ?? next.type.map(options.dayLabel) ?? "—"
        let muscles = next.muscleGroups.isEmpty ? (next.type.map(options.muscleGroups) ?? []) : next.muscleGroups
        HStack(spacing: 14) {
            Gym.BodyFigure(muscles: muscles).frame(width: 74, height: 92)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.headline).foregroundStyle(Theme.text)
                if !muscles.isEmpty { Text(options.musclesText(muscles).dotted).font(.footnote).foregroundStyle(Theme.secondary) }
                if let reason = next.reason, !reason.isEmpty {
                    Text(Self.reasonText(reason, name: name)).font(.footnote).foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Companion 2.1 starts its reason with "Push is next: "; under the day's name the rest says it.
    static func reasonText(_ reason: String, name: String) -> String {
        let lead = "\(name) is next: "
        guard reason.count > lead.count, reason.lowercased().hasPrefix(lead.lowercased()) else { return reason }
        let rest = reason.dropFirst(lead.count)
        return rest.prefix(1).uppercased() + rest.dropFirst()
    }
}

// MARK: - Settings

/// The Daily Lift settings (a sheet from Lift), Settings-style: whose they are, when that isn't the person signed in, then the
/// split (with an editor for a custom rotation), the goal, the length, the block rule and the day that comes next. Save
/// sends them to the companion (PUT); what it answers is shown, and a refusal is shown in place, in its own words.
struct DailyLiftSettingsView: View {
    @ObservedObject var gym: HomeGymStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: DailyLiftSettings?
    @State private var saving = false
    @State private var notice: SaveNotice?
    @State private var demoApplied = false
    /// The custom rotation while another split is picked, so picking Custom again brings it back.
    @State private var customRotation: [String] = []

    enum SaveNotice: Equatable {
        case saved
        case failed(title: String, detail: String)
    }

    private typealias Split = DailyLiftSettings.SplitType
    private var status: DailyLiftStatus { gym.dailyLift[gym.profileKey] ?? DailyLiftStatus() }
    private var answer: DailyLiftSettingsAnswer? { status.settings.value }
    private var options: DailyLiftOptions { answer?.options ?? DailyLiftOptions() }
    private var name: String { gym.profile?.name ?? gym.profileKey.capitalized }
    /// This login may change the profile's settings (the companion says so in /v1/me).
    private var canWrite: Bool { gym.profile?.canWrite == true }
    private var changed: Bool { draft != nil && answer != nil && draft != answer?.settings }
    private var canSave: Bool { changed && canWrite && !saving && draft?.problem(minutes: options.minutes) == nil }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form { content }.gymForm()
                    .onChange(of: notice) { _, new in
                        guard new != nil else { return }
                        withAnimation(.snappy) { proxy.scrollTo(Row.notice, anchor: .top) }
                    }
                    .task(id: draft == nil) { await applyDemo(proxy) }
            }
            .navigationTitle("\(name)’s Daily Lift")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if changed { Button("Cancel") { dismiss() }.tint(Theme.text) } else { Gym.CloseSign { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else if answer != nil, canWrite {
                        Button("Save") { Task { await save() } }.fontWeight(.semibold).disabled(!canSave)
                    }
                }
            }
        }
        .interactiveDismissDisabled(changed || saving)
        .onChange(of: draft) { _, _ in if changed, notice != nil { notice = nil } }
        // New settings from the server replace the draft unless it has changes of its own.
        .onChange(of: answer) { old, new in if draft == nil || draft == old?.settings { draft = new?.settings } }
        .task {
            if draft == nil { draft = answer?.settings }
            if case .ready = status.settings {} else { await gym.loadDailyLift() }
            if draft == nil { draft = answer?.settings }
            await gym.loadTrainerPreferences()
        }
        // Oura's row, from the coach: beside the server's loads, never waiting on them.
        .task { await gym.coach.loadOura(profile: gym.profileKey) }
    }

    /// Row ids, for scrolling to a saved or refused notice (and to a section in the PREVIEW build's screenshots).
    private enum Row {
        static let notice = "notice"
        static func first(_ section: String) -> String { "\(section)-first" }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if !canWrite || gym.me?.user.name?.caseInsensitiveCompare(name) != .orderedSame {
            Section { profileRow }
        }
        if let notice { Section { noticeRow(notice).id(Row.notice) } }
        switch status.settings {
        case .loading:
            Section { HStack(spacing: 10) { ProgressView(); Text("Loading the settings…").foregroundStyle(Theme.secondary) } }
        case .missing:
            Section {
                Gym.Notice(title: "Update Required", detail: "Update your Gym Server to edit your plan. Today’s lift is still available.")
                    .listRowBackground(Color.clear)
            }
        case .failed(let error):
            Section {
                Gym.Notice(error, retry: { Task { await gym.loadDailyLift() } })
                    .listRowBackground(Color.clear)
            }
        case .ready(let answer):
            if let draft = Binding($draft) {
                Section {
                    splitSection(draft)
                    goalSection(draft, effective: answer.effective)
                    lengthSection(draft)
                    setupSection(draft)
                } header: {
                    Text("Training Plan")
                } footer: {
                    Text(changed ? "Changes apply to your next lift after you save." : savedNote(answer))
                }
                if draft.wrappedValue.split.type == Split.custom { rotationSection(draft) }
                if let next = answer.effective?.nextDay {
                    Section("Next in Rotation") {
                        DailyLiftNextUp(next: next, options: answer.options)
                    }
                }
            }
        }
        // Oura, through the coach: apart from the settings Save sends to the server, and shown whether or not the
        // server answers. `-demoDailyLiftScroll oura` scrolls to it.
        CoachOuraSection(coach: gym.coach, profile: gym.profileKey, name: name)
    }

    /// Whose settings these are, and who this phone is signed in as (the companion's /v1/me).
    private var profileRow: some View {
        HStack(spacing: 12) {
            RiderAvatar(rider: gym.rider, size: 44, ring: false)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.headline)
                Text(signedIn).font(.footnote).foregroundStyle(Theme.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var signedIn: String {
        var parts = [gym.me?.user.name.map { "Signed in as \($0)" } ?? "Signing in…"]
        if gym.me != nil, !canWrite { parts.append("view only") }
        return parts.joined(separator: " · ")
    }

    private func noticeRow(_ notice: SaveNotice) -> some View {
        Group {
            switch notice {
            case .saved:
                Label("Saved. The next plan follows these settings.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.connected)
            case .failed(let title, let detail):
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.headline).foregroundStyle(Theme.text)
                        Text(detail).font(.subheadline).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.red)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Split

    private func splitSection(_ draft: Binding<DailyLiftSettings>) -> some View {
        let current = draft.wrappedValue.split.type
        var splits = options.shownSplits
        if !splits.contains(where: { $0.type == current }) { splits.append(.init(type: current)) }
        return ChoiceRows(section: "split", title: "Split", choices: splits.map { choice($0.type, draft.wrappedValue) },
                          selection: Binding(get: { draft.wrappedValue.split.type }, set: { choose(split: $0, in: draft) }))
        .disabled(!canWrite)
    }

    /// A split shows the days it goes through, each on the figure.
    private func choice(_ type: String, _ draft: DailyLiftSettings) -> PlanChoice {
        if type == Split.auto { return PlanChoice(value: type, title: "Automatic", detail: "Balance recent lifts and recovery.") }
        // While another split is picked, Custom shows the rotation that picking it brings back.
        let days = type != Split.custom ? options.rotation(of: type) : draft.split.type == Split.custom ? draft.split.rotation : customRotation
        var detail = type == Split.custom && days.isEmpty ? "Your own order of days" : nil
        if type != Split.custom, days.count == 1, let only = days.first {
            detail = options.worksEveryGroup(options.muscleGroups(only)) ? "Every muscle group, every day" : "The same kind of day every time"
        }
        return PlanChoice(value: type, title: options.splitLabel(type), detail: detail,
                          days: days.map { .init(name: options.dayLabel($0), muscles: options.muscleGroups($0)) })
    }

    /// A preset split takes its own days (none for Auto), as the companion keeps them. Custom gets back the rotation
    /// it had before another split was picked, else starts from the split it leaves (Push → Pull → Legs, say).
    private func choose(split type: String, in draft: Binding<DailyLiftSettings>) {
        let leaving = draft.wrappedValue.split
        guard type != leaving.type else { return }
        if leaving.type == Split.custom { customRotation = leaving.rotation }
        guard type == Split.custom else {
            draft.wrappedValue.split = .init(type: type, rotation: options.rotation(of: type))
            return
        }
        let known = Set(options.shownDayTypes.map(\.type))
        var start = customRotation.isEmpty ? options.rotation(of: leaving.type).filter(known.contains) : customRotation
        if start.isEmpty { start = ["push", "pull", "legs"].filter(known.contains) }
        if start.isEmpty, let first = options.shownDayTypes.first { start = [first.type] }
        var seen = Set<String>()
        start = start.filter { seen.insert($0).inserted }
        draft.wrappedValue.split = .init(type: type, rotation: Array(start.prefix(DailyLiftSettings.rotationDays.upperBound)))
    }

    // MARK: Rotation

    private func rotationSection(_ draft: Binding<DailyLiftSettings>) -> some View {
        let days = draft.wrappedValue.split.rotation
        let most = DailyLiftSettings.rotationDays.upperBound
        return Section {
            ForEach(Array(days.enumerated()), id: \.offset) { index, type in
                RotationDayRow(index: index, type: type, count: days.count, options: options,
                               taken: days.enumerated().filter { $0.offset != index }.map(\.element),
                               change: { draft.wrappedValue.split.rotation[index] = $0 },
                               move: { step in draft.wrappedValue.split.rotation.swapAt(index, index + step) },
                               remove: { draft.wrappedValue.split.rotation.remove(at: index) })
                    .id(index == 0 ? Row.first("rotation") : "rotation-\(index)")
                    .deleteDisabled(days.count <= DailyLiftSettings.rotationDays.lowerBound)
            }
            .onDelete { offsets in
                guard days.count - offsets.count >= DailyLiftSettings.rotationDays.lowerBound else { return }
                draft.wrappedValue.split.rotation.remove(atOffsets: offsets)
            }
            Button {
                if let next = Self.dayToAdd(after: days, options: options) { draft.wrappedValue.split.rotation.append(next) }
            } label: {
                Label("Add a Day", systemImage: "plus.circle.fill")
            }
            .disabled(days.count >= most || Self.dayToAdd(after: days, options: options) == nil)
        } header: {
            Text("Your Rotation")
        } footer: {
            if let problem = draft.wrappedValue.rotationProblem {
                Text(problem).foregroundStyle(Theme.red)
            } else {
                Text("\(days.count) of up to \(most) days. After the last day the first comes again. Tap a day to change, move or remove it.")
            }
        }
        .disabled(!canWrite)
    }

    /// The day Add a Day adds: the first kind not in the rotation yet (each kind can be in it once), nil when none is
    /// left.
    static func dayToAdd(after days: [String], options: DailyLiftOptions) -> String? {
        options.shownDayTypes.map(\.type).first { !days.contains($0) }
    }

    // MARK: Goal

    private func goalSection(_ draft: Binding<DailyLiftSettings>, effective: DailyLiftEffective?) -> some View {
        let current = draft.wrappedValue.goal
        var goals = options.shownGoals
        if !goals.contains(where: { $0.value == current }) { goals.append(.init(value: current)) }
        return ChoiceRows(section: "goal", title: "Goal", choices: goals.map { goal in
            goal.value == DailyLiftSettings.Goal.tonal
                ? PlanChoice(value: goal.value, title: "Use Tonal goal", detail: effective?.tonalGoal)
                : PlanChoice(value: goal.value, title: options.goalLabel(goal.value))
        }, selection: draft.goal)
        .disabled(!canWrite)
    }

    // MARK: Length

    private func lengthSection(_ draft: Binding<DailyLiftSettings>) -> some View {
        let length = draft.wrappedValue.length
        let range = options.minutes.min...max(options.minutes.min, options.minutes.max)
        let trainer = status.trainerMinutes.map { DailyLiftOptions.minutesText($0.lowerBound, $0.upperBound) }
        return Group {
            ChoiceRows(section: "length", title: "Duration", choices: [
                PlanChoice(value: DailyLiftSettings.LengthSource.tonal, title: "Use Tonal duration", detail: trainer),
                PlanChoice(value: DailyLiftSettings.LengthSource.custom, title: "Custom", detail: DailyLiftOptions.minutesText(length.minMinutes, length.maxMinutes)),
            ], selection: draft.length.source)
            if length.source == DailyLiftSettings.LengthSource.custom {
                Stepper(value: Binding(get: { draft.wrappedValue.length.minMinutes }, set: { value in
                    draft.wrappedValue.length.minMinutes = value
                    if draft.wrappedValue.length.maxMinutes < value { draft.wrappedValue.length.maxMinutes = value }
                }), in: range, step: 5) {
                    LabeledContent("Shortest", value: "\(length.minMinutes) min")
                }
                .id("length-steppers")
                Stepper(value: Binding(get: { draft.wrappedValue.length.maxMinutes }, set: { value in
                    draft.wrappedValue.length.maxMinutes = value
                    if draft.wrappedValue.length.minMinutes > value { draft.wrappedValue.length.minMinutes = value }
                }), in: range, step: 5) {
                    LabeledContent("Longest", value: "\(length.maxMinutes) min")
                }
            }
            if let problem = draft.wrappedValue.lengthProblem(minutes: options.minutes) {
                Text(problem).font(.footnote).foregroundStyle(Theme.red)
            }
        }
        .disabled(!canWrite)
    }

    // MARK: Block setup

    private func setupSection(_ draft: Binding<DailyLiftSettings>) -> some View {
        let current = draft.wrappedValue.blockSetup
        var setups = options.shownBlockSetups
        if !setups.contains(where: { $0.value == current }) { setups.append(.init(value: current)) }
        return ChoiceRows(section: "setup", title: "Block Setup", choices: setups.map {
            PlanChoice(value: $0.value, title: options.blockSetupLabel($0.value), detail: Self.setupDetail($0.value))
        }, selection: draft.blockSetup)
        .disabled(!canWrite)
    }

    private static func setupDetail(_ value: String) -> String? {
        switch value {
        case DailyLiftSettings.BlockSetup.same: return "Keep the same attachment and arm position for the whole block."
        case DailyLiftSettings.BlockSetup.sameGear: return "Keep the attachment. Arm positions can change."
        case DailyLiftSettings.BlockSetup.any: return "Allow changes to both attachments and arm positions."
        default: return nil
        }
    }

    private func savedNote(_ answer: DailyLiftSettingsAnswer) -> String {
        guard let updated = answer.updated else { return "These defaults apply to future lifts." }
        return "Last saved \(updated.formatted(date: .abbreviated, time: .shortened))"
    }

    // MARK: Saving

    private func save() async {
        guard let draft, canSave else { return }
        saving = true
        notice = nil
        defer { saving = false }
        do {
            let saved = try await gym.saveDailyLift(draft)
            self.draft = saved.settings
            notice = .saved
        } catch let error as HomeGymError {
            // A 404 turns the whole page into "Update Required" (the store marks the route missing).
            notice = error.isMissingRoute ? nil : Self.failure(error, name: name)
        } catch {
            notice = Self.failure(.transport(error), name: name)
        }
    }

    /// A refused or failed save, in words for the screen. A 400 is the companion's own reason.
    static func failure(_ error: HomeGymError, name: String) -> SaveNotice {
        switch error {
        case .server(let status, _) where status == 401 || status == 403:
            return .failed(title: "Not Allowed", detail: "This account can see \(name)’s Daily Lift settings but can’t change them. Nothing was saved.")
        case .notAllowed:
            return .failed(title: "Not Allowed", detail: error.localizedDescription)
        case .server(let status, let message) where ![502, 503, 504].contains(status):
            let detail = message == "HTTP \(status)" ? "Your gym couldn’t save that change. Try again." : message
            return .failed(title: "Couldn’t Save", detail: detail)
        default:
            return .failed(title: "Couldn’t Save", detail: error.changeWords)
        }
    }

    // MARK: Preview-build demo switches (simulator screenshots only)

    /// `-demoDailyLiftSplit custom -demoDailyLiftRotation push,pull,legs,core -demoDailyLiftGoal strength
    /// -demoDailyLiftLength 30-45|tonal -demoDailyLiftSetup same_gear` change the draft as taps would;
    /// `-demoDailyLiftSave` then presses Save; `-demoDailyLiftScroll split|rotation|goal|length|setup` scrolls to a
    /// section's first row, or to a row by its id (`split-custom`, `length-steppers`, `oura`).
    private func applyDemo(_ proxy: ScrollViewProxy) async {
        guard !demoApplied, answer != nil, var demo = draft else { return }
        demoApplied = true
        let before = demo
        if let split = Demo.value("demoDailyLiftSplit") {
            demo.split = .init(type: split, rotation: split == Split.custom ? demo.split.rotation : options.rotation(of: split))
        }
        if let rotation = Demo.value("demoDailyLiftRotation") { demo.split.rotation = rotation.split(separator: ",").map(String.init) }
        if let goal = Demo.value("demoDailyLiftGoal") { demo.goal = goal }
        if let length = Demo.value("demoDailyLiftLength") {
            let ends = length.split(separator: "-").compactMap { Int($0) }
            if ends.count == 2 { demo.length = .init(source: DailyLiftSettings.LengthSource.custom, minMinutes: ends[0], maxMinutes: ends[1]) }
            else { demo.length.source = DailyLiftSettings.LengthSource.tonal }
        }
        if let setup = Demo.value("demoDailyLiftSetup") { demo.blockSetup = setup }
        if demo != before { draft = demo }
        // In tasks of their own, as the Save button's is: SwiftUI can cancel this view task while the sheet settles, and
        // the save's request with it.
        if let target = Demo.value("demoDailyLiftScroll") {
            let row = ["split", "rotation", "goal", "length", "setup"].contains(target) ? Row.first(target) : target
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                // Oura's rows come from the coach: wait for them, so the scroll reaches them all.
                if target == "oura" {
                    for _ in 0..<20 where gym.coach.oura[gym.profileKey]?.loaded == nil && gym.coach.oura[gym.profileKey]?.error == nil {
                        try? await Task.sleep(for: .milliseconds(250))
                    }
                }
                proxy.scrollTo(row, anchor: .top)
            }
        }
        if Demo.flag("-demoDailyLiftSave") {
            Task {
                try? await Task.sleep(for: .milliseconds(900))
                await save()
            }
        }
    }
}

/// One answer to a question of the plan. A split brings its days along.
private struct PlanChoice: Identifiable {
    struct Day {
        let name: String
        let muscles: [String]
    }

    let value: String
    let title: String
    var detail: String?
    var days: [Day] = []
    var id: String { value }
}

/// Keep the current value visible in the plan. Show the explanations only
/// when choosing a replacement. Changes stay in the draft until Save.
private struct ChoiceRows: View {
    let section: String
    let title: String
    let choices: [PlanChoice]
    @Binding var selection: String

    var body: some View {
        NavigationLink {
            PlanChoices(title: title, choices: choices, selection: $selection)
        } label: {
            LabeledContent(title, value: choices.first { $0.value == selection }?.title ?? selection)
        }
        .id("\(section)-first")
    }
}

private struct PlanChoices: View {
    let title: String
    let choices: [PlanChoice]
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .caption) private var figure: CGFloat = 62

    var body: some View {
        List(choices) { choice in
            Button {
                selection = choice.value
                dismiss()
            } label: {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(choice.title).foregroundStyle(Theme.text)
                            if let detail = choice.detail, !detail.isEmpty {
                                Text(detail).font(.footnote).foregroundStyle(Theme.secondary)
                            }
                        }
                        Spacer(minLength: 8)
                        if choice.value == selection { Image(systemName: "checkmark").fontWeight(.semibold) }
                    }
                    if !choice.days.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: figure), spacing: 10, alignment: .top)], alignment: .leading, spacing: 12) {
                            ForEach(Array(choice.days.enumerated()), id: \.offset) { _, day in
                                VStack(spacing: 5) {
                                    Gym.BodyFigure(muscles: day.muscles).frame(width: figure, height: figure * 1.24)
                                    Text(day.name).font(.caption).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .accessibilityAddTraits(choice.value == selection ? .isSelected : [])
        }
        .gymForm()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: selection)
    }
}

/// One day of a custom rotation: its place, its muscles on the figure and in words. A tap opens a menu to change the day
/// type, move it, or remove it.
private struct RotationDayRow: View {
    let index: Int
    let type: String
    let count: Int
    let options: DailyLiftOptions
    /// The kinds of day the other days have: each kind can be in the rotation once.
    let taken: [String]
    let change: (String) -> Void
    let move: (Int) -> Void
    let remove: () -> Void

    var body: some View {
        Menu {
            // The actions first, as a row: eleven day types would push them out of sight.
            if count > 1 {
                ControlGroup {
                    Button { move(-1) } label: { Label("Move Up", systemImage: "arrow.up") }.disabled(index == 0)
                    Button { move(1) } label: { Label("Move Down", systemImage: "arrow.down") }.disabled(index == count - 1)
                    Button(role: .destructive, action: remove) { Label("Remove", systemImage: "trash") }
                }
            }
            Section("Day \(index + 1)") {
                Picker("Day \(index + 1)", selection: Binding(get: { type }, set: change)) {
                    ForEach(options.shownDayTypes.filter { $0.type == type || !taken.contains($0.type) }) { day in
                        Text(options.dayLabel(day.type)).tag(day.type)
                    }
                }
            }
        } label: {
            let muscles = options.muscleGroups(type)
            HStack(spacing: 12) {
                Text("\(index + 1)").font(.title3.weight(.semibold)).foregroundStyle(Theme.secondary).frame(minWidth: 16)
                Gym.BodyFigure(muscles: muscles).frame(width: 48, height: 60)
                VStack(alignment: .leading, spacing: 2) {
                    Text(options.dayLabel(type)).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                    if !muscles.isEmpty { Text(options.musclesText(muscles).dotted).font(.footnote).foregroundStyle(Theme.secondary) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.chevron)
            }
            .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Day \(index + 1), \(options.dayLabel(type))")
        .accessibilityHint("Change, move or remove this day")
    }
}
