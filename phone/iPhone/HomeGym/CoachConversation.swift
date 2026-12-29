import SwiftUI
import RideCore

/// One message. The coach has the whole page to write and draw on; only the person's own words stand in a bubble.
struct CoachMessageRow: View {
    let message: CoachMessage
    @ObservedObject var coach: CoachStore
    let profile: String
    let gym: HomeGymStore
    let latest: Bool
    let viewToday: () -> Void

    var body: some View {
        if message.fromCoach {
            VStack(alignment: .leading, spacing: 14) {
                if let card = message.workout {
                    WorkoutPreview(card: card, gym: gym, coach: coach, profile: profile, latest: latest, viewToday: viewToday)
                } else {
                    CoachFoldedWords(text: message.text, limit: 4)
                    if let note = message.noted { CoachNotedTag(note: note) }
                    if !message.forgot.isEmpty { CoachForgotTag(notes: message.forgot) }
                    // A suggestion acts on today's plan, so only one made today gets its button.
                    if let action = message.action, action.isKnown, let tier = action.tier,
                       message.at.map(Calendar.current.isDateInToday) ?? true {
                        CoachTierButton(coach: coach, profile: profile, tier: tier, title: action.title)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(Coach.name)")
        } else {
            CoachAskedLine(text: message.text)
        }
    }
}

/// The person's own words.
private struct CoachAskedLine: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.body)
            .foregroundStyle(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Theme.sheet, in: .rect(cornerRadius: 20, style: .continuous))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 56)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("You: \(text)")
    }
}

/// A message on its way: what was written, then the coach thinking (and for how long), or why it couldn't answer.
struct CoachAskRow: View {
    let ask: CoachStore.Ask
    let sendAgain: () -> Void
    let discard: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            CoachAskedLine(text: ask.text)
            if let problem = ask.problem {
                HStack(alignment: .top, spacing: 12) {
                    CoachView(mood: .sleeping, size: 40)
                    VStack(alignment: .leading, spacing: 12) {
                        Text(problemWords(problem)).font(.body).foregroundStyle(Theme.soft)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 10) {
                            Button("Send Again", action: sendAgain)
                            Button("Discard", action: discard)
                        }
                        .buttonStyle(.pill)
                    }
                    .padding(.top, 6)
                }
                .accessibilityElement(children: .contain)
            } else {
                HStack(spacing: 12) {
                    CoachView(mood: .scanning, size: 40)
                    Text("Thinking…").font(.body).foregroundStyle(Theme.soft)
                    TimelineView(.periodic(from: ask.started, by: 1)) { context in
                        Text(CoachFormat.elapsed(context.date.timeIntervalSince(ask.started)))
                            .font(.footnote).foregroundStyle(Theme.secondary).monospacedDigit()
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func problemWords(_ problem: CoachError) -> String {
        if problem.isUnreachable { return "\(problem.title). The message wasn’t sent." }
        return problem.errorDescription ?? problem.title
    }
}

// MARK: - An empty conversation

/// Before anything was said: the coach, one question, two workouts to start from with their pictures, and what people ask.
struct CoachWelcome: View {
    @ObservedObject var gym: HomeGymStore
    let disabled: Bool
    let ask: (String) -> Void

    private struct Start: Identifiable {
        let title: String, line: String, question: String
        /// Who stands in its picture, each by the names a catalog may have for it.
        let movements: [[String]]
        var id: String { question }
    }
    private static let builds = [
        Start(title: "Leg Day", line: "On the Tonal", question: "Build me a leg day", movements: [["Goblet Squat"], ["Romanian Deadlift", "Barbell RDL"], ["Split Squat"]]),
        Start(title: "Bench and Dumbbells", line: "At a gym · up to 25 lb", question: "Gym workout with a bench and dumbbells up to 25 lb",
              movements: [["Bench Press"], ["Lateral Raise"], ["Bent-Over Row", "Bent Over Row"]]),
    ]
    private static let questions = ["Is today too much after yesterday?", "What should I focus on today?", "How did my last workout go?"]

    var body: some View {
        VStack(spacing: 28) {
            VStack(spacing: 6) {
                CoachView(mood: disabled ? .sleeping : .ideaReady, size: 108).padding(.bottom, 8)
                Text("What are we training?").font(.title.bold()).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                Text("Say where, with what and for how long.").font(.subheadline).foregroundStyle(Theme.secondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            Gym.Shelf {
                ForEach(Self.builds) { start in
                    Button { ask(start.question) } label: {
                        Gym.ShelfCard(title: start.title, line: start.line) {
                            MovementStage(assets: start.movements.compactMap { $0.lazy.compactMap { gym.catalog.picture(of: $0) }.first }, client: gym.client, size: Gym.card)
                        }
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel(start.question)
                    .accessibilityHint("Asks \(Coach.name)")
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Self.questions, id: \.self) { question in
                    // Large letters take a second line rather than lose words.
                    Button { ask(question) } label: { Text(question).lineLimit(3).multilineTextAlignment(.leading) }.buttonStyle(.pill).accessibilityHint("Asks \(Coach.name)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .disabled(disabled)
        .task { await gym.loadCatalog() }
    }
}

// MARK: - Planning notes and feedback

/// The planning notes the coach keeps from the person's conversation: each one, what the planner leaves out or has more
/// of, and until when. The planner reads them for the person's next Daily Lifts. Removing one asks first, from the note's
/// own button (a long press offers it too), then tells the coach.
struct CoachNotesSection: View {
    @ObservedObject var coach: CoachStore
    let profile: String
    let notes: [CoachPlanningNote]
    /// The note whose remove question is showing.
    @State private var confirming: String?
    @State private var problem: CoachError?
    @State private var demoApplied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Gym.SectionHeader(title: "\(Coach.name) Will Remember")
            Text("For planning your next lifts.")
                .font(.subheadline).foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
                .padding(.bottom, 6)
            ForEach(Array(notes.enumerated()), id: \.element.id) { index, note in
                row(note, rule: index < notes.count - 1)
            }
            if let problem {
                Text("Couldn’t remove it: \(problem.errorDescription ?? problem.title)")
                    .font(.footnote).foregroundStyle(Theme.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
        }
        .animation(.snappy, value: notes.map(\.id))
        .task(id: notes.first?.id) { await demo() }
    }

    private func row(_ note: CoachPlanningNote, rule: Bool) -> some View {
        let removing = coach.removingNotes[profile]?.contains(note.id) == true
        let more = (CoachFormat.noteTerms(note) + [CoachFormat.until(note.until)].compactMap { $0 }).joined(separator: " · ")
        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(note.text).font(.body).foregroundStyle(Theme.text)
                if !more.isEmpty { Text(more).font(.footnote).foregroundStyle(Theme.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            removeButton(note, removing: removing)
        }
        .rowShape(rule: rule)
        .opacity(removing ? 0.5 : 1)
        .contentShape(.contextMenuPreview, Rectangle())
        .contextMenu {
            Button("Remove from \(Coach.name)’s Notes", systemImage: "trash", role: .destructive) { confirming = note.id }
                .tint(Theme.red).disabled(removing)
        }
    }

    @ViewBuilder private func removeButton(_ note: CoachPlanningNote, removing: Bool) -> some View {
        if removing {
            ProgressView().controlSize(.small).frame(width: 44, height: 44)
        } else {
            Button { confirming = note.id } label: {
                Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(Theme.secondary)
                    .frame(width: 30, height: 30).background(Theme.card, in: .circle)
                    .frame(width: 44, height: 44, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove “\(note.text)”")
            // The question points at the note's own button (a popover on iOS 26).
            .confirmationDialog("Remove this note?", isPresented: asking(note.id), titleVisibility: .visible) {
                Button("Remove Note", role: .destructive) { remove(note) }
            } message: {
                Text("\(Coach.name) will stop using this note for future lifts.")
            }
        }
    }

    private func asking(_ id: String) -> Binding<Bool> {
        Binding(get: { confirming == id }, set: { if !$0, confirming == id { confirming = nil } })
    }

    private func remove(_ note: CoachPlanningNote) {
        confirming = nil
        problem = nil
        // Its own task: it changes what the planner reads, so closing the sheet mustn't cancel it.
        Task { problem = await coach.removeNote(note.id, profile: profile) }
    }

    /// `-demoCoachRemoveNote` (PREVIEW build, simulator screenshots only): asks to remove the first note;
    /// `-demoCoachRemoveNote now` removes it as Remove Note would.
    private func demo() async {
        guard !demoApplied, Demo.flag("-demoCoachRemoveNote"), let first = notes.first else { return }
        demoApplied = true
        try? await Task.sleep(for: .milliseconds(1500))
        if Demo.value("demoCoachRemoveNote") == "now" { remove(first) } else { confirming = first.id }
    }
}

/// Under one of the coach's messages: the planning note it saved from what the person said.
private struct CoachNotedTag: View {
    let note: CoachPlanningNote

    var body: some View {
        CoachNoteTag(systemImage: "bookmark.fill", color: Theme.accent, title: "Noted for your next Daily Lift") {
            Text(note.text)
            ForEach(CoachFormat.noteTerms(note), id: \.self) { line in Text(line).foregroundStyle(Theme.secondary) }
        }
    }
}

/// Under one of the coach's messages: the notes it removed because the person asked it to.
private struct CoachForgotTag: View {
    let notes: [CoachPlanningNote]

    var body: some View {
        CoachNoteTag(systemImage: "bookmark.slash.fill", color: Theme.secondary, title: "Removed from \(Coach.name)’s notes") {
            ForEach(notes) { note in Text(note.text).strikethrough(true, color: Theme.secondary).foregroundStyle(Theme.secondary) }
        }
    }
}

private struct CoachNoteTag<Words: View>: View {
    let systemImage: String
    let color: Color
    let title: String
    @ViewBuilder let words: Words
    @RowScale private var scale

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: systemImage).font(.system(size: 17 * scale, weight: .semibold)).foregroundStyle(color)
                .frame(width: 42 * scale, height: 42 * scale).background(Theme.card, in: .rect(cornerRadius: 12 * scale, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                words.font(.footnote)
            }
            .foregroundStyle(Theme.soft)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 42 * scale, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The quick answers under a recent workout's report.
enum CoachFeedback: String, CaseIterable, Identifiable {
    case tooEasy, justRight, tooHard, hurt

    /// What Something hurt puts in the field, for the person to finish.
    static let hurtStart = "Something hurt during that workout: "

    var id: Self { self }

    var title: String {
        switch self {
        case .tooEasy: "Too easy"
        case .justRight: "Just right"
        case .tooHard: "Too hard"
        case .hurt: "Something hurt"
        }
    }

    /// Sent to the coach as it is; nil for Something hurt, which starts a message instead.
    var message: String? {
        switch self {
        case .tooEasy: "That workout felt too easy."
        case .justRight: "That workout felt about right."
        case .tooHard: "That workout felt too hard."
        case .hurt: nil
        }
    }

    /// Offered for a workout from today or yesterday (the trainer's days), while it's fresh.
    static func offered(for last: CoachLastWorkout, today: String?) -> Bool {
        let calendar = Calendar.current
        guard let day = last.date.flatMap(GymFormat.day) else { return false }
        let reference = today.flatMap(GymFormat.day) ?? calendar.startOfDay(for: Date())
        guard let days = calendar.dateComponents([.day], from: day, to: reference).day else { return false }
        return (0...1).contains(days)
    }
}

/// "How Did It Feel?" and the four answers, wrapping onto a second line when they don't fit.
struct CoachFeedbackChips: View {
    let disabled: Bool
    let choose: (CoachFeedback) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Gym.under) {
            Gym.SectionHeader(title: "How Did It Feel?")
            CoachFlow(spacing: 10) {
                ForEach(CoachFeedback.allCases) { choice in
                    Button(choice.title) { choose(choice) }
                        .buttonStyle(.pill)
                        .accessibilityHint(choice.message == nil ? "Starts a message to \(Coach.name)" : "Tells \(Coach.name)")
                }
            }
            .disabled(disabled)
        }
    }
}

/// Lays its views out left to right, starting a new row when the next one doesn't fit.
private struct CoachFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        let all = ProposedViewSize(width: bounds.width, height: nil)
        for row in rows(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(all)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            // Never wider than the row: large letters shrink there instead.
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width.isFinite ? width : nil, height: nil))
            if !row.indices.isEmpty, row.width + spacing + size.width > width {
                rows.append(row)
                row = Row()
            }
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

// MARK: - The field's bar

extension View {
    /// What stands along the bottom of a sheet, the field to write in or its one button: on iOS 26 a bar the page fades
    /// under (the scroll edge effect, as in Messages), before it an inset on the page's color.
    @ViewBuilder func barAtBottom<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        if #available(iOS 26.0, *) {
            safeAreaBar(edge: .bottom, spacing: 0, content: bar)
        } else {
            safeAreaInset(edge: .bottom, spacing: 0) { bar().background(Theme.background.ignoresSafeArea(edges: .bottom)) }
        }
    }

    /// The field itself floats: glass on iOS 26, before it a card with a thin edge.
    @ViewBuilder func coachField() -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        if #available(iOS 26.0, *) {
            glassEffect(.regular.interactive(), in: shape)
        } else {
            background(Theme.card, in: shape).overlay { shape.strokeBorder(.white.opacity(0.14)).allowsHitTesting(false) }
        }
    }
}
