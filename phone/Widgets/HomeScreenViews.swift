import SwiftUI
import WidgetKit
import ImageIO
import RideCore

#if os(iOS)
// The home-screen widgets are the race as the app's Home page shows it: a line for each rider with their picture, their
// score large, and a bar in their own colour as long as their share of the leader's score. One sentence says who leads.
// The lock screen has the same lines in one colour.

/// Small: both riders, the lead and the days left.
struct SmallRaceView: View {
    let race: WidgetSnapshot.Race?
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.displayScale) private var scale
    var body: some View {
        if let race {
            let faces = Faces(race, side: 30, scale: scale), ink = Ink(mode: mode)
            // Drops the days-left line rather than clip on the smallest phones and at larger type sizes.
            ViewThatFits(in: .vertical) {
                content(race, faces, ink, gap: 4, footer: true)
                content(race, faces, ink, gap: 2, footer: false)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(race.accessibilitySummary)
        } else {
            SetupView(layout: .small)
        }
    }
    private func content(_ race: WidgetSnapshot.Race, _ faces: Faces, _ ink: Ink, gap: CGFloat, footer: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            RaceHeading(race: race, compact: true).whole
            Spacer(minLength: gap)
            RaceLines(race: race, faces: faces, figure: .headline, named: false, gap: 8).whole
            Spacer(minLength: gap)
            LeadLine(race: race, style: .caption, tight: .caption2).whole
            if footer {
                Text(race.sample ? "Sample · \(race.daysLeftText)" : race.daysLeftText)
                    .font(.caption2)
                    .foregroundStyle(ink.tertiary)
                    .lineLimit(1)
                    .whole
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Medium: both riders by name, the lead, and my prize fund.
struct MediumRaceView: View {
    let race: WidgetSnapshot.Race?
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.displayScale) private var scale
    var body: some View {
        if let race {
            let large = Faces(race, side: 32, scale: scale), small = Faces(race, side: 28, scale: scale), ink = Ink(mode: mode)
            ViewThatFits(in: .vertical) {
                content(race, large, ink, figure: .title3, gap: 7)
                content(race, small, ink, figure: .headline, gap: 7)
                content(race, small, ink, figure: .subheadline, gap: 5)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(race.accessibilitySummary)
        } else {
            SetupView(layout: .wide)
        }
    }
    private func content(_ race: WidgetSnapshot.Race, _ faces: Faces, _ ink: Ink, figure: Font.TextStyle, gap: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            RaceHeading(race: race, compact: false).whole
            Spacer(minLength: 4)
            RaceLines(race: race, faces: faces, figure: figure, named: true, gap: gap).whole
            Spacer(minLength: 4)
            if race.prize > 0 { LeadAndFund(race: race, ink: ink).whole } else { LeadLine(race: race, style: .footnote).whole }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Large: the race, this week toward my goal, and my last rides.
struct LargeRaceView: View {
    let race: WidgetSnapshot.Race?
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.displayScale) private var scale
    var body: some View {
        if let race {
            let large = Faces(race, side: 42, scale: scale), small = Faces(race, side: 34, scale: scale)
            // Three rides where they fit, then smaller pictures, then fewer rides.
            ViewThatFits(in: .vertical) {
                content(race, large, Ink(mode: mode), figure: .title2, rides: 3)
                content(race, small, Ink(mode: mode), figure: .title3, rides: 3)
                content(race, large, Ink(mode: mode), figure: .title2, rides: 2)
                content(race, small, Ink(mode: mode), figure: .title3, rides: 2)
                content(race, small, Ink(mode: mode), figure: .title3, rides: 1)
            }
        } else {
            SetupView(layout: .tall)
        }
    }
    private func content(_ race: WidgetSnapshot.Race, _ faces: Faces, _ ink: Ink, figure: Font.TextStyle, rides: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                RaceHeading(race: race, compact: false)
                RaceLines(race: race, faces: faces, figure: figure, named: true, gap: 11).padding(.top, 11)
                LeadLine(race: race, style: .footnote).padding(.top, 9)
            }
            .whole
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(race.accessibilitySummary)
            Spacer(minLength: 12)
            WeekSection(race: race, ink: ink).whole
            Spacer(minLength: 12)
            RidesSection(race: race, ink: ink, limit: rides).whole
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The lock screen's rectangle: the same race with the bars between the names and the scores. No pictures, which the lock
/// screen would turn into grey discs.
struct LockScreenRaceView: View {
    let race: WidgetSnapshot.Race?
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        let ink = Ink(mode: mode)
        if let race {
            // The heading goes first at larger text sizes.
            ViewThatFits(in: .vertical) {
                content(race, ink, heading: true)
                content(race, ink, heading: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(race.accessibilitySummary)
        } else {
            VStack(alignment: .leading, spacing: 1) {
                Text("Open Pelotonal Once").font(.footnote.weight(.semibold)).foregroundStyle(ink.primary)
                Text("to load the household race.").font(.caption).foregroundStyle(ink.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func content(_ race: WidgetSnapshot.Race, _ ink: Ink, heading: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if heading {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(race.monthShort) \(race.title.capitalized)").fontWeight(.semibold).foregroundStyle(ink.primary)
                    Spacer(minLength: 4)
                    Text(race.prize > 0 ? "\(race.prizeText) · \(race.daysLeftShort)" : race.daysLeftShort).foregroundStyle(ink.tertiary)
                }
                .font(.caption)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .whole
            }
            Grid(alignment: .leading, horizontalSpacing: 7, verticalSpacing: 2) {
                row(race.me, race, ink)
                if race.them.isAssigned { row(race.them, race, ink) }
            }
            .whole
            LeadLine(race: race, style: .caption).whole
        }
    }

    private func row(_ rider: Rider, _ race: WidgetSnapshot.Race, _ ink: Ink) -> some View {
        let mine = rider == race.me
        return GridRow {
            Text(rider.name).font(.caption.weight(.semibold)).foregroundStyle(mine ? ink.primary : ink.secondary)
            RaceBar(fraction: race.toLeader(rider), color: ink.rider(rider, me: race.me), height: 5, accent: mine)
            Text(race.figure(rider)).raceFigure(16, value: race.score(rider), lineHeight: 1).foregroundStyle(ink.primary)
                .fixedSize()
                .gridColumnAlignment(.trailing)
        }
        .lineLimit(1)
    }
}

// MARK: - Pieces

private extension View {
    /// As high as its words need. A stack short of room would rather shrink them, each by another amount; here the layout
    /// with fewer words takes over instead.
    var whole: some View { fixedSize(horizontal: false, vertical: true) }
}

private extension WidgetSnapshot.Race {
    /// A rider's score as a share of the leader's: how long their bar is.
    func toLeader(_ rider: Rider) -> Double {
        let most = max(mine, theirs)
        return !awaitingCalories && most > 0 ? score(rider) / most : 0
    }
}

/// "October Race" (with "Sample" in the gallery), and at its right the prize in gold: "$100", or "$100 · 17 days left"
/// where there's room.
private struct RaceHeading: View {
    let race: WidgetSnapshot.Race
    let compact: Bool
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        let ink = Ink(mode: mode)
        let title = race.title.capitalized, sample = race.sample && !compact ? " · Sample" : ""
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                Text("\(race.monthName) \(title)" + sample)
                Text("\(race.monthShort) \(title)" + sample)
                Text("\(race.monthShort) \(title)")
                Text(title)
            }
            .font(compact ? .footnote.weight(.semibold) : .headline)
            .foregroundStyle(ink.primary)
            .lineLimit(1)
            .layoutPriority(1)
            Spacer(minLength: 4)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if race.prize > 0 {
                    if !compact { Image(systemName: "trophy").imageScale(.small).fontWeight(.semibold).foregroundStyle(ink.gold) }
                    Text(WidgetText.dollars(race.prize)).fontWeight(.semibold).foregroundStyle(ink.gold).widgetAccentable()
                }
                if !compact {
                    Text((race.prize > 0 ? "· " : "") + race.daysLeftText).foregroundStyle(ink.tertiary)
                }
            }
            .font(.footnote)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
        }
    }
}

/// A line for each rider, me first.
private struct RaceLines: View {
    let race: WidgetSnapshot.Race
    let faces: Faces
    let figure: Font.TextStyle
    /// The names beside the pictures, where there's room.
    let named: Bool
    let gap: CGFloat
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        VStack(spacing: gap) {
            line(race.me)
            if race.them.isAssigned { line(race.them) }
        }
    }

    private func line(_ rider: Rider) -> some View {
        let ink = Ink(mode: mode)
        return HStack(spacing: 10) {
            Face(rider: rider, faces: faces, ink: ink)
            VStack(alignment: .leading, spacing: 3) {
                if named {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(rider.name).font(.subheadline.weight(.semibold)).foregroundStyle(ink.primary)
                        Spacer(minLength: 6)
                        score(rider, ink).layoutPriority(1)
                        unit(rider, ink)
                    }
                    .lineLimit(1)
                } else {
                    // The unit goes before a digit does: the line under the bars has it too.
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) { score(rider, ink); unit(rider, ink) }
                        score(rider, ink).minimumScaleFactor(0.7)
                    }
                    .lineLimit(1)
                }
                RaceBar(fraction: race.toLeader(rider), color: ink.rider(rider, me: race.me), height: 5, accent: rider == race.me)
            }
        }
    }

    private func score(_ rider: Rider, _ ink: Ink) -> some View {
        Text(race.figure(rider)).font(.system(figure, weight: .bold)).monospacedDigit().foregroundStyle(ink.primary)
            .contentTransition(.numericText(value: race.score(rider)))
    }
    /// Not after the dash of a number that isn't there.
    @ViewBuilder private func unit(_ rider: Rider, _ ink: Ink) -> some View {
        if race.figure(rider) != "—" { Text(race.unit(rider)).font(.caption).foregroundStyle(ink.tertiary) }
    }
}

/// The riders' pictures as the app last saved them in the App Group, each decoded once and no larger than it is shown: a
/// widget has 30 MB for everything.
private struct Faces {
    let side: CGFloat
    private var pictures: [String: UIImage] = [:]

    init(_ race: WidgetSnapshot.Race, side: CGFloat, scale: CGFloat) {
        self.side = side
        for rider in [race.me, race.them] where rider.isAssigned && !race.sample {
            guard let data = RiderPhotoStore.data(rider),
                  let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: Int((side * scale).rounded(.up)),
                  ] as CFDictionary) else { continue }
            pictures[rider.id] = UIImage(cgImage: picture)
        }
    }

    subscript(_ rider: Rider) -> UIImage? { pictures[rider.id] }
}

/// A rider's picture, or their initials on their own colour.
private struct Face: View {
    let rider: Rider
    let faces: Faces
    let ink: Ink
    var body: some View {
        Group {
            if let picture = faces[rider] {
                photo(Image(uiImage: picture).resizable())
            } else {
                let rgb = PersonColor.legible(rider.color)
                Text(PersonInitials.of(rider.name))
                    .font(.system(size: faces.side * 0.42, weight: .semibold))
                    .foregroundStyle(ink.full ? WidgetBrand.rgb(PersonColor.ink(on: rgb)) : .primary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(ink.full ? WidgetBrand.rgb(rgb) : .primary.opacity(0.2))
            }
        }
        .frame(width: faces.side, height: faces.side)
        .clipShape(.circle)
    }

    /// On a tinted home screen a picture turns into a flat disc unless it says how it wants to be shown.
    @ViewBuilder private func photo(_ image: Image) -> some View {
        if #available(iOS 18.0, *) { image.widgetAccentedRenderingMode(.desaturated) } else { image }
    }
}

/// "You lead by 9.55 mi", "Tied for first", "No rides yet", in grey.
private struct LeadLine: View {
    let race: WidgetSnapshot.Race
    let style: Font.TextStyle
    /// A size smaller, for a sentence that is only a hair too long.
    var tight: Font.TextStyle?
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(race.standing)
            if let tight { Text(race.standing).font(.system(tight)) }
            Text(race.standingShort)
        }
        .font(.system(style))
        .foregroundStyle(Ink(mode: mode).secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }
}

/// Who leads, and at its right my fund: "Bike fund $500", the dollars won in gold. The sentence gets shorter first.
private struct LeadAndFund: View {
    let race: WidgetSnapshot.Race
    let ink: Ink
    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(race.standing)
            row(race.standingShort)
        }
        .font(.footnote)
        .lineLimit(1)
    }
    private func row(_ lead: String) -> some View {
        let line = race.myLine
        return HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(lead).foregroundStyle(ink.secondary).layoutPriority(1)
            Spacer(minLength: 10)
            Text("\(line.fundName) fund").foregroundStyle(ink.tertiary)
            Text(WidgetText.dollars(line.fundWon))
                .fontWeight(.semibold)
                .monospacedDigit()
                .foregroundStyle(line.fundWon > 0 ? ink.gold : ink.secondary)
                .widgetAccentable()
                .fixedSize()
        }
    }
}

/// "This Week  62 of 90 min" over a bar toward the goal in my colour; "Goal met" in gold once it's reached.
private struct WeekSection: View {
    let race: WidgetSnapshot.Race
    let ink: Ink
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("This Week").font(.subheadline.weight(.semibold)).foregroundStyle(ink.primary)
                Spacer(minLength: 8)
                value.font(.subheadline).monospacedDigit().lineLimit(1)
            }
            if let progress = race.goalProgress {
                RaceBar(fraction: progress, color: ink.rider(race.me, me: race.me), height: 5, accent: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
    @ViewBuilder private var value: some View {
        if let goal = race.goalMinutes, race.weekMinutes >= goal {
            Text("Goal met · \(race.weekMinutes) min").foregroundStyle(ink.gold).widgetAccentable()
        } else {
            Text("\(Text("\(race.weekMinutes)").fontWeight(.semibold).foregroundStyle(ink.primary))\(Text(race.goalMinutes.map { " of \($0) min" } ?? " min").foregroundStyle(ink.tertiary))")
        }
    }
}

/// "Last Rides" and up to `limit` of mine, a line between each.
private struct RidesSection: View {
    let race: WidgetSnapshot.Race
    let ink: Ink
    let limit: Int
    var body: some View {
        let rides = Array(race.myLine.recent.prefix(limit))
        VStack(alignment: .leading, spacing: 0) {
            Text("Last Rides").font(.subheadline.weight(.semibold)).foregroundStyle(ink.primary)
                .accessibilityLabel("\(race.me.name)’s last rides")
                .padding(.bottom, 2)
            if rides.isEmpty {
                Text("No bike rides yet. Your next ride shows up here.")
                    .font(.footnote)
                    .foregroundStyle(ink.tertiary)
                    .lineLimit(2)
                    .padding(.top, 4)
            }
            ForEach(Array(rides.enumerated()), id: \.element.id) { index, ride in
                RideRow(ride: ride, ink: ink)
                if index < rides.count - 1 { WidgetRule() }
            }
        }
    }
}

/// A ride: title over "Sun, Oct 12 · 31 min" on the left, the distance on the right.
private struct RideRow: View {
    let ride: WidgetSnapshot.RecentRide
    let ink: Ink
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(ride.title).font(.footnote.weight(.medium)).foregroundStyle(ink.primary)
                Text("\(WidgetText.rideDate(ride.completedAt)) · \(WidgetText.minutes(ride.durationMs))")
                    .font(.caption2).foregroundStyle(ink.tertiary)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            Group {
                if let meters = ride.meters {
                    let miles = (meters / Distance.metersPerMile).formatted(.number.precision(.fractionLength(1)))
                    Text("\(Text(miles).font(.subheadline.bold()).foregroundStyle(ink.primary))\(Text(" mi").font(.caption2).foregroundStyle(ink.tertiary))")
                } else {
                    Text("no readings").font(.caption2).foregroundStyle(ink.tertiary)
                }
            }
            .lineLimit(1)
            .fixedSize()
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }
}

/// Before the app has run once on this phone.
struct SetupView: View {
    enum Layout { case small, wide, tall }
    let layout: Layout
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        let ink = Ink(mode: mode)
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: "figure.indoor.cycle").font(.title2.weight(.semibold)).foregroundStyle(ink.primary)
            Spacer(minLength: 8)
            Text("Open Pelotonal Once")
                .font(layout == .small ? .subheadline.weight(.semibold) : .headline)
                .foregroundStyle(ink.primary)
                .lineLimit(2)
            Text(layout == .small
                 ? "to load the household race."
                 : "Connect to your gym and choose a profile to see this month’s bike standings here.")
                .font(layout == .small ? .caption : .footnote)
                .foregroundStyle(ink.tertiary)
                .lineLimit(3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
#endif
