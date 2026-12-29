import SwiftUI
#if canImport(WatchKit)
import WatchKit
#endif
import RideCore

/// A lift on the gym's Tonal gets the original Tonal watch's pages: the weight in the middle (where it
/// opens), the workout's controls on the left, the music on the right, the same sides as a ride and the Workout app.
/// A lift is always these pages, never the bike's (WorkoutPages): while the Tonal isn't there to control (the link
/// dropped, is still coming up, or the Tonal app is too old to send its controls), the middle page is the heart rate, the
/// time and Reconnect to Tonal, and the controls are Reconnect and End.

// MARK: - Look

/// Shared sizing and colors for the workout pages.
enum WorkoutLook {
    static let pause = Color(hex: 0xFFD60A)
    static let resume = Color(hex: 0x30D158)
    static let end = Color(hex: 0xFF453A)
    /// The Tonal's rest colour (ice blue).
    static let rest = Color(hex: 0x6FD3FF)
    static let quiet = Color.white.opacity(0.16)
    /// The first line stands beside the clock and leaves it its room.
    static let top: CGFloat = 14
    static let clockRoom: CGFloat = 58
    /// 40 and 41 mm: a size smaller.
    static let small: Bool = {
        #if DEBUG
        if BikeDemo.small { return true }
        #endif
        return WKInterfaceDevice.current().screenBounds.height < 220
    }()

    // Reserve the clock line and page dots at both ends. Small watches keep full-sized tap targets.
    static let scale: CGFloat = {
        #if DEBUG
        if BikeDemo.small { return 0.84 }
        #endif
        return min(1, max(0.78, (WKInterfaceDevice.current().screenBounds.height - 42) / 206))
    }()

    static func figure(_ size: CGFloat) -> Font { .system(size: size, weight: .bold) }

    static func pounds(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }
}

/// A button that gives a little under the finger.
struct WorkoutPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// The wearer's heart rate, now.
struct WorkoutHeart: View {
    var bpm: Double?
    var size: CGFloat
    var unit = false
    var body: some View {
        HStack(spacing: size * 0.20) {
            Image(systemName: "heart.fill").font(.system(size: size * 0.49, weight: .semibold)).foregroundStyle(Theme.heart)
            Text(bpm.map { String(Int($0.rounded())) } ?? "--")
                .font(WorkoutLook.figure(size)).foregroundStyle(bpm == nil ? Theme.tertiary : Theme.text)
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
struct WorkoutClock: View {
    var rest: RestCountdown?
    var elapsed: Double
    var size: CGFloat
    var color: Color = .white
    var standalone = false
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
        Text(watchClock(elapsed)).font(.system(size: size, weight: .semibold)).monospacedDigit()
            .foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.57)
            .accessibilityLabel("Workout time \(watchClock(elapsed))")
    }

    private func countdown(_ rest: RestCountdown) -> some View {
        let now = Date()
        return HStack(alignment: .firstTextBaseline, spacing: 5) {
            if !standalone { Text("Rest").font(.system(size: 14 * WorkoutLook.scale, weight: .semibold)) }
            Group {
                if rest.frozen { Text(Self.clock(rest.frozenSeconds)) }
                else { Text(timerInterval: min(now, rest.endsAt)...rest.endsAt, countsDown: true) }
            }
            .font(WorkoutLook.figure(size)).monospacedDigit().multilineTextAlignment(standalone ? .center : .trailing)
        }
        .foregroundStyle(rest.frozen ? Theme.tertiary : WorkoutLook.rest)
        .lineLimit(1).minimumScaleFactor(0.65)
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
struct WorkoutHeader: View {
    var text: String
    var color: Color
    var note: String? = nil
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            if note == nil {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(color).accessibilityHidden(true)
                } else {
                    Theme.Dot(color: color, size: 6)
                }
            }
            Text(note ?? text)
                .font(.system(size: WorkoutLook.small ? 13 : 14, weight: .semibold))
                .foregroundStyle(note == nil ? Theme.text : WorkoutLook.pause)
                .lineLimit(2).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 25)
        .padding(.leading, 9)
        .padding(.trailing, WorkoutLook.clockRoom)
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
            .padding(.top, WorkoutLook.top)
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
        // Redraw the whole layout when the countdown expires, even if no new packet arrives.
        let rest = live.weightOn ? nil : tonal.rest
        TimelineView(.explicit([rest?.endsAt ?? .distantFuture])) { _ in
            let activeRest = rest.flatMap { $0.showing(at: .now) ? $0 : nil }
            LiftPage {
                WorkoutHeader(text: status(live),
                              color: activeRest != nil && !live.paused && live.yourSet(wearer) ? WorkoutLook.rest : statusColor(live),
                              note: controls.note)
                if live.yourSet(wearer) { mine(live, shown, activeRest) } else { theirs(live, shown) }
            }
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

    @ViewBuilder private func mine(_ live: TonalLive, _ shown: Double?, _ rest: RestCountdown?) -> some View {
        let scale = WorkoutLook.scale
        if let rest {
            HStack(spacing: 8) {
                Text("Rest").font(.system(size: 15 * scale, weight: .semibold)).foregroundStyle(WorkoutLook.rest)
                WorkoutHeart(bpm: heartRate, size: 16 * scale)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 2 * scale)
            WorkoutClock(rest: rest, elapsed: elapsed, size: (WorkoutLook.small ? 47 : 55) * scale, standalone: true)
                .frame(maxWidth: .infinity).frame(height: (WorkoutLook.small ? 50 : 60) * scale)
        }
        Spacer(minLength: 0)
        weightRow(live, shown, compact: rest != nil)
        Spacer(minLength: 0)
        weightButton(live)
            .padding(.bottom, rest == nil ? 0 : WorkoutLook.small ? 2 : 13 * scale)
        if rest == nil {
            Spacer(minLength: 0)
            HStack {
                WorkoutHeart(bpm: heartRate, size: 26 * scale)
                Spacer(minLength: 4)
                WorkoutClock(rest: nil, elapsed: elapsed, size: 22 * scale)
            }
            .padding(.horizontal, 5)
            zoneBar.padding(.horizontal, 3).padding(.top, 3)
        }
    }

    private func weightRow(_ live: TonalLive, _ shown: Double?, compact: Bool) -> some View {
        let canChange = tonal.takesControls && live.canChangeWeight(for: wearer)
        let size = (compact ? 30 : 64) * WorkoutLook.scale
        return HStack(spacing: 2) {
            step("minus", label: "Less weight", enabled: canChange) { controls.step(-1) }
            VStack(spacing: compact ? -1 : -5) {
                Text(shown.map(WorkoutLook.pounds) ?? "--")
                    .font(WorkoutLook.figure(size))
                    .foregroundStyle(live.paused ? Theme.tertiary : live.weightOn ? Theme.rider(wearer) : Theme.text)
                    .opacity(controls.target == nil ? 1 : 0.6)
                    .monospacedDigit().contentTransition(.numericText())
                    .lineLimit(1).minimumScaleFactor(0.34)
                Text(live.weightIsTotal ? "lb total" : "lb")
                    .font(.system(size: WorkoutLook.small ? 12 : 14, weight: .semibold))
                    .foregroundStyle(Theme.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(shown.map { "\(WorkoutLook.pounds($0)) pounds\(live.weightIsTotal ? " total" : "")" } ?? "No weight yet")
            step("plus", label: "More weight", enabled: canChange) { controls.step(1) }
        }
    }

    @ViewBuilder private func theirs(_ live: TonalLive, _ shown: Double?) -> some View {
        Spacer(minLength: 0)
        WorkoutHeart(bpm: heartRate, size: WorkoutLook.small ? 50 : 62, unit: true).minimumScaleFactor(0.7)
        zoneBar.padding(.top, 2)
        if zone > 0 {
            Text("Zone \(zone) · \(Effort.zoneNames[zone - 1])").font(.footnote.weight(.semibold))
                .foregroundStyle(zone == 1 ? Theme.tertiary : Theme.zone(zone)).lineLimit(1)
                .padding(.top, 5)
        }
        Spacer(minLength: 0)
        HStack(alignment: .firstTextBaseline) {
            if live.weightKnown, let shown {
                Text("\(WorkoutLook.pounds(shown)) lb").font(WorkoutLook.figure(20))
                    .foregroundStyle(live.weightOn ? statusColor(live) : Theme.secondary).monospacedDigit()
                    .accessibilityLabel("Their weight, \(WorkoutLook.pounds(shown)) pounds")
            }
            Spacer(minLength: 4)
            WorkoutClock(rest: tonal.rest, elapsed: elapsed, size: 20)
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
        if live.paused { return WorkoutLook.pause }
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
        .buttonStyle(WorkoutPress())
        .accessibilityLabel(label)
    }

    private func weightButton(_ live: TonalLive) -> some View {
        let busy: Bool = { if case .weight = controls.busy { return true } else { return false } }()
        return Button { controls.toggleWeight(shown: live) } label: {
            HStack(spacing: 6) {
                if busy { ProgressView().tint(live.weightOn ? Theme.text : .black).frame(width: 16, height: 16) }
                Text(live.weightOn ? "Turn Weight Off" : "Turn Weight On").font(.system(size: 17, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(live.weightOn ? Theme.text : Color.black)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(live.weightOn ? WorkoutLook.quiet : Theme.rider(wearer), in: Capsule())
        }
        .buttonStyle(WorkoutPress())
        // Keep OFF and pending requests available at full contrast. Taps still pass through the normal gate.
        .opacity(live.paused && !live.weightOn && !busy ? 0.55 : 1)
        .accessibilityLabel(live.weightOn ? "Turn the weight off" : "Turn the weight on")
        .accessibilityHint(live.paused && !live.weightOn && !busy ? "Resume the lift first" : "")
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
            WorkoutHeader(text: notice.title, color: notice.trying ? WorkoutLook.pause : Theme.unlit, note: controls.note)
            Spacer(minLength: 0)
            WorkoutHeart(bpm: heartRate, size: WorkoutLook.small ? 42 : 52, unit: true).minimumScaleFactor(0.7)
            HStack(alignment: .firstTextBaseline) {
                WorkoutClock(rest: nil, elapsed: elapsed, size: 20).opacity(paused ? 0.5 : 1)
                Spacer(minLength: 4)
                Text(calories.map { "\(Int($0.rounded())) cal" } ?? "").font(WorkoutLook.figure(20)).monospacedDigit()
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
                .background(notice.canRetry ? Theme.rider(wearer) : WorkoutLook.quiet, in: Capsule())
            }
            .buttonStyle(WorkoutPress())
            .accessibilityLabel(notice.trying ? "Reconnecting to the Tonal. Double tap to start over" : LiftLinkNotice.button)
            Text(notice.detail).font(.caption2).foregroundStyle(Theme.tertiary)
                .lineLimit(WorkoutLook.small ? 3 : 2).minimumScaleFactor(0.8)
                .padding(.top, 6)
        }
    }
}

// MARK: - Controls (left)

/// The two workout types share the live readouts and End placement. The controls in the middle
/// depend on which machine is connected. Only the confirmation dialog can end a workout.
struct WorkoutActions<Actions: View>: View {
    var heartRate: Double?
    var elapsed: Double
    var rest: RestCountdown? = nil
    var endTitle: String
    var canEnd: Bool
    var ending: Bool = false
    @Binding var confirmEnd: Bool
    @ViewBuilder var actions: Actions

    var body: some View {
        let scale = WorkoutLook.scale
        VStack(spacing: 0) {
            HStack {
                WorkoutHeart(bpm: heartRate, size: 24 * scale)
                Spacer(minLength: 4)
                WorkoutClock(rest: rest, elapsed: elapsed, size: 26 * scale)
            }
            .padding(.horizontal, 6)
            .frame(height: 36 * scale)
            HStack(alignment: .bottom, spacing: 4) { actions }
                .frame(height: 82 * scale)
                .padding(.vertical, 9 * scale)
            Button { confirmEnd = true } label: {
                HStack(spacing: 8) {
                    if ending { ProgressView().tint(WorkoutLook.end) }
                    else { Image(systemName: "xmark").font(.system(size: 15, weight: .bold)) }
                    Text(ending ? "Ending…" : endTitle).font(.system(size: 17, weight: .semibold))
                }
                .foregroundStyle(WorkoutLook.end)
                .frame(maxWidth: 154, minHeight: 44)
                .background(Theme.control, in: Capsule())
            }
            .buttonStyle(WorkoutPress())
            .disabled(!canEnd).opacity(canEnd || ending ? 1 : 0.4)
        }
        .padding(.top, 5 * scale)
    }
}

struct WorkoutAction: View {
    var title: String
    var symbol: String
    var tint: Color? = nil
    var compact = false
    var busy = false
    var action: () -> Void

    var body: some View {
        let size = max(44, (compact ? 52 : 58) * WorkoutLook.scale)
        Button(action: action) {
            VStack(spacing: 4) {
                ZStack {
                    Circle().fill(tint?.opacity(0.24) ?? Theme.control)
                    if busy { ProgressView().tint(tint ?? Theme.text) }
                    else {
                        Image(systemName: symbol).font(.system(size: (compact ? 17 : 22) * WorkoutLook.scale, weight: .bold))
                            .foregroundStyle(tint ?? Theme.text)
                    }
                }
                .frame(width: size, height: size)
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                    .lineLimit(1).minimumScaleFactor(0.72)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(WorkoutPress())
        .accessibilityLabel(title)
    }
}

struct LiftControlsPage: View {
    @ObservedObject var tonal: TonalLink
    @ObservedObject var controls: TonalControls
    var wearer: Rider
    var heartRate: Double?
    var elapsed: Double
    var canEnd: Bool
    @Binding var confirmEnd: Bool

    var body: some View {
        let paused = tonal.live?.paused == true
        let mine = tonal.live?.yourSet(wearer) != false
        let lost: LiftLinkNotice? = tonal.takesControls ? nil : tonal.notice
        let movement = tonal.words?.movement ?? ""
        let title = paused ? "Paused" : movement.isEmpty ? "Lifting" : movement
        LiftPage {
            WorkoutHeader(text: lost?.title ?? title, color: Theme.rider(wearer), note: controls.note, symbol: "dumbbell.fill")
            WorkoutActions(heartRate: heartRate, elapsed: elapsed,
                           rest: tonal.live?.weightOn == false ? tonal.rest : nil,
                           endTitle: "End lift", canEnd: canEnd, confirmEnd: $confirmEnd) {
                if let lost {
                    VStack(spacing: 2) {
                        Button {
                            WKInterfaceDevice.current().play(lost.canRetry ? .click : .failure)
                            tonal.reconnect()
                        } label: {
                            Label(lost.trying ? "Reconnecting" : "Reconnect", systemImage: "arrow.clockwise")
                                .font(.system(size: 15, weight: .semibold))
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(Theme.control, in: Capsule())
                        }
                        .buttonStyle(WorkoutPress())
                        .accessibilityLabel(LiftLinkNotice.button)
                        Text("Until the Tonal is back, End only ends this watch’s workout.")
                            .font(.caption2).foregroundStyle(Theme.secondary)
                            .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.72)
                    }
                } else {
                    WorkoutAction(title: "Back", symbol: "backward.end.fill", compact: true,
                                  busy: controls.busy == .previous) { controls.previous() }
                        .opacity(mine ? 1 : 0.4).accessibilityHint(mine ? "" : "It’s your partner’s set")
                    WorkoutAction(title: paused ? "Resume" : "Pause", symbol: paused ? "play.fill" : "pause.fill",
                                  tint: paused ? WorkoutLook.resume : WorkoutLook.pause,
                                  busy: controls.busy == .pause || controls.busy == .resume) {
                        controls.pauseOrResume(paused: paused)
                    }
                    WorkoutAction(title: "Skip", symbol: "forward.end.fill", compact: true,
                                  busy: controls.busy == .next) { controls.next() }
                        .opacity(mine ? 1 : 0.4).accessibilityHint(mine ? "" : "It’s your partner’s set")
                }
            }
        }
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
    var wearer: Rider

    var body: some View {
        Group {
            if let live = tonal.live, live.musicLoaded, tonal.tonalMusicActive { player(live) } else { NowPlayingView() }
        }
        .background(Theme.watchBackground.ignoresSafeArea())
    }

    private func player(_ live: TonalLive) -> some View {
        let words = tonal.words
        let title = words?.title ?? ""
        return WorkoutPlayer(source: live.musicFromPhone ? "Phone on the Tonal" : "Tonal music",
                             color: Theme.rider(wearer), note: controls.note,
                             title: title.isEmpty ? "Unknown track" : title,
                             artist: words?.artist ?? "", playing: live.musicPlaying,
                             previous: { controls.music(.musicPrevious) },
                             playPause: { controls.music(live.musicPlaying ? .musicPause : .musicPlay) },
                             next: { controls.music(.musicNext) })
    }
}

/// Only displayed for a machine we can control. iPhone audio always opens the native Now Playing view.
struct WorkoutPlayer: View {
    var source: String
    var color: Color
    var note: String? = nil
    var title: String
    var artist: String
    var playing: Bool
    var available = true
    var previous: () -> Void
    var playPause: () -> Void
    var next: () -> Void
    @State private var showPhone = false

    var body: some View {
        let scale = WorkoutLook.scale
        LiftScroll {
            VStack(spacing: 0) {
                WorkoutHeader(text: source, color: color, note: note, symbol: "waveform")
                VStack(spacing: 2) {
                    Text(title).font(.system(size: 24 * scale, weight: .bold))
                        .foregroundStyle(Theme.text).lineLimit(2).minimumScaleFactor(0.67)
                    Text(artist).font(.system(size: 16 * scale, weight: .medium))
                        .foregroundStyle(Theme.secondary).lineLimit(2).minimumScaleFactor(0.78)
                }
                .multilineTextAlignment(.center)
                .frame(minHeight: 52 * scale)
                .padding(.top, 13 * scale)
                HStack(spacing: 0) {
                    transport("backward.fill", label: "Previous track", action: previous)
                    transport(playing ? "pause.fill" : "play.fill", label: playing ? "Pause" : "Play",
                              prominent: true, action: playPause)
                    transport("forward.fill", label: "Next track", action: next)
                }
                .disabled(!available)
                .opacity(available ? 1 : 0.45)
                .padding(.top, 6 * scale)
                Button { showPhone = true } label: {
                    Label("iPhone audio", systemImage: "iphone")
                        .font(.system(size: 15 * scale, weight: .semibold)).foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(WorkoutPress())
                .padding(.top, 6 * scale)
            }
            .padding(.horizontal, 4)
            .padding(.top, WorkoutLook.top)
        }
        .ignoresSafeArea(edges: .top)
        .sheet(isPresented: $showPhone) { NowPlayingView() }
    }

    private func transport(_ icon: String, label: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        let diameter = 68 * WorkoutLook.scale
        return Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: (prominent ? 27 : 22) * WorkoutLook.scale, weight: .bold))
                .foregroundStyle(prominent ? Color.black : Theme.text)
                .frame(width: prominent ? diameter : 44, height: diameter)
                .background(prominent ? Theme.text : Color.clear, in: Circle())
                .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(WorkoutPress())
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
            LiftControlsPage(tonal: tonal, controls: workout.controls, wearer: workout.liftWearer, heartRate: workout.heartRate,
                             elapsed: workout.elapsed, canEnd: workout.phase == "running" || workout.phase == "paused",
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
            LiftMusicPage(tonal: tonal, controls: workout.controls, wearer: workout.liftWearer)
        } else {
            RideMusicPage(workout: workout, sensor: sensor)
        }
    }
}
