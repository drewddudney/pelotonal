import CoreImage.CIFilterBuiltins
import GymCore
import SwiftUI
import VisionKit

/// Friends in other homes: what they lifted and rode, and their workouts to try. Off until somebody turns it on.
struct FriendsPage: View {
    @Environment(GymStore.self) private var store
    var body: some View {
        Group {
            if store.hasFriends { FriendsOf().id(store.person.key) } else {
                Page { Notice(title: "Not for \(store.person.name)", detail: "This phone’s key may only look at these workouts. The server’s settings page decides that.") }
            }
        }
        .navigationTitle("Friends")
    }
}

/// The page of the person shown. It asks again while it is open, because friends don't wait for a refresh.
private struct FriendsOf: View {
    private enum Sheet: Identifiable { case add, sharing; var id: Self { self } }
    @Environment(GymStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @State private var problem: GymError?
    @State private var sheet: Sheet?

    var body: some View {
        Group {
            if let page = store.friends {
                if page.on { FriendsFeed(page: page, problem: problem) { sheet = .add } } else { FriendsStart(page: page) }
            } else {
                Page {
                    if let problem { Notice(title: problem.title, detail: problem.localizedDescription) { Task { await look() } } }
                    else { ProgressView().frame(maxWidth: .infinity).padding(.top, 40) }
                }
            }
        }
        .toolbar {
            if store.friends?.on == true {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("Add a friend", systemImage: "person.badge.plus") { sheet = .add }
                    Button("What you share", systemImage: "slider.horizontal.3") { sheet = .sharing }
                }
            }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .add: AddFriendView()
            case .sharing: SharingView()
            }
        }
        .refreshable { await look() }
        .task(id: phase) {
            while phase == .active, !Task.isCancelled {
                await look()
                try? await Task.sleep(for: .seconds(store.friends?.checking == true ? 3 : 15))
            }
        }
        #if DEBUG
        .task { if DebugStart.takes("add-friend") { sheet = .add } else if DebugStart.takes("sharing") { sheet = .sharing } }
        #endif
    }

    private func look() async {
        do { try await store.lookAtFriends(); problem = nil } catch is CancellationError {} catch { problem = error as? GymError }
    }
}

private let publicWords = "What you share is public: anybody on the internet can see it, under your nickname. It says what you did, how long it took, the total and your new bests. The name of your profile, your heart rate and your weights stay at home. The public servers that pass it on see the internet address of your home, as every website does."

/// The newest post, on the first page.
struct FriendsRow: View {
    let friends: GymFriends
    @Environment(GymStore.self) private var store
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle("Friends", note: friends.unseen > 0 ? "\(friends.unseen) new" : nil, more: ("Show all", .friends))
            if let post = friends.latest {
                NavigationLink(value: Place.friends) {
                    HStack(spacing: 14) {
                        Letter(name: post.name, color: friends.color(of: post.name, besides: store.person), size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(post.title).font(.body.weight(.medium)).lineLimit(2)
                            Text("\(post.name) \(post.when)").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        Chevron()
                    }
                    .padding(.vertical, 8).contentShape(.rect)
                }
                .buttonStyle(.plain)
            } else {
                Text(friends.friends.isEmpty ? "Add a friend to see their workouts here." : "What your friends share shows up here.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Off

private struct FriendsStart: View {
    let page: GymFriends
    @Environment(GymStore.self) private var store
    @State private var nickname = ""
    // Nothing is shared unless somebody asks for it here.
    @State private var workouts = false
    @State private var rides = false
    @State private var changing = Changing()

    var body: some View {
        Page {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "person.2.fill").font(.largeTitle).foregroundStyle(Theme.accent)
                Text("Lift with friends").font(.title.bold()).padding(.top, 6)
                Text("See what your friends in other homes lift and ride, cheer them on, and try their workouts. It works with Pelotonal and with Swonal.")
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 12) {
                TextField("Nickname", text: $nickname).font(.title3.weight(.medium)).textContentType(.nickname).autocorrectionDisabled().submitLabel(.done)
                    .frame(minHeight: 36)
                Divider()
                Toggle("Share my workouts", isOn: $workouts)
                if page.canRide {
                    Divider()
                    Toggle("Share my rides", isOn: $rides)
                }
            }
            .tint(Theme.good)
            .card()
            Text(publicWords + " You can also follow friends without sharing anything.").font(.footnote).foregroundStyle(.secondary)
            Button {
                changing.run { try await store.changeFriends { [nickname, workouts, rides] in
                    try await $0.share($1, FriendsSettings(on: true, nickname: nickname, workouts: workouts, rides: rides && page.canRide))
                } }
            } label: { Text("Turn on").frame(maxWidth: .infinity) }
                .glass(prominent: true)
                .disabled(nickname.trimmingCharacters(in: .whitespaces).isEmpty || changing.isRunning)
            changing.line
            if page.leftovers {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Some of what you shared before is still out there.").font(.subheadline).foregroundStyle(.secondary)
                    TakeBackButton(changing: changing).glass()
                }
            }
        }
        .onAppear { if nickname.isEmpty { nickname = page.nickname } }
        #if DEBUG
        .onAppear { if DebugStart.isFilled { nickname = "Otter" } }
        #endif
    }
}

// MARK: - The feed

private struct FriendsFeed: View {
    let page: GymFriends
    let problem: GymError?
    let add: () -> Void
    @Environment(GymStore.self) private var store
    @State private var shown = 20
    @State private var leaving: GymFriends.Friend?
    @State private var changing = Changing()

    var body: some View {
        Page {
            if let trouble = problem?.title ?? (page.problem.isEmpty ? nil : page.problem) {
                Label(trouble, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.secondary)
            }
            if !page.friends.isEmpty { faces }
            changing.line
            if page.posts.isEmpty { empty } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(page.posts.prefix(shown)) { post in
                        if post.id != page.posts.first?.id { Divider() }
                        PostRow(post: post, color: post.mine ? Theme.fill(store.person) : page.color(of: post.name, besides: store.person), changing: changing).padding(.vertical, 18)
                    }
                }
                if page.posts.count > shown { Button("Show older") { shown += 20 }.glass().frame(maxWidth: .infinity) }
            }
        }
        .task(id: page.unseen) { if page.unseen > 0 { await store.sawFriends() } }
    }

    private var faces: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 18) {
                Button(action: add) { face("You") { Avatar(person: store.person, size: 60) } }.accessibilityLabel("Your friend code")
                ForEach(Array(page.friends.enumerated()), id: \.element.id) { place, friend in
                    Button { leaving = friend } label: { face(friend.name) { Letter(name: friend.name, color: page.color(at: place, besides: store.person), size: 60) } }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
        }
        .padding(.horizontal, -20)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .confirmationDialog(leaving?.name ?? "", isPresented: Binding { leaving != nil } set: { if !$0 { leaving = nil } }, titleVisibility: .visible, presenting: leaving) { friend in
            Button("Remove from friends", role: .destructive) {
                changing.run { try await store.changeFriends { try await $0.unfollow($1, code: friend.code) } }
            }
        } message: { friend in
            Text("\(friend.lastAt.map { "Last shared \(ago($0))." } ?? "Nothing shared yet.") Their code ends in \(friend.code.suffix(4)).")
        }
    }
    private func face(_ name: String, _ picture: () -> some View) -> some View {
        VStack(spacing: 6) {
            picture()
            Text(name).font(.caption.weight(.medium)).lineLimit(1)
        }
        .typeWidth(68)
    }

    private var empty: some View {
        let alone = page.friends.isEmpty
        return VStack(spacing: 10) {
            Image(systemName: "person.2").font(.largeTitle).foregroundStyle(.secondary)
            Text(alone ? "Nobody here yet" : "Nothing yet").font(.title2.bold())
            Text(alone ? "Add a friend, and what they lift and ride shows up here." : "What your friends share shows up here.").foregroundStyle(.secondary)
            if alone { Button("Add a friend", action: add).glass(prominent: true).padding(.top, 8) }
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 48)
    }
}

/// A friend's first letter. Their pictures stay in their own home.
struct Letter: View {
    let name: String
    let color: Color
    var size: CGFloat = 40
    var body: some View {
        Text(name.prefix(1).uppercased()).font(.system(size: size * 0.44, weight: .bold, design: .rounded)).foregroundStyle(.black.opacity(0.8))
            .frame(width: size, height: size).background(color.gradient, in: .circle).accessibilityHidden(true)
    }
}

private struct PostRow: View {
    let post: GymFriends.Post
    let color: Color
    let changing: Changing
    @Environment(GymStore.self) private var store
    @State private var isLeaving = false
    @State private var saved: GymCustomWorkout?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if post.mine { Avatar(person: store.person, size: 44) } else { Letter(name: post.name, color: color, size: 44) }
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(post.mine ? "You" : post.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(post.when).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    if post.mine { more }
                }
                Text(post.title).font(.headline)
                if !post.facts.isEmpty { Text(post.facts).font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
                if let best = post.best { Label(best, systemImage: "trophy.fill").font(.subheadline.weight(.medium)).foregroundStyle(Theme.accent) }
                if post.mine { cheers } else { signs }
                if post.kind == .plan, !post.mine { save }
            }
        }
    }

    private var more: some View {
        Menu {
            Button("Take it back", systemImage: "arrow.uturn.backward", role: .destructive) { isLeaving = true }
        } label: {
            Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(.secondary).frame(width: 36, height: 28).contentShape(.rect)
        }
        .accessibilityLabel("Options for \(post.title)")
        .confirmationDialog("Take back “\(post.title)”? It goes away from the pages of your friends. \(post.kind == .plan ? "The workout itself stays yours." : "Your own history keeps it.")",
                            isPresented: $isLeaving, titleVisibility: .visible) {
            Button("Take it back", role: .destructive) { changing.run { try await store.changeFriends { try await $0.takeBack($1, post: post.id) } } }
        }
    }

    /// What friends sent for a post of one's own.
    @ViewBuilder private var cheers: some View {
        let sent = post.reactions.filter { $0.count > 0 }
        if !sent.isEmpty {
            Text(Words.joined([sent.map { "\($0.emoji) \($0.count)" }.joined(separator: "  "), post.cheers.isEmpty ? nil : "From " + post.cheers.joined(separator: ", ")]))
                .font(.subheadline).foregroundStyle(.secondary).padding(.top, 4)
        }
    }

    private var signs: some View {
        HStack(spacing: 8) {
            ForEach(post.reactions) { sign in
                Button { changing.run { try await store.changeFriends { try await $0.react($1, post: post.id, emoji: sign.emoji, on: !sign.mine) } } } label: {
                    HStack(spacing: 5) {
                        Text(sign.emoji)
                        if sign.count > 0 { Text("\(sign.count)").font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(sign.mine ? Theme.accent : .secondary) }
                    }
                    .padding(.horizontal, 12).frame(minHeight: 36)
                    .background(sign.mine ? Theme.amber.opacity(0.22) : Theme.card, in: .capsule)
                    .contentShape(.capsule)
                }
                .accessibilityLabel("\(sign.mine ? "Take back" : "Send") \(sign.word) to \(post.name)")
                .accessibilityValue("\(sign.count)")
            }
        }
        .buttonStyle(.plain).padding(.top, 6)
        .sensoryFeedback(.impact, trigger: post.reactions.filter(\.mine).count) { $1 > $0 }
    }

    @ViewBuilder private var save: some View {
        Group {
            if let saved {
                NavigationLink(value: Place.workout(saved)) { Label("Saved. Open it", systemImage: "checkmark") }
            } else {
                Button("Save workout", systemImage: "square.and.arrow.down") { changing.run { saved = try await store.saveFriendsWorkout(post) } }
            }
        }
        .glass().controlSize(.regular).padding(.top, 8)
    }
}

private extension GymFriends {
    /// Friends next to each other never share a color, and never have the person's own.
    func color(at place: Int, besides person: Person) -> Color {
        let colors = Household.palette.filter { $0 != person.color }
        return Color(hex: colors[place % colors.count])
    }
    func color(of name: String, besides person: Person) -> Color {
        friends.firstIndex { $0.name == name }.map { color(at: $0, besides: person) } ?? Color(uiColor: .systemGray2)
    }
}

private extension GymFriends.Reaction {
    var word: String { switch emoji { case "💪": "Strong"; case "🔥": "Fire"; case "🏆": "Champion"; default: "Cheer" } }
}

private extension GymFriends.Post {
    /// Beside the name: what this is, and when.
    var when: String {
        let did = switch kind { case .workout: "worked out"; case .ride: "rode"; case .plan: mine ? "shared a workout" : "shares a workout" }
        return Words.joined([did, waiting ? "on its way" : ago(at), app == "Swonal" ? "on Swonal" : nil])
    }
    var facts: String {
        switch kind {
        case .plan:
            guard let moves, !moves.isEmpty else { return words ?? "" }
            return "\(Words.count(moves.count, "movement")): \(moves.joined(separator: ", "))"
        case .ride:
            return Words.joined([Words.minutes(seconds), miles.flatMap { $0 > 0 ? $0.formatted(.number.precision(.fractionLength(1))) + " mi" : nil },
                                 watts.flatMap { $0 > 0 ? "\(Words.number($0)) W" : nil }])
        case .workout:
            return Words.joined([Words.minutes(seconds), pounds.flatMap { $0 > 0 ? Words.pounds($0) : nil }, sets.flatMap { $0 > 0 ? Words.count($0, "set") : nil }])
        }
    }
    var best: String? {
        guard let bests, !bests.isEmpty else { return nil }
        return (bests.count == 1 ? "New best: " : "\(bests.count) new bests: ") + bests.joined(separator: ", ")
    }
}

/// "just now", "40 min ago", "3 h ago", "yesterday", "Tuesday", "Nov 12".
private func ago(_ date: Date, now: Date = Date()) -> String {
    let minutes = Int(now.timeIntervalSince(date) / 60), calendar = Calendar.current
    if minutes < 1 { return "just now" }
    if minutes < 60 { return "\(minutes) min ago" }
    if minutes < 12 * 60 { return "\(minutes / 60) h ago" }
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
    return days == 0 ? "today" : days == 1 ? "yesterday" : date.formatted(days < 7 ? .dateTime.weekday(.wide) : .dateTime.month().day())
}

// MARK: - Adding a friend

private struct AddFriendView: View {
    @Environment(GymStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var isScanning = false
    @State private var changing = Changing()

    var body: some View {
        NavigationStack {
            Form {
                if let page = store.friends {
                    Section {
                        HStack {
                            TextField("npub1…", text: $typed).font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
                                .submitLabel(.go).onSubmit { add(typed) }
                            if typed.isEmpty {
                                PasteButton(payloadType: String.self) { add($0.first ?? "") }.labelStyle(.titleOnly).buttonBorderShape(.capsule)
                            } else {
                                Button("Add") { add(typed) }.fontWeight(.semibold).foregroundStyle(Theme.accent).disabled(changing.isRunning)
                            }
                        }
                        if DataScannerViewController.isSupported {
                            Button("Scan it from their screen", systemImage: "qrcode.viewfinder") { isScanning = true }.foregroundStyle(Theme.accent)
                        }
                    } header: { Text("Their code") } footer: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Your friend finds it on this page of their app, or on their trainer. You can paste the whole message it came in.")
                            changing.line
                        }
                    }
                    if !page.nearby.isEmpty {
                        Section("In this home") {
                            ForEach(page.nearby) { person in
                                HStack {
                                    Text(person.name)
                                    Spacer()
                                    Button("Add") { follow(person.code) }.fontWeight(.semibold).foregroundStyle(Theme.accent).disabled(changing.isRunning)
                                        .accessibilityLabel("Add \(person.name)")
                                }
                            }
                        }
                    }
                    Section {
                        VStack(spacing: 14) {
                            CodeSquare(code: page.code).frame(width: 200, height: 200).padding(12).background(.white, in: .rect(cornerRadius: 20))
                            Text(page.code).font(.footnote.monospaced()).foregroundStyle(.secondary).multilineTextAlignment(.center).textSelection(.enabled)
                            ShareLink(item: "Follow me on \(appName): \(page.code)") { Label("Send my code", systemImage: "square.and.arrow.up") }.glass()
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 8)
                    } header: { Text("Your code") } footer: { Text("Whoever has it sees what you share. It opens nothing else.") }
                }
            }
            .navigationTitle("Add a friend").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .fullScreenCover(isPresented: $isScanning) {
                Scanner { code in isScanning = false; if let code { follow(code) } }.ignoresSafeArea()
                    .overlay(alignment: .topTrailing) { Button("Close") { isScanning = false }.glass().padding(20) }
            }
        }
    }

    private func add(_ text: String) {
        guard let code = FriendCode.find(in: text) else {
            typed = text
            changing.say("There is no friend code in this. A code begins with npub1 and has \(FriendCode.length) letters and numbers.")
            return
        }
        typed = code
        follow(code)
    }
    private func follow(_ code: String) {
        changing.run { try await store.changeFriends { try await $0.follow($1, code: code) }; dismiss() }
    }
}

/// A code as a square to scan.
private struct CodeSquare: View {
    let code: String
    var body: some View {
        if let picture = Self.picture("nostr:" + code) {
            Image(uiImage: picture).interpolation(.none).resizable().accessibilityLabel("Your friend code to scan")
        }
    }
    private static func picture(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        return filter.outputImage.flatMap { CIContext().createCGImage($0, from: $0.extent) }.map { UIImage(cgImage: $0) }
    }
}

/// The camera, until it sees a friend code. Other squares are passed over.
private struct Scanner: UIViewControllerRepresentable {
    let found: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }
    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        if !scanner.isScanning { try? scanner.startScanning() }
    }
    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) { scanner.stopScanning() }

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private var found: ((String?) -> Void)?
        init(found: @escaping (String?) -> Void) { self.found = found }
        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let square) in items {
                guard let code = square.payloadStringValue.flatMap(FriendCode.find) else { continue }
                found?(code)
                found = nil
                return
            }
        }
        /// The camera isn't allowed, or something else has it.
        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) { found?(nil); found = nil }
    }
}

// MARK: - What is shared

private struct SharingView: View {
    @Environment(GymStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var nickname = ""
    @State private var isTurningOff = false
    @State private var changing = Changing()

    var body: some View {
        NavigationStack {
            Form {
                if let page = store.friends {
                    Section {
                        HStack {
                            TextField("Nickname", text: $nickname).textContentType(.nickname).autocorrectionDisabled().submitLabel(.done).onSubmit(rename)
                            if nickname != page.nickname, !nickname.isEmpty { Button("Save", action: rename).fontWeight(.semibold).foregroundStyle(Theme.accent) }
                        }
                        Toggle("Share my workouts", isOn: Binding { page.workouts } set: { change(FriendsSettings(workouts: $0)) })
                        if page.canRide { Toggle("Share my rides", isOn: Binding { page.rides } set: { change(FriendsSettings(rides: $0)) }) }
                    } header: { Text("Your nickname") } footer: {
                        VStack(alignment: .leading, spacing: 6) {
                            changing.line
                            Text(publicWords)
                        }
                    }
                    Section {
                        TakeBackButton(changing: changing).foregroundStyle(Theme.bad)
                        Button("Turn Friends off") { isTurningOff = true }.foregroundStyle(Theme.bad)
                            .confirmationDialog("Nothing more is shared or looked for. Your friends stay on the list for when you turn it on again.", isPresented: $isTurningOff,
                                                titleVisibility: .visible) {
                                Button("Turn it off", role: .destructive) {
                                    changing.run { try await store.changeFriends { try await $0.share($1, FriendsSettings(on: false)) }; dismiss() }
                                }
                            }
                    } footer: { Text("Taking something back asks everybody who has a copy to delete it. A copy that somebody kept stays theirs.") }
                }
            }
            .tint(Theme.good)
            .navigationTitle("What you share").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.tint(Theme.accent) } }
        }
        .onChange(of: store.friends?.nickname, initial: true) { nickname = $1 ?? "" }
    }

    private func rename() { change(FriendsSettings(nickname: nickname)) }
    private func change(_ settings: FriendsSettings) { changing.run { try await store.changeFriends { try await $0.share($1, settings) } } }
}

private struct TakeBackButton: View {
    let changing: Changing
    @Environment(GymStore.self) private var store
    @State private var isAsking = false
    var body: some View {
        Button("Take back everything I shared") { isAsking = true }.disabled(changing.isRunning)
            .confirmationDialog("Everything you shared goes away from the pages of your friends. Your own history keeps it.", isPresented: $isAsking, titleVisibility: .visible) {
                Button("Take it all back", role: .destructive) { changing.run { try await store.changeFriends { try await $0.takeBack($1, post: nil) } } }
            }
    }
}

/// Shares one workout that was built here. It stands under the workout.
struct ShareWorkoutButton: View {
    let workout: GymCustomWorkout
    @Environment(GymStore.self) private var store
    @State private var isAsking = false
    @State private var isShared = false
    @State private var changing = Changing()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(isShared ? "Shared with friends" : "Share with friends", systemImage: isShared ? "checkmark" : "person.2") { isAsking = true }.glass()
                .disabled(isShared || changing.isRunning)
                .confirmationDialog("“\(workout.title)” goes to everybody who follows you, without your weights. It is public, like everything you share.",
                                    isPresented: $isAsking, titleVisibility: .visible) {
                    Button("Share it") {
                        changing.run { try await store.changeFriends { try await $0.share($1, workout: workout.workoutId) }; isShared = true }
                    }
                }
            changing.line
        }
    }
}

/// One change at a time. What went wrong stands where it was tried.
@MainActor @Observable
private final class Changing {
    private(set) var isRunning = false
    private var problem = ""

    func say(_ problem: String) { self.problem = problem }
    func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !isRunning else { return }
        isRunning = true
        problem = ""
        Task {
            defer { isRunning = false }
            do { try await work() } catch is CancellationError {} catch { problem = error.localizedDescription }
        }
    }
    @ViewBuilder var line: some View {
        if !problem.isEmpty { Text(problem).font(.footnote).foregroundStyle(Theme.bad) }
    }
}
