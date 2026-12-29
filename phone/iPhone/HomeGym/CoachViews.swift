import SwiftUI
import RideCore

// The optional coach opens from the current profile. Its connection
// and loading state are independent of the household workout feed.

// MARK: - The star on every tab

/// What every tab's star needs: the app's gym (whose profile the coach speaks to) and a way to open the one the coach sheet,
/// which PhoneHome keeps (so a tap on the coach's morning note can open it too).
struct CoachEntry {
    let gym: HomeGymStore
    let open: () -> Void
}

private struct CoachEntryKey: EnvironmentKey { static let defaultValue: CoachEntry? = nil }

extension EnvironmentValues {
    var coachEntry: CoachEntry? {
        get { self[CoachEntryKey.self] }
        set { self[CoachEntryKey.self] = newValue }
    }
}

extension View {
    /// The coach's star at the top left of a tab's page, on every tab alike, and beside it the plane for a vacation. On
    /// the page inside the tab's NavigationStack.
    func coachStar() -> some View { modifier(CoachStarItem()) }
}

private struct CoachStarItem: ViewModifier {
    @Environment(\.coachEntry) private var entry

    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if let entry { CoachEntryButton(gym: entry.gym, open: entry.open) }
            }
            ToolbarItem(placement: .topBarLeading) {
                if let entry { AwayButton(gym: entry.gym, coach: entry.gym.coach) }
            }
        }
    }
}

/// Follows the app's profile, so the dot is that person's.
private struct CoachEntryButton: View {
    @ObservedObject var gym: HomeGymStore
    let open: () -> Void

    var body: some View { CoachButton(coach: gym.coach, profile: gym.profileKey, open: open) }
}

/// The coach's star. A small dot in the person's color when the coach wrote something (a brief, a report) since the sheet last showed its words.
struct CoachButton: View {
    @ObservedObject var coach: CoachStore
    let profile: String
    let open: () -> Void

    var body: some View {
        let news = coach.hasNews(profile: profile)
        Button(action: open) {
            Image("Coach")
                .renderingMode(.original)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 34, height: 34)
                .overlay(alignment: .topTrailing) {
                    if news {
                        Circle().fill(Theme.accent).frame(width: 8, height: 8).offset(x: 2, y: 1)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .animation(.snappy, value: news)
        }
        .accessibilityLabel("\(Coach.name)")
        .accessibilityValue(news ? "Something new" : "")
        .accessibilityHint("Today’s plan, the last workout and a conversation with \(Coach.name)")
    }
}

// MARK: - The sheet

/// The coach's sheet, for the app's profile. Chat is the conversation with its workouts; Today is what today is (Oura's
/// readiness, the plan and its version); Review is how the last workout went, and what the coach keeps in mind. The field to
/// write in stands at the bottom of all three.
struct CoachSheet: View {
    enum Section: String, CaseIterable { case chat = "Chat", today = "Today", review = "Review" }

    @ObservedObject var gym: HomeGymStore
    @ObservedObject var coach: CoachStore
    @Environment(\.dismiss) private var dismiss
    @State var section: Section = .chat
    @State private var draft = ""
    @FocusState private var typing: Bool
    @State private var confirmingClear = false
    @State private var clearProblem: CoachError?
    @State private var page: SafariPage?
    /// New writing changes the portrait while the sheet is open.
    @State private var pulse = 0
    /// Bumped by Check Again, to ask again for writing that took more than a minute.
    @State private var pollRound = 0
    @State private var demoApplied = false
    /// Set by a send, so its answer is scrolled to (the conversation's first load isn't) and felt.
    @State private var followNew = false
    @State private var answered = 0
    /// Today's blocks and movements, folded under one row until asked for.
    @State private var planOpen = Demo.flag("-demoCoachPlanOpen")
    @State private var ouraFailed = false

    private var profile: String { gym.profileKey }
    private var todaySlot: CoachStore.Slot<CoachToday> { coach.today[profile] ?? .init() }
    private var today: CoachToday? { todaySlot.value }
    private var messages: [CoachMessage] { coach.thread[profile]?.value ?? [] }
    /// The planning notes the coach keeps for this person, newest first.
    private var planningNotes: [CoachPlanningNote] { coach.notes[profile]?.value ?? [] }
    private var ask: CoachStore.Ask? { coach.asking[profile] }
    private var name: String { today?.profile?.name ?? gym.profile?.name ?? profile.capitalized }
    /// Nothing loaded, and the coach doesn't answer: the whole sheet says so.
    private var offline: CoachError? {
        guard today == nil, let error = todaySlot.error else { return nil }
        return error
    }

    var body: some View {
        NavigationStack {
            transcript
                .barAtBottom { if offline == nil { composer } }
                .background(Theme.background.ignoresSafeArea())
                .navigationTitle("\(Coach.name)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { if section == .chat, !messages.isEmpty { more } }
                    ToolbarItem(placement: .principal) {
                        Picker("\(Coach.name)", selection: $section) {
                            ForEach(Section.allCases, id: \.self) { tab in Text(tab.rawValue).tag(tab) }
                        }
                        .pickerStyle(.segmented)
                        // The same place on all three, between a sign and Done.
                        .frame(width: 196)
                    }
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
        .task {
            await coach.open(profile: profile)
            if coach.today[profile]?.value?.oura?.connected == false { await coach.loadOura(profile: profile) }
        }
        .task(id: "\(today?.pending == true)-\(pollRound)") {
            if today?.pending == true { await coach.pollWhilePending(profile: profile) }
        }
        // The pictures of movements that the coach only names.
        .task { await gym.loadCatalog() }
        .onAppear { if section == .today { coach.markSeen(profile: profile) } }
        .onChange(of: today) { old, new in
            if let old, let newest = new?.newestWriting, newest > (old.newestWriting ?? .distantPast) { pulse += 1 }
            if section != .chat { coach.markSeen(profile: profile) }
        }
        .onChange(of: section) { _, value in
            if value != .chat { typing = false; coach.markSeen(profile: profile) }
        }
        .sheet(item: $page, onDismiss: { Task { await coach.ouraChanged(profile: profile) } }) { page in
            SafariView(url: page.url) { self.page = nil }.ignoresSafeArea()
        }
        .sensoryFeedback(.success, trigger: answered)
    }

    /// Whose conversation this is, and the way to clear it.
    private var more: some View {
        Menu {
            SwiftUI.Section("\(name)’s chat") {
                Button("Clear Chat…", systemImage: "trash", role: .destructive) { confirmingClear = true }.tint(Theme.red).disabled(ask?.working == true)
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .tint(Theme.text)
        .accessibilityLabel("More")
        .confirmationDialog("Clear the conversation?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Clear Conversation", role: .destructive) { Task { clearProblem = await coach.clearThread(profile: profile) } }
        } message: {
            Text("\(Coach.name) forgets what was said here. Today’s plan and the reports stay.")
        }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    content
                    Color.clear.frame(height: 1).id(CoachAnchor.end)
                }
                .padding(.horizontal, Gym.margin)
                .padding(.top, 12)
                .padding(.bottom, 18)
                .readableColumn()
            }
            .scrollDismissesKeyboard(.interactively)
            .id(section)
            .onChange(of: typing) { _, focused in
                if focused { section = .chat; scrollToEnd(proxy) }
            }
            .onChange(of: today != nil) { _, ready in
                if ready && section == .chat { scrollToEnd(proxy) }
            }
            .onChange(of: section, initial: true) { _, tab in
                if tab == .chat { scrollToEnd(proxy) }
            }
            .onChange(of: messages.last?.id) { _, new in
                guard new != nil else { return }
                if followNew, messages.last?.fromCoach == true { answered += 1 }
                followNew = false
                // An answer means that the model is back: the field opens again.
                if coach.modelDown { Task { await coach.loadService() } }
                scrollToEnd(proxy)
            }
            .onChange(of: ask?.text) { _, new in if new != nil { scrollToEnd(proxy) } }
            .onChange(of: ask?.problem) { _, new in if new != nil { followNew = false; scrollToEnd(proxy) } }
            .task { await demo(proxy) }
        }
    }

    /// Match the portrait to the current activity.
    private var mood: CoachMood {
        if offline?.isUnreachable == true || todaySlot.error?.isUnreachable == true || coach.modelDown { return .sleeping }
        if ask?.working == true || today?.pending == true || (today == nil && todaySlot.error == nil) { return .scanning }
        return pulse > 0 ? .ideaReady : .idle
    }

    /// The same words as on Home.
    private var greeting: String {
        guard let hour = Demo.value("demoCoachHour").flatMap(Int.init) else { return DayGreeting.line(for: name) }
        return "\(DayGreeting.words(hour: hour)), \(name)"
    }

    /// "Thursday, December 10": the trainer's day when the coach said, else the phone's.
    private var dayLine: String {
        let day = today?.date.flatMap(GymFormat.day) ?? Date()
        return day.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if let offline {
            CoachProblemView(error: offline, server: coach.server, retry: { Task { await coach.open(profile: profile) } })
        } else if let today {
            if let error = todaySlot.error {
                Gym.QuietLine(text: "\(error.title) · Showing saved data",
                               systemImage: error.isUnreachable ? "wifi.slash" : "exclamationmark.triangle",
                               action: ("Try Again", { Task { await coach.open(profile: profile) } }))
                    .padding(.bottom, 20)
            }
            if coach.modelDown {
                Gym.QuietLine(text: "\(Coach.name)’s model is offline, so it can’t write or answer right now. The plan still shows.",
                               systemImage: "moon.zzz")
                    .padding(.bottom, 20)
            }
            switch section {
            case .today: todayPage(today)
            case .review: reviewPage(today)
            case .chat: conversation.id(CoachAnchor.conversation)
            }
        } else {
            VStack(spacing: 12) {
                CoachView(mood: .scanning, size: 116)
                Text("Asking \(Coach.name)…").font(.subheadline).foregroundStyle(Theme.secondary)
            }
            .frame(maxWidth: .infinity).padding(.top, 120)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Today

    private func todayPage(_ today: CoachToday) -> some View {
        VStack(alignment: .leading, spacing: 32) {
            brief(today)
            if let oura = today.oura, oura.hasScores { CoachReadiness(oura: oura, today: today.date) }
            plan(today).id(CoachAnchor.today)
            if today.oura?.connected == true, today.oura?.hasScores == false {
                Gym.Row(.sign(.heart), "Waiting for Oura", detail: "Scores come in once the ring syncs", chevron: false, rule: false)
            } else if today.oura?.connected == false, coach.oura[profile]?.value?.configured == true {
                Button {
                    Task {
                        do { page = SafariPage(url: try await coach.ouraPage(profile: profile)) } catch { ouraFailed = true }
                    }
                } label: {
                    Gym.Row(.sign(.heart), "Connect Oura", detail: ouraFailed ? "Oura’s page didn’t open. Try again." : "Readiness, sleep and HRV",
                            rule: false)
                }
                .buttonStyle(.row)
                .accessibilityHint("Opens Oura’s sign-in, so \(Coach.name) can read your readiness, sleep and HRV")
            }
        }
    }

    /// The greeting and the coach's word for the day, or what the coach is writing. Without either, the day.
    @ViewBuilder private func brief(_ today: CoachToday) -> some View {
        let late = coach.stillWriting.contains(profile)
        if let brief = today.brief {
            CoachSays(note: brief, mood: mood, hello: greeting)
        } else {
            CoachSays(note: nil, mood: mood, hello: greeting,
                      waiting: !today.briefPending ? nil : late ? "\(Coach.name) is still writing today’s brief." : "\(Coach.name) is writing today’s brief…", day: dayLine,
                      again: today.briefPending && late ? { pollRound += 1 } : nil)
        }
    }

    @ViewBuilder private func plan(_ today: CoachToday) -> some View {
        if let plan = today.plan {
            VStack(alignment: .leading, spacing: 16) {
                CoachPlanHero(plan: plan, gym: gym, version: today.tier?.current.map(CoachTier.name))
                if plan.isGym, let gear = plan.equipment {
                    Text(gear).font(.subheadline).foregroundStyle(Theme.secondary).padding(.top, -8)
                }
                if let tier = today.tier { version(tier, plan: plan) }
                if let tips = today.brief?.tips, !tips.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(tips.enumerated()), id: \.offset) { index, tip in
                            Gym.Row(.symbol("lightbulb"), tip, chevron: false, rule: index < tips.count - 1)
                        }
                    }
                }
                if !plan.blocks.isEmpty {
                    if plan.isGym || plan.cardId != nil { GymExercises(plan: plan, gym: gym) } else { movements(plan) }
                }
            }
        } else {
            Gym.Notice(title: "No Daily Lift Yet", detail: "Ask \(Coach.name) for a workout, or look again later.", mark: .lift)
        }
    }

    /// "7 Movements" with a chevron; the blocks under it once opened.
    private func movements(_ plan: CoachPlan) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { withAnimation(.snappy) { planOpen.toggle() } } label: {
                HStack(spacing: 8) {
                    Text(CoachFormat.count(plan.blocks.reduce(0) { $0 + $1.items.count }, "Movement"))
                        .font(.title2.weight(.semibold)).foregroundStyle(Theme.text)
                    Image(systemName: "chevron.down").font(.footnote.weight(.bold)).foregroundStyle(Theme.secondary)
                        .rotationEffect(.degrees(planOpen ? 180 : 0))
                    Spacer(minLength: 8)
                    Text(CoachFormat.count(plan.blocks.count, "block")).font(.subheadline).foregroundStyle(Theme.secondary)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.row)
            .accessibilityLabel("Today’s movements")
            .accessibilityValue(planOpen ? "Shown" : "Hidden")
            if planOpen {
                CoachBlocks(blocks: plan.blocks, gym: gym).transition(.opacity)
                if let pace = CoachFormat.pace(plan) { Text(pace).font(.footnote).foregroundStyle(Theme.secondary) }
            }
        }
    }

    /// Why this version, or which one the coach suggests instead, and the switch to the other one.
    private func version(_ tier: CoachTier, plan: CoachPlan) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if tier.recommendsSwitch, let recommended = tier.recommended {
                    Text("\(Coach.name) suggests the \(CoachTier.name(recommended).lowercased())").font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                }
                if let reason = tier.reason { Text(reason).font(.subheadline).foregroundStyle(Theme.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            if case .switched(let now)? = coach.switched[profile], now == tier.current {
                CoachDone("Switched. The \(CoachTier.name(now).lowercased()) is on the Tonal.")
            }
            if let target = tier.switchTarget {
                CoachTierButton(coach: coach, profile: profile, tier: target, title: CoachTier.switchLabel(to: target, minutes: tier.alternate?.minutes),
                                prominent: tier.recommended == target)
            } else if plan.status == CoachPlan.Status.inProgress {
                Text("The workout has started, so this version stays.").font(.footnote).foregroundStyle(Theme.secondary)
            }
        }
    }

    // MARK: Review

    @ViewBuilder private func reviewPage(_ today: CoachToday) -> some View {
        VStack(alignment: .leading, spacing: 36) {
            if let last = today.lastWorkout {
                let late = coach.stillWriting.contains(profile)
                CoachReviewView(last: last, gym: gym,
                                waiting: !last.reportPending ? nil : late ? "\(Coach.name) is still writing how it went." : "\(Coach.name) is writing how it went…",
                                again: last.reportPending && late ? { pollRound += 1 } : nil)
                    .id(CoachAnchor.report)
                // How it felt, while it's fresh: The coach keeps what matters for the next Daily Lift.
                if CoachFeedback.offered(for: last, today: today.date) {
                    CoachFeedbackChips(disabled: ask?.working == true || coach.modelDown, choose: feedback)
                }
            } else {
                Gym.Notice(title: "Nothing to Review Yet", detail: "Your next lift shows up here, with how it went.", mark: .lift)
            }
            if !planningNotes.isEmpty {
                CoachNotesSection(coach: coach, profile: profile, notes: planningNotes).id(CoachAnchor.notes)
            }
        }
    }

    /// Too easy, Just right and Too hard go to the coach at once; Something hurt starts a message to finish, in the field.
    private func feedback(_ choice: CoachFeedback) {
        section = .chat
        if let message = choice.message {
            send(message, fromField: false)
        } else {
            let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            if !typed.hasPrefix(CoachFeedback.hurtStart.trimmingCharacters(in: .whitespaces)) { draft = CoachFeedback.hurtStart + typed }
            typing = true
        }
    }

    // MARK: The conversation

    private var conversation: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let clearProblem {
                Text("Couldn’t clear it: \(clearProblem.errorDescription ?? clearProblem.title)")
                    .font(.footnote).foregroundStyle(Theme.red).fixedSize(horizontal: false, vertical: true).padding(.bottom, 14)
            }
            if let error = coach.thread[profile]?.error, messages.isEmpty {
                Gym.QuietLine(text: "Couldn’t load the conversation: \(error.title).", systemImage: "exclamationmark.triangle",
                               action: ("Try Again", { Task { await coach.loadThread(profile: profile) } }))
                    .padding(.bottom, 14)
            }
            if messages.isEmpty && ask == nil {
                if coach.thread[profile]?.loading == true {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 120).accessibilityLabel("Loading the chat")
                } else {
                    CoachWelcome(gym: gym, disabled: coach.modelDown) { send($0, fromField: false) }.padding(.top, 8)
                }
            }
            let latest = messages.last(where: { $0.workout != nil })?.workout?.id
            ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                if let date = message.at, index == 0 || messages[index - 1].at.map({ date.timeIntervalSince($0) > 1800 || !Calendar.current.isDate(date, inSameDayAs: $0) }) == true {
                    Text(CoachFormat.stamp(date))
                        .font(.footnote).foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity).padding(.top, index == 0 ? 4 : 32)
                }
                CoachMessageRow(message: message, coach: coach, profile: profile, gym: gym,
                                latest: message.workout?.id == latest, viewToday: { section = .today })
                    .padding(.top, 8).id(CoachAnchor.message(message.id)).padding(.top, message.fromCoach ? 10 : 20)
            }
            if let ask {
                CoachAskRow(ask: ask, sendAgain: { followNew = true; coach.sendAgain(profile: profile) }, discard: { coach.discardAsk(profile: profile) })
                    .padding(.top, 28)
            } else if let last = messages.last, last.fromCoach, last.workout == nil {
                // The coach stands at the end of what was said, once, instead of beside each answer.
                CoachView(mood: mood, size: 40).padding(.top, 16)
            }
        }
    }

    // MARK: The field

    private var composer: some View {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let length = text.unicodeScalars.count
        let working = ask?.working == true
        let tooLong = length > CoachClient.messageLength.upperBound
        let canSend = length > 0 && !tooLong && !working && !coach.modelDown
        return VStack(alignment: .trailing, spacing: 4) {
            if tooLong {
                Text("\(length) of \(CoachClient.messageLength.upperBound) characters").font(.caption).foregroundStyle(Theme.red)
                    .padding(.trailing, 8)
            }
            HStack(alignment: .bottom, spacing: 4) {
                TextField("Message \(Coach.name)", text: $draft, prompt: Text(placeholder(working: working)).foregroundColor(Theme.secondary), axis: .vertical)
                    .lineLimit(1...5)
                    .font(.body)
                    .foregroundStyle(Theme.text)
                    .focused($typing)
                    .submitLabel(.send)
                    .onChange(of: draft) { _, new in
                        // Return in a growing field arrives as a newline: it sends.
                        if new.contains("\n") { send(new.replacingOccurrences(of: "\n", with: " ")) }
                    }
                    .padding(.leading, 18)
                    .padding(.vertical, 12)
                Button { send(draft) } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(canSend ? Theme.onAccent : Theme.secondary)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(canSend ? Theme.accent : Theme.unlit))
                        .frame(width: 46, height: 46)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel("Send")
            }
            .padding(.trailing, 3)
            .padding(.vertical, 3)
            .coachField()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .readableColumn()
    }

    private func placeholder(working: Bool) -> String {
        if working { return "\(Coach.name) is thinking…" }
        if coach.modelDown { return "\(Coach.name)’s model is down" }
        return "Message \(Coach.name)"
    }

    /// Sends the field's words, or (`fromField` false) a starter question or a feedback chip's, which leave the field
    /// as it is.
    private func send(_ text: String, fromField: Bool = true) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, ask?.working != true, CoachClient.messageLength.contains(trimmed.unicodeScalars.count) else {
            if fromField, text.contains("\n") { draft = trimmed }
            return
        }
        if fromField {
            draft = ""
            typing = false
        }
        section = .chat
        followNew = true
        coach.send(trimmed, profile: profile)
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        Task {
            // After the new row has a size.
            try? await Task.sleep(for: .milliseconds(80))
            // Before anything was said the page begins at its top.
            guard section == .chat, !messages.isEmpty || ask != nil else { return }
            // A workout is read from its picture down, words from the end.
            let workout = ask == nil && !typing ? messages.last.flatMap { $0.workout == nil ? nil : CoachAnchor.message($0.id) } : nil
            func go() { proxy.scrollTo(workout ?? CoachAnchor.end, anchor: workout == nil ? .bottom : .top) }
            if followNew || ask != nil || answered > 0 { withAnimation(.snappy) { go() } } else { go() }
        }
    }

    // MARK: Preview-build demo switches (simulator screenshots only)

    /// `-demoCoachScroll today|report|notes|conversation|end` scrolls there once today has loaded; `-demoCoachAsk
    /// "words"` sends a message; `-demoCoachSwitch` presses today's switch; `-demoCoachClear` presses Clear (with the
    /// conversation scrolled to); `-demoCoachFeedback tooEasy|justRight|tooHard|hurt` presses that chip;
    /// `-demoCoachSave` saves the answer's workout preview to Custom Workouts;
    /// `-demoCoachRemoveNote` presses the first note's remove button (`CoachNotesSection`); `-demoCoachHour 7` sets the
    /// greeting's hour.
    private func demo(_ proxy: ScrollViewProxy) async {
        let scroll = Demo.value("demoCoachScroll"), question = Demo.value("demoCoachAsk"), press = Demo.flag("-demoCoachSwitch")
        let clear = Demo.flag("-demoCoachClear"), chip = Demo.value("demoCoachFeedback").flatMap(CoachFeedback.init(rawValue:))
        guard !demoApplied, scroll != nil || question != nil || press || clear || chip != nil else { return }
        demoApplied = true
        for _ in 0..<40 where coach.today[profile]?.value == nil && coach.today[profile]?.error == nil {
            try? await Task.sleep(for: .milliseconds(250))
        }
        if let question { followNew = true; coach.send(question, profile: profile) }
        if Demo.flag("-demoCoachSave") {
            for _ in 0..<40 where coach.asking[profile] != nil { try? await Task.sleep(for: .milliseconds(250)) }
            if let card = coach.thread[profile]?.value?.last?.workout { await coach.saveCustom(card, profile: profile, gym: gym) }
        }
        if press, let target = coach.today[profile]?.value?.tier?.switchTarget {
            Task { await coach.switchTier(to: target, profile: profile) }
        }
        if let scroll {
            if scroll == "notes" || scroll == "report" { section = .review }
            if scroll == "today" { section = .today }
            try? await Task.sleep(for: .milliseconds(question != nil || press ? 1200 : 700))
            let target = [CoachAnchor.today, CoachAnchor.report, CoachAnchor.notes, CoachAnchor.conversation].contains(scroll) ? scroll : CoachAnchor.end
            proxy.scrollTo(target, anchor: target == CoachAnchor.end ? .bottom : .top)
        }
        if clear {
            try? await Task.sleep(for: .milliseconds(800))
            confirmingClear = true
        }
        if let chip {
            try? await Task.sleep(for: .milliseconds(800))
            feedback(chip)
        }
    }
}

/// Where the sheet can scroll to.
private enum CoachAnchor {
    static let today = "today", report = "report", notes = "notes", conversation = "conversation", end = "end"
    static func message(_ id: String) -> String { "message " + id }
}
