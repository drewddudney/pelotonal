import AVFoundation
import CoreImage.CIFilterBuiltins
import RideCore
import SwiftUI

/// Friends in other homes: what they lifted and rode, and their workouts to try. Off until somebody turns it on. The
/// same page as on the Tonal and in the public phone app (`phone-app/App/FriendsPage.swift` there): what it can do and what
/// it says about sharing are changed together. The public app still has the older look; the gym's look follows there later.
struct FriendsPage: View {
    @ObservedObject var gym: HomeGymStore
    /// A friend's workout that was saved here, opened from its post.
    @State private var opened: GymCustomWorkout?
    var body: some View {
        FriendsOf(open: { opened = $0 }).id(gym.profileKey)
            .environmentObject(gym)
            .navigationTitle("Friends")
            .background(Theme.background.ignoresSafeArea())
            .navigationDestination(item: $opened) { CustomWorkoutView(gym: gym, workout: $0) }
    }
}

/// The page of the person shown. It asks again while it is open, because friends don't wait for a refresh.
private struct FriendsOf: View {
    let open: (GymCustomWorkout) -> Void
    private enum Sheet: Identifiable { case add, code, sharing; var id: Self { self } }
    @EnvironmentObject private var gym: HomeGymStore
    @Environment(\.scenePhase) private var phase
    @State private var problem: HomeGymError?
    @State private var sheet: Sheet?

    var body: some View {
        Group {
            if let page = gym.friends {
                if page.on { FriendsFeed(page: page, problem: problem, open: open, add: { sheet = .add }, code: { sheet = .code }) } else { FriendsStart(page: page) }
            } else {
                ScrollView {
                    Gym.Column {
                        if let problem {
                            Gym.Notice(title: problem.title.heading, detail: problem.friendsWords, mark: .friends, retry: { Task { await look() } }, openTailscale: problem.needsTailscale)
                        } else {
                            FriendsWaiting()
                        }
                    }
                }
            }
        }
        .toolbar {
            if gym.friends?.on == true {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Add a Friend", systemImage: "person.badge.plus") { sheet = .add }.tint(Theme.text)
                    Button("What You Share", systemImage: "slider.horizontal.3") { sheet = .sharing }.tint(Theme.text)
                }
            }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .add: AddFriendView()
            case .code: AddFriendView(side: .mine)
            case .sharing: SharingView()
            }
        }
        .refreshable { await look() }
        .task(id: phase) {
            while phase == .active, !Task.isCancelled {
                await look()
                try? await Task.sleep(for: .seconds(gym.friends?.checking == true ? 3 : 15))
            }
        }
        // A friend's post names its movements; their pictures are in the Tonal's catalog.
        .task { await gym.loadCatalog() }
        // `-demoFriends add|code|sharing` opens one of the sheets (PREVIEW build, simulator screenshots).
        .task { switch Demo.value("demoFriends") { case "add": sheet = .add; case "code": sheet = .code; case "sharing": sheet = .sharing; default: break } }
    }

    private func look() async {
        do { try await gym.lookAtFriends(); problem = nil } catch is CancellationError {} catch { problem = error as? HomeGymError ?? .transport(error) }
    }
}

/// The feed before it is there.
private struct FriendsWaiting: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack(spacing: 18) { ForEach(0..<4, id: \.self) { _ in Circle().fill(Theme.card).frame(width: 64, height: 64) } }
                .shimmering()
                .accessibilityHidden(true)
            Gym.HeroWaiting(label: "Loading your friends")
        }
    }
}

private let publicWords = "What you share is public: anybody on the internet can see it, under your nickname. It says what you did, how long it took, the total and your new bests. The name of your profile, your heart rate and your weights stay at home. The public servers that pass it on see the internet address of your home, as every website does."

// MARK: - A friend's face

/// A friend's letter on their color. Their pictures stay in their own home.
private struct FriendFace: View {
    let name: String
    let color: Color
    var size: CGFloat = 44
    var body: some View {
        Text(PersonInitials.of(name)).font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(.ink(on: color))
            .lineLimit(1).minimumScaleFactor(0.6)
            .frame(width: size, height: size).background(color, in: .circle).accessibilityHidden(true)
    }
}

private extension GymFriends {
    /// Friends next to each other never share a color, and nobody has the person's own or one like it. The Tonal deals the
    /// eight colors out from the same place, so a friend has the same one there.
    func color(at place: Int, besides rider: Rider) -> Color {
        let mine = People.rgb(of: rider), left = PersonColor.swatches.filter { $0.rgb != mine }
        let dealt = (left[4...] + left[..<4]).filter { $0 != PersonColor.swatch(for: mine) }
        return Color(hex: dealt[place % dealt.count].rgb)
    }
    /// Somebody who isn't on the list any more, or not yet, is grey.
    func color(of name: String, besides rider: Rider) -> Color {
        friends.firstIndex { $0.name == name }.map { color(at: $0, besides: rider) } ?? Theme.soft
    }
}

// MARK: - On Home

/// The newest post, on Home.
struct FriendsRow: View {
    let friends: GymFriends
    let rider: Rider
    /// A friend's color steps aside for the person's own, which can change while Home is open.
    @Environment(\.people) private var people
    @RowScale private var scale
    var body: some View {
        let _ = people
        NavigationLink(value: LiftRoute.friends) {
            VStack(alignment: .leading, spacing: Gym.close) {
                // `Gym.SectionHeader` as it looks when it leads somewhere; here the whole of it is the link.
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text("Friends").font(.title2.weight(.semibold)).foregroundStyle(Theme.text)
                    Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Theme.secondary)
                        .alignmentGuide(.firstTextBaseline) { $0[.firstTextBaseline] + $0.height * 0.17 }
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                    if friends.unseen > 0 { Text("\(friends.unseen) new").font(.subheadline).foregroundStyle(Theme.secondary) }
                }
                .frame(minHeight: 32)
                if let post = friends.latest {
                    HStack(spacing: 14) {
                        FriendFace(name: post.name, color: friends.color(of: post.name, besides: rider), size: 42 * scale)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(post.title).font(.body.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(2)
                            Text("\(post.name) \(post.did) · \(post.when)").font(.footnote).foregroundStyle(Theme.secondary).lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if let (figure, unit) = post.figure {
                            Text("\(Text(figure).font(.title3.bold()).foregroundStyle(Theme.text))\(Text(" " + unit).font(.footnote).foregroundStyle(Theme.secondary))")
                                .lineLimit(1).layoutPriority(1)
                        }
                    }
                    .rowShape(rule: false)
                } else {
                    Text(friends.friends.isEmpty ? "Add a friend to see their workouts here." : "What your friends share shows up here.")
                        .font(.subheadline).foregroundStyle(Theme.secondary)
                }
            }
            .multilineTextAlignment(.leading).contentShape(.rect)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.pressable)
    }
}

// MARK: - Off

private struct FriendsStart: View {
    let page: GymFriends
    @EnvironmentObject private var gym: HomeGymStore
    @State private var nickname = ""
    // Nothing is shared unless somebody asks for it here.
    @State private var workouts = false
    @State private var rides = false
    @StateObject private var changing = Changing()

    var body: some View {
        ScrollView {
            Gym.Column(spacing: 28) {
                VStack(spacing: 8) {
                    people.padding(.bottom, 14)
                    Text("Lift with Friends").font(.title.bold()).accessibilityAddTraits(.isHeader)
                    Text("See what your friends in other homes lift and ride, cheer them on, and try their workouts.")
                        .font(.subheadline).foregroundStyle(Theme.secondary)
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
                VStack(spacing: 0) {
                    TextField("Nickname", text: $nickname, prompt: Text("Nickname").foregroundColor(Theme.secondary)).textContentType(.nickname).autocorrectionDisabled().submitLabel(.done)
                        .fieldShape()
                        .padding(.bottom, 8)
                    Toggle("Share My Workouts", isOn: $workouts).rowShape(rule: page.canRide, air: 0, height: 54)
                    if page.canRide { Toggle("Share My Rides", isOn: $rides).rowShape(rule: false, air: 0, height: 54) }
                }
                .font(.body)
                .tint(Theme.accent)
                VStack(alignment: .leading, spacing: 12) {
                    Button {
                        changing.run { try await gym.changeFriends { [nickname, workouts, rides] in
                            try await $0.share(profile: $1, settings: FriendsSettings(on: true, nickname: nickname, workouts: workouts, rides: rides && page.canRide))
                        } }
                    } label: { Text("Turn On").frame(maxWidth: .infinity) }
                        .buttonStyle(.filledPill)
                        .disabled(nickname.trimmingCharacters(in: .whitespaces).isEmpty || changing.isRunning)
                    changing.line()
                    Text(publicWords + " You can also follow friends without sharing anything.").font(.footnote).foregroundStyle(Theme.secondary)
                }
                if page.leftovers {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Some of what you shared before is still out there.").font(.subheadline).foregroundStyle(Theme.secondary)
                        TakeBackButton(changing: changing).buttonStyle(.pill)
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { if nickname.isEmpty { nickname = page.nickname.isEmpty ? Demo.value("demoNickname") ?? "" : page.nickname } }
    }

    /// The person between two who aren't there yet.
    private var people: some View {
        HStack(spacing: -22) {
            somebody(1)
            RiderAvatar(rider: gym.rider, size: 104, ring: false).padding(5).background(Theme.background, in: .circle).zIndex(1)
            somebody(0)
        }
        .accessibilityHidden(true)
    }
    private func somebody(_ place: Int) -> some View {
        let color = page.color(at: place, besides: gym.rider)
        return Image(systemName: "person.fill").font(.system(size: 34)).foregroundStyle(.ink(on: color)).frame(width: 78, height: 78).background(color, in: .circle)
    }
}

// MARK: - The feed

private struct FriendsFeed: View {
    let page: GymFriends
    let problem: HomeGymError?
    let open: (GymCustomWorkout) -> Void
    let add: () -> Void
    let code: () -> Void
    @EnvironmentObject private var gym: HomeGymStore
    @State private var shown = 20
    @State private var friend: GymFriends.Friend?
    /// Friends' workouts that were saved here, by their posts.
    @State private var saved: [String: GymCustomWorkout] = [:]
    @StateObject private var changing = Changing()

    var body: some View {
        ScrollView {
            Gym.Column(spacing: 30) {
                if let problem { Gym.QuietLine(problem) }
                else if !page.problem.isEmpty { Label(page.problem, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.secondary) }
                if !page.friends.isEmpty { faces }
                if page.posts.isEmpty { empty } else {
                    LazyVStack(alignment: .leading, spacing: 48) {
                        ForEach(page.posts.prefix(shown)) { post in
                            PostView(post: post, color: post.mine ? Theme.accent : page.color(of: post.name, besides: gym.rider), saved: $saved[post.id], open: open, changing: changing)
                        }
                    }
                    if page.posts.count > shown { Button("Show Older") { shown += 20 }.buttonStyle(.pill).frame(maxWidth: .infinity) }
                }
            }
        }
        .task(id: page.unseen) { if page.unseen > 0 { await gym.sawFriends() } }
        .sheet(item: $friend) { friend in
            // By id: a newer answer brings the same friend with another `lastAt`.
            FriendView(friend: friend, color: page.friends.firstIndex { $0.id == friend.id }.map { page.color(at: $0, besides: gym.rider) } ?? Theme.soft)
        }
        // `-demoFriend 0` opens that friend (PREVIEW build, simulator screenshots).
        .task { if let place = Demo.value("demoFriend").flatMap(Int.init), page.friends.indices.contains(place) { friend = page.friends[place] } }
    }

    private var faces: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 14) {
                Button(action: code) { face("You") { RiderAvatar(rider: gym.rider, size: 64, ring: false) } }.accessibilityLabel("Your friend code")
                ForEach(Array(page.friends.enumerated()), id: \.element.id) { place, friend in
                    Button { self.friend = friend } label: {
                        face(friend.name) { FriendFace(name: friend.name, color: page.color(at: place, besides: gym.rider), size: 64) }
                    }
                }
            }
            .buttonStyle(.pressable)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .contentMargins(.horizontal, Gym.margin, for: .scrollContent)
        .padding(.horizontal, -Gym.margin)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
    private func face(_ name: String, _ picture: () -> some View) -> some View {
        VStack(spacing: 7) {
            picture()
            Text(name).font(.footnote).foregroundStyle(Theme.text).lineLimit(1)
        }
        .frame(width: 72)
        .contentShape(.rect)
    }

    private var empty: some View {
        let alone = page.friends.isEmpty
        return VStack(spacing: 8) {
            Gym.Mark(.friends, size: 52).foregroundStyle(Theme.secondary).padding(.bottom, 8)
            Text(alone ? "Nobody Here Yet" : "Nothing Yet").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(alone ? "Add a friend, and what they lift and ride shows up here." : "What your friends share shows up here.")
                .font(.subheadline).foregroundStyle(Theme.secondary)
            if alone { Button("Add a Friend", action: add).buttonStyle(.filledPill).padding(.top, 12) }
        }
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity).padding(.vertical, 56)
    }
}

/// One piece of news: who, its picture, what it was, and what one can do about it.
private struct PostView: View {
    let post: GymFriends.Post
    /// The author's.
    let color: Color
    @Binding var saved: GymCustomWorkout?
    let open: (GymCustomWorkout) -> Void
    @ObservedObject var changing: Changing
    @EnvironmentObject private var gym: HomeGymStore
    @Environment(\.dynamicTypeSize) private var type
    @State private var isLeaving = false
    @State private var isLooking = false
    /// Reactions on their way: they show at once.
    @State private var wished: [String: Bool] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            author
            picture
            words
            if post.mine { cheers } else { signs }
            changing.line(at: post.id)
        }
        .sheet(isPresented: $isLooking) {
            PlanView(post: post, color: color, saved: $saved, save: save, open: { isLooking = false; open($0) }, changing: changing)
        }
        // `-demoFriendsPost p2` opens that post's workout, or asks to take it back (PREVIEW build, simulator screenshots).
        .task { if Demo.value("demoFriendsPost") == post.id { if post.mine { isLeaving = true } else { isLooking = true } } }
    }

    private var author: some View {
        HStack(spacing: 12) {
            if post.mine { RiderAvatar(rider: gym.rider, size: 40, ring: false) } else { FriendFace(name: post.name, color: color, size: 40) }
            VStack(alignment: .leading, spacing: 1) {
                Text("\(Text(post.mine ? "You" : post.name).fontWeight(.semibold).foregroundStyle(Theme.text)) \(Text(post.did).foregroundStyle(Theme.soft))").font(.subheadline)
                Text(post.when).font(.footnote).foregroundStyle(Theme.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if post.mine {
                Menu { takeBack } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(Theme.secondary).frame(width: 44, height: 44, alignment: .trailing).contentShape(.rect)
                }
                .accessibilityLabel("Options for \(post.title)")
                .confirmationDialog("Take back “\(post.title)”? It goes away from the pages of your friends. \(post.kind == .plan ? "The workout itself stays yours." : "Your own history keeps it.")",
                                    isPresented: $isLeaving, titleVisibility: .visible) {
                    Button("Take It Back", role: .destructive) { changing.run(at: post.id) { try await gym.changeFriends { try await $0.takeBack(profile: $1, post: post.id) } } }
                }
            }
        }
    }
    private var takeBack: some View { Button("Take It Back…", systemImage: "arrow.uturn.backward", role: .destructive) { isLeaving = true }.tint(Theme.red) }

    /// A ride has our own picture of such a ride. Movements stand on a stage in their author's light. A workout that names
    /// none has its figures instead.
    @ViewBuilder private var picture: some View {
        switch post.kind {
        case .ride: Gym.HeroFrame { RidePicture(RideScene(title: post.title, mode: "")) }
        case .plan:
            Button { isLooking = true } label: { Gym.HeroFrame { stage } }
                .buttonStyle(.pressable)
                .contextMenu { if post.mine { takeBack } else if saved == nil { Button("Save Workout", systemImage: "square.and.arrow.down", action: save) } }
                .accessibilityLabel("Movements of \(post.title)")
        case .workout: if !assets.isEmpty { Gym.HeroFrame { stage } }
        }
    }
    private var assets: [String] { (post.kind == .plan ? post.moves : post.bests)?.compactMap(gym.catalog.picture(of:)) ?? [] }
    private var stage: some View { MovementStage(assets: assets, client: gym.client, light: color) }

    private var words: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(post.title).font(.title2.bold()).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                if post.kind == .workout, assets.isEmpty { Gym.Stats(post.stats).padding(.vertical, 8) }
                else if !post.facts.isEmpty { Text(post.facts).font(.subheadline).foregroundStyle(Theme.secondary) }
                if let best = post.best {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Gym.Mark(.cup, size: 17).foregroundStyle(Theme.gold).alignmentGuide(.firstTextBaseline) { $0.height * 0.82 }
                        Text(best).font(.subheadline.weight(.medium)).foregroundStyle(Theme.soft)
                    }
                    .padding(.top, 2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if post.kind == .plan, !post.mine { keep.fixedSize() }
        }
    }

    @ViewBuilder private var keep: some View {
        if let saved {
            Button("Open") { open(saved) }.buttonStyle(.pill).accessibilityLabel("Saved. Open it")
        } else {
            Button("Save", action: save).buttonStyle(.pill).disabled(changing.isRunning).accessibilityLabel("Save workout")
        }
    }
    private func save() { changing.run(at: post.id) { saved = try await gym.saveFriendsWorkout(post) } }

    /// What friends sent for a post of one's own.
    @ViewBuilder private var cheers: some View {
        let sent = post.reactions.filter { $0.count > 0 }
        if !sent.isEmpty {
            HStack(spacing: 10) {
                HStack(spacing: -8) {
                    ForEach(Array(post.cheers.prefix(4).enumerated()), id: \.offset) { place, name in
                        FriendFace(name: name, color: gym.friends?.color(of: name, besides: gym.rider) ?? Theme.soft, size: 28)
                            .padding(2).background(Theme.background, in: .circle).zIndex(Double(-place))
                    }
                }
                Text(post.cheers.joined(separator: ", ")).foregroundStyle(Theme.soft).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                Text(sent.map { "\($0.emoji) \($0.count)" }.joined(separator: "  ")).foregroundStyle(Theme.secondary).fixedSize()
            }
            .font(.subheadline)
            .accessibilityElement(children: .combine)
        }
    }

    private var signs: some View {
        HStack(spacing: 8) {
            ForEach(post.reactions) { sign in
                let mine = wished[sign.emoji] ?? sign.mine, count = sign.count + (mine == sign.mine ? 0 : mine ? 1 : -1)
                Button { send(sign, on: !mine) } label: {
                    HStack(spacing: 6) {
                        Text(sign.emoji).font(.title3)
                        if count > 0 { Text("\(count)").font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(mine ? Theme.text : Theme.secondary) }
                    }
                    .padding(.horizontal, 14).frame(minWidth: 52, minHeight: 44)
                    .background(mine ? Theme.accent.opacity(0.28) : Theme.card, in: .capsule)
                    .contentShape(.capsule)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("\(mine ? "Take back" : "Send") \(sign.word) to \(post.name)")
                .accessibilityValue("\(count)")
            }
        }
        .animation(.snappy, value: wished)
        .sensoryFeedback(.impact, trigger: wished.values.filter { $0 }.count) { $1 > $0 }
    }

    private func send(_ sign: GymFriends.Reaction, on: Bool) {
        let started = changing.run(at: post.id) {
            defer { wished[sign.emoji] = nil }
            try await gym.changeFriends { try await $0.react(profile: $1, post: post.id, emoji: sign.emoji, on: on) }
        }
        if started { wished[sign.emoji] = on }
    }
}

/// A friend's workout to try: who stands on its stage, all its movements, and the way to keep it.
private struct PlanView: View {
    let post: GymFriends.Post
    let color: Color
    @Binding var saved: GymCustomWorkout?
    let save: () -> Void
    let open: (GymCustomWorkout) -> Void
    @ObservedObject var changing: Changing
    @EnvironmentObject private var gym: HomeGymStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let moves = post.moves ?? []
        NavigationStack {
            ScrollView {
                Gym.Column(spacing: 20) {
                    Gym.Hero(post.title, facts: joined([post.mine ? "From you" : "From \(post.name)", moves.isEmpty ? nil : counted(moves.count, "movement")]), end: .none) {
                        MovementStage(assets: moves.compactMap(gym.catalog.picture(of:)), client: gym.client, light: color)
                    }
                    .titleWhenGone(post.title)
                    if let words = post.words, !words.isEmpty { Text(words).font(.body).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true) }
                    VStack(spacing: 0) {
                        ForEach(Array(moves.enumerated()), id: \.offset) { index, name in
                            MovementLine(name: name, asset: gym.catalog.picture(of: name), client: gym.client, rule: index < moves.count - 1)
                        }
                    }
                }
            }
            .background(Theme.background)
            .barAtBottom {
                if !post.mine {
                    VStack(spacing: 8) {
                        changing.line(at: post.id)
                        if let saved {
                            Button { open(saved) } label: { Label("Saved · Open It", systemImage: "checkmark").frame(maxWidth: .infinity) }.buttonStyle(.filledPill)
                        } else {
                            Button(action: save) { Text(changing.isRunning ? "Saving…" : "Save Workout").frame(maxWidth: .infinity) }.buttonStyle(.filledPill).disabled(changing.isRunning)
                        }
                    }
                    .padding(.horizontal, Gym.margin).padding(.vertical, 10).readableColumn()
                }
            }
            .navigationTitle(post.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Gym.CloseSign { dismiss() } } }
        }
        .sensoryFeedback(.success, trigger: saved?.id) { $1 != nil }
    }
}

/// One friend: what they did last, and the way to stop following them.
private struct FriendView: View {
    let friend: GymFriends.Friend
    let color: Color
    @EnvironmentObject private var gym: HomeGymStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var changing = Changing()
    @State private var isAsking = false

    var body: some View {
        let posts = (gym.friends?.posts ?? []).filter { !$0.mine && $0.name == friend.name }.prefix(12)
        NavigationStack {
            ScrollView {
                Gym.Column(spacing: 26) {
                    VStack(spacing: 4) {
                        FriendFace(name: friend.name, color: color, size: 104).padding(.bottom, 10)
                        Text(friend.name).font(.title.bold()).accessibilityAddTraits(.isHeader)
                        Text(friend.lastAt.map { "Last shared \(ago($0))" } ?? "Nothing shared yet").font(.subheadline).foregroundStyle(Theme.secondary)
                    }
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    .titleWhenGone(friend.name)
                    if !posts.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(posts) { post in
                                Gym.Row(post.lead, post.title, detail: joined([post.did.firstUp, ago(post.at)]), figure: post.figure?.0, unit: post.figure?.1, chevron: false, rule: post.id != posts.last?.id)
                            }
                        }
                    }
                    VStack(spacing: 10) {
                        Button(role: .destructive) { isAsking = true } label: { Text("Remove from Friends").foregroundStyle(Theme.red) }.buttonStyle(.pill).disabled(changing.isRunning)
                            .confirmationDialog("Remove \(friend.name) from friends?", isPresented: $isAsking, titleVisibility: .visible) {
                                Button("Remove from Friends", role: .destructive) {
                                    changing.run { try await gym.changeFriends { try await $0.unfollow(profile: $1, code: friend.code) }; dismiss() }
                                }
                            }
                        changing.line()
                        Text("Their code ends in \(friend.code.suffix(4)).").font(.footnote).foregroundStyle(Theme.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle(friend.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Gym.CloseSign { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        // The feed's pictures would shine through the system's glass and into the words.
        .presentationBackground(Theme.background)
    }
}

private extension GymFriends.Reaction {
    var word: String { switch emoji { case "💪": "Strong"; case "🔥": "Fire"; case "🏆": "Champion"; default: "Cheer" } }
}

private extension GymFriends.Post {
    /// After the name: "Riley rode".
    var did: String { switch kind { case .workout: "worked out"; case .ride: "rode"; case .plan: mine ? "shared a workout" : "shares a workout" } }
    var when: String { joined([waiting ? "On its way" : ago(at).firstUp, app == "Swonal" ? "on Swonal" : nil]) }
    var facts: String {
        switch kind {
        case .plan:
            guard let moves, !moves.isEmpty else { return words ?? "" }
            return counted(moves.count, "movement")
        case .ride:
            return joined([seconds.map { GymFormat.minutes($0) }, miles.flatMap { $0 > 0 ? $0.formatted(.number.precision(.fractionLength(1))) + " mi" : nil },
                           watts.flatMap { $0 > 0 ? "\(GymFormat.number($0)) W" : nil }])
        case .workout:
            return joined([seconds.map { GymFormat.minutes($0) }, pounds.flatMap { $0 > 0 ? GymFormat.pounds($0) : nil }, sets.flatMap { $0 > 0 ? counted($0, "set") : nil }])
        }
    }
    /// A workout's facts as figures, for one without a picture.
    var stats: [Gym.Stat] {
        [seconds.map { .init(value: "\(max(1, Int(($0 / 60).rounded())))", label: "min") },
         pounds.flatMap { $0 > 0 ? .init(value: GymFormat.number($0), label: "lb") : nil },
         sets.flatMap { $0 > 0 ? .init(value: "\($0)", label: $0 == 1 ? "set" : "sets") : nil }].compactMap { $0 }
    }
    /// The one figure that says the most, at the end of a row.
    var figure: (String, String)? {
        if kind == .ride, let miles, miles > 0 { return (miles.formatted(.number.precision(.fractionLength(1))), "mi") }
        if kind == .workout, let pounds, pounds > 0 { return (GymFormat.number(pounds), "lb") }
        return nil
    }
    var lead: Gym.Lead { kind == .ride ? .ride(RideScene(title: title, mode: "")) : .mark(.lift) }
    var best: String? {
        guard let bests, !bests.isEmpty else { return nil }
        return (bests.count == 1 ? "New best: " : "\(bests.count) new bests: ") + bests.joined(separator: ", ")
    }
}

private func joined(_ parts: [String?]) -> String { parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }
private func counted(_ count: Int, _ thing: String) -> String { "\(count) \(thing)\(count == 1 ? "" : "s")" }
private extension String { var firstUp: String { prefix(1).uppercased() + dropFirst() } }

private extension View {
    /// A button over the camera's picture: Liquid Glass, and the system's own ground before it.
    @ViewBuilder func overCamera() -> some View {
        if #available(iOS 26.0, *) { buttonStyle(.glass) } else { buttonStyle(.bordered) }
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
    enum Side { case theirs, mine }
    @State var side = Side.theirs
    @EnvironmentObject private var gym: HomeGymStore
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var isScanning = false
    @State private var isCopied = false
    @StateObject private var changing = Changing()

    var body: some View {
        NavigationStack {
            ScrollView {
                Gym.Column(spacing: 28) {
                    if let page = gym.friends {
                        switch side {
                        case .theirs: theirs(page)
                        case .mine: mine(page)
                        }
                    }
                }
                .padding(.top, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.background)
            .navigationTitle("Add a Friend").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Gym.CloseSign { dismiss() } }
                ToolbarItem(placement: .principal) { Gym.Segments(options: [(Side.theirs, "Their Code"), (Side.mine, "My Code")], selection: $side) }
            }
            .fullScreenCover(isPresented: $isScanning) {
                // Other squares are passed over.
                QRScannerView { found in if isScanning, let code = FriendCode.find(in: found) { isScanning = false; follow(code) } }.ignoresSafeArea()
                    .overlay(alignment: .topTrailing) { Button("Close") { isScanning = false }.overCamera().padding(20) }
            }
        }
    }

    // MARK: Theirs

    @ViewBuilder private func theirs(_ page: GymFriends) -> some View {
        // `-demoCamera`: the simulator has none, but the page with one is the usual one.
        if QRScannerView.hasCamera || Demo.flag("-demoCamera") {
            Button(action: scan) {
                VStack(spacing: 16) {
                    Gym.HeroFrame {
                        Gym.Light(strength: 0.24)
                        Image(systemName: "qrcode.viewfinder").font(.system(size: 84, weight: .light)).foregroundStyle(Theme.text)
                    }
                    VStack(spacing: 4) {
                        Text("Scan Their Code").font(.title2.bold()).foregroundStyle(Theme.text)
                        Text("It’s on this page of their app, or on their Tonal.").font(.subheadline).foregroundStyle(Theme.secondary)
                    }
                }
                .multilineTextAlignment(.center).frame(maxWidth: .infinity).contentShape(.rect)
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.pressable)
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                TextField("Their code", text: $typed, prompt: Text("npub1…").foregroundColor(Theme.secondary)).font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.go).onSubmit { add(typed) }
                if typed.isEmpty {
                    PasteButton(payloadType: String.self) { add($0.first ?? "") }.labelStyle(.titleOnly).buttonBorderShape(.capsule).tint(Theme.unlit)
                } else {
                    Button { add(typed) } label: { Text("Add").fontWeight(.semibold).foregroundStyle(Theme.accent).frame(minWidth: 44, minHeight: 44).contentShape(.rect) }
                        .buttonStyle(.plain).disabled(changing.isRunning)
                }
            }
            .padding(.trailing, -8)
            .fieldShape()
            changing.line()
            Text("You can paste the whole message it came in.").font(.footnote).foregroundStyle(Theme.secondary)
        }
        if !page.nearby.isEmpty {
            VStack(alignment: .leading, spacing: Gym.close) {
                Gym.SectionHeader(title: "In This Home")
                ForEach(page.nearby) { person in
                    HStack(spacing: 14) {
                        NearbyFace(name: person.name, size: 42)
                        Text(person.name).font(.body.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
                        Button("Add") { follow(person.code, at: person.code) }.buttonStyle(.pill).disabled(changing.isRunning).accessibilityLabel("Add \(person.name)")
                    }
                    .rowShape(rule: false)
                    changing.line(at: person.code)
                }
            }
        }
    }

    // MARK: One's own

    private func mine(_ page: GymFriends) -> some View {
        VStack(spacing: 24) {
            CodeSquare(code: page.code).padding(18).frame(width: 272, height: 272).background(.white, in: .rect(cornerRadius: 28, style: .continuous))
            VStack(spacing: 6) {
                Text(page.nickname).font(.title2.bold())
                Text("Whoever has your code sees what you share. It opens nothing else.").font(.subheadline).foregroundStyle(Theme.secondary)
            }
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 12) {
                ShareLink(item: "Follow me on Pelotonal: \(page.code)") { Label("Send My Code", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }.buttonStyle(.filledPill)
                Button { UIPasteboard.general.string = page.code; isCopied = true } label: {
                    Label(isCopied ? "Copied" : "Copy", systemImage: isCopied ? "checkmark" : "doc.on.doc").frame(maxWidth: .infinity)
                }
                .buttonStyle(.pill)
                .sensoryFeedback(.success, trigger: isCopied) { $1 }
            }
            // In two halves: where the system breaks a long word it adds a hyphen, which is no part of the code.
            Text(String(page.code.prefix(32)) + "\n" + page.code.dropFirst(32)).font(.footnote.monospaced()).foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.5).accessibilityLabel("Your code ends in \(page.code.suffix(4))")
        }
        .frame(maxWidth: .infinity)
    }

    private func scan() {
        Task {
            if await AVCaptureDevice.requestAccess(for: .video) { isScanning = true }
            else { changing.say("Pelotonal may not use the camera. Allow it in the Settings app, or paste the code.") }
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
    private func follow(_ code: String, at place: String = "") {
        changing.run(at: place) { try await gym.changeFriends { try await $0.follow(profile: $1, code: code) }; dismiss() }
    }
}

/// Somebody of this home: their picture when the app knows them by that name.
private struct NearbyFace: View {
    let name: String
    let size: CGFloat
    @EnvironmentObject private var gym: HomeGymStore
    var body: some View {
        if let rider = gym.members.first(where: { $0.name == name }) { RiderAvatar(rider: rider, size: size, ring: false) }
        else { FriendFace(name: name, color: Theme.soft, size: size) }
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

// MARK: - What is shared

private struct SharingView: View {
    @EnvironmentObject private var gym: HomeGymStore
    @Environment(\.dismiss) private var dismiss
    @State private var nickname = ""
    @State private var isTurningOff = false
    @StateObject private var changing = Changing()

    var body: some View {
        NavigationStack {
            Form {
                if let page = gym.friends {
                    Section {
                        HStack {
                            TextField("Nickname", text: $nickname).textContentType(.nickname).autocorrectionDisabled().submitLabel(.done).onSubmit(rename)
                            if nickname != page.nickname, !nickname.isEmpty { Button("Save", action: rename).fontWeight(.semibold).foregroundStyle(Theme.accent) }
                        }
                        Toggle("Share My Workouts", isOn: Binding { page.workouts } set: { change(FriendsSettings(workouts: $0)) })
                        if page.canRide { Toggle("Share My Rides", isOn: Binding { page.rides } set: { change(FriendsSettings(rides: $0)) }) }
                    } header: { Text("Your Nickname") } footer: {
                        VStack(alignment: .leading, spacing: 6) {
                            changing.line()
                            Text(publicWords)
                        }
                    }
                    Section {
                        TakeBackButton(changing: changing).foregroundStyle(Theme.red)
                        Button("Turn Friends Off") { isTurningOff = true }.foregroundStyle(Theme.red)
                            .confirmationDialog("Nothing more is shared or looked for. Your friends stay on the list for when you turn it on again.", isPresented: $isTurningOff,
                                                titleVisibility: .visible) {
                                Button("Turn It Off", role: .destructive) {
                                    changing.run { try await gym.changeFriends { try await $0.share(profile: $1, settings: FriendsSettings(on: false)) }; dismiss() }
                                }
                            }
                    } footer: { Text("Taking something back asks everybody who has a copy to delete it. A copy that somebody kept stays theirs.") }
                }
            }
            .gymForm()
            .tint(Theme.accent)
            .navigationTitle("What You Share").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .onChange(of: gym.friends?.nickname, initial: true) { nickname = $1 ?? "" }
    }

    private func rename() { change(FriendsSettings(nickname: nickname)) }
    private func change(_ settings: FriendsSettings) { changing.run { try await gym.changeFriends { try await $0.share(profile: $1, settings: settings) } } }
}

private struct TakeBackButton: View {
    @ObservedObject var changing: Changing
    @EnvironmentObject private var gym: HomeGymStore
    @State private var isAsking = false
    var body: some View {
        Button { isAsking = true } label: { Text("Take Back Everything I Shared").lineLimit(3) }.disabled(changing.isRunning)
            .confirmationDialog("Everything you shared goes away from the pages of your friends. Your own history keeps it.", isPresented: $isAsking, titleVisibility: .visible) {
                Button("Take It All Back", role: .destructive) { changing.run { try await gym.changeFriends { try await $0.takeBack(profile: $1, post: nil) } } }
            }
    }
}

/// Shares one workout that was built here. It stands under the workout.
struct ShareWorkoutButton: View {
    @ObservedObject var gym: HomeGymStore
    let workout: GymCustomWorkout
    @State private var isAsking = false
    @State private var isShared = false
    @StateObject private var changing = Changing()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(isShared ? "Shared with Friends" : "Share with Friends", systemImage: isShared ? "checkmark" : "person.2") { isAsking = true }.buttonStyle(.pill)
                .disabled(isShared || changing.isRunning)
                .confirmationDialog("“\(workout.title)” goes to everybody who follows you, without your weights. It is public, like everything you share.",
                                    isPresented: $isAsking, titleVisibility: .visible) {
                    Button("Share It") {
                        changing.run { try await gym.changeFriends { try await $0.share(profile: $1, workout: workout.workoutId) }; isShared = true }
                    }
                }
                .sensoryFeedback(.success, trigger: isShared) { $1 }
            changing.line()
        }
    }
}

/// One change at a time. What went wrong stands where it was tried.
@MainActor private final class Changing: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private var problem: (place: String, words: String)?

    func say(_ words: String) { problem = ("", words) }
    /// Whether it began: not while another change is on its way.
    @discardableResult
    func run(at place: String = "", _ work: @escaping @MainActor () async throws -> Void) -> Bool {
        guard !isRunning else { return false }
        isRunning = true
        problem = nil
        Task {
            defer { isRunning = false }
            do { try await work() } catch is CancellationError {} catch { problem = (place, (error as? HomeGymError)?.friendsChangeWords ?? error.localizedDescription) }
        }
        return true
    }
    @ViewBuilder func line(at place: String = "") -> some View {
        if let problem, problem.place == place {
            Text(problem.words).font(.footnote).foregroundStyle(Theme.red).fixedSize(horizontal: false, vertical: true)
        }
    }
}
