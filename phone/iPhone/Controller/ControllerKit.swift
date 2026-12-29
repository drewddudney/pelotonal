import SwiftUI
import RideCore

// Controls for the bike’s console in landscape. Flat black, one kind of key (a dark face, a hairline edge, a bold label), the
// rider's color only on a key that's held, a tab that's on or the one thing to press, a hairline under the bar. No tinted
// boxes, no glows, no backdrop art. Sizes and places are what the thumbs know: a new look changes colors and letters only.

enum PadStyle {
    /// A key's face, one step up from the canvas.
    static let face = Theme.card
    /// A key's edge.
    static let edge = Theme.unlit
    static let radius: CGFloat = 18
    /// The bar along the top.
    static let barHeight: CGFloat = 48

    /// A key's label, and the letter of a letter key.
    static let label = Font.headline.bold()
    static let letter = Font.title2.bold()
}

// MARK: - Keys

/// What a key looks like. Pressed, its edge and label take the rider's color over a faint wash of it.
struct PadKeyFace: View {
    var title: String?
    var symbol: String?
    /// A small second line: "Gear", "Knob".
    var caption: String?
    /// A letter key ("A", "B"): the title large.
    var letter = false
    var round = false
    let pressed: Bool
    let enabled: Bool
    let tint: Color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: round ? 999 : PadStyle.radius, style: .continuous)
        VStack(spacing: 3) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: title == nil ? 24 : 18, weight: .semibold))
                    .foregroundStyle(pressed ? tint : title == nil ? Theme.text : Theme.secondary)
            }
            if let title {
                Text(title)
                    .font(letter ? PadStyle.letter : PadStyle.label)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(pressed ? tint : Theme.text)
            }
            if let caption {
                Text(caption)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(pressed ? tint : Theme.secondary)
            }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill(pressed ? tint.opacity(0.14) : PadStyle.face))
        .overlay(shape.strokeBorder(pressed ? tint : PadStyle.edge, lineWidth: pressed ? 1.5 : 1))
        .opacity(enabled ? 1 : 0.35)
        .animation(.easeOut(duration: 0.08), value: pressed)
    }
}

/// A key held like a real button: down on touch, up on release, and released too when it's disabled, leaves the screen
/// or the app goes to the background. VoiceOver's activate presses it briefly.
struct PadHoldKey: View {
    var title: String?
    var symbol: String?
    var caption: String?
    var letter = false
    var round = false
    let tint: Color
    let enabled: Bool
    /// VoiceOver's name, when the visible label isn't enough ("Hold to aim down sights").
    var spoken: String?
    let changed: (Bool) -> Void
    @GestureState private var touching = false
    @State private var spokenPress = false
    @Environment(\.scenePhase) private var scenePhase

    private var held: Bool { touching || spokenPress }

    var body: some View {
        PadKeyFace(title: title, symbol: symbol, caption: caption, letter: letter, round: round,
                   pressed: held && enabled, enabled: enabled, tint: tint)
            .contentShape(RoundedRectangle(cornerRadius: round ? 999 : PadStyle.radius, style: .continuous))
            .gesture(DragGesture(minimumDistance: 0).updating($touching) { _, down, _ in down = true })
            .allowsHitTesting(enabled)
            .onChange(of: held) { _, down in changed(enabled && down) }
            .onChange(of: enabled) { _, on in if !on { spokenPress = false; changed(false) } }
            .onChange(of: scenePhase) { _, phase in if phase != .active { changed(false) } }
            .onDisappear { changed(false) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken ?? title ?? "")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                guard enabled else { return }
                spokenPress = true
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(180))
                    spokenPress = false
                }
            }
    }
}

/// A key that fires once on touch-down (the earliest moment), like a shift paddle.
struct PadTapKey: View {
    var title: String?
    var symbol: String?
    var caption: String?
    var letter = false
    let tint: Color
    let enabled: Bool
    /// The game suggests this one: its edge takes the rider's color.
    var suggested = false
    var spoken: String?
    let fire: () -> Void
    @GestureState private var touching = false

    var body: some View {
        PadKeyFace(title: title, symbol: symbol, caption: caption, letter: letter,
                   pressed: (touching || suggested) && enabled, enabled: enabled, tint: tint)
            .contentShape(RoundedRectangle(cornerRadius: PadStyle.radius, style: .continuous))
            .gesture(DragGesture(minimumDistance: 0).updating($touching) { _, down, _ in
                guard !down else { return }
                down = true
                if enabled { fire() }
            })
            .allowsHitTesting(enabled)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken ?? title ?? "")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if enabled { fire() } }
    }
}

/// Four held keys in a cross, for menus.
struct PadCross: View {
    let tint: Color
    let enabled: Bool
    var cell: CGFloat = 70
    let changed: (ArcadeHeldButton, Bool) -> Void

    var body: some View {
        VStack(spacing: 6) {
            key("chevron.up", "Up", .up)
            HStack(spacing: 6) {
                key("chevron.left", "Left", .left)
                Color.clear.frame(width: cell, height: cell)
                key("chevron.right", "Right", .right)
            }
            key("chevron.down", "Down", .down)
        }
    }

    private func key(_ symbol: String, _ name: String, _ button: ArcadeHeldButton) -> some View {
        PadHoldKey(symbol: symbol, tint: tint, enabled: enabled, spoken: "Menu \(name.lowercased())") { changed(button, $0) }
            .frame(width: cell, height: cell)
    }
}

/// B and A as round keys (A up and to the right, like the controller's) over a wide Start key, for menus.
struct PadFaceKeys: View {
    let tint: Color
    let enabled: Bool
    var cell: CGFloat = 70
    var start = "Start"
    let changed: (ArcadeHeldButton, Bool) -> Void

    var body: some View {
        VStack(spacing: 14) {
            HStack(alignment: .bottom, spacing: 14) {
                letter("B", "Back", .menuB)
                letter("A", "Select", .menuA).padding(.bottom, cell * 0.35)
            }
            PadHoldKey(title: start, tint: tint, enabled: enabled) { changed(.start, $0) }
                .frame(width: cell * 2 + 14, height: 44)
        }
    }

    private func letter(_ title: String, _ role: String, _ button: ArcadeHeldButton) -> some View {
        VStack(spacing: 6) {
            PadHoldKey(title: title, letter: true, round: true, tint: tint, enabled: enabled,
                       spoken: "\(title), \(role.lowercased())") { changed(button, $0) }
                .frame(width: cell, height: cell)
            PadLabel(role)
        }
    }
}

// MARK: - Bar

/// Along the top: the game and the link's latency on the left, the controls on the right, a hairline under it. `center`
/// sits in the middle of the bar, above the wheel and clear of both thumbs.
struct ControllerBar<Center: View, Trailing: View>: View {
    let title: String
    let latency: Double?
    var sample = false
    @ViewBuilder var center: Center
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 22) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    LatencyLabel(ms: latency)
                    if sample { SampleTag() }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(-1)
                trailing
            }
            .frame(height: PadStyle.barHeight)
            .overlay { center }
            Rectangle().fill(Theme.rowRule).frame(height: 1)
        }
    }
}

extension ControllerBar where Center == EmptyView {
    init(title: String, latency: Double?, sample: Bool = false, @ViewBuilder trailing: () -> Trailing) {
        self.init(title: title, latency: latency, sample: sample, center: { EmptyView() }, trailing: trailing)
    }
}

/// A small round key that acts only after it's held (about half a second): a ring fills while it's down, a firm tap
/// says it's done, and a quick tap only shows "Hold" under it. Sliding off cancels, so a passing thumb can't press it.
/// VoiceOver's activate acts at once.
struct PadHoldButton: View {
    let symbol: String
    let spoken: String
    let tint: Color
    var enabled = true
    var duration = 0.55
    let action: () -> Void
    @State private var progress: CGFloat = 0
    @State private var pressing = false
    @State private var firedThisPress = false
    @State private var fired = 0
    @State private var hint = false
    @State private var holdTask: Task<Void, Never>?
    @State private var hintTask: Task<Void, Never>?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Circle().fill(pressing ? tint.opacity(0.14) : Theme.sheet)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(1.25)
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(pressing ? tint : Theme.secondary)
        }
        .frame(width: 34, height: 34)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            if hint {
                Text("Hold")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.secondary)
                    .fixedSize()
                    .offset(y: 18)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { value in
                if hypot(value.translation.width, value.translation.height) > 24 { cancel() } else if !pressing && !firedThisPress && holdTask == nil { begin() }
            }
            .onEnded { _ in release() })
        .allowsHitTesting(enabled)
        .opacity(enabled ? 1 : 0.35)
        .sensoryFeedback(.impact(weight: .heavy), trigger: fired)
        .onChange(of: enabled) { _, on in if !on { cancel() } }
        .onChange(of: scenePhase) { _, phase in if phase != .active { cancel() } }
        .onDisappear { holdTask?.cancel(); hintTask?.cancel() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if enabled { fire() } }
    }

    private func begin() {
        pressing = true
        hint = false
        withAnimation(.linear(duration: duration)) { progress = 1 }
        holdTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, pressing else { return }
            fire()
        }
    }

    private func fire() {
        firedThisPress = true
        fired += 1
        action()
    }

    /// Lifted: after a completed hold, nothing more; before it, the "Hold" hint.
    private func release() {
        let done = firedThisPress, wasPressing = pressing
        reset()
        firedThisPress = false
        guard !done, wasPressing else { return }
        withAnimation(Motion.fade) { hint = true }
        hintTask?.cancel()
        hintTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.fade) { hint = false }
        }
    }

    /// Slid off, disabled or backgrounded: no action, and no hint. The touch must lift before it can start again.
    private func cancel() {
        guard pressing else { return }
        reset()
        firedThisPress = true
    }

    private func reset() {
        holdTask?.cancel()
        holdTask = nil
        pressing = false
        withAnimation(.easeOut(duration: 0.15)) { progress = 0 }
    }
}

/// The bike's music under the wheel, where no thumb rests: previous, play/pause, next, and the song. A plain tap.
struct PadMusic: View {
    let music: ArcadeMusic
    let command: (ArcadeMusicCommand) -> Void

    var body: some View {
        HStack(spacing: 2) {
            key("backward.fill", "Previous song", .previous).disabled(!music.canSkip).opacity(music.canSkip ? 1 : 0.35)
            key(music.playing ? "pause.fill" : "play.fill", music.playing ? "Pause music" : "Play music", .playPause)
            key("forward.fill", "Next song", .next).disabled(!music.canSkip).opacity(music.canSkip ? 1 : 0.35)
            if !music.title.isEmpty {
                Text(music.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: 300, alignment: .leading)
                    .padding(.leading, 6)
                    .accessibilityLabel(music.artist.isEmpty ? music.title : "\(music.title), \(music.artist)")
            }
        }
    }

    private func key(_ symbol: String, _ spoken: String, _ which: ArcadeMusicCommand) -> some View {
        Button { command(which) } label: {
            Image(systemName: symbol)
                .font(.system(size: which == .playPause ? 17 : 14, weight: .semibold))
                .foregroundStyle(Theme.secondary)
                .frame(width: 44, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(spoken)
    }
}

/// Race (or Play) and Menu as two tabs on the bar's hairline; the one that's on is white over a line in the rider's color.
struct BarTextButton: View {
    let title: String
    var color: Color = Theme.secondary
    let action: () -> Void
    init(_ title: String, color: Color = Theme.secondary, action: @escaping () -> Void) {
        self.title = title; self.color = color; self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
    }
}

/// Closes the controller (the game keeps running on the bike).
struct BarCloseButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.down")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.secondary)
                .frame(width: 34, height: 34)
                .background(Theme.sheet, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Close controller")
    }
}

/// A figure in the middle of the dial: the gear, the watts to reach, the wheel's degrees.
struct PadFigure: View {
    let value: String
    var unit = ""
    var font = Font.title.bold()
    var body: some View {
        Text("\(Text(value).font(font).foregroundStyle(Theme.text))\(Text(unit.isEmpty ? "" : " " + unit).font(.subheadline.weight(.medium)).foregroundStyle(Theme.secondary))")
            .monospacedDigit().lineLimit(1)
    }
}

/// The small label over or under a group of keys: "Gear", "Select".
struct PadLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary).accessibilityAddTraits(.isHeader) }
}

// MARK: - Overlays

/// Over the controls: the canvas nearly opaque, and a short note in the middle.
struct PadOverlay<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ZStack {
            Theme.background.opacity(0.94).ignoresSafeArea()
            VStack(spacing: 10) { content }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
                .padding(.horizontal, 32)
        }
        .transition(.opacity)
    }
}

/// A note's title and message.
struct PadNoteText: View {
    let title: String
    let message: String?
    var body: some View {
        Text(title).font(.title2.bold()).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
        if let message {
            Text(message).font(.subheadline).foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Typing on the bike

/// Keyboard, at the left of the remote's bottom row: opens the sheet that types on the bike (`text_v1`). It used to sit on
/// the bar, where it crowded the game's name and the Menu and Pause buttons. Absent when the bike can't take typing.
struct KeyboardLink: View {
    let arcade: ArcadeController
    static let width: CGFloat = 104

    var body: some View {
        if arcade.bikeTyping {
            Button { arcade.keyboardOpen = true } label: {
                Label("Keyboard", systemImage: "keyboard")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary)
                    .frame(minHeight: 32, alignment: .leading)
                    // 44 points to touch; the row stays as high as it is.
                    .contentShape(Rectangle().inset(by: -6))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Type on the bike")
        }
    }
}

/// Typing on the bike: one field, mirrored onto whatever takes text there (your Mac in ScreenLink, a text box). Each
/// change goes over as backspaces and new text (TextSync), so autocorrect and dictation revising its words stay in step.
/// Return presses Return on the bike and starts a fresh line here.
struct BikeKeyboardSheet: View {
    let arcade: ArcadeController
    @State private var text = ""
    /// What the bike has been sent since the last Return.
    @State private var sent = ""
    @FocusState private var focused: Bool

    private var target: String { arcade.bikeTyping ? arcade.textTarget : "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                PadLabel(target.isEmpty ? "On the bike" : "Typing into")
                Spacer(minLength: 12)
                Button("Done") { arcade.keyboardOpen = false }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .buttonStyle(.pressable)
            }
            Text(arcade.bikeTyping ? (target.isEmpty ? "Tap a text box on the bike" : target) : arcade.statusText)
                .font(.title2.bold())
                .foregroundStyle(target.isEmpty ? Theme.secondary : Theme.text)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            field
                .disabled(target.isEmpty)
                .accessibilityLabel("Type or dictate on the bike")
                .font(.title3)
                .foregroundStyle(Theme.text)
                .focused($focused)
                .textInputAutocapitalization(.sentences)
                .padding(.vertical, 12)
                .fieldShape(focused: focused)
            HStack(spacing: 8) {
                key(word: "esc", "Escape", .escape)
                key(word: "tab", "Tab", .tab)
                Spacer(minLength: 8)
                key("arrow.left", "Left", .left)
                key("arrow.up", "Up", .up)
                key("arrow.down", "Down", .down)
                key("arrow.right", "Right", .right)
            }
        }
        .padding(24)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.background.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
        .onAppear { focused = !target.isEmpty }
        // Another text box on the bike: start fresh, without touching what's already there.
        .onChange(of: target) { _, next in sent = ""; text = ""; focused = !next.isEmpty }
    }

    @ViewBuilder private var field: some View {
        if arcade.textSecret {
            SecureField("", text: $text)
                .onSubmit(enter)
                .onChange(of: text) { _, now in sync(now) }
        } else {
            TextField("", text: $text, axis: .vertical)
                .lineLimit(1...5)
                .onChange(of: text) { _, now in sync(now) }
        }
    }

    /// Sends what changed. A Return in the field (dictation can't add one) presses Return on the bike instead.
    private func sync(_ now: String) {
        guard !target.isEmpty else { sent = ""; text = ""; return }
        if let line = now.firstIndex(of: "\n") {
            arcade.type(TextSync.edits(from: sent, to: String(now[..<line])))
            enter()
            return
        }
        arcade.type(TextSync.edits(from: sent, to: now))
        sent = now
    }

    private func enter() {
        arcade.typeKey(.enter)
        sent = ""
        text = ""
    }

    private func key(_ symbol: String? = nil, word: String? = nil, _ spoken: String, _ which: ArcadeTextKey) -> some View {
        Button { arcade.typeKey(which) } label: {
            Group {
                if let word { Text(word).font(PadStyle.label) } else { Image(systemName: symbol ?? "questionmark").font(.system(size: 16, weight: .semibold)) }
            }
                .foregroundStyle(Theme.secondary)
                .frame(width: 52, height: 44)
                .background(PadStyle.face, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(PadStyle.edge, lineWidth: 1))
        }
        .buttonStyle(.pressable)
        .disabled(target.isEmpty)
        .opacity(target.isEmpty ? 0.4 : 1)
        .accessibilityLabel(spoken)
    }
}

struct LatencyLabel: View {
    let ms: Double?
    var body: some View {
        let color: Color = ms.map { $0 < 60 ? Theme.connected : $0 < 120 ? Theme.amber : Theme.red } ?? Theme.chevron
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(ms.map { "\(Int($0.rounded())) ms" } ?? "— ms")
                .font(.footnote.weight(.medium)).monospacedDigit()
                .foregroundStyle(Theme.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ms.map { "Latency \(Int($0.rounded())) milliseconds" } ?? "Latency not measured yet")
    }
}

struct SampleTag: View {
    var body: some View {
        Text("Sample").font(.caption2.weight(.semibold)).foregroundStyle(Theme.secondary)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .overlay(Capsule().strokeBorder(Theme.unlit, lineWidth: 1))
            .accessibilityLabel("Sample data")
    }
}

/// Over the controls while the link is down: what's happening, and a way out.
struct ConnectionNote: View {
    let arcade: ArcadeController

    var body: some View {
        PadOverlay {
            switch arcade.link {
            case .lost:
                PadNoteText(title: "Can’t Reach the Bike",
                            message: "Make sure \(arcade.gameTitle) is open on the bike and this iPhone is on the same Wi-Fi.")
            default:
                ProgressView().controlSize(.regular).tint(Theme.secondary).padding(.bottom, 6)
                PadNoteText(title: title, message: "Your controls go through as soon as the bike answers.")
            }
            HStack(spacing: 12) {
                if case .lost = arcade.link { Button("Try Again") { arcade.openController() }.buttonStyle(.filledPill) }
                Button("Pair Again") { arcade.showPairing() }.buttonStyle(.pill)
            }
            .padding(.top, 12)
        }
    }

    private var title: String {
        if case .retrying = arcade.link { return "Reconnecting…" }
        return "Connecting to the Bike…"
    }
}
