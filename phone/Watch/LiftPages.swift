import SwiftUI
#if canImport(WatchKit)
import WatchKit
#endif
import RideCore

/// A lift on the gym's Tonal gets the original Tonal watch's pages: the weight in the middle (where it
/// opens), the workout's controls on the left, the music on the right, the same sides as a ride and the Workout app.
/// A lift is always these pages, never the bike's (WorkoutPages): while the Tonal isn't there to control (the link
/// dropped, is still coming up, or the Tonal app is too old to send its controls), the middle page is the heart rate, the
/// time and Reconnect to Tonal, and the controls are Reconnect, Water Lock and End.

// MARK: - Look

/// A lift's pages in Apple's own type: round figures, the wearer's colour for their weight (as on the Tonal's dial), and
/// the wearer's own heart rate on every one of them, whoever is lifting.
enum LiftLook {
    static let pause = Color(hex: 0xFFD60A)
    static let resume = Color(hex: 0x30D158)
    static let end = Color(hex: 0xFF453A)
    static let lock = Color(hex: 0x64D2FF)
    /// The Tonal's rest colour (ice blue).
    static let rest = Color(hex: 0x6FD3FF)
    static let quiet = Color.white.opacity(0.16)
    /// The first line stands beside the clock and leaves it its room.
    static let top: CGFloat = 17
    static let clockRoom: CGFloat = 58
    /// 40 and 41 mm: a size smaller.
    static let small: Bool = {
        #if DEBUG
        if BikeDemo.small { return true }
        #endif
        return WKInterfaceDevice.current().screenBounds.height < 220
    }()

    static func figure(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold, design: .rounded) }

    static func pounds(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }
}

/// A button that gives a little under the finger.
struct LiftPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// The wearer's heart rate, now.
struct LiftHeart: View {
    var bpm: Double?
    var size: CGFloat
    var unit = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: size * 0.16) {
            Image(systemName: "heart.fill").font(.system(size: size * 0.52, weight: .semibold)).foregroundStyle(Theme.heart)
            Text(bpm.map { String(Int($0.rounded())) } ?? "--")
                .font(LiftLook.figure(size)).foregroundStyle(bpm == nil ? Theme.tertiary : Theme.text)
                .monospacedDigit().contentTransition(.numericText())
            if unit { Text("BPM").font(.footnote.weight(.semibold)).foregroundStyle(Theme.tertiary) }
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(bpm.map { "Your heart rate \(Int($0.rounded()))" } ?? "No heart rate yet")
    }
}

/// The time left of a rest, counting down by itself (watchOS keeps a timer text current, wrist down too) or standing
/// still while the Tonal is paused; otherwise the workout's time.
struct LiftClock: View {
    var rest: RestCountdown?
    var elapsed: Double
    var size: CGFloat
    var body: some View {
        if let rest {
            TimelineView(.explicit([rest.endsAt])) { _ in
                if rest.showing(at: Date()) { countdown(rest) } else { time }
            }
        } else {
            time
        }
    }

    private var time: some View {
        Text(watchClock(elapsed)).font(LiftLook.figure(size)).monospacedDigit().foregroundStyle(Theme.secondary).lineLimit(1)
            .accessibilityLabel("Workout time \(watchClock(elapsed))")
    }

    private func countdown(_ rest: RestCountdown) -> some View {
        let now = Date()
        return HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text("Rest").font(.footnote.weight(.semibold))
            Group {
                if rest.frozen { Text(Self.clock(rest.frozenSeconds)) }
                else { Text(timerInterval: min(now, rest.endsAt)...rest.endsAt, countsDown: true) }
            }
            .font(LiftLook.figure(size)).monospacedDigit().multilineTextAlignment(.trailing)
        }
        .foregroundStyle(rest.frozen ? Theme.tertiary : LiftLook.rest)
        .lineLimit(1).fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(rest.frozen ? "Rest paused, \(rest.frozenSeconds) seconds left"
                                        : "Rest, \(Int(rest.remaining(at: now).rounded(.up))) seconds left")
    }

    /// "0:42", "1:30": a rest's time left in whole seconds.
    static func clock(_ seconds: Int) -> String {
        let seconds = max(0, seconds)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// The line beside the clock: what is going on, or for a few seconds why a tap did nothing.
struct LiftStatus: View {
    var text: String
    var color: Color
    var note: String?
    var body: some View {
        HStack(spacing: 5) {
            if note == nil { Circle().fill(color).frame(width: 7, height: 7).accessibilityHidden(true) }
            Text(note ?? text).font(.footnote.weight(.semibold)).foregroundStyle(note == nil ? Theme.text : LiftLook.pause)
                .lineLimit(note == nil ? 1 : 2).minimumScaleFactor(0.75)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 20, alignment: note == nil ? .center : .top)      // a note's second line pushes nothing down
        .padding(.trailing, LiftLook.clockRoom)
    }
}

/// A page of a lift: from the clock's line down to the page dots, never scrolling.
struct LiftPage<Content: View>: View {
    var spacing: CGFloat = 0
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 4)
            .padding(.top, LiftLook.top)
            #if DEBUG
            .frame(width: BikeDemo.small ? 176 : nil, height: BikeDemo.small ? 215 - 19 : nil)   // the room a 41 mm watch gives
            .frame(maxHeight: .infinity, alignment: .top)
            #endif
            .ignoresSafeArea(edges: .top)
            .background(Theme.watchBackground.ignoresSafeArea())
    }
}

// MARK: - Weight (middle)

/// The middle page. In the wearer's own set: the movement, their weight with − and + (and the Digital Crown) and weight
/// on or off. In the partner's set the weight isn't theirs to change, so the page is their own heart rate, big, with the
/// partner's weight small and, while it is on, the button that takes it off. The heart rate is on both, always.
struct LiftWeightPage: View {
    @ObservedObject var tonal: TonalLink
    @ObservedObject var controls: TonalControls
    var wearer: Rider
    var heartRate: Double?
    var maxHeart: Int?
    var elapsed: Double
    @State private var crown: Double = 0
    @State private var crownReady = false

    var body: some View {
        let live = tonal.live ?? TonalLive()
        let shown = controls.shownWeight
        LiftPage {
            LiftStatus(text: status(live), color: statusColor(live), note: controls.note)
            if live.yourSet(wearer) { mine(live, shown) } else { theirs(live, shown) }
        }
        // The Digital Crown only ever means weight.
        .focusable(true)
        .focusEffectDisabled()
        .digitalCrownRotation($crown, from: live.weightKnown ? live.minWeight : 0, through: max(live.maxWeight, 1), by: 1,
                              sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
        .onAppear { crown = shown ?? 0; crownReady = true }
        .onChange(of: shown) { _, value in if let value, abs(value - crown) >= 0.5 { crown = value } }
        .onChange(of: crown) { _, value in
            guard crownReady, let shown = controls.shownWeight, abs(value - shown) >= 0.5 else { return }
            // Turned when the weight can't change (mid-set): the crown goes back, so the next turn starts from the weight.
            if !controls.turn(to: value) { crown = shown }
        }
    }

    @ViewBuilder private func mine(_ live: TonalLive, _ shown: Double?) -> some View {
        let canChange = tonal.takesControls && live.canChangeWeight(for: wearer)
        Spacer(minLength: 0)
        HStack(spacing: 2) {
            step("minus", label: "Less weight", enabled: canChange) { controls.step(-1) }
            VStack(spacing: -4) {
                Text(shown.map(LiftLook.pounds) ?? "--")
                    .font(LiftLook.figure(LiftLook.small ? 50 : 60))
                    .foregroundStyle(live.paused ? Theme.tertiary : live.weightOn ? Theme.rider(wearer) : Theme.text)
                    .opacity(controls.target == nil ? 1 : 0.6)
                    .monospacedDigit().contentTransition(.numericText())
                    .lineLimit(1).minimumScaleFactor(0.55)
                Text(live.weightIsTotal ? "lb total" : "lb").font(.footnote.weight(.semibold)).foregroundStyle(Theme.tertiary)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(shown.map { "\(LiftLook.pounds($0)) pounds\(live.weightIsTotal ? " total" : "")" } ?? "No weight yet")
            step("plus", label: "More weight", enabled: canChange) { controls.step(1) }
        }
        Spacer(minLength: 0)
        weightButton(live)
        Spacer(minLength: 0)
        HStack(alignment: .firstTextBaseline) {
            LiftHeart(bpm: heartRate, size: 28)
            Spacer(minLength: 4)
            LiftClock(rest: tonal.rest, elapsed: elapsed, size: 20)
        }
        zoneBar.padding(.top, 2)
    }

    @ViewBuilder private func theirs(_ live: TonalLive, _ shown: Double?) -> some View {
        Spacer(minLength: 0)
        LiftHeart(bpm: heartRate, size: LiftLook.small ? 50 : 62, unit: true).minimumScaleFactor(0.7)
        zoneBar.padding(.top, 2)
        if zone > 0 {
            Text("Zone \(zone) · \(Effort.zoneNames[zone - 1])").font(.footnote.weight(.semibold))
                .foregroundStyle(zone == 1 ? Theme.tertiary : Theme.zone(zone)).lineLimit(1)
                .padding(.top, 5)
        }
        Spacer(minLength: 0)
        HStack(alignment: .firstTextBaseline) {
            if live.weightKnown, let shown {
                Text("\(LiftLook.pounds(shown)) lb").font(LiftLook.figure(20))
                    .foregroundStyle(live.weightOn ? statusColor(live) : Theme.secondary).monospacedDigit()
                    .accessibilityLabel("Their weight, \(LiftLook.pounds(shown)) pounds")
            }
            Spacer(minLength: 4)
            LiftClock(rest: tonal.rest, elapsed: elapsed, size: 20)
        }
        // Always there, so that nothing jumps when their weight goes on or off. Off is anyone's to press, on is theirs.
        Group {
            if live.weightOn || controls.busy == .weight(on: false) {
                weightButton(live)
            } else {
                Text("Weight off").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(Color.white.opacity(0.07), in: Capsule())
            }
        }
        .padding(.top, 6)
    }

    // MARK: Parts

    private var zone: Int { heartRate.flatMap { bpm in maxHeart.map { Effort.zone(bpm: bpm, maxHeart: $0) } } ?? 0 }
    @ViewBuilder private var zoneBar: some View {
        if maxHeart != nil { Theme.ZoneBar(zone: zone > 0 ? zone : nil, height: 4, gap: 3) }
    }

    private func whose(_ live: TonalLive) -> Rider? { live.turn.min(by: { $0.id < $1.id }) }

    private func status(_ live: TonalLive) -> String {
        if live.paused { return "Paused" }
        if !live.yourSet(wearer) { return whose(live).map { "\($0.name)’s set" } ?? "Partner’s set" }
        if let move = tonal.words?.movement, !move.isEmpty { return move }
        return "Lifting"
    }
    private func statusColor(_ live: TonalLive) -> Color {
        if live.paused { return LiftLook.pause }
        return Theme.rider(live.yourSet(wearer) ? wearer : whose(live) ?? .unassigned)
    }

    private func step(_ icon: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(Theme.text.opacity(enabled ? 1 : 0.35))
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(enabled ? 0.18 : 0.08), in: Circle())
        }
        .buttonStyle(LiftPress())
        .accessibilityLabel(label)
    }

    private func weightButton(_ live: TonalLive) -> some View {
        let busy: Bool = { if case .weight = controls.busy { return true } else { return false } }()
        return Button { controls.toggleWeight(shown: live) } label: {
            HStack(spacing: 6) {
                if busy { ProgressView().tint(live.weightOn ? Theme.text : .black).frame(width: 16, height: 16) }
                Text(live.weightOn ? "Turn Weight Off" : "Turn Weight On").font(.system(size: 17, weight: .semibold))
            }
            .foregroundStyle(live.weightOn ? Theme.text : Color.black)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(live.weightOn ? LiftLook.quiet : Theme.rider(wearer), in: Capsule())
        }
        .buttonStyle(LiftPress())
        .accessibilityLabel(live.weightOn ? "Turn the weight off" : "Turn the weight on")
    }
}

// MARK: - Reconnect (middle, without the Tonal)

/// A lift's middle page while the watch has no Tonal to control: still the lift, with its heart rate, time and calories
/// (the watch goes on recording), and Reconnect. The link retries by itself; the button starts it over. The weight page
/// takes its place the moment the Tonal's controls arrive.
struct LiftReconnectPage: View {
    @ObservedObject var controls: TonalControls
    @ObservedObject var tonal: TonalLink
    var wearer: Rider
    var heartRate: Double?
    var calories: Double?
    var elapsed: Double
    var paused: Bool

    var body: some View {
        let notice = tonal.notice
        LiftPage {
            LiftStatus(text: notice.title, color: notice.trying ? LiftLook.pause : Theme.unlit, note: controls.note)
            Spacer(minLength: 0)
            LiftHeart(bpm: heartRate, size: LiftLook.small ? 42 : 52, unit: true).minimumScaleFactor(0.7)
            HStack(alignment: .firstTextBaseline) {
                LiftClock(rest: nil, elapsed: elapsed, size: 20).opacity(paused ? 0.5 : 1)
                Spacer(minLength: 4)
                Text(calories.map { "\(Int($0.rounded())) cal" } ?? "").font(LiftLook.figure(20)).monospacedDigit()
                    .foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 0)
            Button {
                WKInterfaceDevice.current().play(notice.canRetry ? .click : .failure)
                tonal.reconnect()
            } label: {
                HStack(spacing: 6) {
                    if notice.trying { ProgressView().tint(.black).frame(width: 16, height: 16) }
                    Text(notice.trying ? LiftLinkNotice.buttonTrying : LiftLinkNotice.button)
                        .font(.system(size: 17, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                }
                .foregroundStyle(notice.canRetry ? Color.black : Theme.tertiary)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(notice.canRetry ? Theme.rider(wearer) : LiftLook.quiet, in: Capsule())
            }
            .buttonStyle(LiftPress())
            .accessibilityLabel(notice.trying ? "Reconnecting to the Tonal. Double tap to start over" : LiftLinkNotice.button)
            Text(notice.detail).font(.caption2).foregroundStyle(Theme.tertiary)
                .lineLimit(LiftLook.small ? 3 : 2).minimumScaleFactor(0.8)
                .padding(.top, 6)
        }
    }
}

// MARK: - Controls (left)

/// The Tonal workout's own controls on one screen, no scrolling: Pause or Resume across the top, Back and Skip, then
/// Water Lock and End. Each has its colour, as in Apple's Workout app. End asks first.
struct LiftControlsPage: View {
    @ObservedObject var tonal: TonalLink
    @ObservedObject var controls: TonalControls
    var wearer: Rider
    var heartRate: Double?
    /// The watch's workout is running or paused (End saves it).
    var canEnd: Bool
    @Binding var confirmEnd: Bool
    private let waterLock = WKInterfaceDevice.current().waterResistanceRating != .ipx7

    var body: some View {
        let paused = tonal.live?.paused == true
        // No Tonal to control: Reconnect stands where its Pause was, and Back and Skip are away until it is there.
        let lost: LiftLinkNotice? = tonal.takesControls ? nil : tonal.notice
        LiftPage(spacing: 6) {
            Group {
                if let note = controls.note { LiftStatus(text: "", color: .clear, note: note) }
                else { LiftHeart(bpm: heartRate, size: 20) }
            }
            .frame(height: 24)
            .padding(.bottom, 1)
            if let lost {
                control(lost.trying ? "Reconnecting" : "Reconnect", "arrow.clockwise", lost.canRetry ? LiftLook.pause : Theme.tertiary, wide: true,
                        busy: lost.trying) {
                    WKInterfaceDevice.current().play(lost.canRetry ? .click : .failure)
                    tonal.reconnect()
                }
                .accessibilityLabel(LiftLinkNotice.button)
            } else {
                control(paused ? "Resume" : "Pause", paused ? "play.fill" : "pause.fill", paused ? LiftLook.resume : LiftLook.pause, wide: true,
                        busy: controls.busy == .pause || controls.busy == .resume) { controls.pauseOrResume(paused: paused) }
                // Dim in the partner's set, where only they go back or skip.
                let mine = tonal.live?.yourSet(wearer) != false
                HStack(spacing: 6) {
                    control("Back", "backward.end.fill", nil, busy: controls.busy == .previous) { controls.previous() }
                    control("Skip", "forward.end.fill", nil, busy: controls.busy == .next) { controls.next() }
                }
                .opacity(mine ? 1 : 0.4)
                .accessibilityHint(mine ? "" : "It’s your partner’s set")
            }
            HStack(spacing: 6) {
                if waterLock {
                    control("Lock", "drop.fill", LiftLook.lock) { WKInterfaceDevice.current().enableWaterLock() }
                }
                control("End", "xmark", LiftLook.end) { confirmEnd = true }
                    .disabled(!canEnd).opacity(canEnd ? 1 : 0.4)
            }
            if lost != nil {
                Text("Until the Tonal is back, End only ends this watch’s workout.")
                    .font(.caption2).foregroundStyle(Theme.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// No colour: the plain grey of a button that only moves through the workout.
    private func control(_ title: String, _ icon: String, _ color: Color?, wide: Bool = false, busy: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            let glyph = Group {
                if busy { ProgressView().tint(color ?? Theme.text).frame(width: 20, height: 20) }
                else { Image(systemName: icon).font(.system(size: wide ? 22 : 19, weight: .semibold)) }
            }
            .frame(height: 22)
            Group {
                if wide {
                    HStack(spacing: 8) { glyph; Text(title).font(.system(size: 19, weight: .semibold)) }
                } else {
                    VStack(spacing: 3) { glyph; Text(title).font(.system(size: 13, weight: .semibold)) }
                }
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(color ?? Theme.text)
            .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 60)
            .background((color ?? .white).opacity(color == nil ? 0.16 : 0.24), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(LiftPress())
        .accessibilityLabel(title)
    }
}

// MARK: - Music (right)

/// The Tonal's music (its own library, or what a phone casts to it): the track, previous / play-pause / next, while the
/// Tonal's own player is playing (or played in the last 5 minutes). Otherwise the iPhone's Now Playing, which is what
/// plays when the phone AirPlays to the Tonal (a loaded but paused Tonal track mustn't win: Skip would skip the
/// Tonal's silent playlist instead of the iPhone's music).
struct LiftMusicPage: View {
    @ObservedObject var tonal: TonalLink
    @ObservedObject var controls: TonalControls
    @State private var showPhone = false

    var body: some View {
        Group {
            if let live = tonal.live, live.musicLoaded, tonal.tonalMusicActive { player(live) } else { NowPlayingView() }
        }
        .sheet(isPresented: $showPhone) { NowPlayingView() }
        .background(Theme.watchBackground.ignoresSafeArea())
    }

    private func player(_ live: TonalLive) -> some View {
        let words = tonal.words
        return LiftScroll {
            VStack(alignment: .leading, spacing: 0) {
                LiftStatus(text: live.musicFromPhone ? "Phone on the Tonal" : "Tonal music", color: Theme.accent, note: controls.note)
                Text(words.map { $0.title.isEmpty ? "Unknown track" : $0.title } ?? " ")
                    .font(.system(size: 21, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(2)
                    .padding(.top, 10)
                Text(words?.artist ?? "").font(.subheadline).foregroundStyle(Theme.tertiary).lineLimit(1)
                    .padding(.top, 2)
                HStack {
                    transport("backward.fill", label: "Previous track", size: 44) { controls.music(.musicPrevious) }
                    Spacer(minLength: 4)
                    transport(live.musicPlaying ? "pause.fill" : "play.fill", label: live.musicPlaying ? "Pause" : "Play",
                              size: 60, prominent: true) { controls.music(live.musicPlaying ? .musicPause : .musicPlay) }
                    Spacer(minLength: 4)
                    transport("forward.fill", label: "Next track", size: 44) { controls.music(.musicNext) }
                }
                .padding(.top, 18)
                Button { showPhone = true } label: {
                    Text("iPhone audio").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.plain)
                .padding(.top, 10)
            }
            .padding(.horizontal, 4)
            .padding(.top, LiftLook.top)
        }
        .ignoresSafeArea(edges: .top)
    }

    private func transport(_ icon: String, label: String, size: CGFloat, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: prominent ? 22 : 16, weight: .bold))
                .foregroundStyle(prominent ? Color.black : Theme.text)
                .frame(width: size, height: size)
                .background(prominent ? Theme.text : LiftLook.quiet, in: Circle())
        }
        .buttonStyle(LiftPress())
        .accessibilityLabel(label)
    }
}

// MARK: - Scrolling

/// A page's scroll container. Screenshots (DEBUG) can draw it flat, since ImageRenderer can't draw inside a ScrollView.
struct LiftScroll<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        #if DEBUG
        if LiftScrollFlat.on {
            content.fixedSize(horizontal: false, vertical: true).frame(maxHeight: .infinity, alignment: .top).clipped()
        } else {
            ScrollView { content }
        }
        #else
        ScrollView { content }
        #endif
    }
}

#if DEBUG
enum LiftScrollFlat { static var on = false }
#endif

// MARK: - Which pages

/// The middle page: a lift's weight, or Reconnect to Tonal while its Tonal isn't there; a ride's metrics.
struct WorkoutMiddlePage: View {
    @ObservedObject var workout: WorkoutManager
    @ObservedObject var tonal: TonalLink
    @ObservedObject var sensor: BikeSensor
    @Binding var showBike: Bool
    var body: some View {
        switch WorkoutPages.choose(lift: workout.isTonal, tonalControls: tonal.takesControls) {
        case .lift:
            LiftWeightPage(tonal: tonal, controls: workout.controls, wearer: workout.liftWearer, heartRate: workout.heartRate,
                           maxHeart: workout.maxHeart, elapsed: workout.elapsed)
        case .liftWithoutTonal:
            LiftReconnectPage(controls: workout.controls, tonal: tonal, wearer: workout.liftWearer, heartRate: workout.heartRate,
                              calories: workout.activeCalories, elapsed: workout.elapsed, paused: workout.phase == "paused")
        case .ride:
            RideMetricsPage(workout: workout, sensor: sensor, showBike: $showBike)
        }
    }
}

struct WorkoutLeftPage: View {
    @ObservedObject var workout: WorkoutManager
    @ObservedObject var tonal: TonalLink
    @ObservedObject var sensor: BikeSensor
    @Binding var confirmEnd: Bool
    @Binding var showBike: Bool
    var body: some View {
        if WorkoutPages.choose(lift: workout.isTonal, tonalControls: tonal.takesControls).isLift {
            LiftControlsPage(tonal: tonal, controls: workout.controls, wearer: workout.liftWearer, heartRate: workout.heartRate, canEnd: workout.phase == "running" || workout.phase == "paused",
                             confirmEnd: $confirmEnd)
        } else {
            RideControlsPage(workout: workout, sensor: sensor, confirmEnd: $confirmEnd, showBike: $showBike)
        }
    }
}

struct WorkoutRightPage: View {
    @ObservedObject var workout: WorkoutManager
    @ObservedObject var tonal: TonalLink
    @ObservedObject var sensor: BikeSensor
    var body: some View {
        // Without the Tonal, a lift's music is the iPhone's Now Playing (LiftMusicPage), never the bike's player.
        if WorkoutPages.choose(lift: workout.isTonal, tonalControls: tonal.takesControls).isLift {
            LiftMusicPage(tonal: tonal, controls: workout.controls)
        } else {
            RideMusicPage(workout: workout, sensor: sensor)
        }
    }
}
