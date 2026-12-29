import SwiftUI
import WatchKit
import RideCore

/// The pages of a workout, left to right, like the Workout app: controls, metrics (where it opens), music.
enum RidePage: Hashable { case controls, metrics, music }

/// The workout screen, on black: swipe right from the metrics for the controls, left for the music. On a v2 bike the controls ask
/// the bike and the music is the bike's player; otherwise they control the watch workout and the iPhone's audio.
struct ActiveRideView: View {
    @ObservedObject var workout: WorkoutManager
    @ObservedObject var sensor: BikeSensor
    @State private var page: RidePage = Self.openingPage
    @State private var confirmEnd = false
    @State private var confirmDiscard = false
    @State private var showBike = false

    var body: some View {
        TabView(selection: $page) {
            // A lift gets the Tonal's pages and a ride the bike's, never each other's (WorkoutPages, LiftPages.swift).
            WorkoutLeftPage(workout: workout, tonal: workout.tonal, sensor: sensor, confirmEnd: $confirmEnd, showBike: $showBike)
                .tag(RidePage.controls)
            WorkoutMiddlePage(workout: workout, tonal: workout.tonal, sensor: sensor, showBike: $showBike)
                .tag(RidePage.metrics)
            WorkoutRightPage(workout: workout, tonal: workout.tonal, sensor: sensor)
                .tag(RidePage.music)
        }
        .tabViewStyle(.page)
        .overlay {
            if let moment = workout.startMoment {
                StartMomentView(moment: moment)
                    .transition(.opacity)
                    .onTapGesture { workout.dismissStartMoment() }
            }
        }
        .animation(.easeInOut(duration: 0.35), value: workout.startMoment)
        .confirmationDialog(workout.controlsBike ? "End the ride?" : "End workout?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("End and save") {
                workout.requestEnd()
                withAnimation { page = .metrics }
            }
            Button("End without saving", role: .destructive) {
                // Asked once more, after this dialog has gone.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { confirmDiscard = true }
            }
            Button(workout.isTonal ? "Keep lifting" : "Keep riding", role: .cancel) {}
        } message: {
            Text(workout.controlsBike ? "Ends the ride on the bike too."
                 : workout.isTonal ? "Ends it on the Tonal too. Your sets are saved there."
                                   : "Saving puts your workout in Apple Health.")
        }
        .alert(workout.isTonal ? "Discard this lift?" : "Discard this ride?", isPresented: $confirmDiscard) {
            Button("Discard", role: .destructive) {
                workout.requestDiscard()
                withAnimation { page = .metrics }
            }
            Button("Keep going", role: .cancel) {}
        } message: {
            Text(workout.controlsBike ? "The bike throws the ride away too. This can’t be undone."
                 : workout.isTonal ? "Nothing is saved to Apple Health. The Tonal keeps the sets you did."
                                   : "Nothing is saved to Apple Health. This can’t be undone.")
        }
        .sheet(isPresented: $showBike) { NavigationStack { BikeSettingsView(sensor: sensor) } }
        .onChange(of: workout.startMoment) { _, moment in if moment != nil { page = .metrics } }
        #if DEBUG
        .task {
            guard BikeDemo.scene == .end else { return }
            try? await Task.sleep(for: .seconds(1.2))
            confirmEnd = true
            guard BikeDemo.act == "askDiscard" else { return }   // as a tap on "End without saving" does
            try? await Task.sleep(for: .seconds(1.5))
            confirmEnd = false
            try? await Task.sleep(for: .seconds(0.4))
            confirmDiscard = true
        }
        #endif
    }

    private static var openingPage: RidePage {
        #if DEBUG
        if BikeDemo.page == "controls" { return .controls }
        if BikeDemo.page == "music" { return .music }
        switch BikeDemo.scene {
        case .controls, .end: return .controls
        case .music: return .music
        default: break
        }
        #endif
        return .metrics
    }
}

/// The workout pages start on the clock's line, beside the time, as the mockups do (the time sits top right).
enum RidePageLayout {
    static let top: CGFloat = 30
}

// MARK: - Metrics (middle)

/// The ride at a glance, as the mockup: the mode and rider, the clock, heart rate with its zone, then power, cadence,
/// calories and resistance. White figures, grey units; the only colour is the heart glyph and the zone.
struct RideMetricsPage: View {
    @ObservedObject var workout: WorkoutManager
    @ObservedObject var sensor: BikeSensor
    @Binding var showBike: Bool

    var body: some View {
        let rider = workout.shownRider
        TimelineView(.periodic(from: .now, by: 1)) { context in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Theme.Dot(color: paused ? Theme.tertiary : Theme.red, size: 7)
                        Theme.Eyebrow(statusTitle + " · \(rider.name)")
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Theme.Figure(value: watchClock(workout.elapsed), size: 50, lineHeight: 0.95,
                                 color: paused ? Theme.tertiary : Theme.text)
                        .minimumScaleFactor(0.6)
                        .contentTransition(.numericText())
                        .padding(.top, 2)
                        .accessibilityLabel("Elapsed \(watchClock(workout.elapsed))")
                    heartRow.padding(.top, 8)
                    Grid(alignment: .leading, horizontalSpacing: 4, verticalSpacing: 6) {
                        GridRow {
                            figure(sensor.reading.watts?.fresh(at: context.date), "W", spoken: "watts")
                            figure(sensor.reading.cadence?.fresh(at: context.date), "RPM", spoken: "rpm")
                        }
                        GridRow {
                            figure(workout.activeCalories, "CAL", spoken: "calories")
                            figure(sensor.reading.resistance?.fresh(at: context.date), "RES", spoken: "resistance")
                        }
                    }
                    .padding(.top, 10)
                    footer
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
                .padding(.top, RidePageLayout.top)
            }
            .ignoresSafeArea(edges: .top)
        }
        .background(Theme.watchBackground.ignoresSafeArea())
    }

    private var paused: Bool { workout.phase == "paused" }

    /// "Free ride", "Class", "Paused", "Saving"…
    private var statusTitle: String {
        switch workout.phase {
        case "paused": return "Paused"
        case "saving": return "Saving"
        case "starting", "recovering": return "Starting"
        default: break
        }
        if let plan = workout.effectivePlan { return plan.title }
        switch sensor.rideState?.mode {
        case .classRide?: return "Class"
        case .game?: return "Game ride"
        default: return "Free ride"
        }
    }

    private var heartRow: some View {
        let bpm = workout.heartRate
        let zone = bpm.flatMap { b in workout.maxHeart.map { Effort.zone(bpm: b, maxHeart: $0) } } ?? 0
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: "heart.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.heart)
                Theme.Figure(value: number(bpm), size: 30)
                    .contentTransition(.numericText())
                Text("BPM").font(.barlow(11, .semibold, relativeTo: .caption2)).foregroundStyle(Theme.tertiary)
                Spacer(minLength: 4)
                if zone > 0 {
                    Text("ZONE \(zone)").font(.barlow(12, .semibold, relativeTo: .caption2)).foregroundStyle(Theme.zone(zone))
                }
            }
            Theme.ZoneBar(zone: zone > 0 ? zone : nil, height: 3, gap: 2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Heart rate \(number(bpm))\(zone > 0 ? ", zone \(zone), \(Effort.zoneNames[zone - 1])" : "")")
    }

    private func figure(_ value: Double?, _ unit: String, spoken: String) -> some View {
        Theme.Figure(value: number(value), unit: unit, size: 28, unitSize: 11, unitWeight: .semibold,
                     color: value == nil ? Theme.tertiary : Theme.text, unitGap: 4)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(spoken) \(number(value))")
    }

    @ViewBuilder private var footer: some View {
        if let plan = workout.effectivePlan {
            HStack(spacing: 4) {
                Text(workout.cue.map { "Resistance \($0.resistance)" } ?? "Schedule complete").foregroundStyle(Theme.text)
                Spacer(minLength: 2)
                Text(watchClock(workout.scheduleElapsed)).monospacedDigit().foregroundStyle(Theme.tertiary)
            }
            .font(.barlow(13, .semibold, relativeTo: .footnote))
            .padding(.top, 10)
            .accessibilityLabel("\(plan.title): \(workout.cue.map { "resistance \($0.resistance)" } ?? "complete")")
        }
        if !sensor.connected {
            Button { showBike = true } label: {
                HStack(spacing: 6) {
                    Theme.Dot(color: Theme.unlit, size: 7)
                    Text(sensor.reconnecting ? "Reconnecting to the bike…" : "Bike not connected")
                        .font(.barlow(13, .semibold, relativeTo: .footnote)).foregroundStyle(Theme.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .padding(.top, 10)
        }
    }

    private func number(_ value: Double?) -> String { value.map { String(Int($0.rounded())) } ?? "—" }
}

// MARK: - Controls (left)

/// Pause or resume, end, water lock and the bike, as dark round buttons with white glyphs; End's X is the only red.
/// On a v2 bike they ask the bike; otherwise they control the watch workout.
struct RideControlsPage: View {
    @ObservedObject var workout: WorkoutManager
    @ObservedObject var sensor: BikeSensor
    @Binding var confirmEnd: Bool
    @Binding var showBike: Bool
    /// Water Lock, on any watch rated beyond splash resistance.
    private let waterLock = WKInterfaceDevice.current().waterResistanceRating != .ipx7

    var body: some View {
        let paused = workout.phase == "paused"
        let canControl = workout.phase == "running" || workout.phase == "paused"
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Theme.Eyebrow(workout.controlsBike ? "Controls the bike" : "Controls this workout")
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    control(ending ? "Ending…" : "End", busy: ending) {
                        Image(systemName: "xmark").font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.heart)
                    } action: { confirmEnd = true }
                        .disabled(!canControl || workout.pending != nil)
                    control(pausing ? "Asking…" : paused ? "Resume" : "Pause", busy: pausing) {
                        Image(systemName: paused ? "play.fill" : "pause.fill").font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.text)
                    } action: { workout.requestPauseOrResume() }
                        .disabled(!canControl || workout.pending != nil)
                    if waterLock {
                        control("Lock") {
                            Image(systemName: "drop").font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.text)
                        } action: { WKInterfaceDevice.current().enableWaterLock() }
                    }
                    control(sensor.connected ? "Bike" : "Connect") {
                        Image(systemName: "bicycle").font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.text)
                    } action: { showBike = true }
                }
                .padding(.top, 12)

                if workout.effectivePlan != nil {
                    HStack(spacing: 8) {
                        smallButton("−15s") { workout.seekSchedule(-15) }
                        smallButton("+15s") { workout.seekSchedule(15) }
                    }
                    .padding(.top, 14)
                    Text("Class timer \(watchClock(workout.scheduleElapsed))")
                        .font(.barlow(12, relativeTo: .caption2)).foregroundStyle(Theme.tertiary).monospacedDigit()
                        .padding(.top, 6)
                }
                if !workout.message.isEmpty, workout.pending == nil {
                    // Below the fold: the page's first screen is the four buttons.
                    Text(workout.message).font(.barlow(12, relativeTo: .caption2)).foregroundStyle(Theme.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 28)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .padding(.top, RidePageLayout.top)
        }
        .ignoresSafeArea(edges: .top)
        .background(Theme.watchBackground.ignoresSafeArea())
    }

    private var pausing: Bool { workout.pending == .pause || workout.pending == .resume }
    private var ending: Bool { workout.pending == .endAndSave || workout.phase == "saving" }

    private func control<Glyph: View>(_ title: String, busy: Bool = false, @ViewBuilder glyph: () -> Glyph,
                                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack {
                    Circle().fill(Theme.control)
                    if busy { ProgressView().tint(Theme.text) } else { glyph() }
                }
                .frame(width: 60, height: 60)
                Text(title).font(.barlow(13, .semibold, relativeTo: .footnote)).foregroundStyle(Theme.text)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func smallButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.barlow(14, .semibold, relativeTo: .footnote)).foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(Theme.control, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Music (right)

/// The bike's player: the source in grey, the track, previous / play-pause / next, and "Play on iPhone instead".
/// Without a bike that takes commands, the system's Now Playing for the iPhone.
struct RideMusicPage: View {
    @ObservedObject var workout: WorkoutManager
    @ObservedObject var sensor: BikeSensor
    @State private var showPhoneAudio = false

    var body: some View {
        Group {
            if workout.playsBikeMusic { bikePlayer } else { NowPlayingView() }
        }
        .sheet(isPresented: $showPhoneAudio) { NowPlayingView() }
        .background(Theme.watchBackground.ignoresSafeArea())
    }

    private var song: BikeNowPlaying? { sensor.nowPlaying }

    private var bikePlayer: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Theme.Eyebrow("\(song.map { $0.service.isEmpty ? "Music" : $0.service } ?? "Music") · On the bike")
                    .lineLimit(1).minimumScaleFactor(0.8)
                if let song, !(song.title.isEmpty && song.artist.isEmpty) {
                    Text(song.title.isEmpty ? "Unknown track" : song.title)
                        .font(.barlow(22, .bold, relativeTo: .title3)).foregroundStyle(Theme.text).lineLimit(2)
                        .padding(.top, 6)
                    Text(song.artist).font(.barlow(15, relativeTo: .body)).foregroundStyle(Theme.tertiary).lineLimit(1)
                        .padding(.top, 2)
                } else {
                    Text(song == nil ? "Nothing playing on the bike" : "Choose something to play on the bike")
                        .font(.barlow(17, .semibold, relativeTo: .body)).foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                    Text("Open YouTube Music in Pelotonal on the bike.")
                        .font(.barlow(12, relativeTo: .caption2)).foregroundStyle(Theme.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
                HStack {
                    transport("backward.fill", label: "Previous track", size: 44) { workout.music(.previousTrack) }
                    Spacer(minLength: 4)
                    transport(song?.playing == true ? "pause.fill" : "play.fill", label: song?.playing == true ? "Pause" : "Play",
                              size: 60, prominent: true) { workout.music(.playPause) }
                    Spacer(minLength: 4)
                    transport("forward.fill", label: "Next track", size: 44) { workout.music(.nextTrack) }
                }
                .padding(.top, 18)
                .disabled(song == nil)
                Button { showPhoneAudio = true } label: {
                    Text("Play on iPhone instead").font(.barlow(13, .semibold, relativeTo: .footnote)).foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.plain)
                .padding(.top, 10)
            }
            .padding(.horizontal, 4)
            .padding(.top, RidePageLayout.top)
        }
        .ignoresSafeArea(edges: .top)
    }

    private func transport(_ icon: String, label: String, size: CGFloat, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: prominent ? 22 : 16, weight: .bold))
                .foregroundStyle(prominent ? Color.black : Theme.text)
                .frame(width: size, height: size)
                .background(prominent ? Theme.text : Theme.control, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - Ride started on the bike

/// The moment a workout starts by itself: a ring closing in the rider's colour around the bike glyph, on black.
struct StartMomentView: View {
    let moment: StartMoment
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let color = Theme.rider(moment.rider)
        ZStack {
            Theme.watchBackground.ignoresSafeArea()
            VStack(spacing: 10) {
                ZStack {
                    Circle().stroke(Theme.ringTrack, lineWidth: 6)
                    Circle().trim(from: 0, to: drawn ? 1 : 0.02)
                        .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: "figure.indoor.cycle")
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundStyle(Theme.text)
                }
                .frame(width: 80, height: 80)
                Text("Ride started\non the bike")
                    .font(.barlow(21, .bold, relativeTo: .title3)).foregroundStyle(Theme.text)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Theme.Dot(color: Theme.red, size: 7)
                    Text(moment.source == .phone ? "\(moment.rider.name) · from your iPhone" : "\(moment.rider.name) · recording")
                        .font(.barlow(13, .semibold, relativeTo: .footnote)).foregroundStyle(Theme.tertiary)
                }
            }
            .padding(.horizontal, 8)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Ride started on the bike. \(moment.rider.name)’s workout is recording.")
        .onAppear {
            if reduceMotion { drawn = true } else { withAnimation(.easeOut(duration: 1.4)) { drawn = true } }
        }
    }
}

// MARK: - Workout finished

/// After a lift or a ride saves: the time big, then calories, heart rate (average and highest) and, for a ride, average
/// power. The Tonal's sets and the bike's charts are on the iPhone, where the "Lift done" / "Ride done" notification opens
/// them. Stays up until Done, the next workout, or `WorkoutSummary.watchShowsFor`.
struct WorkoutSummaryView: View {
    let summary: WorkoutSummary
    let done: () -> Void

    var body: some View {
        let color = summary.kind == .lift ? Theme.accent : Theme.rider(summary.rider)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: summary.kind == .lift ? "dumbbell.fill" : "figure.indoor.cycle")
                        .font(.system(size: 11, weight: .bold)).foregroundStyle(color)
                    Theme.Eyebrow(summary.headline, color: color).lineLimit(1).minimumScaleFactor(0.7)
                }
                Theme.Figure(value: watchClock(summary.duration), size: 44, lineHeight: 0.95)
                    .minimumScaleFactor(0.6)
                    .padding(.top, 2)
                    .accessibilityLabel("Time \(watchClock(summary.duration))")
                Text("\(summary.rider.name) · \(summary.ended.formatted(date: .omitted, time: .shortened))")
                    .font(.barlow(12, relativeTo: .caption2)).foregroundStyle(Theme.tertiary).lineLimit(1)
                Theme.Rule().padding(.top, 8).padding(.bottom, 6)
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                    GridRow {
                        figure("flame.fill", Theme.accent, summary.activeCalories, "CAL")
                        figure("heart.fill", Theme.heart, summary.averageHeart, "AVG")
                    }
                    GridRow {
                        figure("arrow.up.heart.fill", Theme.heart, summary.maxHeart, "MAX")
                        if summary.kind == .ride { figure("bolt.fill", color, summary.averageWatts, "W AVG") } else { Color.clear.frame(height: 1) }
                    }
                }
                Text(footnote).font(.barlow(12, relativeTo: .caption2)).foregroundStyle(Theme.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                WatchButton(title: "Done", action: done).padding(.top, 10)
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 8)
        }
        .background(Theme.watchBackground.ignoresSafeArea())
        .accessibilityElement(children: .contain)
    }

    /// "Saved to Apple Health. Every set is on your iPhone." (or what didn't save).
    private var footnote: String {
        (summary.healthSaved ? "Saved to Apple Health." : "Not saved to Apple Health.")
            + (summary.kind == .lift ? " Every set is on your iPhone." : " The ride’s charts are on your iPhone.")
    }

    private func figure(_ symbol: String, _ tint: Color, _ value: Double?, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(tint)
            Text(value.map { String(Int($0.rounded())) } ?? "—").font(.barlowCondensed(22)).foregroundStyle(Theme.text).monospacedDigit()
            Text(unit).font(.barlow(10, .semibold, relativeTo: .caption2)).foregroundStyle(Theme.tertiary).lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value.map { String(Int($0.rounded())) } ?? "none") \(unit)")
    }
}
