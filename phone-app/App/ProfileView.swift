import GymCore
import PhotosUI
import SwiftUI

struct ProfileView: View {
    @Environment(Session.self) private var session
    @Environment(GymStore.self) private var store
    @Environment(HealthSync.self) private var health
    @AppStorage("look") private var look = Look.system
    @State private var path: [Place] = []
    @State private var chosen: PhotosPickerItem?
    @State private var isConnecting = false
    @State private var isLeaving = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section { me }
                if store.isDemo { demo }
                people
                if !store.isDemo { server }
                Section {
                    if store.hasFriends {
                        NavigationLink(value: Place.friends) {
                            LabeledContent { Text(friendsWord) } label: { Label("Friends", systemImage: "person.2") }
                        }
                    }
                    NavigationLink(value: Place.health) {
                        LabeledContent { Text(health.settings(for: store) == nil ? "Off" : "On") } label: { Label("Apple Health", systemImage: "heart") }
                    }
                    Picker(selection: $look) { ForEach(Look.allCases) { Text($0.title) } } label: { Label("Look", systemImage: "circle.lefthalf.filled") }
                }
                Section {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")
                } footer: {
                    Text("Free and open, under the MIT license. The app sends nothing to anybody but your server.")
                }
            }
            .navigationTitle("Profile")
            .opensPlaces()
            .refreshable { await store.refresh() }
            .sheet(isPresented: $isConnecting) { ConnectView() }
            .onChange(of: chosen) {
                guard let chosen else { return }
                let person = store.person
                Task {
                    if let data = try? await chosen.loadTransferable(type: Data.self), let picture = UIImage(data: data) { Pictures.shared.keep(picture, of: person, in: store) }
                    self.chosen = nil
                }
            }
            #if DEBUG
            .task { if DebugStart.takes("health") { path = [.health] } else if DebugStart.opensFriends { path = [.friends] } }
            #endif
        }
    }

    private var friendsWord: String {
        guard let friends = store.friends else { return "" }
        return !friends.on ? "Off" : friends.unseen > 0 ? "\(friends.unseen) new" : "On"
    }

    private var me: some View {
        HStack(spacing: 16) {
            Avatar(person: store.person, size: 72)
            VStack(alignment: .leading, spacing: 4) {
                Text(store.person.name).font(.title2.bold())
                PhotosPicker(selection: $chosen, matching: .images) { Text("Choose a picture").font(.subheadline).foregroundStyle(Theme.accent) }
                    .buttonStyle(.plain)
                if Pictures.shared.picture(of: store.person, in: store) != nil {
                    Button("Remove it") { Pictures.shared.keep(nil, of: store.person, in: store) }.font(.subheadline).buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 6)
    }

    private var demo: some View {
        Section {
            Button("Connect to your server", systemImage: "network") { isConnecting = true }.foregroundStyle(Theme.accent)
            Button("Leave the demo", systemImage: "xmark.circle") { session.leave() }.foregroundStyle(Theme.accent)
        } footer: {
            Text("You are looking at made-up people and made-up workouts.")
        }
    }

    private var people: some View {
        Section {
            ForEach(store.household.people) { person in
                Button { Task { await store.show(person) } } label: {
                    HStack(spacing: 12) {
                        Avatar(person: person, size: 34)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(person.name).foregroundStyle(.primary)
                            Text(person.canWrite ? "See workouts and build new ones" : "See workouts").font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if person == store.person { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Theme.accent) }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(person == store.person ? .isSelected : [])
            }
        } header: { Text("Show") } footer: {
            if !store.isDemo { Text("The server’s settings page decides what this phone may see.") }
        }
    }

    private var server: some View {
        Section("Server") {
            LabeledContent("Address") { Text(store.address.text).lineLimit(1).truncationMode(.middle) }
            LabeledContent("State") { Text(state) }
            if let error = store.error { Text(error.localizedDescription).font(.footnote).foregroundStyle(.secondary) }
            Button("Change the address or key") { isConnecting = true }.foregroundStyle(Theme.accent)
            Button("Forget this server") { isLeaving = true }.foregroundStyle(Theme.bad)
                .confirmationDialog("Forget the server and everything this phone saved from it? The workouts on the server stay.", isPresented: $isLeaving,
                                    titleVisibility: .visible) {
                    Button("Forget this server", role: .destructive) { health.turnOff(); session.leave() }
                }
        }
    }
    private var state: String {
        if let error = store.error { return error.title }
        return store.updated.map { "Read at \($0.formatted(date: .omitted, time: .shortened))" } ?? "Asking…"
    }
}

/// Which workouts go into this phone's Apple Health.
struct HealthPage: View {
    @Environment(GymStore.self) private var store
    @Environment(HealthSync.self) private var health
    @State private var person: Person?
    @State private var isAsking = false
    @State private var isRemoving = false

    var body: some View {
        Form {
            if store.isDemo {
                Section { Text("Made-up workouts don’t belong in Apple Health. Connect to your server first.") }
            } else if let settings = health.settings(for: store) {
                Section {
                    LabeledContent("Workouts of", value: settings.name)
                    LabeledContent("Since", value: settings.since.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "The beginning")
                    LabeledContent("Last time", value: health.status)
                    Button("Turn off", role: .destructive) { health.turnOff() }
                } footer: { Text(rules) }
            } else {
                Section {
                    Picker("Workouts of", selection: $person) { ForEach(store.household.people) { Text($0.name).tag(Person?.some($0)) } }
                    Button("Turn on") { isAsking = true }.foregroundStyle(Theme.accent).disabled(person == nil)
                        .confirmationDialog("Save past workouts too?", isPresented: $isAsking, titleVisibility: .visible) {
                            Button("Only from now on") { turnOn(since: Date()) }
                            Button("Everything so far") { turnOn(since: nil) }
                        }
                } footer: { Text("Choose the person this phone belongs to. " + rules) }
                if !health.status.isEmpty { Section { Text(health.status).font(.footnote) } }
            }
            if !store.isDemo {
                Section {
                    Button("Remove what this app saved", role: .destructive) { isRemoving = true }
                        .confirmationDialog("Remove every workout this app saved in Apple Health?", isPresented: $isRemoving, titleVisibility: .visible) {
                            Button("Remove", role: .destructive) { Task { await health.removeAll() } }
                        }
                } footer: { Text("Workouts from your watch and other apps stay.") }
            }
        }
        .navigationTitle("Apple Health").navigationBarTitleDisplayMode(.inline)
        .onAppear { person = person ?? store.household.owner }
    }

    private var rules: String {
        "The app saves lifts and rides with their calories when you open it, an hour after they ended. One that another app or your watch already saved is left out, so nothing counts twice."
    }
    private func turnOn(since: Date?) {
        guard let person else { return }
        Task { await health.turnOn(person, since: since, store) }
    }
}
