import SwiftUI
import UniformTypeIdentifiers
import RideCore

/// The class schedule the watch follows, drawn as its resistance over the class: practice it, send it again, choose
/// another, or make one.
struct ClassScheduleView: View {
    /// The gym or studio whose classes this home rides, if it named one.
    var club: HouseholdClub?
    @EnvironmentObject private var store: PhoneStore
    @State private var editing: RidePlan?
    @State private var showingNew = false
    @State private var showingImport = false
    @State private var previewing: UUID?

    var body: some View {
        ScrollView {
            Gym.Column {
                if plans.isEmpty {
                    empty
                } else {
                    onWatch
                    schedules
                }
            }
        }
        .background(Theme.background)
        .longTitle("Class Schedule")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !plans.isEmpty {
                    Menu {
                        Button("Create Schedule", systemImage: "plus") { showingNew = true }
                        Button("Import JSON", systemImage: "square.and.arrow.down") { showingImport = true }
                    } label: { Label("Add a schedule", systemImage: "plus") }
                    .tint(Theme.text)
                }
            }
        }
        .sheet(item: $editing) { plan in PlanEditor(plan: plan).environmentObject(store) }
        .sheet(isPresented: $showingNew) {
            PlanEditor(plan: RidePlan(title: "", duration: 1200, cues: [RideCue(second: 0, resistance: 25)]))
                .environmentObject(store)
        }
        .fileImporter(isPresented: $showingImport, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url): store.importPlan(url)
            case .failure(let error): store.error = error.localizedDescription
            }
        }
        .navigationDestination(item: $previewing) { id in
            if let plan = plans.first(where: { $0.id == id }) { PlanPreview(plan: plan, edit: { editing = plan }) }
        }
        .task { // simulator pictures only
            switch Demo.value("demoPlanPage") {
            case "preview": previewing = plans.first?.id
            case "edit": editing = plans.first
            case "new": showingNew = true
            default: break
            }
        }
    }

    private var plans: [RidePlan] {
        #if PREVIEW
        // `-demoPlan`: the simulator has no schedules of its own. `-demoPlanPage empty` shows it as it is.
        if store.plans.isEmpty, Demo.flag("-demoPlan"), Demo.value("demoPlanPage") != "empty" { return RidePlan.samples }
        #endif
        return store.plans
    }
    private var selected: RidePlan? {
        #if PREVIEW
        // `-demoPlanPage none`: schedules, and none of them on the watch.
        if store.plans.isEmpty { return Demo.value("demoPlanPage") == "none" ? nil : plans.first }
        #endif
        return store.selectedPlan
    }

    private var empty: some View {
        VStack(spacing: 0) {
            Gym.Notice(title: "No Class Schedules", detail: "A schedule brings the instructor’s cues to your Apple Watch.", mark: .classes)
                .padding(.bottom, -40)
            VStack(spacing: 10) {
                Button("Create Schedule") { showingNew = true }.buttonStyle(.filledPill)
                Button("Import JSON") { showingImport = true }.buttonStyle(.pill)
            }
            .frame(maxWidth: .infinity)
            classLink(nil).padding(.top, 40)
        }
    }

    /// The one the watch has: its picture, what it is, and the two things to do with it.
    private var onWatch: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let plan = selected {
                ResistanceProfile(plan: plan).frame(height: 168)
                VStack(alignment: .leading, spacing: 4) {
                    Text(plan.title).font(.title2.bold()).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                    Text("\(plan.facts) · resistance up to \(plan.peak)").font(.subheadline).foregroundStyle(Theme.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                if let issue = store.scheduleIssue {
                    Label { Text(issue) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.amber) }
                        .font(.subheadline).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { buttons(plan) }
                    VStack(alignment: .leading, spacing: 10) { buttons(plan) }
                }
            } else {
                Gym.Notice(title: "Nothing on Your Watch", detail: "Choose a schedule, and your watch follows its cues.")
                sendAgain   // for a watch that still has an old one
            }
            VStack(spacing: 0) {
                Menu {
                    Picker("On your watch", selection: $store.selectedPlanID) {
                        Text("No schedule").tag(nil as UUID?)
                        ForEach(plans) { Text($0.title).tag(Optional($0.id)) }
                    }
                } label: {
                    Gym.Row(.sign(.watch), "On Your Watch", detail: selected?.title ?? "No schedule", words: "Change")
                }
                .buttonStyle(.row)
                classLink(selected)
            }
            Text("Start your watch with the video, pause both when you stop, and turn the knob yourself.")
                .font(.footnote).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func buttons(_ plan: RidePlan) -> some View {
        Button("Practice") { previewing = plan.id }.buttonStyle(.filledPill)
        sendAgain
    }

    private var sendAgain: some View {
        Button("Send Again") { store.sendConfiguration(force: true) }.buttonStyle(.pill)
            .accessibilityHint("Tells your Apple Watch once more which schedule to follow")
    }

    /// The class itself, or the club's page.
    @ViewBuilder private func classLink(_ plan: RidePlan?) -> some View {
        if let url = plan?.classURL.flatMap(URL.init(string:)) ?? club?.url {
            Link(destination: url) { Gym.Row(.sign(.classes), "Open \(club?.name ?? "Class")", rule: false) }
                .buttonStyle(.row)
        }
    }

    private var schedules: some View {
        VStack(alignment: .leading, spacing: Gym.close) {
            Gym.SectionHeader(title: "Schedules")
            ForEach(plans) { plan in
                Button { previewing = plan.id } label: { PlanRow(plan: plan, lit: plan.id == selected?.id, rule: plan.id != plans.last?.id) }
                    .buttonStyle(.row)
                    .accessibilityHint("Practice or edit this schedule")
            }
        }
    }
}

private extension RidePlan {
    /// Imported schedules may have a partial minute.
    var lengthText: String {
        if duration < 60 { return "\(duration) sec" }
        if duration % 60 == 0 { return "\(duration / 60) min" }
        return "\(duration / 60) min \(duration % 60) sec"
    }
    var facts: String { "\(lengthText) · \(cues.count) cue\(cues.count == 1 ? "" : "s")" }
    var peak: Int { cues.map(\.resistance).max() ?? 0 }
}

/// One schedule of the list, with its small profile where other rows have a picture.
private struct PlanRow: View {
    let plan: RidePlan
    let lit: Bool
    let rule: Bool
    @RowScale private var scale

    var body: some View {
        HStack(spacing: 14) {
            ResistanceProfile(plan: plan, color: lit ? Theme.accent : Theme.secondary, line: 2).frame(width: 64 * scale, height: 34 * scale)
            VStack(alignment: .leading, spacing: 2) {
                Text(plan.title).font(.body.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(2)
                Text(plan.facts + (lit ? " · On your watch" : "")).font(.footnote).foregroundStyle(Theme.secondary)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            Theme.Chevron()
        }
        .rowShape(lead: 64 * scale, rule: rule)
        .accessibilityElement(children: .combine)
    }
}

/// A class's resistance cues as steps across its length, with an optional place in it.
private struct ResistanceProfile: View {
    let plan: RidePlan
    var color: Color = Theme.accent
    var line: CGFloat = 2.5
    /// The stretch of the class (0 to 1) that is lit, and the place of a white line in it. The rest is dim.
    var part: (lit: ClosedRange<Double>, line: Double)?

    var body: some View {
        let top = Double(max(50, plan.peak))
        ZStack(alignment: .leading) {
            if let part {
                steps(top).opacity(0.4)
                GeometryReader { proxy in
                    let width = proxy.size.width, from = part.lit.lowerBound, to = part.lit.upperBound
                    steps(top).mask(alignment: .leading) { Rectangle().frame(width: width * (to - from)).offset(x: width * from) }
                    Capsule().fill(Theme.text).frame(width: 2).offset(x: width * part.line - 1)
                }
            } else {
                steps(top)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Resistance over the class: \(plan.cues.count) cues, \(plan.peak) at most")
    }

    private func steps(_ top: Double) -> some View {
        ZStack {
            ProfileShape(plan: plan, top: top, closed: true).fill(color.opacity(0.18))
            ProfileShape(plan: plan, top: top, closed: false).stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
        }
    }
}

private struct ProfileShape: Shape {
    let plan: RidePlan
    let top: Double
    let closed: Bool
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let cues = plan.cues.sorted { $0.second < $1.second }
        guard plan.duration > 0, let first = cues.first else { return path }
        let r = rect.insetBy(dx: 0, dy: 1.5)
        func x(_ second: Int) -> CGFloat { r.minX + r.width * CGFloat(min(max(second, 0), plan.duration)) / CGFloat(plan.duration) }
        func y(_ level: Int) -> CGFloat { r.maxY - r.height * CGFloat(min(Double(level), top) / top) }
        if closed {
            path.move(to: CGPoint(x: r.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: r.minX, y: y(first.resistance)))
        } else {
            path.move(to: CGPoint(x: r.minX, y: y(first.resistance)))
        }
        for (index, cue) in cues.enumerated() {
            let end = index + 1 < cues.count ? x(cues[index + 1].second) : r.maxX
            path.addLine(to: CGPoint(x: x(cue.second), y: y(cue.resistance)))
            path.addLine(to: CGPoint(x: end, y: y(cue.resistance)))
        }
        if closed {
            path.addLine(to: CGPoint(x: r.maxX, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}

// MARK: - Practice

/// The class without the bike: its clock over the profile, the resistance of the moment and the one that follows.
private struct PlanPreview: View {
    let plan: RidePlan
    let edit: () -> Void
    @State private var clock = RideClock()
    @ScaledMetric(relativeTo: .largeTitle) private var clockSize: CGFloat = 80
    @ScaledMetric(relativeTo: .largeTitle) private var targetSize: CGFloat = 56

    var body: some View {
        ScrollView {
            Gym.Column(spacing: 32) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let elapsed = min(clock.elapsed(at: context.date), Double(plan.duration))
                    let over = elapsed >= Double(plan.duration), running = clock.running && !over
                    let place = min(max(elapsed / Double(max(1, plan.duration)), 0), 1)
                    VStack(alignment: .leading, spacing: 32) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(durationText(elapsed.rounded(.down))).font(.system(size: clockSize, weight: .bold)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.5).foregroundStyle(Theme.text)
                                .accessibilityLabel("Time \(durationText(elapsed))")
                            ResistanceProfile(plan: plan, part: (0...place, place)).frame(height: 132)
                            Slider(value: Binding(get: { elapsed }, set: { clock.seek(to: $0, at: .now) }), in: 0...Double(max(1, plan.duration)))
                                .tint(Theme.accent)
                                .accessibilityLabel("Place in the class")
                                .accessibilityValue(durationText(elapsed))
                        }
                        target(at: elapsed)
                        Button { if running { clock.pause(at: .now) } else { start(from: elapsed) } } label: {
                            Label(running ? "Pause" : elapsed > 0 && !over ? "Resume" : "Start",
                                  systemImage: running ? "pause.fill" : "play.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.filledPill)
                        CueList(plan: plan, current: plan.cue(at: elapsed)?.id).equatable()
                    }
                }
                Text("This only runs through the cues. Nothing is recorded, and the bike’s resistance stays where it is.")
                    .font(.footnote).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .background(Theme.background)
        .navigationTitle(plan.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Edit", action: edit).tint(Theme.text) } }
        .task { if Demo.value("demoPlanPage") == "preview" { clock.seek(to: Double(plan.duration) * 0.4, at: .now) } }
    }

    private func start(from elapsed: Double) {
        if elapsed >= Double(plan.duration) { clock.seek(to: 0, at: .now) }
        clock.resume(at: .now)
    }

    @ViewBuilder private func target(at elapsed: Double) -> some View {
        if let cue = plan.cue(at: elapsed) {
            let next = plan.cues.first { Double($0.second) > elapsed }
            HStack(alignment: .center, spacing: 16) {
                Text("\(cue.resistance)").font(.system(size: targetSize, weight: .bold)).foregroundStyle(Theme.text)
                    .contentTransition(.numericText()).animation(Motion.fade, value: cue.resistance)
                VStack(alignment: .leading, spacing: 2) {
                    Text(cue.note.isEmpty ? "Resistance" : cue.note).font(.headline).foregroundStyle(Theme.text)
                    if let next {
                        Text("Then \(next.resistance) in \(durationText(Double(next.second) - elapsed))").font(.subheadline).monospacedDigit()
                            .foregroundStyle(Theme.secondary)
                    } else {
                        Text("To the end").font(.subheadline).foregroundStyle(Theme.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        } else {
            Text("Class Complete").font(.title2.bold()).foregroundStyle(Theme.text).frame(minHeight: 60)
        }
    }
}

/// Every cue with its time. Redrawn when the one of the moment changes, not every second.
private struct CueList: View, Equatable {
    let plan: RidePlan
    let current: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: Gym.close) {
            Gym.SectionHeader(title: "Cues", qualifier: "Resistance")
            ForEach(plan.cues) { cue in
                CueLine(cue: cue, now: cue.id == current, rule: cue.id != plan.cues.last?.id)
            }
        }
    }
}

/// "4:00  First hill  38". On the practice page the one of the moment is white, with the person's dot. In the editor each
/// one opens.
private struct CueLine: View {
    let cue: RideCue
    var now = false
    var opens = false
    var rule = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(durationText(Double(cue.second))).monospacedDigit().foregroundStyle(now ? Theme.text : Theme.secondary)
                .frame(minWidth: 54, alignment: .leading)
            Text(cue.note.isEmpty ? "Resistance" : cue.note).foregroundStyle(now || opens ? Theme.text : Theme.soft)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if now { Theme.Dot(color: Theme.accent, size: 8).alignmentGuide(.firstTextBaseline) { $0.height + 2 } }
            Text("\(cue.resistance)").font(.title3.bold()).foregroundStyle(now || opens ? Theme.text : Theme.soft)
                .accessibilityLabel("Resistance \(cue.resistance)")
            if opens { Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.chevron).accessibilityHidden(true) }
        }
        .rowShape(lead: 54, rule: rule, height: 52)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Making one

/// Creating or changing a class schedule: its drawing, name, length and link, then a line for each cue. The open one is
/// changed in its line and right under it, and the drawing shows its place in the class.
private struct PlanEditor: View {
    @EnvironmentObject var store: PhoneStore
    @Environment(\.dismiss) var dismiss
    @State var plan: RidePlan
    @State private var open: UUID?
    @State private var validationError: String?

    init(plan: RidePlan) {
        _plan = State(initialValue: plan)
        // A new class starts with its first cue.
        _open = State(initialValue: plan.cues.count == 1 ? plan.cues.first?.id : nil)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    Gym.Column {
                        about.id("about")
                        cues
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: open) { _, id in
                    if let id { withAnimation(Motion.fade) { proxy.scrollTo(id) } }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.tint(Theme.text) }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            do { try store.savePlan(plan); dismiss() } catch {
                                validationError = error.localizedDescription
                                withAnimation(Motion.fade) { proxy.scrollTo("about", anchor: .top) }
                            }
                        }
                    }
                }
            }
            .background(Theme.background)
            .navigationTitle(store.plans.contains { $0.id == plan.id } ? "Edit Schedule" : "New Schedule")
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
        .presentationBackground(Theme.background)
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 16) {
            ResistanceProfile(plan: plan, part: part).frame(height: 168)
            if let validationError {
                Text(validationError).font(.subheadline).foregroundStyle(Theme.red).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 10) {
                Field(prompt: "Title", text: $plan.title)
                Stepper(plan.lengthText, value: $plan.duration, in: plan.validDurations, step: 60).monospacedDigit()
                    .accessibilityLabel("Length").accessibilityValue(plan.lengthText)
                Field(prompt: "Class link (optional)", text: Binding(get: { plan.classURL ?? "" }, set: { plan.classURL = $0.isEmpty ? nil : $0 }))
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            }
        }
    }

    /// The open cue's stretch of the class, up to the next one.
    private var part: (lit: ClosedRange<Double>, line: Double)? {
        guard let cue = plan.cues.first(where: { $0.id == open }) else { return nil }
        let next = plan.cues.map(\.second).filter { $0 > cue.second }.min() ?? plan.duration
        let from = min(Double(cue.second) / Double(max(1, plan.duration)), 1), to = min(Double(next) / Double(max(1, plan.duration)), 1)
        return (from...max(from, to), from)
    }

    private var cues: some View {
        VStack(alignment: .leading, spacing: Gym.close) {
            Gym.SectionHeader(title: "Cues", qualifier: "Resistance")
            LazyVStack(spacing: 0) {
                ForEach(plan.cues) { cue in
                    if cue.id == open {
                        CueEditor(cue: binding(cue), duration: plan.duration, close: { choose(nil) }, remove: plan.cues.count > 1 ? { remove(cue) } : nil)
                    } else {
                        Button { choose(cue.id) } label: { CueLine(cue: cue, opens: true) }
                            .buttonStyle(.row)
                            .accessibilityHint("Changes this cue")
                    }
                }
                Button(action: add) { Gym.Row(.symbol("plus"), "Add Cue", chevron: false, rule: false) }
                    .buttonStyle(.row)
                    .disabled(plan.suggestedCue == nil)
            }
        }
    }

    /// By its name, not its place: a cue on its way out is still drawn.
    private func binding(_ cue: RideCue) -> Binding<RideCue> {
        Binding { plan.cues.first { $0.id == cue.id } ?? cue } set: { new in
            if let index = plan.cues.firstIndex(where: { $0.id == new.id }) { plan.cues[index] = new }
        }
    }

    /// The lines are put in order when a cue is closed, so that the open one stays where it is while its time runs past
    /// another's.
    private func choose(_ id: UUID?) {
        withAnimation(Motion.fade) {
            plan.cues.sort { $0.second < $1.second }
            open = id
        }
    }

    private func add() {
        guard let next = plan.suggestedCue else { return }
        let cue = RideCue(second: next.second, resistance: next.resistance)
        plan.cues.append(cue)
        choose(cue.id)
    }

    private func remove(_ cue: RideCue) {
        withAnimation(Motion.fade) {
            open = nil
            plan.cues.removeAll { $0.id == cue.id }
        }
    }
}

/// The open cue: its note is typed in its own line, its time and resistance are set under it.
private struct CueEditor: View {
    @Binding var cue: RideCue
    let duration: Int
    let close: () -> Void
    let remove: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let large = type.isAccessibilitySize
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                Text(durationText(Double(cue.second))).monospacedDigit().frame(minWidth: 54, maxWidth: large ? .infinity : nil, alignment: .leading)
                    .accessibilityHidden(true)
                if !large { note }
                Text("\(cue.resistance)").font(.title3.bold()).accessibilityHidden(true)
                Button(action: close) {
                    Image(systemName: "chevron.up").font(.footnote.weight(.semibold)).foregroundStyle(Theme.chevron)
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(Rectangle())
                }
                .buttonStyle(.plain).padding(.leading, large ? 0 : -30)
                .accessibilityLabel("Close this cue")
            }
            if large { note }
            HStack(spacing: 0) {
                Picker("Minutes", selection: Binding { cue.second / 60 } set: { set($0 * 60 + cue.second % 60) }) {
                    ForEach(0...max(0, (duration - 1) / 60), id: \.self) { Text("\($0) min") }
                }
                Picker("Seconds", selection: Binding { cue.second % 60 } set: { set(cue.second / 60 * 60 + $0) }) {
                    let remaining = duration - (cue.second / 60) * 60
                    ForEach(0..<max(1, min(60, remaining)), id: \.self) { Text("\($0) sec") }
                }
            }
            .pickerStyle(.wheel)
            .frame(height: 128).clipped()
            Stepper("Resistance", value: $cue.resistance, in: 0...100).accessibilityValue("\(cue.resistance)")
            if let remove {
                Button("Remove Cue", role: .destructive, action: remove).foregroundStyle(Theme.red).frame(minHeight: 44)
            }
        }
        .foregroundStyle(Theme.text)
        .rowShape(lead: 54)
    }

    private var note: some View { Field(prompt: "Cue or note", text: $cue.note) }
    private func set(_ second: Int) { cue.second = min(max(second, 0), max(0, duration - 1)) }
}

private struct Field: View {
    let prompt: String
    @Binding var text: String
    @FocusState private var typing: Bool
    var body: some View { TextField(prompt, text: $text).focused($typing).accessibilityLabel(prompt).fieldShape(focused: typing) }
}

#if PREVIEW
private extension RidePlan {
    /// `-demoPlan`: made-up classes, shown and never saved.
    static let samples: [RidePlan] = {
        func plan(_ last: Int, _ title: String, _ minutes: Int, _ cues: [(Int, Int, String)]) -> RidePlan {
            RidePlan(id: UUID(uuidString: "0C0A1B5E-0000-4000-8000-0000000001\(last)0")!, title: title, duration: minutes * 60,
                     cues: cues.enumerated().map { RideCue(id: UUID(uuidString: String(format: "0C0A1B5E-0000-4000-8000-%08d%02d%02d", 2, last, $0.offset))!,
                                                           second: $0.element.0 * 60, resistance: $0.element.1, note: $0.element.2) })
        }
        return [plan(1, "Hill Repeats", 30, [(0, 25, "Warm up"), (4, 38, "First hill"), (7, 28, "Recover"), (9, 44, "Second hill"), (12, 28, "Recover"),
                                             (14, 50, "Third hill, seated"), (18, 30, "Recover"), (20, 56, "Last hill"), (24, 40, "Hold"), (27, 22, "Cool down")]),
                plan(2, "Steady Endurance", 45, [(0, 25, "Warm up"), (6, 35, "Settle in"), (22, 40, "A little more"), (38, 24, "Cool down")]),
                plan(3, "Short Intervals", 20, [(0, 25, "Warm up"), (3, 48, "On"), (5, 26, "Off"), (7, 48, "On"), (9, 26, "Off"),
                                                (11, 52, "On"), (13, 26, "Off"), (16, 22, "Cool down")])]
    }()
}
#endif
