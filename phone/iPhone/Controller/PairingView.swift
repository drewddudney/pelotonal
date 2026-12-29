import SwiftUI
import RideCore

/// The bike this iPhone knows, large, with the way in. Without one, or for another: the camera for the QR code on the bike's
/// screen, or its six digits typed by hand, for a bike this iPhone sees on the Wi-Fi or one whose address is typed too. A
/// right code then waits for someone at the bike to tap Pair.
struct PairingView: View {
    let arcade: ArcadeController
    @StateObject private var camera = CameraAccess()
    @Environment(\.openURL) private var openURL
    @RowScale private var scale
    @State private var selected: String?
    @State private var host = ""
    @State private var code = ""
    /// A new code, although this iPhone knows a bike.
    @State private var another = false
    @State private var forgetting: PairedBike?
    @FocusState private var typingAddress: Bool
    @FocusState private var typingCode: Bool

    private var selectedGame: ArcadeDiscovery.Found? { arcade.found.first { $0.name == selected } }
    private static let digits = ArcadeProtocol.pairingCodeLength
    private var canPair: Bool { code.count == Self.digits && (selectedGame != nil || !host.trimmingCharacters(in: .whitespaces).isEmpty) && !arcade.pairingBusy }
    /// What the camera and the button say while a pairing is under way.
    private var busyWords: String { arcade.awaitingApproval ? "Approve on the Bike…" : "Pairing…" }
    /// A scanned link, a pairing under way or one that failed: its words are beside the code.
    private var asks: Bool { arcade.pairingBusy || arcade.pairingMessage != nil || arcade.suggestedHost != nil }

    var body: some View {
        NavigationStack { content }
            .preferredColorScheme(.dark)
    }

    private var content: some View {
        let known = !another && !arcade.bikes.isEmpty
        return ScrollView {
            Gym.Column {
                if known {
                    ForEach(arcade.bikes) { hero($0) }
                    others
                } else {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("On the bike, open Apps and tap Phone Keyboard. It shows a code for this iPhone.").foregroundStyle(Theme.secondary)
                        scan
                    }
                    .task {
                        if let suggested = arcade.suggestedHost {
                            useAddress(suggested)
                        } else if selected == nil && host.isEmpty {
                            selected = arcade.found.first { arcade.bike(for: $0) == nil }?.name
                        }
                        await camera.check()
                    }
                    typing
                    if !arcade.bikes.isEmpty { paired }
                    Text("You pair once, on your home Wi-Fi. After that, this iPhone connects by itself. The Camera app can scan the code, too.")
                        .font(.footnote).foregroundStyle(Theme.secondary)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.background)
        .longTitle(known ? "Bike Controller" : "Pair With the Bike")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Gym.CloseSign { arcade.closeController() }
            }
            if arcade.isConnected {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Controller") { withAnimation(Motion.fade) { arcade.screen = .controller } }.tint(Theme.text)
                }
            }
        }
        .onChange(of: asks, initial: true) { _, asks in if asks { another = true } }
        .onChange(of: arcade.suggestedHost) { _, suggested in
            if let suggested { another = true; useAddress(suggested) }
        }
        .onChange(of: arcade.pairingMessage) { _, message in
            // A refused code: clear the places and put the cursor back, ready for the right one.
            if message != nil, !arcade.pairingBusy { code = ""; typingCode = true }
        }
        .onChange(of: code) { _, value in
            let digits = String(value.filter { $0.isASCII && $0.isNumber }.prefix(Self.digits))
            if digits != value { code = digits }
            // All six digits with a bike chosen: pair straight away.
            if digits.count == Self.digits, selectedGame != nil, !arcade.pairingBusy { pair() }
        }
    }

    // MARK: The bike this iPhone knows

    /// It needs no code.
    private func hero(_ bike: PairedBike) -> some View {
        Gym.OpenHero(title: bike.name, facts: Text(facts(bike))) { RidePicture(.studio) } end: {
            Button("Connect") { arcade.connect(bike) }.buttonStyle(.filledPill).accessibilityLabel("Connect to \(bike.name)")
        }
    }

    /// "On your Wi-Fi · Paired Nov 29", or its last address.
    private func facts(_ bike: PairedBike) -> String {
        "\(arcade.seen(bike) == nil ? bike.host : "On your Wi-Fi") · Paired \(bike.pairedAt.formatted(.dateTime.month(.abbreviated).day()))"
    }

    private var others: some View {
        VStack(spacing: 0) {
            Button { another = true } label: { Gym.Row(.symbol("plus"), "Pair Another Bike") }.buttonStyle(.row)
            ForEach(arcade.bikes) { bike in
                Button { forgetting = bike } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "trash").font(.system(size: 20 * scale, weight: .medium)).frame(width: 28 * scale).accessibilityHidden(true)
                        Text(arcade.bikes.count == 1 ? "Forget This Bike" : "Forget \(bike.name)").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .foregroundStyle(Theme.red)
                    .rowShape(lead: 28 * scale, rule: bike.id != arcade.bikes.last?.id, height: 52)
                }
                .buttonStyle(.row)
                .confirmationDialog("Forget \(bike.name)?", isPresented: Binding(get: { forgetting?.id == bike.id }, set: { if !$0 { forgetting = nil } }), titleVisibility: .visible) {
                    Button("Forget", role: .destructive) { arcade.forget(bike) }
                } message: {
                    Text("To use it here again, it needs a new code.")
                }
            }
        }
    }

    // MARK: Scan

    @ViewBuilder private var scan: some View {
        switch camera.state {
        case .unavailable: EmptyView()
        case .denied:
            VStack(alignment: .leading, spacing: 6) {
                Gym.Notice(title: "No Camera Access", detail: "Allow it in Settings to scan the code, or enter it below.")
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    Button("Open Settings") { openURL(url) }.buttonStyle(.pill)
                }
            }
        case .unknown, .allowed:
            ZStack {
                Theme.card
                if camera.state == .allowed { QRScannerView { payload in scanned(payload) } }
                ViewfinderCorners(color: Theme.text).padding(26).allowsHitTesting(false)
                if arcade.pairingBusy {
                    Color.black.opacity(0.7)
                    VStack(spacing: 10) {
                        ProgressView().tint(Theme.text)
                        Text(busyWords).font(.headline).foregroundStyle(Theme.text)
                    }
                }
            }
            .aspectRatio(1.5, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 24, style: .continuous))
        }
    }

    /// A scan names a specific bike. Repeated frames of the same code leave typed digits alone.
    private func useAddress(_ address: String) {
        if selected != nil || host != address { code = "" }
        selected = nil
        host = address
        arcade.suggestedHost = nil
    }

    private func scanned(_ payload: String) {
        guard !arcade.pairingBusy else { return }
        guard let link = PairingLink(string: payload) else {
            arcade.pairingMessage = "That QR code isn’t a bike pairing code."
            return
        }
        arcade.haptics.play(.press)
        useAddress(link.address)
        if let code = link.code {
            self.code = code
            arcade.pair(host: link.host, port: link.port, code: code, service: nil)
        } else {
            typingCode = true
        }
    }

    // MARK: Code

    private var typing: some View {
        VStack(alignment: .leading, spacing: 18) {
            let new = arcade.found.filter { arcade.bike(for: $0) == nil }
            VStack(alignment: .leading, spacing: new.isEmpty ? Gym.under : Gym.close) {
                Gym.SectionHeader(title: camera.state == .unavailable ? "Enter the Code" : "Or Enter the Code")
                if !new.isEmpty { VStack(spacing: 0) { ForEach(new) { choice($0) } } }
                if selectedGame == nil {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("The bike’s address").font(.footnote).foregroundStyle(Theme.secondary).padding(.leading, 4).accessibilityHidden(true)
                        TextField("The bike’s address", text: $host, prompt: Text(verbatim: "10.0.0.42").foregroundStyle(Theme.secondary))
                            .keyboardType(.numbersAndPunctuation)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .monospacedDigit()
                            .focused($typingAddress)
                            .submitLabel(.next)
                            .onSubmit { typingCode = true }
                            .fieldShape(focused: typingAddress)
                    }
                }
            }
            Gym.CodeCells(code: $code, focused: $typingCode, digits: Self.digits, label: "Pairing code", wrong: arcade.pairingMessage != nil)
            if arcade.awaitingApproval {
                Text("The code matched. On the bike, tap Pair to let this iPhone in. It waits about a minute.")
                    .font(.subheadline).foregroundStyle(Theme.soft).transition(.opacity)
            }
            if let message = arcade.pairingMessage {
                Text(message).font(.subheadline).foregroundStyle(Theme.red).transition(.opacity)
            }
            VStack(spacing: 12) {
                Button(action: pair) {
                    HStack(spacing: 8) {
                        if arcade.pairingBusy { ProgressView().tint(Theme.onAccent).controlSize(.small) }
                        Text(arcade.pairingBusy ? busyWords : "Pair")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.filledPill)
                .disabled(!canPair && !arcade.pairingBusy)
                if selectedGame != nil {
                    Button { selected = nil; typingAddress = true } label: { Text("Enter an Address Instead").frame(maxWidth: .infinity) }.buttonStyle(.pill)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .animation(Motion.fade, value: arcade.pairingMessage)
        .animation(Motion.fade, value: arcade.awaitingApproval)
        .animation(Motion.fade, value: selectedGame == nil)
    }

    /// A bike the code may be for: the one with the tick.
    private func choice(_ game: ArcadeDiscovery.Found) -> some View {
        let chosen = selected == game.name
        return Button { selected = game.name; typingCode = true } label: {
            HStack(spacing: 14) {
                Gym.Row(.mark(.ride), game.name, detail: "On your Wi-Fi", chevron: false, rule: false)
                Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Theme.accent).opacity(chosen ? 1 : 0).accessibilityHidden(true)
            }
        }
        .buttonStyle(.row)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func pair() {
        guard canPair || (code.count == Self.digits && selectedGame != nil && !arcade.pairingBusy) else { return }
        typingAddress = false
        typingCode = false
        if let game = selectedGame {
            arcade.pair(game, code: code)
        } else {
            let (address, port) = Self.split(host)
            arcade.pair(host: address, port: port, code: code, service: nil)
        }
    }

    /// "10.0.0.42" or "10.0.0.42:47810" (IPv6 needs brackets for a port: "[fe80::1]:47810").
    static func split(_ text: String) -> (String, Int) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("["), let close = trimmed.firstIndex(of: "]") {
            let address = String(trimmed[trimmed.index(after: trimmed.startIndex)..<close])
            let rest = trimmed[trimmed.index(after: close)...]
            return (address, rest.hasPrefix(":") ? Int(rest.dropFirst()) ?? ArcadeProtocol.defaultPort : ArcadeProtocol.defaultPort)
        }
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 2, let port = Int(parts[1]) { return (String(parts[0]), port) }
        return (trimmed, ArcadeProtocol.defaultPort)
    }

    /// The way back to the bike this iPhone knows.
    private var paired: some View {
        VStack(spacing: 0) {
            ForEach(arcade.bikes) { bike in
                Button { arcade.pairingMessage = nil; another = false } label: {
                    Gym.Row(.mark(.ride), bike.name, detail: facts(bike), rule: bike.id != arcade.bikes.last?.id)
                }
                .buttonStyle(.row)
            }
        }
        .disabled(arcade.pairingBusy)
    }
}

/// Corner brackets marking the scan area.
private struct ViewfinderCorners: View {
    let color: Color
    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let rect = CGRect(x: (proxy.size.width - side) / 2, y: (proxy.size.height - side) / 2, width: side, height: side)
            let arm: CGFloat = 26
            Path { path in
                for (corner, dx, dy) in [(CGPoint(x: rect.minX, y: rect.minY), 1.0, 1.0), (CGPoint(x: rect.maxX, y: rect.minY), -1.0, 1.0),
                                         (CGPoint(x: rect.minX, y: rect.maxY), 1.0, -1.0), (CGPoint(x: rect.maxX, y: rect.maxY), -1.0, -1.0)] {
                    path.move(to: CGPoint(x: corner.x, y: corner.y + dy * arm))
                    path.addLine(to: corner)
                    path.addLine(to: CGPoint(x: corner.x + dx * arm, y: corner.y))
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}
