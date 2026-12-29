import SwiftUI
import WidgetKit
import RideCore

/// "Lift": the week on the Tonal and the one-tap way onto it from the watch face (HOMEGYM).
///
/// Circular, the week as a ring of days with this week's lift count; rectangular, this week's weight, the streak and
/// the days lifted (WorkoutComplications.swift); corner and inline, the count. The week comes from the iPhone, which
/// sends it after each Tonal load (LiftWeek). While the watch records a lift, they show its clock. Tapping one opens
/// the watch app (`ridecompanion://lift`) connecting to the Tonal, on Lift on the Tonal; a Tonal that publishes its
/// workouts then starts the strength workout by itself.
struct LiftWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: LiveRide.liftKind, provider: LiftProvider()) { entry in
            RideWidgetView(entry: entry)
        }
        .configurationDisplayName("Lift")
        .description("Your week on the Tonal, and one tap to lift")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryCorner, .accessoryInline])
    }
}

/// Reads the week the iPhone last sent and the lift the watch app is recording. The watch app reloads it when a new
/// week arrives and on start, pause, resume and finish; otherwise it checks every 15 minutes during a lift and every
/// 30 when idle, with an entry at midnight so today and a new week move on time (local reads only).
struct LiftProvider: TimelineProvider {
    func placeholder(in context: Context) -> RideEntry {
        RideEntry(date: Date(), rider: Rider.gallery[0], lift: true, summary: WeekSummary(lifts: 2, rides: 1, minutes: 96, kcal: 840))
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (RideEntry) -> Void) {
        completion(Self.entry(at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<RideEntry>) -> Void) {
        let now = Date()
        let entry = Self.entry(at: now)
        if entry.live != nil {
            completion(Timeline(entries: [entry], policy: .after(now.addingTimeInterval(RideProvider.liveCheckInterval))))
            return
        }
        let reload = now.addingTimeInterval(RideProvider.reloadInterval)
        var entries = [entry]
        let calendar = LiftWeek.calendar()
        if let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)), midnight < reload {
            entries.append(Self.entry(at: midnight))
        }
        completion(Timeline(entries: entries, policy: .after(reload)))
    }

    static func entry(at date: Date) -> RideEntry {
        let live = LiveRide.current(at: date).flatMap { $0.isLift ? $0 : nil }
        let week = LiftWeek.load(from: UserDefaults(suiteName: WidgetSnapshot.appGroup))?.at(date)
        let race = WidgetSnapshot.loadHome()?.race(at: date)
        let rider = live?.rider ?? RideEntry.storedRider ?? week?.rider ?? race?.me ?? .unassigned
        return RideEntry(date: date, rider: rider, live: live, lift: true, week: week,
                         summary: RideEntry.summary(at: date, rider: rider, lift: week, race: race))
    }
}

// MARK: - Previews

extension RideEntry {
    static let previewWeek = LiftWeek(rider: Rider.gallery[0], weekStart: "2026-11-23", days: [1, 0, 2, 0, 0, 0, 0], workouts: 3,
                                      volume: 25_312, minutes: 118, lastWeekWorkouts: 9, lastWeekVolume: 96_000, streakWeeks: 12,
                                      last: .init(name: "Push Day", date: "2026-11-25"), updated: .now)
    static let previewSummary = WeekSummary(lifts: 3, rides: 1, minutes: 148, kcal: 1_120)
    static let previewLiftWeek = RideEntry(date: .now, rider: Rider.gallery[0], lift: true, week: previewWeek, summary: previewSummary)
    static let previewLift = RideEntry(date: .now, rider: Rider.gallery[0], lift: true)
    static let previewLifting = RideEntry(date: .now, rider: Rider.gallery[0],
                                          live: LiveRide(rider: Rider.gallery[0], elapsed: 18 * 60 + 7, paused: false, lifting: true), lift: true,
                                          week: previewWeek)
}

#Preview("Lift · Circular", as: .accessoryCircular) {
    LiftWidget()
} timeline: {
    RideEntry.previewLiftWeek
    RideEntry.previewLift
    RideEntry.previewLifting
}

#Preview("Lift · Rectangular", as: .accessoryRectangular) {
    LiftWidget()
} timeline: {
    RideEntry.previewLiftWeek
    RideEntry.previewLift
    RideEntry.previewLifting
}

#Preview("Lift · Corner", as: .accessoryCorner) {
    LiftWidget()
} timeline: {
    RideEntry.previewLiftWeek
    RideEntry.previewLift
    RideEntry.previewLifting
}

#Preview("Lift · Inline", as: .accessoryInline) {
    LiftWidget()
} timeline: {
    RideEntry.previewLiftWeek
    RideEntry.previewLift
    RideEntry.previewLifting
}
