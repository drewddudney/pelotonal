import SwiftUI
import WidgetKit
import RideCore

/// "Ride": the one-tap way into a Ride Together workout from the watch face.
///
/// Idle, it's an indoor-cycle glyph in the rider's colour, ringed by this week's riding toward the rider's weekly goal
/// when one is set (from the same snapshot as the household race). While the watch app records a workout it shows the workout's elapsed
/// time, counted by the system so it stays exact between reloads. Tapping it opens the watch app on the start-ride
/// flow (`ridecompanion://ride`), which reconnects to the bike; the workout then starts when the ride starts on the
/// bike (or from Start ride in the app).
struct RideWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: LiveRide.widgetKind, provider: RideProvider()) { entry in
            RideWidgetView(entry: entry)
        }
        .configurationDisplayName("Ride")
        .description("Your week on the bike, and one tap to ride")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryCorner, .accessoryInline])
    }
}

struct RideEntry: TimelineEntry {
    let date: Date
    /// Whose complication it is: the watch's rider. Their colour is the complication's one accent.
    var rider: Rider
    /// This week's riding toward the rider's weekly goal, when a goal is set.
    var goal: WeekGoal?
    /// The workout the watch app is recording (a ride or a lift, whichever complication shows it).
    var live: LiveRide?
    /// The Lift complication (strength on the Tonal) rather than Ride.
    var lift = false
    /// Lift: this week on the Tonal, from the iPhone (LiftWeek).
    var week: LiftWeek?
    /// Ride: this week's riding (with or without a goal) and the month's race, from the household snapshot.
    var weekMinutes: Int?
    var standing: String?
    /// The wearer's week (lifts, rides, minutes, calories) for the large complication between workouts.
    var summary: WeekSummary?

    struct WeekGoal: Equatable {
        /// Ride time this week (Monday to Sunday at home), as the bike counts weekly goals.
        var minutes: Int
        var target: Int
        var fraction: Double { target > 0 ? min(1, Double(max(0, minutes)) / Double(target)) : 0 }
        var met: Bool { minutes >= target }
    }

    init(date: Date, rider: Rider, goal: WeekGoal? = nil, live: LiveRide? = nil, lift: Bool = false, week: LiftWeek? = nil,
         weekMinutes: Int? = nil, standing: String? = nil, summary: WeekSummary? = nil) {
        self.date = date
        self.rider = rider
        self.goal = goal
        self.live = live
        self.lift = lift
        self.week = week
        self.weekMinutes = weekMinutes ?? goal?.minutes
        self.standing = standing
        self.summary = summary
    }

    /// The wearer's week at `date` from what the watch has stored: Health's totals (WeekReader), the week on the Tonal
    /// from the iPhone, and the household snapshot's rides. Only local reads.
    static func summary(at date: Date, rider: Rider, lift: LiftWeek?, race: WidgetSnapshot.Race?) -> WeekSummary {
        let totals = WeekTotals.load(from: UserDefaults(suiteName: WidgetSnapshot.appGroup))?.at(date)
        let mine = race?.me == rider ? race : nil
        return WeekSummary.make(totals: totals, lift: lift, rides: mine?.weekRides, rideMinutes: mine?.weekMinutes, rider: rider)
    }

    /// The watch's rider as the stored week last saw it, for a complication with no workout and no snapshot to go by.
    static var storedRider: Rider? { WeekTotals.load(from: UserDefaults(suiteName: WidgetSnapshot.appGroup))?.rider }

    /// Today's place in the lifting week (0 is Monday).
    var today: Int? { week?.dayIndex(of: date) }

    /// What to show at `date`: the household snapshot's weekly goal for this watch's rider, or the ride being recorded.
    init(date: Date, snapshot: WidgetSnapshot?, live: LiveRide?) {
        let race = snapshot?.race(at: date)
        let goal = race.flatMap { race in race.goalMinutes.map { WeekGoal(minutes: race.weekMinutes, target: $0) } }
        let rider = live?.rider ?? race?.me ?? Self.storedRider ?? .unassigned
        let lift = LiftWeek.load(from: UserDefaults(suiteName: WidgetSnapshot.appGroup))?.at(date)
        self.init(date: date, rider: rider, goal: goal, live: live,
                  weekMinutes: race?.weekMinutes, standing: race.flatMap { $0.empty ? nil : $0.standingShort },
                  summary: Self.summary(at: date, rider: rider, lift: lift, race: race))
    }
}

/// Reads the ride the watch app is recording and the household snapshot. While a ride is recording, the timer text
/// runs by itself and the app reloads on pause, resume and finish; a check every 15 minutes catches an app that
/// stopped without ending the ride. Otherwise it reloads every 30 minutes and adds an entry at midnight at home so the
/// goal ring empties when a new week starts on Monday. Local reads only: the watch app keeps the snapshot and the week
/// fresh (WeekReader), so a timeline never waits on iCloud.
struct RideProvider: TimelineProvider {
    static let reloadInterval: TimeInterval = 30 * 60
    static let liveCheckInterval: TimeInterval = 15 * 60

    func placeholder(in context: Context) -> RideEntry {
        RideEntry(date: Date(), rider: Rider.gallery[0])
    }

    /// The ride the watch is recording (a lift shows on the Lift complications instead).
    static func ride(at now: Date) -> LiveRide? { LiveRide.current(at: now).flatMap { $0.isLift ? nil : $0 } }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (RideEntry) -> Void) {
        let now = Date()
        completion(RideEntry(date: now, snapshot: WidgetSnapshot.loadHome(), live: Self.ride(at: now)))
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<RideEntry>) -> Void) {
        let now = Date()
        let snapshot = WidgetSnapshot.loadHome()
        if let live = Self.ride(at: now) {
            let entry = RideEntry(date: now, snapshot: snapshot, live: live)
            completion(Timeline(entries: [entry], policy: .after(now.addingTimeInterval(Self.liveCheckInterval))))
            return
        }
        let reload = now.addingTimeInterval(Self.reloadInterval)
        var dates = [now]
        let midnight = WidgetSnapshot.nextMidnight(after: now)
        if midnight < reload { dates.append(midnight) }
        completion(Timeline(entries: dates.map { RideEntry(date: $0, snapshot: snapshot, live: nil) }, policy: .after(reload)))
    }
}

struct RideWidgetView: View {
    let entry: RideEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        content
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .widgetURL(entry.lift ? RideLink.lift : RideLink.quickStart)
            .containerBackground(for: .widget) { Color.clear }
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryCorner: RideCornerView(entry: entry)
        case .accessoryInline: RideInlineView(entry: entry)
        case .accessoryRectangular:
            Group {
                if entry.live == nil, let summary = entry.summary {
                    WeekSummaryView(rider: entry.rider, lifting: entry.lift, summary: summary, trailing: entry.summaryTrailing)
                } else if entry.lift {
                    LiftRectangularView(rider: entry.rider, week: entry.week, live: entry.live, today: entry.today)
                } else {
                    RideRectangularView(rider: entry.rider, live: entry.live, weekMinutes: entry.weekMinutes,
                                        goalMinutes: entry.goal?.target, standing: entry.standing)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(entry.live == nil ? entry.summary.map { Text($0.spoken) } ?? entry.accessibilityLabel
                                                  : entry.accessibilityLabel)
        default:
            if entry.lift, entry.live == nil {
                LiftCircularView(rider: entry.rider, week: entry.week, today: entry.today)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(entry.accessibilityLabel)
            } else {
                RideCircularView(entry: entry)
            }
        }
    }
}

// MARK: - Families
//
// Monochrome-friendly: white and grey with one accent, the watch's rider's colour (gold for a met goal), in full
// colour; `.primary` with that one element `widgetAccentable` on tinted faces.

/// The ride glyph on the complication disc; inside the weekly goal ring when a goal is set; the workout clock during
/// a ride.
struct RideCircularView: View {
    let entry: RideEntry
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        let ink = Ink(mode: mode)
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            ZStack {
                if let live = entry.live {
                    AccessoryWidgetBackground()
                    VStack(spacing: side * 0.02) {
                        RideGlyph(rider: entry.rider, paused: live.paused, lifting: live.isLift)
                            .font(.system(size: side * 0.22, weight: .semibold))
                            .frame(height: side * 0.26)
                        live.elapsedText
                            .font(.widgetFigure(side * 0.32, relativeTo: .body))
                            .monospacedDigit()
                            .multilineTextAlignment(.center)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .foregroundStyle(live.paused ? ink.tertiary : ink.primary)
                            .frame(width: side * 0.78)
                    }
                    .offset(y: -side * 0.01)
                } else if let goal = entry.goal {
                    GoalRing(goal: goal, rider: entry.rider, lineWidth: side * 0.09)
                    RideGlyph(rider: entry.rider, accent: false)
                        .font(.system(size: side * 0.34, weight: .medium))
                } else {
                    AccessoryWidgetBackground()
                    RideGlyph(rider: entry.rider, lifting: entry.lift)
                        .font(.system(size: side * (entry.lift ? 0.4 : 0.42), weight: .medium))
                }
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.accessibilityLabel)
    }
}

/// The glyph in the corner with a curved label: "Ride" or "Lift", the weekly goal as a filled bar, or the workout clock.
struct RideCornerView: View {
    let entry: RideEntry
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        if let live = entry.live {
            glyph(RideGlyph(rider: entry.rider, paused: live.paused, lifting: live.isLift))
                .widgetLabel { live.elapsedText.monospacedDigit() }
                .accessibilityLabel(entry.accessibilityLabel)
        } else if let goal = entry.goal {
            // The bar carries the accent here, so the glyph stays white.
            glyph(RideGlyph(rider: entry.rider, accent: false))
                .widgetLabel {
                    // A filled bar, like the circular goal ring (a Gauge here draws a marker instead).
                    ProgressView(value: goal.fraction) {
                        Text("\(goal.minutes)/\(goal.target)")
                    }
                    .tint(GoalRing.color(goal, rider: entry.rider, mode: mode))
                }
                .accessibilityLabel(entry.accessibilityLabel)
        } else {
            glyph(RideGlyph(rider: entry.rider, lifting: entry.lift))
                .widgetLabel(entry.lift ? entry.week.map { $0.workouts > 0 ? LiftWeek.lifts($0.workouts) : "Lift" } ?? "Lift" : "Ride")
                .accessibilityLabel(entry.accessibilityLabel)
        }
    }

    private func glyph(_ glyph: RideGlyph) -> some View {
        glyph.font(.system(size: 20, weight: .medium))
    }
}

/// "Ride", "Ride · 62/90 min", "Lift", or "Riding 12:34" / "Lifting 12:34" in the face's own type.
struct RideInlineView: View {
    let entry: RideEntry

    var body: some View {
        if let live = entry.live {
            Label {
                Text(live.paused ? "Paused " : live.isLift ? "Lifting " : "Riding ") + live.elapsedText
            } icon: {
                Image(systemName: live.paused ? "pause.fill" : RideGlyph.symbol(lifting: live.isLift))
            }
        } else if entry.lift {
            if let week = entry.week, week.workouts > 0 {
                Label("Lift · \(week.workouts) this week", systemImage: RideGlyph.symbol(lifting: true))
            } else {
                Label("Lift", systemImage: RideGlyph.symbol(lifting: true))
            }
        } else if let goal = entry.goal {
            Label(goal.met ? "Ride · goal met" : "Ride · \(goal.minutes)/\(goal.target) min", systemImage: "figure.indoor.cycle")
        } else {
            Label("Ride", systemImage: "figure.indoor.cycle")
        }
    }
}

// MARK: - Parts

/// This week's riding toward the goal: the rider's colour on the #1C2026 ring track, gold once the goal is met (the
/// single accent either way). On tinted faces the sweep takes the face's accent.
struct GoalRing: View {
    var goal: RideEntry.WeekGoal
    var rider: Rider
    var lineWidth: CGFloat
    @Environment(\.widgetRenderingMode) private var mode

    static func color(_ goal: RideEntry.WeekGoal, rider: Rider, mode: WidgetRenderingMode) -> Color {
        mode == .fullColor ? (goal.met ? WidgetBrand.gold : WidgetBrand.rider(rider)) : .primary
    }

    var body: some View {
        ProgressRing(fraction: goal.fraction, color: Self.color(goal, rider: rider, mode: mode), lineWidth: lineWidth)
    }
}

extension RideEntry {
    /// The week summary's header note: Lift, the Tonal streak; Ride, the weekly goal.
    var summaryTrailing: String? {
        if lift { return week?.streakText }
        guard let goal else { return nil }
        return goal.met ? "Goal met" : "\(goal.minutes)/\(goal.target) min"
    }

    var accessibilityLabel: Text {
        if let live {
            if live.isLift { return Text(live.paused ? "Lift paused at " : "Lifting, ") + live.elapsedText }
            return Text(live.paused ? "Ride paused at " : "Riding, ") + live.elapsedText
        }
        if lift {
            guard let week else { return Text("Lift on the Tonal") }
            let streak = week.streakText.map { ". \($0.replacingOccurrences(of: "-wk", with: "-week"))" } ?? ""
            return Text("Lift on the Tonal. This week, \(LiftWeek.lifts(week.workouts).lowercased()), \(Int(week.volume)) pounds\(streak).")
        }
        guard let goal else { return Text("Start a ride") }
        return Text("Start a ride. This week, \(goal.minutes) of \(goal.target) minutes\(goal.met ? ", goal met" : "").")
    }
}

// MARK: - Previews

extension RideEntry {
    static let previewIdle = RideEntry(date: .now, rider: Rider.gallery[0])
    static let previewGoal = RideEntry(date: .now, rider: Rider.gallery[0], goal: WeekGoal(minutes: 62, target: 90))
    static let previewGoalMet = RideEntry(date: .now, rider: Rider.gallery[0], goal: WeekGoal(minutes: 96, target: 90))
    static let previewRiding = RideEntry(date: .now, rider: Rider.gallery[0], live: LiveRide(rider: Rider.gallery[0], elapsed: 23 * 60 + 41, paused: false))
    static let previewPaused = RideEntry(date: .now, rider: Rider.gallery[0], live: LiveRide(rider: Rider.gallery[0], elapsed: 31 * 60 + 5, paused: true))
}

#Preview("Ride · Circular", as: .accessoryCircular) {
    RideWidget()
} timeline: {
    RideEntry.previewIdle
    RideEntry.previewGoal
    RideEntry.previewGoalMet
    RideEntry.previewRiding
    RideEntry.previewPaused
}

#Preview("Ride · Corner", as: .accessoryCorner) {
    RideWidget()
} timeline: {
    RideEntry.previewIdle
    RideEntry.previewGoal
    RideEntry.previewGoalMet
    RideEntry.previewRiding
    RideEntry.previewPaused
}

#Preview("Ride · Rectangular", as: .accessoryRectangular) {
    RideWidget()
} timeline: {
    RideEntry(date: .now, rider: Rider.gallery[0], goal: RideEntry.WeekGoal(minutes: 62, target: 90), standing: "Alex +1.20 mi")
    RideEntry(date: .now, rider: Rider.gallery[1], weekMinutes: 45, standing: "Sam +3.4 mi")
    RideEntry.previewGoalMet
    RideEntry.previewRiding
}

#Preview("Ride · Inline", as: .accessoryInline) {
    RideWidget()
} timeline: {
    RideEntry.previewIdle
    RideEntry.previewGoal
    RideEntry.previewGoalMet
    RideEntry.previewRiding
    RideEntry.previewPaused
}
