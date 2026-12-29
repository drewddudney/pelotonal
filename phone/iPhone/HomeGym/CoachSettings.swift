import SwiftUI
import SafariServices
import RideCore

// MARK: - Vacation

/// The trip can apply to either profile or both. Each gets a separate gym plan. A place to go to, the day back as the
/// page's one large line, who goes and for how long; the button waits at the bottom, under the thumb.
struct AwaySheet: View {
    @ObservedObject var gym: HomeGymStore
    @ObservedObject var coach: CoachStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var back = AwaySheet.inDays(7)
    @State private var who: Set<Rider> = []
    @State private var problem: CoachError?
    @State private var prepared = false
    @State private var sent = 0

    private static let quick = [(3, "3 Days"), (7, "1 Week"), (14, "2 Weeks")]
    private var me: Rider { gym.rider }
    private func away(_ rider: Rider) -> CoachAway? { coach.away[HomeGymStore.key(rider)]?.value?.away }
    private var anyChosenAway: Bool { who.contains { away($0) != nil } }
    private var saving: Bool { who.contains { coach.savingAway.contains(HomeGymStore.key($0)) } }
    private var range: ClosedRange<Date> { Self.inDays(1)...Self.inDays(90) }
    private var days: Int { Calendar.current.dateComponents([.day], from: Self.inDays(0), to: back).day ?? 0 }

    var body: some View {
        NavigationStack {
            ScrollView {
                Gym.Column(spacing: 30) {
                    head
                    section("Who’s Going") {
                        ScrollView(.horizontal) { HStack(alignment: .top, spacing: 18) { ForEach(gym.members) { person($0) } } }
                            .scrollIndicators(.hidden).scrollClipDisabled().scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    }
                    section("Back On") { days(large: type.isAccessibilitySize) }
                    Text("A gym workout shows up here each day until then. Tell \(Coach.name) what equipment you have. This changes today’s plan too, and the Tonal’s workouts resume on the day you choose.")
                        .font(.footnote).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .barAtBottom { actions }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Vacation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Gym.CloseSign { dismiss() } } }
        }
        .presentationDetents([.large])
        .sensoryFeedback(.selection, trigger: who)
        .sensoryFeedback(.selection, trigger: back)
        .sensoryFeedback(.success, trigger: sent)
        .task {
            for rider in gym.members { await coach.loadAway(profile: HomeGymStore.key(rider)) }
            prepare()
        }
        .onAppear(perform: prepare)
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 16) {
            Gym.HeroFrame { RidePicture(.coast) }
            VStack(alignment: .leading, spacing: 4) {
                Text("Back \(back.formatted(.dateTime.weekday(.wide).month(.wide).day()))").font(.title.bold()).foregroundStyle(Theme.text)
                    .lineLimit(type.isAccessibilitySize ? nil : 1).minimumScaleFactor(type.isAccessibilitySize ? 1 : 0.7)
                Text(CoachFormat.count(days, "day") + (anyChosenAway ? " to go" : "")).font(.subheadline).foregroundStyle(Theme.secondary)
            }
            .contentTransition(.numericText())
            .animation(.snappy, value: back)
            .accessibilityElement(children: .combine)
        }
    }

    private func section(_ title: String, _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Gym.under) {
            Gym.SectionHeader(title: title)
            content()
        }
    }

    /// A face to tap: in full with a tick when they go, dim when they stay. Under the name of somebody who is away already,
    /// the day they are back.
    private func person(_ rider: Rider) -> some View {
        let goes = who.contains(rider), gone = away(rider)
        return Button { if goes { who.remove(rider) } else { who.insert(rider) } } label: {
            VStack(spacing: 8) {
                RiderAvatar(rider: rider, size: 76, ring: false)
                    .opacity(goes ? 1 : 0.35)
                    .overlay(alignment: .bottomTrailing) {
                        if goes {
                            Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(Theme.onAccent)
                                .frame(width: 26, height: 26).background(Theme.accent, in: .circle)
                                .padding(3).background(Theme.background, in: .circle)
                                .offset(x: 3, y: 3).transition(.scale.combined(with: .opacity))
                        }
                    }
                VStack(spacing: 1) {
                    Text(rider.name).font(.subheadline.weight(.medium)).foregroundStyle(goes ? Theme.text : Theme.secondary)
                    if let day = gone?.backDay { Text("Back \(day.formatted(.dateTime.month(.abbreviated).day()))").font(.footnote).foregroundStyle(Theme.secondary) }
                }
                .lineLimit(1)
            }
            .frame(minWidth: 84)
            .contentShape(.rect)
            .animation(.snappy, value: goes)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("\(rider.name) goes")
        .accessibilityValue(gone.map { "Away, back \(Self.dayWords($0.back))" } ?? "")
        .accessibilityAddTraits(goes ? .isSelected : [])
    }

    @ViewBuilder private func days(large: Bool) -> some View {
        let row = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        VStack(alignment: .leading, spacing: 16) {
            row {
                ForEach(Self.quick, id: \.0) { days, title in
                    let day = Self.inDays(days), chosen = Calendar.current.isDate(back, inSameDayAs: day)
                    Button(title) { back = day }.buttonStyle(ChoiceStyle(chosen: chosen))
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            DatePicker("Another Day", selection: $back, in: range, displayedComponents: .date).font(.body).tint(Theme.accent).frame(minHeight: 44)
        }
    }

    private var actions: some View {
        VStack(spacing: 10) {
            if let problem {
                Text(problem.localizedDescription).font(.footnote).foregroundStyle(Theme.red).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).transition(.opacity)
            }
            HStack(spacing: 10) {
                if anyChosenAway {
                    Button { send(nil) } label: { Text("I’m Back").frame(maxWidth: .infinity) }.buttonStyle(.pill)
                }
                Button { send(back) } label: {
                    HStack(spacing: 8) {
                        if saving { ProgressView().controlSize(.small).tint(Theme.onAccent) }
                        Text(anyChosenAway ? "Save" : "Start Vacation")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.filledPill)
            }
            .disabled(who.isEmpty || saving)
        }
        .animation(Motion.fade, value: problem)
        .padding(.horizontal, Gym.margin).padding(.vertical, 10)
        .readableColumn()
    }

    /// Once: the people already away (or the app's person), and their day back.
    private func prepare() {
        guard !prepared else { return }
        let gone = gym.members.filter { away($0) != nil }
        if gone.isEmpty {
            who = [me]
        } else {
            who = Set(gone)
            if let day = away(gone.contains(me) ? me : gone[0])?.backDay, range.contains(day) { back = day }
        }
        // Prepared once the coach answered (or failed): a later answer mustn't undo what was picked.
        prepared = gym.members.allSatisfy { coach.away[HomeGymStore.key($0)]?.loaded != nil
            || coach.away[HomeGymStore.key($0)]?.error != nil }
    }

    private func send(_ day: Date?) {
        let profiles = gym.members.filter { who.contains($0) }.map(HomeGymStore.key)
        problem = nil
        Task {
            let error = await coach.setAway(back: day, profiles: profiles)
            problem = error
            if error == nil { sent += 1; dismiss() }
        }
    }

    static func inDays(_ days: Int) -> Date {
        let calendar = Calendar.current
        return calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: Date())) ?? Date()
    }

    /// "Friday, Dec 18" for a "yyyy-MM-dd" day.
    static func dayWords(_ text: String) -> String {
        guard let day = CoachAway.day(text) else { return text }
        return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}

// MARK: - Daily Lift settings: Oura

/// Daily Lift settings' Oura section: whether the coach reads this profile's Oura (readiness, sleep, HRV) to pick the
/// day's version. Connect opens Oura's own sign-in (through the coach) in Safari; the person signs in to their own Oura
/// account. Disconnect makes the coach forget it. Kept by the coach, apart from the settings Save sends to the server.
/// The host loads the connection (`CoachStore.loadOura`) when it opens: modifiers on a Form's Section land on each
/// of its rows, so Oura's page hangs on the one row that's always there, and the question on its button.
struct CoachOuraSection: View {
    @ObservedObject var coach: CoachStore
    let profile: String
    let name: String
    @State private var page: SafariPage?
    @State private var confirming = false
    @State private var disconnecting = false
    @State private var connecting = false
    @State private var problem: CoachError?
    @State private var demoApplied = false

    private var slot: CoachStore.Slot<CoachOuraStatus> { coach.oura[profile] ?? .init() }

    var body: some View {
        Section {
            LabeledContent("Status") { statusValue }
                .id("oura")
                .sheet(item: $page, onDismiss: { Task { await coach.ouraChanged(profile: profile) } }) { page in
                    SafariView(url: page.url) { self.page = nil }.ignoresSafeArea()
                }
                .onAppear(perform: demo)
                .onChange(of: slot.value) { _, _ in demo() }
            rows
        } header: {
            Text("Oura")
        } footer: {
            Text(footer)
        }
    }

    @ViewBuilder private var statusValue: some View {
        if let status = slot.value {
            Text(stateWords(status)).foregroundStyle(status.connected ? Theme.connected : Theme.secondary)
        } else if let error = slot.error {
            Text(error.isUnreachable ? "\(Coach.name) is offline" : error.title).foregroundStyle(Theme.secondary)
        } else {
            ProgressView()
        }
    }

    @ViewBuilder private var rows: some View {
        if let status = slot.value {
            if status.connected {
                LabeledContent("Today", value: latestWords(status.latest))
                Button(role: .destructive) { confirming = true } label: {
                    HStack {
                        Text(disconnecting ? "Disconnecting…" : "Disconnect Oura").foregroundStyle(Theme.red)
                        if disconnecting { Spacer(); ProgressView() }
                    }
                }
                .disabled(disconnecting)
                .confirmationDialog("Disconnect Oura?", isPresented: $confirming, titleVisibility: .visible) {
                    Button("Disconnect Oura", role: .destructive) { Task { await disconnect() } }
                } message: {
                    Text("\(Coach.name) disconnects \(name)’s Oura account and plans the day without its readings.")
                }
            } else if status.configured {
                Button { Task { await connect() } } label: { Label(connecting ? "Opening Oura…" : "Connect Oura", systemImage: "link") }
                    .disabled(connecting)
            }
            if let problem {
                Text(problem.errorDescription ?? problem.title).font(.footnote).foregroundStyle(Theme.red)
            }
        } else if slot.error != nil {
            Button("Try Again") { Task { await coach.loadOura(profile: profile) } }
        }
    }

    private func stateWords(_ status: CoachOuraStatus) -> String {
        if !status.configured { return "Not set up" }
        return status.connected ? "Connected" : "Not connected"
    }

    /// "Readiness 84 · Sleep 77 · HRV 52 ms", or why there's nothing yet.
    private func latestWords(_ latest: CoachOura?) -> String {
        guard let latest, latest.hasScores else { return "Scores come in once the ring syncs" }
        var parts: [String] = []
        if let readiness = latest.readiness { parts.append("Readiness \(readiness)") }
        if let sleep = latest.sleep { parts.append("Sleep \(sleep)") }
        if let hrv = latest.hrv { parts.append("HRV \(Int(hrv.rounded())) ms") }
        return parts.joined(separator: " · ")
    }

    private var footer: String {
        if slot.error?.isUnreachable == true, slot.value == nil {
            return "Check \(Coach.name)’s address in Profile → Gym Server and make sure your gym is reachable."
        }
        guard let status = slot.value else { return "\(Coach.name) reads readiness, sleep and HRV from Oura to suggest the full or lighter version." }
        if !status.configured { return "Oura can be connected once it’s set up in \(Coach.name)." }
        if status.connected { return "\(Coach.name) reads \(name)’s readiness, sleep and HRV from Oura each morning to suggest the full or lighter version. The connection stays on \(Coach.name)’s server." }
        return "Connect opens Oura’s sign-in. \(name) signs in with their own Oura account, and \(Coach.name) reads readiness, sleep and HRV to suggest the full or lighter version."
    }

    private func connect() async {
        connecting = true
        defer { connecting = false }
        problem = nil
        do { page = SafariPage(url: try await coach.ouraPage(profile: profile)) }
        catch { problem = error as? CoachError ?? .transport(error) }
    }

    private func disconnect() async {
        disconnecting = true
        defer { disconnecting = false }
        problem = await coach.disconnectOura(profile: profile)
    }

    /// `-demoOuraOpen` (PREVIEW build, simulator screenshots only): once the connection loads, opens what its button
    /// would: Oura's sign-in page when not connected, the disconnect question when connected.
    private func demo() {
        guard !demoApplied, Demo.flag("-demoOuraOpen"), let status = slot.value else { return }
        demoApplied = true
        if status.connected { confirming = true } else if status.configured { Task { await connect() } }
    }
}

// MARK: - Gym server

/// Validate the optional coach independently from the workout feed.
struct CoachAddressSection: View {
    @ObservedObject var coach: CoachStore
    /// What's typed; nil shows the stored address. (Not filled in on appear: modifiers on a Form's Section land on
    /// each of its rows.)
    @State private var typed: String?
    @State private var checking = false
    @State private var result: String?

    private var address: String { typed ?? coach.server }
    private var isEmpty: Bool { address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        Section {
            if !coach.fromServer {
                // `verbatim`, or the example turns into a blue link and looks typed in.
                TextField("AI coach’s address", text: Binding(get: { address }, set: { typed = $0; result = nil }),
                          prompt: Text(verbatim: "https://gym.example.com/coach").foregroundColor(Theme.secondary))
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .disabled(checking)
                    .onSubmit { Task { await check() } }
            }
            Button {
                Task { await check() }
            } label: {
                HStack {
                    Label { Text(checking ? "Checking…" : "Check \(Coach.name)").foregroundStyle(checking || isEmpty ? Theme.secondary : Theme.accent) }
                        icon: { CoachView(mood: checking ? .scanning : .idle, size: 28).accessibilityHidden(true) }
                    if checking { Spacer(); ProgressView() }
                }
            }
            .disabled(checking || isEmpty)
            if !coach.fromServer {
                if !coach.suggestedServer.isEmpty && address != coach.suggestedServer {
                    Button("Use the Suggested Address") {
                        typed = coach.suggestedServer
                        Task { await check() }
                    }
                    .disabled(checking)
                }
                if !coach.server.isEmpty {
                    Button("Disconnect \(Coach.name)") { typed = ""; coach.disconnect(); result = nil }.foregroundStyle(Theme.red)
                }
            }
            if let result { Text(result).font(.subheadline).foregroundStyle(Theme.secondary) }
        } header: {
            Text("AI Coach")
        } footer: {
            Text(coach.fromServer ? "Your gym server connects \(Coach.name). Change it on the server’s settings page." : "Optional.")
        }
    }

    private func check() async {
        guard !checking else { return }
        checking = true
        defer { checking = false }
        do {
            let status = try await coach.connect(to: address)
            typed = nil
            switch status.modelReachable {
            case true: result = "\(Coach.name) and its model are online."
            case false: result = "\(Coach.name) is online. Its model is unavailable."
            case nil: result = "\(Coach.name) is online."
            }
        } catch is CancellationError {
            return
        } catch let error as CoachError {
            result = error.isUnreachable ? error.title + "." : (error.errorDescription ?? error.title)
        } catch {
            result = error.localizedDescription
        }
    }
}

// MARK: - Safari

/// A web page to open in Safari inside the app (Oura's sign-in).
struct SafariPage: Identifiable, Equatable {
    let url: URL
    var id: String { url.absoluteString }
}

/// Safari inside the app. Done calls `finished`, so the sheet that shows it closes cleanly.
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    var finished: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(finished: finished) }

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.preferredControlTintColor = UIColor(rgb: People.me)
        controller.dismissButtonStyle = .done
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}

    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        let finished: () -> Void
        init(finished: @escaping () -> Void) { self.finished = finished }
        func safariViewControllerDidFinish(_ controller: SFSafariViewController) { finished() }
    }
}
