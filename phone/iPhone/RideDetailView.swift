import SwiftUI
import RideCore

/// One bike ride up close: its picture running out into the black, what the bike measured, how it compares with the last
/// ride like it, the ride moment by moment, and what it did for that month's race. Only what the bike recorded: a missing
/// reading is "—" or a gap, never estimated. Opened from Ride, Home, Profile and a "Ride done" notification.
struct RideDetailView: View {
    let ride: HouseholdRide
    let rides: [HouseholdRide]
    let settings: HouseholdSettings
    /// Opened from "Ride done": the watch's own figures, under the bike's.
    var watch: WorkoutSummary? = nil
    @ObservedObject private var traces = RideTraceStore.shared
    @State private var found: Found?

    var body: some View {
        RidePage(scene: ride.scene, title: ride.shownTitle, rider: ride.rider, date: ride.interval?.start ?? ride.completedAt,
                 end: ride.completedAt, kind: kind, anchor: RideChartsSection.demoAnchor) {
            VStack(alignment: .leading, spacing: 20) {
                RideFiguresGrid(ride: ride, averageHeart: averageHeart, points: points)
                if let comparison = found?.comparison { ComparisonLine(comparison: comparison) }
            }
            if let watch { WatchFiguresCard(summary: watch) }
            RideChartsSection(ride: ride, scoring: ride.completedAt.flatMap { settings.races(ride.rider, on: $0) ? settings.scoring(for: $0) : nil })
            if let month = found?.month { race(month) }
            if !footnote.isEmpty {
                Text(footnote).font(.footnote).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: Source(ride: ride, rides: rides, settings: settings), initial: true) { _, source in found = Found(source) }
    }

    /// What kind of ride, in the bike's words, where its name doesn't say it: "Class", "Game".
    private var kind: String? {
        let name: String
        switch ride.mode {
        case "class", "well": name = "Class"
        case "free": name = "Free Ride"
        case "game", "arcade": name = "Game"
        case "watch": name = "Show"
        case "scenic": name = ride.title.localizedCaseInsensitiveContains("scenic") ? "" : "Scenic Ride" // "Scenic · Alpine Pass"
        default: name = ride.mode.prefix(1).uppercased() + ride.mode.dropFirst()
        }
        return name.isEmpty || ride.shownTitle.localizedCaseInsensitiveContains(name) ? nil : name
    }

    /// The bike's average heart rate for the ride, else the chart's (the bike heard it moment by moment).
    private var averageHeart: Int? {
        if let heart = ride.averageHeart { return heart }
        if case .loaded(let trace) = traces.state(for: ride) { return trace.stats(.heart).map { Int($0.average.rounded()) } }
        return nil
    }

    private var points: Int64? {
        guard let at = ride.completedAt, settings.races(ride.rider, on: at), settings.scoring(for: at) == .points, ride.racePoints > 0 else { return nil }
        return ride.racePoints
    }

    // MARK: What takes all rides to find

    private struct Source: Equatable {
        let ride: HouseholdRide
        let rides: [HouseholdRide]
        let settings: HouseholdSettings
    }

    /// The last ride like this one, and the month's race. Found once for a ride and a list, not for every redraw.
    private struct Found {
        let comparison: RideComparison?
        /// The month this ride finished in, at home. Nil without a race.
        let month: Prize.Month?

        init(_ source: Source) {
            comparison = RideComparison.make(for: source.ride, in: source.rides)
            month = source.ride.completedAt.flatMap { at in
                source.settings.races(source.ride.rider, on: at) ? source.settings.month(containing: at, rides: source.rides, now: Date()) : nil
            }
        }
    }

    // MARK: The month's race

    private func race(_ month: Prize.Month) -> some View {
        let name = prizeMonthName(month.start)
        return VStack(alignment: .leading, spacing: Gym.under) {
            Gym.SectionHeader(title: "\(name) Race", qualifier: month.complete ? "Final" : "So far")
            RaceBar(month: month)
            Text(contribution(month) + " " + result(month))
                .font(.subheadline).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func contribution(_ month: Prize.Month) -> String {
        let name = prizeMonthName(month.start), now = Date()
        if month.scoring == .move {
            return "\(name) counts all the active calories on the Move ring, so a ride has no points of its own."
        }
        if month.scoring == .points {
            let ridePoints = ride.racePoints
            guard ride.countable(now: now), ridePoints > 0 else {
                let extra = ride.completedAt.map { settings.pair(on: $0).count == 2 } == true ? " It can still count toward weekly challenges." : ""
                return "No time in a heart zone was recorded for this ride." + extra
            }
            if ride.estimatedPoints != nil {
                return "\(ZoneScore.text(ridePoints)) estimated points, based on \(ride.rider.name)’s other rides."
            }
            let mine = month.points[ride.rider] ?? 0
            let share = mine > 0 ? Int((Double(ridePoints) / Double(mine) * 100).rounded()) : 0
            return "This ride brought \(ZoneScore.text(ridePoints)) pts, \(share)% of what \(ride.rider.name) rode in \(name)."
        }
        if [.calories, .time, .rides].contains(month.scoring) { return brought(month, name) }
        let mine = month.meters[ride.rider] ?? 0
        // The same rules the board uses: finished, a plausible length, measured distance.
        guard ride.countable(now: now), ride.hasMeasuredDistance, ride.distanceMeters > 0 else {
            return "This ride had no distance readings, so it didn’t change the \(name) race."
        }
        let share = mine > 0 ? Int((ride.distanceMeters / mine * 100).rounded()) : 0
        return "This ride brought \(Distance.miles(ride.distanceMeters)) mi, \(share)% of what \(ride.rider.name) rode in \(name)."
    }

    /// The same for the measures a home can choose.
    private func brought(_ month: Prize.Month, _ name: String) -> String {
        guard ride.countable(now: Date()) else { return "This ride doesn’t count in the \(name) race." }
        let value: Int64
        switch month.scoring {
        case .calories: value = Int64((ride.activeCalories ?? 0).rounded())
        case .time: value = ride.durationMs / 1000
        default: value = 1
        }
        guard value > 0 else { return "This ride had no power readings, so it didn’t change the \(name) race." }
        let mine = month.own(ride.rider), share = mine > 0 ? Int((Double(value) / Double(mine) * 100).rounded()) : 0
        return "This ride brought \(month.formatted(value)), \(share)% of what \(ride.rider.name) rode in \(name)."
    }

    private func result(_ month: Prize.Month) -> String {
        let prize = settings.prize(for: month.start), prizeOn = prize > 0
        if month.scoring == .move, !month.complete, let missing = month.missing(at: Date()) { return missing }
        if month.winners.isEmpty { return "\(month.nothing) in \(prizeMonthName(month.start))." }
        if month.winners.count > 1 {
            return month.complete ? (prizeOn ? "The winners split the \(dollars(prize)) prize." : "Finished dead even.") : "Dead even right now."
        }
        let leader = month.winners[0]
        if month.complete {
            return prizeOn ? "\(leader.name) won \(dollars(prize)) for \(settings.name(for: leader))."
                           : "\(leader.name) won by \(month.marginText)."
        }
        return "\(leader.name) leads by \(month.marginText)."
    }

    /// What isn't in the figures above, and why.
    private var footnote: String {
        var parts: [String] = []
        if ride.measuredMs > 0, Double(ride.measuredMs) < Double(ride.durationMs) * 0.99 {
            parts.append("The bike measured \(durationText(Double(ride.measuredMs) / 1000)) of \(durationText(Double(ride.durationMs) / 1000)).")
        }
        if averageHeart == nil { parts.append("No heart rate was heard on this ride.") }
        if ride.hasMeasuredDistance { parts.append("Distance and calories come from the bike’s measured power.") }
        return parts.joined(separator: " ")
    }
}

// MARK: - The page

/// The page of a ride, from the bike or the Watch: its picture behind the bar and out into the black, when and what where
/// the picture has gone dark, and what the page has to show under it.
struct RidePage<Content: View>: View {
    let scene: RideScene
    let title: String
    let rider: Rider
    let date: Date?
    let end: Date?
    var kind: String?
    var anchor: UnitPoint?
    @ViewBuilder var content: Content
    /// How far the page's own top lies below the screen's (or the sheet's): the picture runs up under the bar.
    @State private var bar: CGFloat = 116
    /// The words of the top have scrolled away, and the picture with them.
    @State private var gone = false
    @ScaledMetric(relativeTo: .subheadline) private var face: CGFloat = 22

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                top.onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView(axis: .vertical)).maxY < 40 } action: { gone = $0 }
                Gym.Column { content }.padding(.top, 14)
            }
        }
        .defaultScrollAnchor(anchor)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { bar = $0 }
        .scrollEdge(under: !gone)
        .background(Theme.background)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var top: some View {
        VStack(alignment: .leading, spacing: 3) {
            Color.clear.frame(height: 100)
            Text(date?.formatted(.dateTime.weekday(.wide).month(.wide).day()) ?? "Date not recorded")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.soft)
            Text(title).font(.title.bold()).foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .titleWhenGone(title)
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                RiderAvatar(rider: rider, size: face, ring: false).alignmentGuide(.firstTextBaseline) { $0.height * 0.74 }
                Text([rider.name, hours, kind].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, Gym.margin)
        .frame(maxWidth: .infinity, alignment: .leading)
        .readableColumn()
        .background(alignment: .top) {
            RidePicture(scene)
                .frame(height: bar + 150)
                .clipped()
                .mask {
                    // Nearly gone where the words begin, also under the bright drawings of the games.
                    LinearGradient(stops: [.init(color: .black, location: 0.42), .init(color: .black.opacity(0.5), location: 0.68),
                                           .init(color: .black.opacity(0.16), location: 0.83), .init(color: .clear, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .padding(.top, -bar)
        }
    }

    /// "5:42 – 6:28 PM"
    private var hours: String? {
        guard let date, let end, end > date else { return date?.formatted(date: .omitted, time: .shortened) }
        return (date..<end).formatted(.interval.hour().minute())
    }
}

// MARK: - Figures

/// What the bike measured.
private struct RideFiguresGrid: View {
    let ride: HouseholdRide
    let averageHeart: Int?
    /// What the ride earned in the month's race.
    let points: Int64?

    var body: some View { Gym.Results(large: large, small: small) }

    private func stat(_ label: String, _ value: String?, _ unit: String? = nil) -> Gym.Stat { .init(value: value ?? "—", unit: unit, label: label) }

    private var large: [Gym.Stat] {
        [stat("Distance", ride.hasMeasuredDistance && ride.distanceMeters > 0 ? Distance.miles(ride.distanceMeters) : nil, "mi"),
         stat("Time", durationText(Double(ride.durationMs) / 1000)),
         stat("Work", ride.hasMeasuredWork ? "\(Int((ride.workJoules / 1000).rounded()))" : nil, "kJ"),
         stat("Calories", ride.activeCalories.map { "\(Int($0.rounded()))" }, "cal")]
    }

    /// The bike's three, then the heart's when it was heard.
    private var small: [Gym.Stat] {
        var all = [stat("Average power", ride.averageWatts.map { "\(Int($0.rounded()))" }, "W"),
                   stat("Best power", ride.maxWatts > 0 ? "\(Int(ride.maxWatts.rounded()))" : nil, "W"),
                   stat("Cadence", ride.averageCadence > 0 ? "\(Int(ride.averageCadence.rounded()))" : nil, "rpm")]
        if averageHeart != nil || ride.maxHeart != nil {
            all += [stat("Heart rate", averageHeart.map(String.init), "bpm"), stat("Highest", ride.maxHeart.map(String.init), "bpm")]
            if let points { all.append(stat("Race", ZoneScore.text(points), "pts")) }
        }
        return all
    }
}

/// "61 kJ more than Saturday’s Coast Road": the work, which says how the ride went, and small under it what power and heart
/// rate did.
private struct ComparisonLine: View {
    let comparison: RideComparison

    var body: some View {
        let work = comparison.outputKJ
        let much = Text(work == 0 ? "The same work" : "\(abs(work)) kJ \(work > 0 ? "more" : "less")").fontWeight(.semibold).foregroundStyle(Theme.text)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: work == 0 ? "equal" : work > 0 ? "arrow.up" : "arrow.down")
                .font(.footnote.weight(.bold)).foregroundStyle(Theme.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(much) \(work == 0 ? "as" : "than") \(before)").foregroundStyle(Theme.soft)
                if !rest.isEmpty { Text(rest).font(.footnote).foregroundStyle(Theme.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    /// "+12 W average power · −2 bpm heart rate", as far as both rides measured it.
    private var rest: String {
        func change(_ by: Int, _ unit: String, _ what: String) -> String {
            by == 0 ? "same \(what)" : "\(by > 0 ? "+" : "−")\(abs(by)) \(unit) \(what)"
        }
        return [comparison.averageWatts.map { change($0, "W", "average power") }, comparison.averageHeart.map { change($0, "bpm", "heart rate") }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// "yesterday’s Free Ride", "Saturday’s Free Ride", "the Free Ride on Oct 3".
    private var before: String {
        let ride = comparison.previous, day = RideWords.day(ride.completedAt)
        if day == "Today" || day == "Yesterday" { return "\(day.lowercased())’s \(ride.shownTitle)" }
        return day.contains(" ") ? "the \(ride.shownTitle) on \(day)" : "\(day)’s \(ride.shownTitle)"
    }
}

private extension View {
    /// The bar has no ground of its own while the picture runs under it, and the pages' usual soft one after that.
    @ViewBuilder func scrollEdge(under picture: Bool) -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectHidden(picture, for: .top)
        } else {
            self
        }
    }
}
