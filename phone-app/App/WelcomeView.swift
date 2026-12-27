import GymCore
import SwiftUI

struct WelcomeView: View {
    @Environment(Session.self) private var session
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var isConnecting = false

    var body: some View {
        GeometryReader { place in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    BodyFigure(muscles: ["Chest", "Shoulders", "Abs", "Biceps", "Quads"]).frame(width: 132, height: 132).padding(.leading, -30)
                    Text(appName).font(.largeTitle.bold()).padding(.top, 20)
                    Text("Your lifts and rides, from your own server at home.").font(.title3).foregroundStyle(.secondary).padding(.top, 6)
                    VStack(alignment: .leading, spacing: 16) {
                        point("dumbbell.fill", "Every workout from the trainer, with your progress and records")
                        point("list.bullet.rectangle", "Build a workout here and start it on the trainer")
                        point("lock.fill", "This phone talks to your server and to nobody else")
                    }
                    .padding(.top, 32)
                    if typeSize.isAccessibilitySize { buttons.padding(.top, 32) }
                }
                .padding(28)
                .frame(maxWidth: 560).frame(maxWidth: .infinity, minHeight: place.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom) {
            // Very large text needs the whole page to scroll, so the buttons go with it.
            if !typeSize.isAccessibilitySize { buttons.padding(.horizontal, 28).padding(.bottom, 12).frame(maxWidth: 560) }
        }
        .background(Theme.page)
        .sheet(isPresented: $isConnecting) { ConnectView() }
        #if DEBUG
        .task { if DebugStart.takes("connect") { isConnecting = true } }
        #endif
    }

    private var buttons: some View {
        VStack(spacing: 12) {
            Button { isConnecting = true } label: { Text("Connect to your server").frame(maxWidth: .infinity) }.glass(prominent: true)
            Button { Task { await session.startDemo() } } label: { Text("Look around without one").frame(maxWidth: .infinity) }.glass()
        }
    }

    private func point(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: symbol).font(.body.weight(.semibold)).foregroundStyle(Theme.accent).typeWidth(28)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Asks for a server's address and this phone's key, and tries them out before it keeps them.
struct ConnectView: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var key = ""
    @State private var problem: GymError?
    @State private var attempt: Task<Void, Never>?
    @FocusState private var field: Field?
    private enum Field { case address, key }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("gym.example.org", text: $address)
                        .keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($field, equals: .address).submitLabel(.next).onSubmit { field = .key }
                } header: { Text("Address") } footer: { Text("The one your server was set up with. It begins with https.") }
                Section {
                    HStack {
                        SecureField("hgc_…", text: $key).textContentType(.password).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .focused($field, equals: .key).submitLabel(.go).onSubmit(connect)
                        if key.isEmpty { PasteButton(payloadType: String.self) { key = $0.first ?? "" }.labelStyle(.titleOnly).buttonBorderShape(.capsule) }
                    }
                } header: { Text("Phone key") } footer: { Text("It stays in this phone’s keychain.") }
                if let problem {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(problem.title, systemImage: "exclamationmark.triangle.fill").font(.headline).foregroundStyle(Theme.bad)
                            Text(problem.localizedDescription).font(.subheadline)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                Section {
                    Button(action: connect) {
                        HStack(spacing: 10) {
                            if attempt != nil { ProgressView() }
                            Text(attempt == nil ? "Connect" : "Asking the server…").frame(maxWidth: .infinity)
                        }
                    }
                    .disabled(attempt != nil || address.isEmpty || key.isEmpty)
                }
                Section("Where do I get these?") {
                    Text("On the computer with your server, open its settings page:")
                    Text("python3 server/manage_gym.py --data ~/pelotonal-data dashboard").font(.footnote.monospaced())
                    Text("Choose Connect there, then iPhone. The page shows the address and the key. It does so only once: copy both.")
                }
                .font(.subheadline)
            }
            .navigationTitle("Your server").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .onAppear {
            if let old = session.login?.address.text { address = old }
            #if DEBUG
            if let typed = DebugStart.typed { (address, key) = typed; connect() }
            #endif
        }
        .onDisappear { attempt?.cancel() }
    }

    private func connect() {
        guard attempt == nil else { return }
        problem = nil
        field = nil
        attempt = Task {
            defer { attempt = nil }
            do { try await session.connect(address: address, key: key); dismiss() }
            catch is CancellationError {}
            catch { problem = error as? GymError ?? .unreadable("answer") }
        }
    }
}

/// This phone has a key, but nothing saved to show and no answer yet.
struct OpeningView: View {
    @Environment(Session.self) private var session
    @State private var isChanging = false
    @State private var tries = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Spacer()
            if let problem = session.problem {
                Notice(title: problem.title, detail: problem.localizedDescription) { tries += 1 }
                Button("Change the address or key") { isChanging = true }.glass()
                Button("Forget this server", role: .destructive) { session.leave() }.glass()
            } else {
                ProgressView("Asking \(session.login?.address.text ?? "your server")…").frame(maxWidth: .infinity)
            }
            Spacer()
        }
        .padding(28).frame(maxWidth: .infinity).background(Theme.page)
        .task(id: tries) { if tries > 0 { await session.reopen() } }
        .sheet(isPresented: $isChanging) { ConnectView() }
    }
}
