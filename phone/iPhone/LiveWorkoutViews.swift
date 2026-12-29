import SwiftUI
import RideCore

// A workout the Watch is recording right now. Its figures change every second, so only the views in this file read the mirror:
// the plans, standings and history around them stay out of that.

/// Home's one big thing while a workout runs: a picture, the time as the large figure, and the way to Lift or Ride. Between
/// workouts it is whatever Home shows there (`otherwise`).
struct HomeRecording<Lift: View, Otherwise: View>: View {
    let mirror: WorkoutMirror
    let member: Rider
    /// Tells the page around it, which must not read the mirror itself.
    @Binding var recording: Bool
    let openRide: () -> Void
    let openLift: () -> Void
    /// The picture for a lift: today's plan knows it, the Watch doesn't.
    @ViewBuilder let lift: Lift
    @ViewBuilder let otherwise: Otherwise

    var body: some View {
        LiveNow(mirror: mirror, member: member) { live, _ in
            hero(live).onAppear { recording = true }.onDisappear { recording = false }
        } otherwise: { otherwise }
    }

    private func hero(_ live: WatchSnapshot) -> some View {
        Button(action: live.lifting ? openLift : openRide) {
            VStack(alignment: .leading, spacing: 16) {
                Gym.HeroFrame { if live.lifting { lift } else { RidePicture(.ride) } }
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 0) {
                        LiveSign(live: live)
                        LiveClock(live: live, size: 52)
                        Text(facts(live)).font(.subheadline).monospacedDigit().foregroundStyle(Theme.secondary)
                            .lineLimit(2).padding(.top, 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Gym.RoundSign(systemImage: "arrow.right")
                }
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([live.sign, live.spokenTime, facts(live)].filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityAddTraits(.updatesFrequently)
        }
        .buttonStyle(.pressable)
        .accessibilityHint(live.lifting ? "Opens Lift" : "Opens Ride")
    }

    private func facts(_ live: WatchSnapshot) -> String {
        [live.heartRate.map { "\(Int($0.rounded())) bpm" }, live.activeCalories.map { "\(Int($0.rounded())) cal" }]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

/// On Lift, while the Tonal is in use. The Watch reports these figures for its own wearer. The profile shown on the phone can
/// be someone else, even while both partners are lifting.
struct LiveLiftSection: View {
    let mirror: WorkoutMirror
    let member: Rider

    var body: some View {
        LiveNow(mirror: mirror, member: member) { live, _ in
            if live.lifting { figures(live) }
        } otherwise: { EmptyView() }
    }

    private func figures(_ live: WatchSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                LiveSign(live: live)
                LiveClock(live: live)
            }
            Gym.Stats([.init(value: LiveFigure.text(live.heartRate), label: "bpm", spoken: LiveFigure.spoken("Heart rate", live.heartRate, "beats per minute")),
                       .init(value: LiveFigure.text(live.activeCalories), label: "cal", spoken: LiveFigure.spoken("Active energy", live.activeCalories, "calories"))])
                .monospacedDigit()
        }
        .padding(.bottom, 10)
    }
}

/// On Ride, while the bike is in use: the time, where the heart is, and what the bike measures.
struct LiveRideSection: View {
    let mirror: WorkoutMirror
    let member: Rider
    @ObservedObject var cloud: HouseholdCloud
    @State private var fallbackMax: Int?
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        LiveNow(mirror: mirror, member: member) { live, date in
            if !live.lifting {
                section(live, at: date)
                    .task(id: live.needsZone ? cloud.updated : nil) {
                        guard live.needsZone else { return }
                        let cached = await RideTraceStore.shared.knownMaxHeart(for: member, rides: cloud.rides)
                        if !Task.isCancelled { fallbackMax = cached }
                    }
            }
        } otherwise: { EmptyView() }
    }

    private func section(_ live: WatchSnapshot, at date: Date) -> some View {
        let bike = live.bike
        let watts = bike.watts?.fresh(at: date), cadence = bike.cadence?.fresh(at: date), knob = bike.resistance?.fresh(at: date)
        return VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 0) {
                LiveSign(live: live)
                LiveClock(live: live)
                if let month = cloud.month, cloud.settings.races(live.rider, on: month.start) {
                    Text(month.sentence(for: live.rider, at: date)).font(.subheadline).foregroundStyle(Theme.secondary)
                }
            }
            heart(live)
            Gym.Stats([.init(value: LiveFigure.text(watts), label: "watts", spoken: LiveFigure.spoken("Power", watts, "watts")),
                       .init(value: LiveFigure.text(cadence), label: "rpm", spoken: LiveFigure.spoken("Cadence", cadence, "revolutions per minute")),
                       .init(value: LiveFigure.text(knob), label: "resistance", spoken: LiveFigure.spoken("Resistance", knob, "")),
                       .init(value: LiveFigure.text(live.activeCalories), label: "cal", spoken: LiveFigure.spoken("Active energy", live.activeCalories, "calories"))])
                .monospacedDigit()
        }
        .padding(.bottom, 10)
    }

    private func heart(_ live: WatchSnapshot) -> some View {
        let zone = live.ridingZone(fallbackMax: fallbackMax)
        let color = live.heartRate == nil ? Theme.secondary : zone.map(Theme.zone) ?? Theme.heart
        let line = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                                            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return VStack(alignment: .leading, spacing: 10) {
            line {
                Text("\(Text("\(Image(systemName: "heart.fill")) ").font(.title3))\(Text(LiveFigure.text(live.heartRate)).font(.title.bold()))\(Text(" bpm").font(.footnote).foregroundStyle(Theme.secondary))")
                    .monospacedDigit().foregroundStyle(color)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let zone {
                    Text("Zone \(zone) · \(Effort.zoneNames[zone - 1])").font(.subheadline.weight(.semibold)).foregroundStyle(color)
                }
            }
            if zone != nil { Theme.ZoneBar(zone: zone, height: 6, gap: 4) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Heart rate from your Apple Watch")
        .accessibilityValue(live.heartRate.map { "\(Int($0.rounded())) beats per minute\(zone.map { ", zone \($0)" } ?? "")" } ?? "no reading")
    }
}

// MARK: - Pieces

/// What the Watch says about one person this second. `-demoLive` and `-demoLiveLift` play a made-up ride or lift for the
/// Preview build's pictures.
private struct LiveNow<Live: View, Otherwise: View>: View {
    let mirror: WorkoutMirror
    let member: Rider
    @ViewBuilder let live: (WatchSnapshot, Date) -> Live
    @ViewBuilder let otherwise: () -> Otherwise

    var body: some View {
        if Demo.flag("-demoLive") || Demo.flag("-demoLiveLift") {
            TimelineView(.periodic(from: .now, by: 1)) { live(.sample(member, lifting: Demo.flag("-demoLiveLift"), at: $0.date), $0.date) }
        } else if let now = mirror.current(for: member) {
            live(now, Date())
        } else {
            otherwise()
        }
    }
}

/// The red dot and what is going on.
private struct LiveSign: View {
    let live: WatchSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "circle.fill").font(.system(size: 9)).foregroundStyle(live.paused ? Theme.secondary : Theme.live)
                .symbolEffect(.pulse, isActive: !live.paused && !reduceMotion)
                .accessibilityHidden(true)
            Text(live.sign).font(.subheadline.weight(.semibold)).foregroundStyle(live.paused ? Theme.secondary : Theme.text)
        }
    }
}

/// How long it has been going, the one number to read from across the room.
private struct LiveClock: View {
    let live: WatchSnapshot
    @ScaledMetric private var size: CGFloat

    init(live: WatchSnapshot, size: CGFloat = 80) {
        self.live = live
        _size = ScaledMetric(wrappedValue: size, relativeTo: .largeTitle)
    }

    var body: some View {
        Text(live.elapsed >= 3600 ? durationText(live.elapsed) : clockText(live.elapsed))
            .font(.system(size: size, weight: .bold)).monospacedDigit()
            .foregroundStyle(live.paused ? Theme.secondary : Theme.text)
            .lineLimit(1).minimumScaleFactor(0.4)
            .accessibilityLabel(live.spokenTime)
    }
}

private enum LiveFigure {
    static func text(_ value: Double?) -> String { value.map { Int($0.rounded()).formatted() } ?? "—" }
    static func spoken(_ name: String, _ value: Double?, _ unit: String) -> String {
        name + ", " + (value.map { "\(Int($0.rounded())) \(unit)" } ?? "no reading")
    }
}

private extension WatchSnapshot {
    var lifting: Bool { activity == Self.tonalActivity }
    var paused: Bool { state == "paused" }
    var sign: String { paused ? (lifting ? "Lift Paused" : "Ride Paused") : lifting ? "Lifting Now" : "On the Bike" }
    var spokenTime: String { "\(lifting ? "Lift" : "Ride") time \(durationText(elapsed))" }
    /// The Watch leaves the zone out: the bike's last known maximum can still say it.
    var needsZone: Bool { heartRate != nil && ridingZone() == nil }

    static let sampleStart = Date().addingTimeInterval(-(24 * 60 + 18))
    static func sample(_ rider: Rider, lifting: Bool, at date: Date) -> WatchSnapshot {
        let elapsed = date.timeIntervalSince(sampleStart)
        var bike = BikeReading()
        if !lifting {
            bike.watts = TimedMetric(212, at: date)
            bike.cadence = TimedMetric(88, at: date)
            bike.resistance = TimedMetric(44, at: date)
        }
        return WatchSnapshot(rider: rider, state: "running", elapsed: elapsed, heartRate: lifting ? 146 : 152,
                             activeCalories: (elapsed / 60 * (lifting ? 11 : 13.1)).rounded(), bike: bike, timestamp: date,
                             activity: lifting ? tonalActivity : nil, maxHeart: 185)
    }
}
