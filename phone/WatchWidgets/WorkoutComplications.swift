import SwiftUI
import WidgetKit
import RideCore

// The lifting and riding complications' own layouts (HOMEGYM): Lift shows the week on the Tonal, Ride the week on the
// bike, each in circular and rectangular sizes (the corner and inline ones are in RideWidget.swift). They take plain
// values, not timeline entries, so they draw the same anywhere.
//
// Monochrome-friendly like the rest: white and grey type with one accent, the rider's colour (gold for a met ride
// goal), in full colour; `.primary` with that one element `widgetAccentable` on tinted faces.

// MARK: - Shared parts

/// The workout glyph: an indoor cycle for riding, a strength figure for lifting, or a pause symbol while the workout
/// is paused. In the rider's colour (the face's accent when tinted) unless something beside it carries the accent,
/// then white.
struct RideGlyph: View {
    var rider: Rider
    var paused = false
    var lifting = false
    var accent = true
    @Environment(\.widgetRenderingMode) private var mode

    static func symbol(lifting: Bool) -> String { lifting ? "figure.strengthtraining.traditional" : "figure.indoor.cycle" }

    var body: some View {
        let ink = Ink(mode: mode)
        Image(systemName: paused ? "pause.fill" : Self.symbol(lifting: lifting))
            .foregroundStyle(accent ? ink.accent(rider) : ink.primary)
            .widgetAccentable(accent)
            .accessibilityHidden(true)
    }
}

extension LiveRide {
    /// The workout's elapsed time, "12:34" or "1:02:03", counted by the system and frozen while paused.
    var elapsedText: Text {
        Text(timerInterval: anchor...anchor.addingTimeInterval(24 * 60 * 60), pauseTime: pauseTime, countsDown: false, showsHours: true)
    }
}

/// The small header line of a rectangular complication: glyph, "LIFT" / "RIDING", and something short on the right.
private struct ComplicationHeader: View {
    var rider: Rider
    var lifting: Bool
    var paused = false
    var title: String
    var trailing: String?
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        let ink = Ink(mode: mode)
        HStack(alignment: .center, spacing: 5) {
            RideGlyph(rider: rider, paused: paused, lifting: lifting)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 16)
            Text(title.uppercased())
                .font(.widgetText(12, .semibold, relativeTo: .caption2))
                .tracking(1)
                .foregroundStyle(ink.primary)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 4)
            if let trailing {
                Text(trailing)
                    .font(.widgetText(11, .semibold, relativeTo: .caption2))
                    .monospacedDigit()
                    .foregroundStyle(ink.tertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }
}

/// A big figure with a small unit after it on the same baseline: "9,143 lb this week", "62 / 90 min".
private struct FigureLine: View {
    var figure: Text
    var unit: String
    var value: Double
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        let ink = Ink(mode: mode)
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            figure
                .raceFigure(26, value: value, lineHeight: 0.9)
                .foregroundStyle(ink.primary)
                .layoutPriority(1)
            Text(unit)
                .font(.widgetText(12, relativeTo: .caption))
                .foregroundStyle(ink.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

// MARK: - The week, between workouts

/// The large (rectangular) complication between workouts, Lift and Ride alike: the wearer's own lifts, rides, minutes and
/// calories this week as a box score, never anyone else's. The glyph says which complication it is and carries the one
/// accent.
/// Calories show "–" until the watch has read Apple Health this week (WeekReader).
///
///     THIS WEEK          21-wk streak
///     2       1       96      840
///     LIFTS   RIDES   MIN     CAL
struct WeekSummaryView: View {
    var rider: Rider
    var lifting: Bool
    var summary: WeekSummary
    var trailing: String?
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        let ink = Ink(mode: mode)
        VStack(alignment: .leading, spacing: 4) {
            ComplicationHeader(rider: rider, lifting: lifting, title: "This week", trailing: trailing)
            HStack(alignment: .top, spacing: 4) {
                column(summary.lifts, "Lifts", ink)
                column(summary.rides, "Rides", ink)
                column(summary.minutes, "Min", ink)
                column(summary.kcal, "Cal", ink)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func column(_ value: Int?, _ label: String, _ ink: Ink) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value.map(WeekSummary.figure) ?? "–")
                .raceFigure(24, value: Double(value ?? 0), lineHeight: 0.9)
                .foregroundStyle(value == nil ? ink.tertiary : ink.primary)
                .minimumScaleFactor(0.7)
            Text(label.uppercased())
                .font(.widgetText(10, .semibold, relativeTo: .caption2))
                .tracking(0.8)
                .foregroundStyle(ink.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension WeekSummary {
    /// "This week: 2 lifts, 1 ride, 96 minutes, 840 calories."
    var spoken: String {
        let lifts = lifts == 1 ? "1 lift" : "\(lifts) lifts"
        let rides = rides == 1 ? "1 ride" : "\(rides) rides"
        return "This week: \(lifts), \(rides), \(minutes) minutes" + (kcal.map { ", \($0) calories." } ?? ".")
    }
}

// MARK: - Lifting

/// The week Monday to Sunday as seven arcs round the circle, from the top, clockwise: days with a workout in the
/// rider's colour (the one accent), today brighter than the days still to come.
struct LiftDayRing: View {
    var days: [Int]
    var today: Int?
    var rider: Rider
    var lineWidth: CGFloat
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        let ink = Ink(mode: mode)
        let gap = 0.03
        ZStack {
            ForEach(0..<7, id: \.self) { day in
                let lifted = days.indices.contains(day) && days[day] > 0
                Circle()
                    .trim(from: Double(day) / 7 + gap / 2, to: Double(day + 1) / 7 - gap / 2)
                    .stroke(lifted ? ink.accent(rider) : day == today ? ink.quiet : ink.ringTrack,
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
                    .widgetAccentable(lifted)
            }
        }
        .padding(lineWidth / 2)
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// The same week as seven dots, Monday first: filled in the rider's colour on days with a workout, ringed today.
struct LiftDayDots: View {
    var days: [Int]
    var today: Int?
    var rider: Rider
    var size: CGFloat = 7
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        let ink = Ink(mode: mode)
        HStack(spacing: size * 0.6) {
            ForEach(0..<7, id: \.self) { day in
                let lifted = days.indices.contains(day) && days[day] > 0
                ZStack {
                    Circle().fill(lifted ? ink.accent(rider) : ink.ringTrack).widgetAccentable(lifted)
                    if day == today, !lifted { Circle().strokeBorder(ink.quiet, lineWidth: 1.2) }
                }
                .frame(width: size, height: size)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Lift, circular, between workouts: the week as a ring of days, the strength figure and this week's count inside.
/// Without a week from the phone yet, just the figure on the complication disc.
struct LiftCircularView: View {
    var rider: Rider
    var week: LiftWeek?
    var today: Int?
    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            ZStack {
                if let week {
                    LiftDayRing(days: week.days, today: today, rider: rider, lineWidth: side * 0.085)
                    if week.workouts > 0 {
                        VStack(spacing: -side * 0.02) {
                            RideGlyph(rider: rider, lifting: true, accent: false)
                                .font(.system(size: side * 0.27, weight: .medium))
                            Text("\(week.workouts)")
                                .font(.widgetFigure(side * 0.3, relativeTo: .body))
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                        .offset(y: side * 0.01)
                    } else {
                        RideGlyph(rider: rider, lifting: true, accent: false)
                            .font(.system(size: side * 0.36, weight: .medium))
                    }
                } else {
                    AccessoryWidgetBackground()
                    RideGlyph(rider: rider, lifting: true)
                        .font(.system(size: side * 0.4, weight: .medium))
                }
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Lift, rectangular (also the Smart Stack): this week on the Tonal, or the lift in progress.
///
///     LIFT                21-wk streak        LIFTING           on the Tonal
///     25,000 lb this week                     18:07
///     ● ○ ● ○ ○ ○ ○        2 lifts            ● ○ ● ○ ○ ○ ○        2 lifts
struct LiftRectangularView: View {
    var rider: Rider
    var week: LiftWeek?
    var live: LiveRide?
    var today: Int?
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        let ink = Ink(mode: mode)
        VStack(alignment: .leading, spacing: 3) {
            if let live {
                ComplicationHeader(rider: rider, lifting: true, paused: live.paused,
                                   title: live.paused ? "Paused" : "Lifting", trailing: "on the Tonal")
                live.elapsedText
                    .raceFigure(26, value: 0, lineHeight: 0.9)
                    .foregroundStyle(live.paused ? ink.tertiary : ink.primary)
            } else {
                ComplicationHeader(rider: rider, lifting: true, title: "Lift", trailing: week?.streakText)
                figure(ink)
            }
            if let week {
                HStack(spacing: 6) {
                    LiftDayDots(days: week.days, today: today, rider: rider)
                    Spacer(minLength: 4)
                    Text(week.workouts == 0 ? "None yet" : LiftWeek.lifts(week.workouts))
                        .font(.widgetText(12, .semibold, relativeTo: .caption))
                        .foregroundStyle(ink.secondary)
                        .lineLimit(1)
                }
            } else {
                Text("Open Pelotonal on iPhone")
                    .font(.widgetText(11, relativeTo: .caption2))
                    .foregroundStyle(ink.tertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func figure(_ ink: Ink) -> some View {
        if let week, week.workouts > 0 {
            FigureLine(figure: Text(LiftWeek.pounds(week.volume)), unit: "lb this week", value: week.volume)
        } else if let week, let before = week.lastWeekVolume, before > 0 {
            FigureLine(figure: Text(LiftWeek.pounds(before)), unit: "lb last week", value: before)
        } else {
            Text("Lift on the Tonal")
                .font(.widgetText(16, .semibold, relativeTo: .headline))
                .foregroundStyle(ink.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

// MARK: - Riding

/// Ride, rectangular (also the Smart Stack): this week's riding toward the goal, or the ride in progress.
///
///     RIDE             Alex +1.20 mi          RIDING
///     62 / 90 min                             23:41
///     ━━━━━━━━━━━──────   28 to go            62 / 90 min this week
struct RideRectangularView: View {
    var rider: Rider
    var live: LiveRide?
    /// This week's riding and the weekly goal, from the household snapshot.
    var weekMinutes: Int?
    var goalMinutes: Int?
    /// The month's race, "Alex +1.20 mi".
    var standing: String?
    @Environment(\.widgetRenderingMode) private var mode

    private var met: Bool { if let goalMinutes, let weekMinutes { weekMinutes >= goalMinutes } else { false } }

    var body: some View {
        let ink = Ink(mode: mode)
        VStack(alignment: .leading, spacing: 3) {
            if let live {
                ComplicationHeader(rider: rider, lifting: false, paused: live.paused,
                                   title: live.paused ? "Paused" : "Riding", trailing: nil)
                live.elapsedText
                    .raceFigure(26, value: 0, lineHeight: 0.9)
                    .foregroundStyle(live.paused ? ink.tertiary : ink.primary)
                if let weekMinutes {
                    Text(goalMinutes.map { "\(weekMinutes) / \($0) min this week" } ?? "\(weekMinutes) min this week")
                        .font(.widgetText(12, relativeTo: .caption))
                        .foregroundStyle(ink.secondary)
                        .lineLimit(1)
                }
            } else {
                ComplicationHeader(rider: rider, lifting: false, title: "Ride",
                                   trailing: goalMinutes != nil ? standing : weekMinutes != nil ? "this week" : nil)
                if let weekMinutes {
                    FigureLine(figure: Text("\(weekMinutes)"), unit: goalMinutes.map { "/ \($0) min" } ?? "min", value: Double(weekMinutes))
                } else {
                    Text("Start a ride")
                        .font(.widgetText(16, .semibold, relativeTo: .headline))
                        .foregroundStyle(ink.primary)
                }
                footer(ink)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func footer(_ ink: Ink) -> some View {
        if let goalMinutes, let weekMinutes {
            HStack(spacing: 6) {
                GoalBar(fraction: goalMinutes > 0 ? Double(weekMinutes) / Double(goalMinutes) : 0,
                        color: mode == .fullColor ? (met ? WidgetBrand.gold : WidgetBrand.rider(rider)) : .primary)
                Text(met ? "Goal met" : "\(goalMinutes - weekMinutes) to go")
                    .font(.widgetText(12, .semibold, relativeTo: .caption))
                    .foregroundStyle(met ? ink.gold : ink.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
        } else if let standing {
            Text(standing)
                .font(.widgetText(12, relativeTo: .caption))
                .foregroundStyle(ink.secondary)
                .lineLimit(1)
        } else if weekMinutes == nil {
            Text("Open Pelotonal on iPhone")
                .font(.widgetText(11, relativeTo: .caption2))
                .foregroundStyle(ink.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
    }
}

/// A thin filled bar toward the weekly goal (the one accent).
private struct GoalBar: View {
    var fraction: Double
    var color: Color
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        let f = fraction.isFinite ? min(max(fraction, 0), 1) : 0
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Ink(mode: mode).track)
                if f > 0 { Capsule().fill(color).frame(width: max(4, geometry.size.width * f)).widgetAccentable() }
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}
