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

/// Both pages name the same workout, including a class title or a pending state.
private struct RideHeader: View {
    @ObservedObject var workout: WorkoutManager
    @ObservedObject var sensor: BikeSensor

    var body: some View {
        WorkoutHeader(text: statusTitle, color: Theme.rider(workout.shownRider), symbol: "figure.indoor.cycle")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(statusTitle), \(workout.shownRider.name)")
    }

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
}

// MARK: - Metrics (middle)

/// The highlighted segment is the rider's current heart-rate zone. Keep it unlit until
/// both a live pulse and a maximum heart rate are available.
private struct RideZoneArc: View {
    var zone: Int

    var body: some View {
        Canvas { context, size in
            let radius = size.width / 2
            let center = CGPoint(x: radius, y: radius + 3)
            for index in 1...5 {
                let start = 193.5 + Double(index - 1) * 30.6
                var path = Path()
                path.addArc(center: center, radius: radius, startAngle: .degrees(start),
                            endAngle: .degrees(start + 25), clockwise: false)
                let color = zone == 0 ? Theme.unlit : Theme.zone(index).opacity(index <= zone ? 1 : 0.4)
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: index == zone ? 6 : 4, lineCap: .round))
            }
        }
        .accessibilityHidden(true)
    }
}

struct RideMetricsPage: View {
    @ObservedObject var workout: WorkoutManager
    @ObservedObject var sensor: BikeSensor
    @Binding var showBike: Bool

    var body: some View {
        let scale = WorkoutLook.scale
        TimelineView(.periodic(from: .now, by: 1)) { context in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    RideHeader(workout: workout, sensor: sensor)
                    pulse.padding(.top, 10 * scale)
                    VStack(spacing: 6 * scale) {
                        HStack(spacing: 12) {
                            figure(sensor.reading.watts?.fresh(at: context.date), "W", spoken: "watts",
                                   color: Theme.rider(workout.shownRider))
                            figure(sensor.reading.cadence?.fresh(at: context.date), "RPM", spoken: "rpm")
                        }
                        Divider()
                        HStack(spacing: 12) {
                            figure(sensor.reading.resistance?.fresh(at: context.date), "RES", spoken: "resistance")
                            figure(workout.activeCalories, "CAL", spoken: "calories")
                        }
                    }
                    .padding(.top, 9 * scale)
                    .padding(.horizontal, 6)
                    footer
                }
                .padding(.horizontal, 4)
                .padding(.top, WorkoutLook.top)
            }
            .ignoresSafeArea(edges: .top)
        }
        .background(Theme.watchBackground.ignoresSafeArea())
    }

    private var pulse: some View {
        let bpm = workout.heartRate
        let zone = bpm.flatMap { b in workout.maxHeart.map { Effort.zone(bpm: b, maxHeart: $0) } } ?? 0
        let scale = WorkoutLook.scale
        return ZStack(alignment: .top) {
            RideZoneArc(zone: zone).frame(width: 106 * scale, height: 54 * scale)
            VStack(spacing: -3) {
                WorkoutHeart(bpm: bpm, size: 33 * scale)
                    .accessibilityLabel("Heart rate \(number(bpm))\(zone > 0 ? ", zone \(zone), \(Effort.zoneNames[zone - 1])" : "")")
                WorkoutClock(rest: nil, elapsed: workout.elapsed, size: 18 * scale, color: Theme.secondary)
            }
            .padding(.top, 18 * scale)
        }
        .frame(maxWidth: .infinity)
    }

    private func figure(_ value: Double?, _ unit: String, spoken: String, color: Color = .white) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(number(value)).font(WorkoutLook.figure(28 * WorkoutLook.scale))
                .foregroundStyle(value == nil ? Theme.tertiary : color).monospacedDigit()
                .minimumScaleFactor(0.55)
            Text(unit).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.secondary).fixedSize()
        }
        .lineLimit(1)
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

struct RideControlsPage: View {
    @ObservedObject var workout: WorkoutManager
    @ObservedObject var sensor: BikeSensor
    @Binding var confirmEnd: Bool
    @Binding var showBike: Bool

    var body: some View {
        let paused = workout.phase == "paused"
        let canControl = (workout.phase == "running" || paused) && workout.pending == nil
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                RideHeader(workout: workout, sensor: sensor)
                WorkoutActions(heartRate: workout.heartRate, elapsed: workout.elapsed, endTitle: "End ride",
                               canEnd: canControl, ending: ending, confirmEnd: $confirmEnd) {
                    WorkoutAction(title: pausing ? "Asking…" : paused ? "Resume" : "Pause",
                                  symbol: paused ? "play.fill" : "pause.fill",
                                  tint: paused ? WorkoutLook.resume : WorkoutLook.pause, busy: pausing) {
                        workout.requestPauseOrResume()
                    }
                    .disabled(!canControl).opacity(canControl || pausing ? 1 : 0.4)
                    .accessibilityHint(workout.controlsBike ? "Controls the bike" : "Controls this workout")
                    WorkoutAction(title: sensor.connected ? "Bike" : "Connect", symbol: "bicycle") { showBike = true }
                }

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
                    Text(workout.message).font(.barlow(12, relativeTo: .caption2)).foregroundStyle(Theme.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 28)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .padding(.top, WorkoutLook.top)
        }
        .ignoresSafeArea(edges: .top)
        .background(Theme.watchBackground.ignoresSafeArea())
    }

    private var pausing: Bool { workout.pending == .pause || workout.pending == .resume }
    private var ending: Bool { workout.pending == .endAndSave || workout.phase == "saving" }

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

struct RideMusicPage: View {
    @ObservedObject var workout: WorkoutManager
    @ObservedObject var sensor: BikeSensor

    var body: some View {
        Group {
            if workout.playsBikeMusic { bikePlayer } else { NowPlayingView() }
        }
        .background(Theme.watchBackground.ignoresSafeArea())
    }

    private var bikePlayer: some View {
        let song = sensor.nowPlaying
        let service = song?.service ?? ""
        let title = song?.title ?? ""
        let artist = song?.artist ?? ""
        let empty = title.isEmpty && artist.isEmpty
        let prompt = song == nil ? "Nothing playing on the bike" : "Choose something to play on the bike"
        return WorkoutPlayer(source: service.isEmpty ? "Bike music" : "Bike · \(service)",
                             color: Theme.rider(workout.shownRider),
                             title: empty ? prompt : title.isEmpty ? "Unknown track" : title,
                             artist: empty ? "Open YouTube Music in Pelotonal on the bike." : artist,
                             playing: song?.playing == true, available: song != nil,
                             previous: { workout.music(.previousTrack) },
                             playPause: { workout.music(.playPause) },
                             next: { workout.music(.nextTrack) })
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
