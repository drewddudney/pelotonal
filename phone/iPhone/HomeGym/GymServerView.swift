import SwiftUI
import RideCore

/// Shared by onboarding and Settings. Editing a field never changes the
/// running account. The companion must confirm access before the switch.
struct ServerConnection: View {
    @ObservedObject var gym: HomeGymStore
    var didConnect: () -> Void = {}
    @State private var address = ""
    @State private var useToken = false
    @State private var secret = ""
    @State private var request: UUID?
    @State private var failure: String?
    @State private var connected = false
    @State private var confirmingDisconnect = false
    @FocusState private var focused: Bool

    /// Going on from the made-up gym to a real one: nothing of it stands in the fields.
    private var server: String { gym.isDemo ? "" : gym.server }
    private var useSaved: Bool { gym.usesToken && address == gym.server }
    private var canSubmit: Bool {
        !gym.checkingServer && !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (!useToken || useSaved || !secret.isEmpty)
    }

    var body: some View {
        // Something new to send is the page's one next thing. Asking the same gym again is not.
        let same = address == server && !server.isEmpty && secret.isEmpty && useToken == gym.needsToken
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Address").font(.footnote).foregroundStyle(Theme.secondary).padding(.leading, 4).accessibilityHidden(true)
                HStack(spacing: 10) {
                    TextField("Address", text: $address, prompt: Text(verbatim: "gym.example.com").foregroundStyle(Theme.secondary))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.URL).textContentType(.URL).focused($focused)
                        .accessibilityLabel("Pelotonal server address")
                        .submitLabel(.go).onSubmit(submit)
                        .disabled(gym.checkingServer)
                        .onChange(of: address) { _, _ in
                            failure = nil
                            connected = false
                            secret = ""
                        }
                    if !address.isEmpty && focused {
                        Button { address = "" } label: { Image(systemName: "xmark.circle.fill").frame(width: 32, height: 44) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Clear address").foregroundStyle(Theme.secondary)
                    }
                }
                .fieldShape(focused: focused)
            }
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Access Token", isOn: $useToken)
                    .padding(.horizontal, 4)
                    // Before anybody has a color it would be white on white.
                    .tint(gym.hasProfile ? Theme.accent : Theme.connected)
                    .disabled(gym.checkingServer)
                    .onChange(of: useToken) { _, _ in
                        secret = ""
                        failure = nil
                        connected = false
                    }
                if useToken {
                    HStack(spacing: 10) {
                        SecureField("Access token", text: $secret, prompt: Text(useSaved ? "Saved · Enter to replace" : "Issued by your gym").foregroundStyle(Theme.secondary))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .privacySensitive()
                            .submitLabel(.go).onSubmit(submit)
                            .accessibilityLabel("Pelotonal access token")
                        if secret.isEmpty {
                            // 47 letters nobody types.
                            PasteButton(payloadType: String.self) { secret = ($0.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
                                .labelStyle(.titleOnly).buttonBorderShape(.capsule).tint(Theme.sheet)
                        }
                    }
                    .disabled(gym.checkingServer)
                    .fieldShape()
                    Text("It’s saved in Keychain on this iPhone.").font(.footnote).foregroundStyle(Theme.secondary).padding(.leading, 4)
                }
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.circle")
                    .font(.subheadline).foregroundStyle(Theme.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if connected {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Theme.connected)
                    Text("Connected to your gym")
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
            }
            VStack(spacing: 12) {
                Button(action: submit) {
                    HStack(spacing: 8) {
                        if gym.checkingServer { ProgressView().tint(same ? Theme.text : Theme.onAccent).controlSize(.small) }
                        Text(gym.checkingServer ? "Connecting…" : same ? "Check Connection" : "Connect")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PillStyle(filled: !same))
                .disabled(!canSubmit)
                if gym.isDemo {
                    Button(action: disconnect) { Text("Leave the Demo").frame(maxWidth: .infinity) }.buttonStyle(.pill).disabled(gym.checkingServer)
                } else if !gym.server.isEmpty, address == gym.server {
                    Button { confirmingDisconnect = true } label: { Text("Disconnect").foregroundStyle(Theme.red).frame(maxWidth: .infinity) }
                        .buttonStyle(.pill)
                        .disabled(gym.checkingServer)
                        .confirmationDialog("Disconnect this gym?", isPresented: $confirmingDisconnect, titleVisibility: .visible) {
                            Button("Disconnect", role: .destructive, action: disconnect)
                        } message: {
                            Text("This removes the address and saved token from this iPhone. Your Watch disconnects when it next syncs after any active workout. Saved workouts and Screen Time locks stay in place.")
                        }
                }
            }
        }
        .onAppear {
            address = server
            useToken = gym.needsToken
        }
        .onDisappear { secret = "" }
        .task(id: request) {
            guard let request else { return }
            do {
                try await gym.connect(to: address, useToken: useToken, secret: secret)
                guard request == self.request, !Task.isCancelled else { return }
                secret = ""
                address = gym.server
                connected = true
                didConnect()
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }

    private func disconnect() {
        do {
            try gym.disconnect()
            request = nil
            address = ""
            secret = ""
            useToken = false
            connected = false
            failure = nil
        } catch { failure = error.localizedDescription }
    }

    private func submit() {
        guard canSubmit else { return }
        focused = false
        failure = nil
        connected = false
        request = UUID()
    }
}

/// The gym's server: whether it answers, its address, who may change what, and what it says about itself.
struct GymServerView: View {
    @ObservedObject var gym: HomeGymStore
    @ObservedObject var list: MachineList

    var body: some View {
        Form {
            Section {
                SettingsHead(mark: .server, title: "Gym Server", line: gym.isDemo ? "This gym is made up" : gym.error?.title ?? (gym.me != nil ? "Connected" : "Checking…"),
                             color: Theme.accent, lit: !gym.isDemo && gym.error == nil && gym.me != nil)
            }
            Section {
                ServerConnection(gym: gym).buttonStyle(.borderless).padding(.vertical, 10)
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
            }
            if let me = gym.me {
                Section {
                    ForEach(gym.members) { rider in
                        Gym.Row(.person(rider), rider.name, words: me.profiles.first { $0.key == rider.profileKey }?.canWrite == true ? "Can edit" : "View only",
                                chevron: false, inList: true)
                    }
                } header: { Text("People") } footer: {
                    if let name = me.user.name { Text("Connected as \(name)") }
                }
            }
            if let page = gym.page {
                Section {
                    Link(destination: page) { Gym.Row(.sign(.home), "Manage This Gym", detail: "People, phones, the race and the coach", rule: false, inList: true) }
                } footer: {
                    Text("Opens your gym’s own page.")
                }
            }
            if let lines = list.state?.gym, !lines.isEmpty {
                Section("Gym") { ForEach(lines) { line in LabeledContent(line.name, value: line.line) } }
            }
            if !gym.isDemo { CoachAddressSection(coach: gym.coach) }
        }
        .gymForm(top: 6)
        .navigationTitle("Gym Server")
        .navigationBarTitleDisplayMode(.inline)
        .task { await list.load(gym) }
    }
}
