import SwiftUI
import RideCore

// MARK: - Rides (History)

/// "Sat, Oct 3 · 32 min".
func rideWhen(_ date: Date?, seconds: Double) -> String {
    let day = date?.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) ?? "Date not recorded"
    return "\(day) · \(shortDuration(seconds))"
}

/// "32 min", "1 h", "1 h 5 min".
func shortDuration(_ seconds: Double) -> String {
    let minutes = max(0, Int((seconds / 60).rounded()))
    if minutes < 60 { return "\(minutes) min" }
    return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
}

func clockText(_ seconds: Double) -> String {
    let value = max(0, Int(seconds)); return String(format: "%02d:%02d", value / 60, value % 60)
}

/// "32:05" or "1:02:03".
func durationText(_ seconds: Double) -> String {
    let s = max(0, Int(seconds.rounded()))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

// MARK: - Measured totals (RideCore rules)

/// A rider's measured totals over a span of bike rides: RideCore's RiderSummary plus the measured active calories.
struct RiderTotals {
    var summary: RiderSummary
    /// Sum of each ride's measured-output calories; nil when no ride in the span had measured work.
    var calories: Double?
    /// The rides behind the bests, so they can be opened.
    var farthest: HouseholdRide?
    var longest: HouseholdRide?
    var strongest: HouseholdRide?

    /// `since` limits it to rides finished at or after that moment (e.g. the start of the prize month).
    static func of(_ rider: Rider, rides: [HouseholdRide], since: Date? = nil, now: Date) -> RiderTotals {
        let scoped = rides.filter { ride in since.map { (ride.completedAt ?? .distantPast) >= $0 } ?? true }
        let summary = RiderSummary.of(rider, rides: scoped, now: now)
        var seen = Set<String>(), counted: [HouseholdRide] = []
        for ride in scoped where ride.rider == rider && counts(ride, now: now) && seen.insert(ride.id).inserted { counted.append(ride) }
        let measured = counted.compactMap(\.activeCalories)
        let distanced = counted.filter { $0.hasMeasuredDistance && $0.distanceMeters > 0 }
        // Same qualifying rule as RiderSummary.bestAverageWatts: 5+ minutes with at least 90% measured.
        let powered = counted.filter { $0.hasMeasuredWork && $0.durationMs >= 300_000 && Double($0.measuredMs) >= Double($0.durationMs) * 0.9 && $0.averageWatts != nil }
        return RiderTotals(summary: summary, calories: measured.isEmpty ? nil : measured.reduce(0, +),
                           farthest: distanced.max { $0.distanceMeters < $1.distanceMeters },
                           longest: counted.max { $0.durationMs < $1.durationMs },
                           strongest: powered.max { ($0.averageWatts ?? 0) < ($1.averageWatts ?? 0) })
    }

    /// The bike's "countable" rule (RideCore keeps it internal): an ID, 1 s to 24 h long, finished by now.
    static func counts(_ ride: HouseholdRide, now: Date) -> Bool {
        !ride.id.isEmpty && (1000...86_400_000).contains(ride.durationMs) && (ride.completedAt.map { $0 <= now } ?? false)
    }
}

extension View {
    /// Keeps reading columns comfortable on iPad and in landscape.
    func readableColumn() -> some View {
        frame(maxWidth: Theme.readableWidth).frame(maxWidth: .infinity)
    }
}

// MARK: - Preview-build demo switches (simulator screenshots only)

enum Demo {
    /// A launch flag such as `-motionRide`, honoured only in the PREVIEW build.
    static func flag(_ name: String) -> Bool {
        #if PREVIEW
        return ProcessInfo.processInfo.arguments.contains(name)
        #else
        return false
        #endif
    }
    /// `-motionAnchor center|bottom` starts a tab scrolled down, to capture its lower sections.
    static var anchor: UnitPoint? {
        switch value("motionAnchor") {
        case "center": return .center
        case "bottom": return .bottom
        default: return nil
        }
    }
    /// `-demoWeek` (PREVIEW build only): the profile's last full week shown as this week (the pounds and each day's
    /// bar, the days after today included), to capture the week's bars on a day when nothing has been lifted yet.
    static func fullWeek(_ summary: GymSummary) -> GymSummary {
        guard flag("-demoWeek"), var days = summary.dashboard.days else { return summary }
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        guard let start = calendar.dateInterval(of: .weekOfYear, for: Date())?.start else { return summary }
        var out = summary
        var total = 0.0, workouts = 0
        let style = Date.ISO8601FormatStyle(timeZone: calendar.timeZone).year().month().day()
        for offset in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: start),
                  let before = calendar.date(byAdding: .day, value: -7, to: day) else { continue }
            let key = day.formatted(style), from = before.formatted(style)
            guard let source = days.first(where: { $0.date == from }), let index = days.firstIndex(where: { $0.date == key }) else { continue }
            days[index].volume = source.volume; days[index].workouts = source.workouts
            total += source.volume
            workouts += source.workouts
        }
        out.dashboard.days = days
        out.dashboard.summary?.thisWeekVolume = total
        if let index = out.dashboard.weeks?.firstIndex(where: { $0.start == start.formatted(style) }) {
            out.dashboard.weeks?[index].volume = total
            out.dashboard.weeks?[index].workouts = workouts
        }
        return out
    }
    /// A launch value such as `-demoTab profile`, honoured only in the PREVIEW build.
    static func value(_ key: String) -> String? {
        #if PREVIEW
        return UserDefaults.standard.string(forKey: key)
        #else
        return nil
        #endif
    }
}
