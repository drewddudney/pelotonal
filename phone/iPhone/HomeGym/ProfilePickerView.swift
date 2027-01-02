import SwiftUI
import RideCore

/// "Who’s this?": the day, the clock and everybody's face on their own light, as the Tonal and the bike ask it. Before there
/// is a gym, what this app is and the way to one.
struct ProfilePickerView: View {
    @EnvironmentObject private var phone: PhoneStore
    @ObservedObject var gym: HomeGymStore
    var pick: (Rider) -> Void
    var cancel: (() -> Void)?
    var openTime: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var type
    @State private var editing: Bool
    @State private var there = false
    @State private var visiting = false
    /// The way to a gym somebody scanned: in the Camera app, then it waits for Connect, or here.
    @Binding private var link: GymLink?
    @State private var joining: UUID?
    @State private var failure: Error?
    /// The one this page read itself: whoever points the camera here wants in.
    @State private var scannedHere: GymLink?
    @State private var wrongCode = false
    @StateObject private var camera = CameraAccess()

    /// `connecting` opens the way to a gym at once.
    init(gym: HomeGymStore, connecting: Bool = false, link: Binding<GymLink?> = .constant(nil), pick: @escaping (Rider) -> Void, cancel: (() -> Void)?, openTime: (() -> Void)?) {
        self.gym = gym; self.pick = pick; self.cancel = cancel; self.openTime = openTime
        _link = link
        _editing = State(initialValue: connecting || link.wrappedValue != nil || Demo.flag("-demoSetup"))
    }

    private var isNew: Bool { gym.server.isEmpty && !editing }
    private var setup: Bool { editing || gym.server.isEmpty || gym.client == nil }
    private var directory: HouseholdDirectory? {
        gym.matches(phone.directory) ? phone.directory : nil
    }

    var body: some View {
        NavigationStack {
            Group { if isNew { welcome } else if setup { connect } else { people } }
                .background(Theme.background.ignoresSafeArea())
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if let openTime {
                        ToolbarItem(placement: .topBarTrailing) { Button("Screen Time", action: openTime) }
                    }
                    if !setup {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { editing = true } label: { Gym.Mark(.server, size: 24, grows: false) }
                                .accessibilityLabel("Gym Server")
                                .accessibilityHint("Shows or changes the address")
                        }
                    }
                    if let cancel {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
                    } else if editing {
                        ToolbarItem(placement: .cancellationAction) { Button("Back") { link = nil; editing = false } }
                    }
                }
                .tint(Theme.text)
        }
        .onChange(of: link) { _, new in
            failure = nil
            joining = new != nil && new == scannedHere ? UUID() : nil
            scannedHere = nil
            if new != nil { editing = true }
        }
        .task(id: joining) { if joining != nil { await join() } }
    }

    // MARK: Who

    private var people: some View {
        GeometryReader { space in
            ScrollView {
                // Large letters make the page longer than the screen, never the words smaller.
                VStack(spacing: 0) {
                    Spacer(minLength: 8)
                    Clock().fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 36)
                    roster.fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 36)
                    foot.fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, Gym.margin).padding(.bottom, 10)
                .frame(maxWidth: .infinity, minHeight: space.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollClipDisabled()
        }
    }

    @ViewBuilder private var roster: some View {
        if let directory, !directory.riders.isEmpty {
            VStack(spacing: 28) {
                Text("Who’s this?").font(.title.bold()).accessibilityAddTraits(.isHeader)
                faces(directory)
                if gym.error?.isConnectivity == true {
                    Text("Offline · Showing saved profiles").font(.footnote).foregroundStyle(Theme.secondary)
                }
            }
            .onAppear { there = true }
        } else if gym.loading || gym.checkingServer || gym.me == nil && gym.error == nil {
            VStack(spacing: 14) {
                ProgressView()
                Text("Finding profiles…").font(.subheadline).foregroundStyle(Theme.secondary)
            }
            .frame(minHeight: 230)
            .accessibilityElement(children: .combine)
        } else {
            Gym.Notice(title: gym.error?.title.heading ?? "No Profiles Available",
                       detail: gym.error?.localizedDescription ?? "Ask your gym administrator for access to a profile.", mark: .person,
                       retry: { Task { await gym.refresh() } }, openTailscale: gym.error?.needsTailscale == true)
        }
    }

    private func faces(_ directory: HouseholdDirectory) -> some View {
        let members = directory.riders
        // Two side by side, four in a square, more in threes, unless the letters are too large for that.
        let row = members.count <= 2 || members.count == 4 || type.isAccessibilitySize ? 2 : 3, size: CGFloat = row == 2 ? 124 : 100
        let rows = stride(from: 0, to: members.count, by: row).map { Array(members[$0..<min($0 + row, members.count)]) }
        return VStack(spacing: 30) {
            ForEach(rows, id: \.first?.id) { riders in
                HStack(alignment: .top, spacing: row == 2 ? 26 : 12) {
                    ForEach(riders) { rider in
                        face(rider, size: size, suggested: rider.id == directory.suggestedID)
                            .staggeredEntrance(members.firstIndex(of: rider) ?? 0, visible: there)
                    }
                }
            }
        }
        // All lights behind all faces: they run into each other, never over somebody.
        .backgroundPreferenceValue(FaceCenters.self) { centers in
            GeometryReader { space in
                ForEach(members) { rider in
                    if let center = centers[rider.id] { PersonLight(color: Theme.rider(rider), size: size * 3.9).position(space[center]) }
                }
            }
            .opacity(there ? 1 : 0).animation(.easeOut(duration: 0.8), value: there)
        }
    }

    private func face(_ rider: Rider, size: CGFloat, suggested: Bool) -> some View {
        let chosen = rider == phone.rider
        return Button { pick(rider) } label: {
            VStack(spacing: 12) {
                RiderAvatar(rider: rider, size: size, ring: false)
                    .overlay { if chosen { Circle().strokeBorder(Theme.text, lineWidth: 3).padding(-7) } }
                    .anchorPreference(key: FaceCenters.self, value: .center) { [rider.id: $0] }
                VStack(spacing: 3) {
                    // One size for everybody: a long name takes a second line. Letters too large for a whole word get smaller instead.
                    let words = rider.name.split { " -".contains($0) }.count
                    Text(rider.name).font(size < 124 ? .headline : .title3.weight(.semibold)).foregroundStyle(Theme.text)
                        .lineLimit(type.isAccessibilitySize && words == 1 ? 1 : 2).minimumScaleFactor(type.isAccessibilitySize ? 0.5 : 1)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 3) {
                        let wears = rider == phone.watchOwner
                        if wears, !type.isAccessibilitySize { Gym.Mark(.watch, size: 15) }
                        if wears || suggested { Text(wears ? "Watch wearer" : "Your account").lineLimit(2).minimumScaleFactor(0.7) }
                    }
                    .font(.footnote).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: type.isAccessibilitySize ? .infinity : size + 16)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var foot: some View {
        VStack(spacing: 18) {
            if phone.isDemo {
                Text("Nobody here is real, and neither are their workouts.").font(.footnote).foregroundStyle(Theme.secondary)
            } else if directory?.riders.isEmpty == false, phone.watchOwner == nil {
                Text("The first one you pick also wears this iPhone’s Apple Watch. You can change that in Profile.")
                    .font(.footnote).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Image("Mark").resizable().scaledToFit().frame(height: 26)
                Text("Pelotonal").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: What this is

    private var welcome: some View {
        GeometryReader { space in
            // The picture begins behind the clock.
            let top = space.safeAreaInsets.top
            ScrollView {
                VStack(spacing: 0) {
                    RidePicture(.ride)
                        .frame(height: space.size.height * 0.46 + top)
                        .clipped()
                        .mask(LinearGradient(stops: [.init(color: .black, location: 0.35), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                    Spacer(minLength: 20)
                    VStack(spacing: 10) {
                        Image("Mark").resizable().scaledToFit().frame(height: 72).accessibilityHidden(true)
                        Text("Pelotonal").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                        Text("Your lifts and rides,\nfrom your own server at home.").font(.title3).foregroundStyle(Theme.secondary)
                    }
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Gym.margin)
                    Spacer(minLength: 36)
                    VStack(spacing: 12) {
                        Button { editing = true } label: { Text("Connect Your Gym").frame(maxWidth: .infinity) }.buttonStyle(.filledPill)
                        Button(action: visit) { Text("Look Around First").frame(maxWidth: .infinity) }.buttonStyle(.pill).disabled(visiting)
                    }
                    .frame(maxWidth: 420)
                    .padding(.horizontal, Gym.margin)
                }
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, minHeight: space.size.height + top)
            }
            .scrollBounceBehavior(.basedOnSize)
            .ignoresSafeArea(edges: .top)
        }
    }

    /// The made-up gym answers from this phone.
    private func visit() {
        visiting = true
        Task {
            try? await gym.connect(to: DemoGym.address.url.absoluteString, useToken: false, secret: "")
            visiting = false
        }
    }

    // MARK: The way to the gym

    private var connect: some View {
        ScrollView {
            VStack(spacing: 30) {
                VStack(spacing: 8) {
                    Image("Mark").resizable().scaledToFit().frame(height: link == nil && camera.state != .unavailable ? 64 : 108).accessibilityHidden(true)
                    Text("Connect Your Gym").font(.largeTitle.bold()).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                    if let link {
                        Text(link.address.url.absoluteString.replacingOccurrences(of: "https://", with: ""))
                            .font(.title3).foregroundStyle(Theme.secondary)
                    } else {
                        Text(camera.state == .unavailable ? "Your gym’s own page shows the address. If your gym uses a private network, connect to it first."
                             : "Scan the code on your gym’s page. You get it there with Add a Phone.")
                            .font(.subheadline).foregroundStyle(Theme.secondary)
                    }
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                if let link { confirm(link) } else { scanOrType }
            }
            .padding(.horizontal, Gym.margin).padding(.top, 12).padding(.bottom, 32)
            .frame(maxWidth: 540).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder private var scanOrType: some View {
        VStack(spacing: 12) {
            QRViewfinder(camera: camera, onCode: scanned)
            if wrongCode { Text("That code isn’t from a gym’s page.").font(.subheadline).foregroundStyle(Theme.red) }
        }
        .task { await camera.check() }
        VStack(alignment: .leading, spacing: 18) {
            if camera.state != .unavailable { Gym.SectionHeader(title: "Or Type It") }
            ServerConnection(gym: gym) { editing = false }
        }
    }

    /// The gym of a code: connecting, or why not. One from outside the app waits here until somebody taps Connect.
    private func confirm(_ link: GymLink) -> some View {
        VStack(spacing: 12) {
            if let failure {
                Label(failure.localizedDescription, systemImage: "exclamationmark.circle")
                    .font(.subheadline).foregroundStyle(Theme.red).fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
                if (failure as? HomeGymError)?.needsTailscale == true, link.address.url.host?.hasSuffix(".ts.net") == true {
                    Button { Tailscale.open() } label: { Text("Open Tailscale").frame(maxWidth: .infinity) }.buttonStyle(.pill)
                }
            }
            Button { joining = UUID() } label: {
                HStack(spacing: 8) {
                    if joining != nil { ProgressView().tint(Theme.onAccent).controlSize(.small) }
                    Text(joining != nil ? "Connecting…" : failure == nil ? "Connect" : "Try Again")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.filledPill).disabled(joining != nil)
            Button { self.link = nil } label: { Text("Use Another Code").frame(maxWidth: .infinity) }.buttonStyle(.pill).disabled(joining != nil)
        }
    }

    private func scanned(_ text: String) {
        guard link == nil else { return }
        guard let found = GymLink(text) else { wrongCode = true; return }
        wrongCode = false
        scannedHere = found
        link = found
    }

    private func join() async {
        guard let link else { return }
        failure = nil
        do {
            try await gym.connect(to: link.address.url.absoluteString, useToken: true, secret: link.key)
            guard !Task.isCancelled else { return }
            self.link = nil
            editing = false
            // The key was made for somebody: no need to ask who this is.
            if let directory, let owner = directory.rider(id: directory.suggestedID) { pick(owner) }
        } catch {
            guard !Task.isCancelled else { return }
            failure = error
            joining = nil
        }
    }
}

/// The day and the time, as large as on a machine nobody is using.
private struct Clock: View {
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 108
    var body: some View {
        TimelineView(.everyMinute) { now in
            VStack(spacing: -4) {
                Text(now.date.formatted(.dateTime.weekday(.wide).month(.wide).day())).font(.title3.weight(.semibold)).foregroundStyle(Theme.soft)
                Text(Self.time(now.date))
                    .font(.system(size: size, weight: .bold)).foregroundStyle(Theme.text)
                    .contentTransition(.numericText())
            }
            .lineLimit(1).minimumScaleFactor(0.5)
            .accessibilityElement(children: .combine)
        }
    }

    /// "9:41", or "21:41" where a day has 24 hours. (Leaving out AM and PM by the format itself gives "09:41".)
    private static func time(_ date: Date) -> String {
        let all = date.formatted(.dateTime.hour().minute().attributed)
        return all.runs.filter { $0.dateField != .amPM }.map { String(all[$0.range].characters) }.joined().trimmingCharacters(in: .whitespaces)
    }
}

/// The light a person stands in, in their color.
struct PersonLight: View {
    let color: Color
    let size: CGFloat
    var body: some View {
        RadialGradient(stops: [.init(color: color.opacity(0.36), location: 0), .init(color: color.opacity(0.16), location: 0.4),
                               .init(color: color.opacity(0.045), location: 0.72), .init(color: color.opacity(0), location: 1)],
                       center: .center, startRadius: 0, endRadius: size / 2)
            .frame(width: size, height: size)
            .blendMode(.plusLighter)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct FaceCenters: PreferenceKey {
    static let defaultValue: [String: Anchor<CGPoint>] = [:]
    static func reduce(value: inout [String: Anchor<CGPoint>], nextValue: () -> [String: Anchor<CGPoint>]) { value.merge(nextValue()) { first, _ in first } }
}
