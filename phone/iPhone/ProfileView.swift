import SwiftUI
import UIKit
import PhotosUI
import RideCore

/// Profile: who you are in the gym (your picture and your color, the same on every machine), the gym itself, and what the
/// app is connected to, each with its state. Results live in their tabs.
struct ProfileView: View {
    @EnvironmentObject private var store: PhoneStore
    @ObservedObject var cloud: HouseholdCloud
    @ObservedObject var health: HealthSync
    @ObservedObject var tonalHealth: TonalHealthSync
    @ObservedObject var notifications: RideNotifications
    @ObservedObject var gym: HomeGymStore
    @ObservedObject var earned: EarnedTimeStore = .shared
    /// Opens "Who’s this?".
    var switchProfile: () -> Void = {}
    /// Opens the Screen Time tab.
    var openTime: () -> Void = {}
    @State private var path: [Route] = []
    @State private var demoed = false
    @ObservedObject private var photos = RiderPhotos.shared
    @StateObject private var photoFlow = PhotoFlow()
    @StateObject private var machines = MachineList()
    @Namespace private var space
    private var me: Rider { store.rider }
    private var now: Date { Date() }

    enum Route: Hashable { case friends, watch, notifications, photos, health, server, partner, about, machine(String), ride(String) }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                Gym.Column {
                    identity
                    MyGymView(gym: gym, cloud: cloud, list: machines, watch: watchLine, space: space) { path.append(.machine($0)) }
                    settings
                }
            }
            .defaultScrollAnchor(Demo.anchor)
            .background(Theme.background)
            .navigationTitle("Profile").navigationBarTitleDisplayMode(.inline)
            .coachStar()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Switch", action: switchProfile).tint(Theme.text)
                        .accessibilityLabel("Switch profile")
                        .accessibilityHint("Opens “Who’s this?” The app shows only the profile you pick.")
                }
            }
            .refreshable {
                async let rides: () = cloud.refresh()
                await gym.refresh()
                await machines.load(gym)
                await rides
                await health.sync(rides: cloud.rides, owner: me)
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .friends: FriendsPage(gym: gym)
                case .watch: WatchSettingsView(cloud: cloud).zoomTarget("watch", in: space)
                case .notifications: NotificationSettingsView(notifications: notifications, me: me)
                case .photos: HouseholdPhotosView(cloud: cloud, gym: gym, flow: photoFlow)
                case .health: HealthSettingsView(cloud: cloud, health: health, tonalHealth: tonalHealth, gym: gym)
                case .server: GymServerView(gym: gym, list: machines)
                case .partner: PartnerCodeView(earned: earned)
                case .about: AboutView(cloud: cloud, gym: gym)
                case .machine(let id): MachineView(gym: gym, cloud: cloud, list: machines, machine: id).zoomTarget(id, in: space)
                case .ride(let id):
                    if let ride = cloud.rides.first(where: { $0.id == id }) {
                        RideDetailView(ride: ride, rides: cloud.rides, settings: cloud.settings)
                    }
                }
            }
            .photoFlow(photoFlow)
            // One sheet for the whole stack: a change that weakens the app lock waits here for the partner's code.
            .approvalSheet(earned)
            // A photo chosen while iCloud couldn't take it tries again whenever Profile opens.
            .task { if photos.hasPending { await photos.sync() } }
            .task { await demo() }
            .task { if gym.me == nil && gym.error == nil { await gym.refresh() } }
        }
    }

    // MARK: Who

    private var identity: some View {
        VStack(spacing: 0) {
            PhotoMenu(rider: me, flow: photoFlow, allowed: gym.canChangePicture(me)) {
                Face(rider: me, size: 128, busy: photoFlow.importing == me, camera: gym.canChangePicture(me))
            }
            // A new color fills the page's top at once.
            .background { PersonLight(color: Theme.accent, size: 460).opacity(0.75) }
            Text(me.name).font(.largeTitle.bold()).lineLimit(2).minimumScaleFactor(0.6).multilineTextAlignment(.center)
                .padding(.top, 14)
                .titleWhenGone(me.name)
                .accessibilityAddTraits(.isHeader)
            if store.watchOwner == me {
                HStack(spacing: 4) {
                    Gym.Mark(.watch, size: 17)
                    Text("Watch wearer")
                }
                .font(.subheadline).foregroundStyle(Theme.secondary)
            }
            if let note = photos.note(on: me) {
                Text(note).font(.footnote).foregroundStyle(Theme.secondary).multilineTextAlignment(.center).padding(.top, 6)
            }
            ColorChooser(gym: gym, rider: me).padding(.top, 18)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: What the app is connected to

    private var settings: some View {
        VStack(alignment: .leading, spacing: Gym.close) {
            Gym.SectionHeader(title: "Settings")
            VStack(spacing: 0) {
                row(.health, .heart, "Apple Health", cloud.sample ? notHere : health.enabled || tonalHealth.enabled ? "On" : "Off", busy: tonalHealth.busy)
                if gym.hasFriends { row(.friends, .friends, "Friends", friendsWord) }
                row(.notifications, .bell, "Notifications", notificationSummary, busy: notifications.working)
                row(.photos, .photo, "Household Photos", photoSummary, busy: photoFlow.importing != nil)
                // Earned app time: the lock needs Apple's Family Controls entitlement, so only the lock build has it. The
                // partner code needs nothing special and is in every build.
                if EarnedTimeStore.hasLock {
                    Button(action: openTime) { Gym.Row(.sign(.time), "Earned Time", words: earnedSummary) }.buttonStyle(.row)
                }
                if earned.pairingOwner(in: store).hasPartner {
                    row(.partner, .key, "Partner Code", earned.pairing.map { "Paired with \($0.owner.partner.name)" } ?? "Not paired")
                }
                row(.server, .server, "Gym Server", gym.isDemo ? "Demo" : gym.error != nil ? "Check connection" : gym.me != nil ? "Connected" : "Checking…", busy: gym.loading)
                row(.about, .about, "About", cloud.loading ? "Syncing…" : "Version \(AboutView.version)", rule: false)
            }
        }
    }

    private var notHere: String { cloud.isPreview ? "Not in preview" : "Not in the demo" }

    private func row(_ route: Route, _ mark: GymMark, _ title: String, _ state: String, busy: Bool = false, rule: Bool = true) -> some View {
        NavigationLink(value: route) { Gym.Row(.sign(mark), title, words: state, rule: rule, busy: busy) }.buttonStyle(.row)
    }

    private var earnedSummary: String {
        guard let ledger = earned.ledger else { return "Not set up" }
        if let use = ledger.useLeft(at: now) { return "Open · \(EarnedTime.minutesText(use + 59))" }
        if ledger.isOpen(at: now) { return "Open · \(EarnedTime.minutesText(ledger.remaining(at: now) + 59))" }
        return earned.isOn ? "\(EarnedTime.minutesText(ledger.balance)) banked" : "Lock off"
    }

    private var friendsWord: String {
        guard let friends = gym.friends else { return "" }
        return !friends.on ? "Off" : friends.unseen > 0 ? "\(friends.unseen) new" : "On"
    }

    /// "Alex’s · Connected"
    private var watchLine: String {
        guard let wearer = store.watchOwner else { return store.isDemo ? "Not in the demo" : "Choose who wears it" }
        return cloud.sample ? "\(wearer.name)’s" : "\(wearer.name)’s · \(watchSummary)"
    }

    private var watchSummary: String {
        switch store.connection {
        case "Watch connected": return "Connected"
        case "Pair an Apple Watch to this iPhone": return "Not paired"
        case "Install Pelotonal on your watch", "Install Ride Companion on your watch": return "App not installed"
        case "Checking paired watch": return "Checking…"
        case "Watch out of reach": return "Out of reach"
        default: return "Paired"
        }
    }

    private var notificationSummary: String {
        guard notifications.supportsBikePush else { return notifications.permissionDenied ? "Off in Settings" : "Watch summaries" }
        let on = notifications.enabled
        if notifications.permissionDenied && !on.isEmpty { return "Off in Settings" }
        if on.isEmpty { return "Off" }
        if on.count == RideNotifications.Kind.allCases.count { return "All" }
        return "\(on.count) on"
    }

    private var photoSummary: String {
        let set = store.members.filter { photos.hasPhoto($0) }.map(\.name)
        return set.isEmpty ? "None" : set.joined(separator: ", ")
    }

    // MARK: Preview-build demo switches (simulator screenshots only)

    /// `-demoPush watch|notifications|photos|health|about|partner|best` opens a page, `-demoPush machine -demoMachine ID` a
    /// machine's; `-demoPhoto crop` opens the crop sheet on a labeled sample portrait, `-demoPhoto choose` takes it at once.
    /// (Screen Time's pages open from that tab: `-demoTab time -demoPush rates`. `-demoAdd`: see AddMachineSheet.)
    private func demo() async {
        // Once: this page comes back when the one it opened closes.
        guard !demoed, Demo.value("demoTab") == "profile" else { return }
        demoed = true
        switch Demo.value("demoPush") {
        case "friends":
            for _ in 0..<40 where !gym.hasFriends { try? await Task.sleep(for: .milliseconds(250)) }
            path = [.friends]
        case "watch": path = [.watch]
        case "notifications": path = [.notifications]
        case "photos": path = [.photos]
        case "health": path = [.health]
        case "about": path = [.about]
        case "tonal": path = [.server]
        case "partner": path = [.partner]
        case "machine": path = [.machine(Demo.value("demoMachine") ?? "m41b")]
        case "best":
            if let id = RiderTotals.of(me, rides: cloud.rides, now: now).farthest?.id { path = [.ride(id)] }
        default: break
        }
        #if PREVIEW
        guard let photo = Demo.value("demoPhoto") else { return }
        try? await Task.sleep(for: .milliseconds(700))
        let rider = Demo.value("demoPhotoRider").flatMap(Rider.init(rawValue:)) ?? me
        let sample = RiderPhotos.samplePortrait(rider, side: 1200, aspect: 1.5)
        if photo == "crop" { photoFlow.cropRequest = PhotoCropRequest(rider: rider, image: sample) }
        if photo == "choose", let jpeg = sample.jpegData(compressionQuality: 0.9).flatMap(PersonPicture.fitting) { photos.set(jpeg, for: rider) }
        if photo == "remove" { photos.remove(rider) }
        #endif
    }
}

/// A person's picture as the way to change it: large, with a small camera on its edge.
private struct Face: View {
    let rider: Rider
    let size: CGFloat
    var busy = false
    var camera = true

    var body: some View {
        RiderAvatar(rider: rider, size: size, ring: false)
            .overlay { if busy { ProgressView().tint(.white) } }
            .overlay(alignment: .bottomTrailing) {
                if camera {
                    Gym.Mark(.camera, size: size * 0.17, grows: false).foregroundStyle(Theme.text)
                        .frame(width: size * 0.28, height: size * 0.28).background(Theme.sheet, in: .circle)
                        // Cut out of the picture, so that it stands clear on any of them.
                        .padding(3).background(Theme.background, in: .circle)
                        .offset(x: 3, y: 3)
                }
            }
    }
}

// MARK: - Photos

/// Choosing a rider's photo: the picker, loading the picked image, and the crop sheet. Shared by Profile's face and
/// the Household Photos page.
@MainActor
final class PhotoFlow: ObservableObject {
    @Published var rider: Rider = .unassigned
    @Published var picking = false
    @Published var picked: PhotosPickerItem?
    @Published var importing: Rider?
    @Published var cropRequest: PhotoCropRequest?
    @Published var error: String?

    func choose(for rider: Rider) {
        self.rider = rider
        picking = true
    }

    /// Loads the picked photo off the main thread, shrinks it to at most 2048 pixels upright, and opens the crop sheet.
    func importPicked() async {
        guard let item = picked else { return }
        picked = nil
        let rider = self.rider
        importing = rider
        defer { importing = nil }
        let data = try? await item.loadTransferable(type: Data.self)
        let image = await Task.detached(priority: .userInitiated) { data.flatMap { PhotoImport.image(from: $0) } }.value
        guard let image else {
            error = "Couldn’t open that photo. Try another one."
            return
        }
        cropRequest = PhotoCropRequest(rider: rider, image: image)
    }
}

extension View {
    /// The photo picker and the crop sheet for `flow`.
    func photoFlow(_ flow: PhotoFlow) -> some View { modifier(PhotoFlowModifier(flow: flow)) }
}

private struct PhotoFlowModifier: ViewModifier {
    @ObservedObject var flow: PhotoFlow
    @EnvironmentObject private var store: PhoneStore
    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $flow.picking, selection: $flow.picked, matching: .images)
            .onChange(of: flow.picked) { _, item in
                guard item != nil else { return }
                Task { await flow.importPicked() }
            }
            .onChange(of: flow.error) { _, error in
                guard let error else { return }
                store.error = error
                flow.error = nil
            }
            .fullScreenCover(item: $flow.cropRequest) { request in
                PhotoCropSheet(request: request) { jpeg in RiderPhotos.shared.set(jpeg, for: request.rider) }
            }
    }
}

/// Tapping a face: choose a photo, or go back to the letters. Only the face where this phone may not change it.
struct PhotoMenu<Label: View>: View {
    let rider: Rider
    @ObservedObject var flow: PhotoFlow
    var allowed = true
    /// Gives the person another color, where there are no dots for it on the page.
    var color: ((UInt32) -> Void)?
    @ViewBuilder var label: Label
    @ObservedObject private var photos = RiderPhotos.shared
    var body: some View {
        if allowed {
            Menu {
                Group {
                    Section("\(rider.name)’s picture") {
                        Button("Choose Photo", systemImage: "photo.on.rectangle") { flow.choose(for: rider) }
                        if photos.hasPhoto(rider) {
                            Button("Remove Photo", systemImage: "trash", role: .destructive) { photos.remove(rider) }
                        }
                    }
                    if let color { ColorMenu(rider: rider, choose: color) }
                }
                // White signs, a red one for what is lost: the person's color is for what is next.
                .tint(nil)
            } label: {
                label
            }
            .menuStyle(.button)
            .buttonStyle(.pressable)
            .disabled(flow.importing != nil)
            .accessibilityLabel("\(rider.name)’s picture")
            .accessibilityValue(photos.hasPhoto(rider) ? "Photo set" : "No photo, showing letters")
            .accessibilityHint("Choose or remove a photo")
        } else {
            label.accessibilityElement(children: .combine)
        }
    }
}

/// The eight colors as a menu of their own.
private struct ColorMenu: View {
    let rider: Rider
    let choose: (UInt32) -> Void
    var body: some View {
        let chosen = PersonColor.swatch(for: People.rgb(of: rider))
        Menu("Color", systemImage: "paintpalette") {
            Picker("Color", selection: Binding(get: { chosen?.name ?? "" }, set: { name in
                if name != chosen?.name, let swatch = PersonColor.swatches.first(where: { $0.name == name }) { choose(swatch.rgb) }
            })) {
                ForEach(PersonColor.swatches, id: \.name) { swatch in
                    // A menu draws every sign in its own color, unless the picture brings one.
                    if let dot = UIImage(systemName: "circle.fill")?.withTintColor(UIColor(rgb: swatch.rgb), renderingMode: .alwaysOriginal) {
                        Label { Text(swatch.name) } icon: { Image(uiImage: dot) }.tag(swatch.name)
                    }
                }
            }
        }
    }
}

// MARK: - Sub-pages

/// The top of a page of settings, as the system's own have it: a mark on its light, what this is, and one sentence at most.
/// The bar has the title once this has scrolled away.
struct SettingsHead: View {
    let mark: GymMark
    let title: String
    var line: String?
    var color = Color(hex: 0x8E8E96)
    var lit = false

    var body: some View {
        VStack(spacing: 14) {
            Gym.Light(color: color, strength: 0.55).frame(width: 96, height: 96)
                .clipShape(.rect(cornerRadius: 26, style: .continuous))
                .overlay { Gym.Mark(mark, size: 50, grows: false).foregroundStyle(.white) }
                .accessibilityHidden(true)
            VStack(spacing: 5) {
                Text(title).font(.title.bold()).titleWhenGone(title).accessibilityAddTraits(.isHeader)
                if let line, !line.isEmpty { MachineLine(line: line, lit: lit) }
            }
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
    }
}

/// A Form toggle with a second line.
private struct DetailToggle: View {
    let title: String
    var subtitle: String?
    @Binding var isOn: Bool
    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let subtitle { Text(subtitle).font(.footnote).foregroundStyle(Theme.secondary).contentTransition(.opacity) }
            }
        }
    }
}

/// The Apple Watch, as large as the gym's other machines: whose it is, and whether it starts by itself. Who wears it has
/// nothing to do with whose profile the phone shows.
struct WatchSettingsView: View {
    @ObservedObject var cloud: HouseholdCloud
    @EnvironmentObject private var store: PhoneStore
    @ObservedObject private var watchStart = WatchWorkoutStarter.shared

    var body: some View {
        Form {
            Section {
                VStack(spacing: 26) {
                    Gym.MachineArt(kind: .watch)
                    VStack(spacing: 5) {
                        Text("Apple Watch").font(.title.bold()).titleWhenGone("Apple Watch").accessibilityAddTraits(.isHeader)
                        MachineLine(line: store.isDemo ? "Not in the demo" : cloud.sample ? "Preview" : store.connection, lit: store.connection == "Watch connected")
                    }
                    .multilineTextAlignment(.center)
                    wearers
                }
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
            }
            Section {
                Toggle("Start Workouts Automatically", isOn: $watchStart.enabled).disabled(cloud.sample)
                if !cloud.sample && watchStart.needsPermission {
                    Button("Allow Workouts in Apple Health") { Task { await watchStart.authorize() } }
                }
                if let owner = store.watchOwner, watchStart.enabled {
                    device("Peloton", .ride, owner.bikeSlot == nil ? "No bike assignment" : cloud.sample ? "Assigned" : watchStart.bikeStatus)
                    device("Tonal", .lift, !cloud.sample ? watchStart.tonalStatus : owner.tonalSlot == nil ? "From gym while open" : "Assigned")
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(store.isDemo ? "Connect your own gym to use it with your Watch." : cloud.sample ? "Preview · Nothing is recorded." : watchStart.status)
                    if watchStart.enabled, let owner = store.watchOwner {
                        if owner.bikeSlot == nil { Text("For rides, your gym’s server has to give this profile a place on the bike.") }
                        Text(owner.tonalSlot == nil ? "For lifts, keep Pelotonal open on this iPhone." : "Pelotonal opens on your Watch when your lift starts. Don’t swipe the app away on this phone, or it can’t hear the Tonal. You can always open it on the Watch yourself.")
                    }
                }
            }
            Section {
                Button("Sync Watch Workouts") { store.requestHistory() }.disabled(cloud.sample)
                if watchStart.needsPermission {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
            } footer: {
                Text("Open Pelotonal on your Watch once to allow Health and Bluetooth.")
            }
        }
        .gymForm(top: 6)
        .navigationTitle("Apple Watch")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { watchStart.refreshStatus() }
    }

    /// Only this person's workouts can start the Watch.
    private var wearers: some View {
        VStack(spacing: 14) {
            Text("Who wears it?").font(.headline).accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 22) { faces }
                ScrollView(.horizontal) { HStack(alignment: .top, spacing: 22) { faces }.padding(4) }.scrollIndicators(.hidden)
            }
        }
        .sensoryFeedback(.selection, trigger: store.watchOwner?.id)
    }

    private var faces: some View {
        ForEach(store.members) { member in
            let chosen = member == store.watchOwner
            Button { store.assignWatch(to: member) } label: {
                VStack(spacing: 8) {
                    RiderAvatar(rider: member, size: 68, ring: false).padding(5)
                        .overlay { if chosen { Circle().strokeBorder(Theme.text, lineWidth: 2.5) } }
                    Text(member.name).font(.subheadline.weight(chosen ? .semibold : .regular)).foregroundStyle(chosen ? Theme.text : Theme.secondary)
                        .lineLimit(1)
                }
                .frame(minWidth: 78)
            }
            .buttonStyle(.pressable)
            .disabled(cloud.sample)
            .accessibilityLabel(member.name)
            .accessibilityAddTraits(chosen ? .isSelected : [])
        }
    }

    private func device(_ title: String, _ mark: GymMark, _ state: String) -> some View {
        LabeledContent {
            Text(state).font(.subheadline).multilineTextAlignment(.trailing)
        } label: {
            HStack(spacing: 12) {
                Gym.Mark(mark, size: 24)
                Text(title)
            }
            .foregroundStyle(Theme.text)
        }
    }
}

/// Apple Health: this phone owner's Tonal lifts (strength workouts) and bike rides (indoor cycling). Each is tied to the
/// profile it was turned on for, so switching profile never writes someone else's workouts into this phone's Health.
struct HealthSettingsView: View {
    @ObservedObject var cloud: HouseholdCloud
    @ObservedObject var health: HealthSync
    @ObservedObject var tonalHealth: TonalHealthSync
    @ObservedObject var gym: HomeGymStore
    @ObservedObject private var calories = CalorieShare.shared
    @EnvironmentObject private var store: PhoneStore
    @State private var confirmRemove = false
    @State private var confirmRemoveAll = false
    @State private var removing = false
    @State private var removed: String?
    /// Whose calories this iPhone's Health holds: whoever wears its Watch.
    private var wearer: Rider { calories.owner ?? store.watchOwner ?? store.rider }
    private var notHere: String? { cloud.sample ? store.isDemo ? "Not available in the demo" : "Not available in the preview build" : nil }
    var body: some View {
        Form {
            Section { SettingsHead(mark: .heart, title: "Apple Health", color: Theme.heart) }
            Section {
                DetailToggle(title: "Save Tonal Lifts",
                             subtitle: notHere ?? (tonalHealth.enabled || tonalHealth.busy ? tonalHealth.status : "Off"),
                             isOn: Binding(get: { tonalHealth.enabled }, set: { on in
                                 if on { Task { await tonalHealth.turnOn(owner: store.rider, client: gym.client) } } else { tonalHealth.turnOff() }
                             }))
                    .disabled(cloud.sample || (tonalHealth.busy && !tonalHealth.enabled))
                if let progress = tonalHealth.progress, progress.of > 0 {
                    ProgressView(value: Double(progress.done), total: Double(progress.of))
                        .accessibilityLabel("Saved \(progress.done) of \(progress.of) lifts")
                }
                DetailToggle(title: "Save Bike Rides",
                             subtitle: notHere ?? (health.enabled ? health.status : "Off"),
                             isOn: Binding(get: { health.enabled }, set: { on in
                                 if on { Task { await health.turnOn(rides: cloud.rides, owner: store.rider) } } else { health.enabled = false }
                             }))
                    .disabled(cloud.sample)
            } footer: {
                Text(note)
            }
            if let begins = moveMonth {
                Section {
                    DetailToggle(title: "Count \(wearer.name)’s Calories in the Race", subtitle: calorieStatus,
                                 isOn: Binding(get: { calories.owner != nil }, set: { on in
                                     if on { Task { await calories.turnOn(wearer) } } else { calories.turnOff() }
                                 }))
                        .disabled(calories.working && calories.owner == nil)
                } footer: {
                    Text((begins > Date() ? "From \(CalorieNotice.day(begins)). " : "") + "Only the month’s total goes to \(others), never single days or workouts.")
                }
            }
            if !tonalHealth.olderIDs.isEmpty || tonalHealth.olderNote != nil {
                Section {
                    if !tonalHealth.olderIDs.isEmpty {
                        Button("Remove \(olderCount)", role: .destructive) { confirmRemove = true }.foregroundStyle(Theme.red).disabled(tonalHealth.busy)
                    }
                } footer: {
                    Text(tonalHealth.olderIDs.isEmpty ? (tonalHealth.olderNote ?? "")
                         : "An earlier version saved \(olderCount.lowercased()) from \((tonalHealth.owner ?? store.rider).name)’s Tonal history before the switch to the Gym Server. Removing them deletes only those Pelotonal workouts and their calories. Everything else in Apple Health stays.")
                }
            }
            if HealthSync.hasCopies || removed != nil {
                Section {
                    if HealthSync.hasCopies {
                        Button(removing ? "Removing…" : "Remove What Was Saved", role: .destructive) { confirmRemoveAll = true }.foregroundStyle(Theme.red)
                            .disabled(removing || tonalHealth.busy || health.busy)
                    }
                } footer: {
                    Text(removed ?? "Takes the lifts and rides saved here out of Apple Health again. What your Watch recorded stays.")
                }
            }
        }
        .gymForm(top: 6)
        .confirmationDialog("Remove the lifts and rides Pelotonal saved?", isPresented: $confirmRemoveAll, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { Task { await removeAll() } }
        } message: {
            Text("They go out of Apple Health with their calories, and saving is turned off. Your gym keeps them. What your Watch recorded stays.")
        }
        .navigationTitle("Apple Health")
        .navigationBarTitleDisplayMode(.inline)
        .task { if !cloud.sample { await tonalHealth.findOlder(client: gym.client) } }
        .confirmationDialog("Remove \(olderCount) from Apple Health?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove \(olderCount)", role: .destructive) { Task { await tonalHealth.removeOlder() } }
        } message: {
            Text("These Tonal lifts are from before the switch to the Gym Server. This can’t be undone.")
        }
    }

    private func removeAll() async {
        removing = true
        defer { removing = false }
        health.enabled = false
        tonalHealth.turnOff()
        do {
            let count = try await HealthSync.removeCopies()
            tonalHealth.forgotCopies()
            removed = count == 0 ? "Nothing was left to remove." : "Removed \(count) workout\(count == 1 ? "" : "s") from Apple Health."
        } catch { removed = "Couldn’t remove them: \(error.localizedDescription)" }
    }

    /// The first month from this one on that goes by the Move ring, while this iPhone's wearer races.
    private var moveMonth: Date? {
        let race = cloud.settings.race
        guard calories.owner != nil || race.racers(in: cloud.settings.riders).contains(wearer) else { return nil }
        return race.first(.move, from: .init(containing: Date())).map(\.start)
    }
    private var others: String {
        cloud.settings.race.racers(in: cloud.settings.riders).count > 2 ? "the other riders’ iPhones and the bike" : "the other iPhone and the bike"
    }

    private var calorieStatus: String {
        switch calories.state {
        case .off: return "Off"
        case .nothing: return CalorieNotice.help
        case .waiting(let why): return "Counted, but not shared. \(why)."
        case .shared:
            let mine = calories.owner.flatMap { cloud.settings.move.total($0, in: MoveMonths.month(of: Date())) }
            return mine.map { "\(MoveMonths.text($0.calories)) cal this month, counted \(CalorieNotice.when($0.read))" } ?? "On"
        }
    }

    private var olderCount: String {
        let n = tonalHealth.olderIDs.count
        return "\(n) Older Lift\(n == 1 ? "" : "s")"
    }

    private var note: String {
        let name = (tonalHealth.owner ?? store.rider).name
        var text = "\(name)’s workouts, with their calories. What your Watch has already recorded is skipped, so nothing counts twice."
        if let owner = tonalHealth.owner, tonalHealth.enabled, owner != store.rider {
            text += " This iPhone’s Health is \(owner.name)’s, so \(store.rider.name)’s workouts stay out of it. Turn Tonal lifts off and on to switch."
        }
        return text
    }
}

/// Household Photos: everybody's face on their own light, a tap away from another picture or another color.
struct HouseholdPhotosView: View {
    @EnvironmentObject private var store: PhoneStore
    @ObservedObject var cloud: HouseholdCloud
    @ObservedObject var gym: HomeGymStore
    @ObservedObject var flow: PhotoFlow
    @ObservedObject private var photos = RiderPhotos.shared
    @Environment(\.dynamicTypeSize) private var type
    /// Why somebody's color stayed as it was.
    @State private var refused: [Rider: String] = [:]

    var body: some View {
        let alone = store.members.count == 1 || type.isAccessibilitySize
        ScrollView {
            Gym.Column(spacing: 34) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: alone ? 1 : 2), spacing: 30) {
                    ForEach(store.members) { rider in
                        PhotoMenu(rider: rider, flow: flow, allowed: gym.canChangePicture(rider), color: gym.canEditLook(rider) ? { paint(rider, $0) } : nil) {
                            VStack(spacing: 14) {
                                Face(rider: rider, size: 140, busy: flow.importing == rider, camera: gym.canChangePicture(rider))
                                    .background { PersonLight(color: Theme.rider(rider), size: 420).opacity(0.7) }
                                VStack(spacing: 2) {
                                    Text(rider.name).font(.title3.weight(.semibold)).foregroundStyle(Theme.text)
                                    if let note = refused[rider] ?? photos.note(on: rider) { Text(note).font(.footnote).foregroundStyle(Theme.secondary) }
                                }
                                .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
                Text(gym.hasPeople ? "The same on every machine and phone of your gym."
                     : photos.syncs(store.rider) ? "Photos sync through iCloud." : "Photos stay on this iPhone.")
                    .font(.footnote).foregroundStyle(Theme.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity)
            }
            .padding(.top, 36)
        }
        .background(Theme.background)
        .navigationTitle("Household Photos")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func paint(_ rider: Rider, _ rgb: UInt32) {
        refused[rider] = nil
        Task {
            do { try await gym.setColor(rgb, for: rider) } catch { refused[rider] = ColorChooser.words(error, about: rider) }
        }
    }
}

/// About: the version, whether the rides come, and what the app does with data.
struct AboutView: View {
    @ObservedObject var cloud: HouseholdCloud
    @ObservedObject var gym: HomeGymStore
    @EnvironmentObject private var store: PhoneStore
    var body: some View {
        Form {
            Section {
                VStack(spacing: 10) {
                    Image("Mark").resizable().scaledToFit().frame(width: 104, height: 104).accessibilityHidden(true)
                    Text("Pelotonal").font(.title.bold()).accessibilityAddTraits(.isHeader)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
            }
            Section {
                LabeledContent("Version", value: Self.version)
                LabeledContent("Build", value: Self.build)
                if cloud.sample { LabeledContent("Edition", value: cloud.isPreview ? "Preview, sample data" : "Demo, made-up data") }
                LabeledContent("Bike History") {
                    HStack(spacing: 6) {
                        if cloud.loading { ProgressView().controlSize(.small) }
                        Text(cloud.status + (cloud.updated.map { " · \($0.formatted(date: .omitted, time: .shortened))" } ?? ""))
                            .multilineTextAlignment(.trailing)
                    }
                }
            }
            Section("Privacy") {
                Text(privacy).font(.subheadline).foregroundStyle(Theme.secondary)
            }
        }
        .gymForm(top: 6)
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }

    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—" }
    private var privacy: String {
        let cloudKit = HouseholdCloud.container != nil && store.directory?.isOwn == true
        return "Pelotonal asks your chosen gym server for the profiles and workouts you can access. "
            + (cloudKit ? "The original bike integration also uses iCloud for rides, photos and alerts. " : "") + Self.health
            + (gym.hasPeople ? " " + Self.pictures : "")
    }
    static let health = "Your Watch receives the household profiles, standings and its wearer’s workout settings. Health permissions control workout exports, heart rate and Screen Time credits."
    static let pictures = "Your gym’s server keeps everybody’s picture and color for its machines and phones."
}

/// Household alerts, sent by the bike through iCloud: what to hear about, whether it's working, and a way to test.
struct NotificationSettingsView: View {
    @ObservedObject var notifications: RideNotifications
    let me: Rider
    /// `-demoAlerts` shows the bike's switches in the Preview app, which has none.
    private var fromBike: Bool { notifications.supportsBikePush || Demo.flag("-demoAlerts") }

    var body: some View {
        Form {
            Section {
                SettingsHead(mark: .bell, title: "Notifications",
                             line: fromBike ? notifications.statusLine : "Summaries of your Watch’s workouts. This gym sends no bike alerts.",
                             color: Theme.amber)
            }
            if notifications.permissionDenied {
                Section {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
            }
            if fromBike {
                Section("Rides") {
                    Toggle("When \(RideNotifications.other(than: me).name) Finishes a Ride", isOn: binding(.otherRide))
                    Toggle("When I Finish a Ride", isOn: binding(.myRide))
                    Toggle("When the Lead Changes", isOn: binding(.lead))
                    Toggle("Weekly Goal Reached", isOn: binding(.goal))
                    Toggle("Monthly Results", isOn: binding(.month))
                }
                Section("On the Bike") {
                    DetailToggle(title: "Weekly Challenges", subtitle: "New ones on Monday, the lead, and results", isOn: binding(.challenge))
                    DetailToggle(title: "Live Classes", subtitle: "30 minutes before one you requested", isOn: binding(.live))
                    DetailToggle(title: "When I Start a Bike Game", subtitle: "Offers this iPhone as the controller", isOn: binding(.game))
                }
                Section {
                    DetailToggle(title: "\(Coach.name)’s Morning Note", subtitle: "Today’s lift, once your Oura scores are in", isOn: binding(.coach))
                } header: {
                    Text("\(Coach.name)")
                } footer: {
                    Text("These alerts come through iCloud, so this iPhone has to be signed in to it.")
                }
            }
            Section {
                Button("Send a Test Notification") { Task { await notifications.sendTest() } }
                if let result = notifications.testResult {
                    Text(result).font(.subheadline).foregroundStyle(Theme.secondary)
                }
            }
        }
        .gymForm(top: 6)
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func binding(_ kind: RideNotifications.Kind) -> Binding<Bool> {
        Binding(get: { notifications.enabled.contains(kind) }, set: { notifications.set(kind, on: $0) })
    }
}
