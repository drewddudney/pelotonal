import SwiftUI
import RideCore

// Mario Kart on the bike's emulator (game `kart` with `controls_only`; Wii or DS): the phone is the wheel. Tilt steers
// and the pedals accelerate. Brake and Look Back sit under the left thumb, Item and Drift under the right, and the
// paddles at the edges shift the bike's gear (its resistance) while the game sets the knob. Menu keys (a D-pad, A, B and
// Start) replace them in the game's menus: the bike says when (`control_mode`), or the rider holds Menu. Menu and Pause are
// small held keys in the middle of the bar, clear of both thumbs; on Mario Kart Wii, Pause opens the game's own pause menu
// (Resume is its Start). The dial shows the steering and the gear, or a boost window's target and gauge; the bike's
// music sits under it.

struct ConsoleKartView: View {
    let arcade: ArcadeController
    let wheel: WheelModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmExit = false

    private var state: ArcadeGameState { arcade.game ?? ArcadeGameState() }
    private var kart: ArcadeKart { state.kart ?? ArcadeKart() }
    private var tint: Color { Theme.rider(arcade.rider) }
    private var live: Bool { arcade.isConnected }
    private var paused: Bool { state.phase == .paused }
    /// The keys send: connected as the runner, and the game isn't paused.
    private var keysLive: Bool { live && arcade.welcome?.role == .runner && !paused }
    private var racing: Bool { live && state.phase == .run }
    /// The paddles shift: racing on Race controls, and the game sets the knob.
    private var paddlesLive: Bool { racing && kart.paddlesShift && !arcade.menuControls }
    /// Manual: the knob shifts and the paddles rest.
    private var knobShifts: Bool { live && state.phase != .lobby && kart.mode != nil && !kart.paddlesShift }
    /// Pause and Exit act only while the bike's state says `kart` and the game is on.
    private var sessionLive: Bool { live && state.game == "kart" && (state.phase == .run || paused) }
    private var shakeToTrick: Bool { arcade.isMarioKartWii && arcade.steeringAvailable }
    /// Mario Kart Wii's own pause menu is up (opened by Pause here).
    private var pauseMenu: Bool { arcade.inGamePauseMenu }

    var body: some View {
        GeometryReader { proxy in
            let keysHeight = max(150, proxy.size.height - PadStyle.barHeight - 1 - 40 - 40)
            // The bar stays above the notes, so the controller can always be closed.
            VStack(spacing: 0) {
                bar.padding(.horizontal, 6)
                ZStack {
                    VStack(spacing: 0) {
                        Group {
                            if arcade.menuControls {
                                menuKeys(height: keysHeight)
                            } else {
                                raceKeys(height: keysHeight)
                            }
                        }
                        .frame(maxHeight: .infinity)
                        .padding(.vertical, 20)
                        footer.frame(height: 40)
                    }
                    .padding(.horizontal, 6)

                    CalibrationGate(wheel: wheel, arcade: arcade, tint: tint,
                                    needed: live && !paused && arcade.steeringAvailable && !arcade.menuControls)
                    if live && paused { pausedNote }
                    if !live { ConnectionNote(arcade: arcade) }
                }
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .confirmationDialog("Save and exit game?", isPresented: $confirmExit, titleVisibility: .visible) {
            Button("Save and Exit Game", role: .destructive) { exitGame() }
            Button("Stay in Game", role: .cancel) {}
        }
        .onChange(of: state.phase) { _, phase in if phase != .paused && !pauseMenu { confirmExit = false } }
        .onChange(of: live) { _, connected in if !connected { confirmExit = false } }
        .onChange(of: pauseMenu) { _, open in if !open && !paused { confirmExit = false } }
        .animation(Motion.fade, value: live)
        .animation(Motion.fade, value: state.phase)
        .animation(Motion.choose(Motion.fade, reduce: reduceMotion), value: arcade.menuControls)
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .defersSystemGestures(on: .all)
    }

    // MARK: Bar and footer

    private var bar: some View {
        ControllerBar(title: arcade.gameTitle, latency: arcade.latency, sample: arcade.isSample) {
            barCenter
        } trailing: {
            BarCloseButton { arcade.closeController() }
        }
    }

    /// Over a race: Menu and Pause, each held about half a second. A bike that can't tell the game's phase keeps the
    /// Race/Menu switch: Menu held, Race a tap.
    @ViewBuilder private var barCenter: some View {
        if sessionLive && !paused {
            if !arcade.menuControls {
                HStack(spacing: 18) {
                    if !arcade.modeFollowsBike || arcade.pauseMenuSupported {
                        PadHoldButton(symbol: "line.3.horizontal", spoken: "Menu keys", tint: tint) {
                            if arcade.modeFollowsBike { arcade.send(.menu) } else { arcade.menuControls = true }
                        }
                    }
                    PadHoldButton(symbol: "pause.fill", spoken: arcade.pauseMenuSupported ? "Pause menu" : "Pause game", tint: tint) {
                        arcade.send(.pause)
                    }
                }
            } else if !arcade.modeFollowsBike && !pauseMenu {
                BarTextButton("Race") { arcade.menuControls = false }
            }
        }
    }

    /// The bike's music in the middle; Recenter at the right while steering.
    private var footer: some View {
        ZStack {
            if let music = arcade.bikeMusic {
                PadMusic(music: music) { arcade.music($0) }
            }
            HStack {
                KeyboardLink(arcade: arcade)
                Spacer(minLength: 0)
                if arcade.steeringAvailable && !arcade.menuControls {
                    Button { arcade.recenterSteering() } label: {
                        Text("Recenter").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Hold the phone level again to set the wheel’s center.")
                }
            }
        }
        .padding(.horizontal, 6)
    }

    // MARK: Race

    private func raceKeys(height: CGFloat) -> some View {
        let side: CGFloat = 148
        return HStack(spacing: 12) {
            paddle(up: false, height: height * 0.62)
            VStack(spacing: 12) {
                hold("Brake", .brake)
                if !shakeToTrick { hold("Trick", .trick) }
                hold("Look Back", .lookBack)
            }
            .frame(width: side)
            SteerDial(wheel: wheel, tint: tint, active: racing) {
                dialCenter
            }
            .frame(maxWidth: .infinity)
            .allowsHitTesting(false)
            VStack(spacing: 12) {
                hold("Item", .item)
                hold("Drift", .drift)
            }
            .frame(width: side)
            paddle(up: true, height: height * 0.62)
        }
    }

    /// A boost window while one is open (or just ended); else the gear (and the resistance it set) when the game shifts;
    /// otherwise the steering in degrees.
    @ViewBuilder private var dialCenter: some View {
        if racing && !arcade.menuControls, let boost = state.boost {
            BoostGauge(boost: boost)
        } else if let gear = kart.gear {
            VStack(spacing: 0) {
                PadLabel("Gear")
                PadFigure(value: "\(gear)", font: .largeTitle.bold())
                    .padding(.top, 2)
                if let res = kart.res {
                    Text("Resistance \(res)")
                        .font(.footnote.weight(.medium)).monospacedDigit()
                        .foregroundStyle(Theme.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        } else {
            SteerDegrees(wheel: wheel)
        }
    }

    /// A paddle, up at the screen's edge where a real one sits behind the wheel (clear of a resting thumb).
    private func paddle(up: Bool, height: CGFloat) -> some View {
        let hint: ArcadeKart.Hint = up ? .up : .down
        return VStack(spacing: 0) {
            PadTapKey(title: up ? "+" : "−", caption: knobShifts ? "Knob" : "Gear", letter: true, tint: tint,
                      enabled: paddlesLive, suggested: kart.hint == hint,
                      spoken: up ? "Shift up" : "Shift down") {
                arcade.send(up ? .shift : .shiftDown)
            }
            .frame(width: 62, height: max(96, height))
            Spacer(minLength: 0)
        }
    }

    private func hold(_ title: String, _ button: ArcadeHeldButton) -> some View {
        PadHoldKey(title: title, tint: tint, enabled: keysLive) { arcade.hold(button, pressed: $0) }
    }

    // MARK: Menu

    private func menuKeys(height: CGFloat) -> some View {
        let cell = min(74, max(48, (height - 12) / 3))
        return HStack(spacing: 24) {
            PadCross(tint: tint, enabled: keysLive, cell: cell) { button, down in arcade.hold(button, pressed: down) }
                .padding(.leading, 8)
            VStack(spacing: 6) {
                if pauseMenu {
                    PadLabel("Paused")
                    Button { confirmExit = true } label: {
                        Text("Exit Game").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.red)
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .disabled(!sessionLive)
                }
            }
            .frame(maxWidth: .infinity)
            // In the game's pause menu, its Start resumes the race.
            PadFaceKeys(tint: tint, enabled: keysLive, cell: cell, start: pauseMenu ? "Resume" : "Start") { button, down in
                arcade.hold(button, pressed: down)
            }
            .padding(.trailing, 8)
        }
    }

    // MARK: Paused

    private var pausedNote: some View {
        PadOverlay {
            PadNoteText(title: "Paused", message: nil)
            HStack(spacing: 12) {
                Button("Resume") { arcade.send(.resume) }.buttonStyle(.filledPill)
                Button { confirmExit = true } label: { Text("Exit Game").foregroundStyle(Theme.red) }.buttonStyle(.pill)
            }
            .padding(.top, 12)
            .disabled(!sessionLive)
        }
    }

    /// The confirmation's Save and exit: the only place this screen sends `end_run`, always with `confirmed`.
    private func exitGame() {
        guard sessionLive else { return }
        arcade.send(.endRun, confirmed: true)
    }
}

/// A boost window in the dial: the watts to reach, big, with a ring that fills with the watts now and the time left; then
/// Boost (green) or Missed.
private struct BoostGauge: View {
    let boost: ArcadeBoost

    var body: some View {
        let color = boost.earned ? Theme.connected : Theme.amber
        ZStack {
            if boost.open { Circle().inset(by: 36).stroke(Theme.unlit, lineWidth: 6) }
            Circle()
                .inset(by: 36)
                .trim(from: 0, to: boost.earned ? 1 : boost.open ? boost.progress : 0)
                .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.15), value: boost.progress)
            VStack(spacing: 2) {
                if boost.open {
                    PadLabel(boost.launch ? "Start Boost" : "Boost")
                    if let target = boost.target {
                        PadFigure(value: "\(target)", unit: "W")
                    }
                    if let ms = boost.remainingMs {
                        Text(String(format: "%.1f s", Double(ms) / 1000))
                            .font(.subheadline.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(Theme.amber)
                    }
                } else {
                    Text(boost.earned ? "Boost" : "Missed")
                        .font(boost.earned ? .title.bold() : .title2.bold())
                        .foregroundStyle(boost.earned ? Theme.connected : Theme.secondary)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(boost.open ? "Boost: reach \(boost.target ?? 0) watts" : boost.earned ? "Boost earned" : "Boost missed")
    }
}

/// "Hold It Level" until the wheel has a center.
private struct CalibrationGate: View {
    let wheel: WheelModel
    let arcade: ArcadeController
    let tint: Color
    let needed: Bool

    var body: some View {
        let show = needed && !wheel.calibrated
        ZStack {
            if show {
                CalibrationCard(arcade: arcade, wheel: wheel, tint: tint).transition(.opacity)
            }
        }
        .animation(Motion.fade, value: show)
    }
}
