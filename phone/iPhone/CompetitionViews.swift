import SwiftUI
import RideCore

/// "December Race" and the prize, the same on Home and Ride, so a missing prize cannot turn into a dollar amount on one of
/// them. On Home the line leads to Ride and says how long the race still runs; Ride says that under the standings.
struct RaceHeader: View {
    let month: Prize.Month
    let prize: Int
    var action: (() -> Void)? = nil

    var body: some View {
        let left = Prize.daysLeft(now: Date())
        Gym.SectionHeader(title: prizeMonthName(month.start) + " Race", action: action, actionTitle: "Opens Ride") {
            HStack(spacing: 5) {
                if prize > 0 {
                    Gym.Mark(.cup, size: 17).foregroundStyle(Theme.gold)
                    Text(dollars(prize)).fontWeight(.semibold).foregroundStyle(Theme.gold)
                }
                if action != nil { Text(left == 0 ? "Ends tonight" : "\(left) day\(left == 1 ? "" : "s") left").padding(.leading, prize > 0 ? 3 : 0) }
            }
        }
    }
}

/// The riders one below the other: a face, the total and a bar in their color, as long as their share of the leader's.
/// Rank and gap are computed using unrounded scores. The compact Home list still includes the current rider if they fall
/// outside the top three; on Ride each has a line about what the total is made of.
struct RaceBar: View {
    let month: Prize.Month
    var compactFor: Rider? = nil
    @Environment(\.dynamicTypeSize) private var type
    @RowScale private var scale

    var body: some View {
        let ranking = month.ranked
        let high = max(1, ranking.first.map(month.total) ?? 0)
        // Before everybody's calories are there, nobody can say how far one is along: empty bars, as in the widget.
        let known = month.scoring != .move || ranking.allSatisfy { month.move[$0] != nil }
        let shown = compactFor == nil ? ranking : ranking.filter { ranking.prefix(3).contains($0) || $0 == compactFor }
        VStack(alignment: .leading, spacing: 18) {
            ForEach(shown) { rider in
                line(rider, share: ranking.count > 1 ? known ? Double(month.total(rider)) / Double(high) : 0 : nil)
            }
            if shown.count < ranking.count {
                Text("All \(ranking.count) Riders").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
            }
        }
    }

    private func line(_ rider: Rider, share: Double?) -> some View {
        let words = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                                             : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        return HStack(spacing: 14) {
            RiderAvatar(rider: rider, size: 42 * scale, ring: false)
            VStack(alignment: .leading, spacing: 8) {
                words {
                    Text(rider.name).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    figure(rider)
                        .contentTransition(.numericText()).lineLimit(1).layoutPriority(1)
                }
                if let share { Gym.Meter(fraction: share, color: Theme.rider(rider), height: 6) }
                if compactFor == nil, let note = month.note(for: rider) {
                    Text(note).font(.footnote).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "370.92 pts", "3 h 52 min": the numbers large and what they are of small beside them. A dash while their iPhone has
    /// shared nothing of a month on the Move ring.
    private func figure(_ rider: Rider) -> Text {
        month.totalText(rider).split(separator: " ").enumerated().reduce(Text("")) { line, word in
            let large = word.offset == 0 || word.element.first?.isNumber == true
            let space = Text(word.offset == 0 ? "" : " ").font(.footnote)
            let text = Text(word.element).font(large ? .title3.bold() : .footnote).foregroundStyle(large ? Theme.text : Theme.secondary)
            return Text("\(line)\(space)\(text)")
        }
    }
}

extension Prize.Month {

    /// What nobody has when nobody won.
    var nothing: String {
        switch scoring { case .points: "No points"; case .distance: "No miles"; case .move: "No calories"; case .calories, .time, .rides: "No rides" }
    }

    func standing(for me: Rider) -> String {
        guard let leader = winners.first else {
            switch scoring {
            case .distance: return "No miles recorded yet."
            case .points: return "No points yet. Ride with a heart rate sensor to score."
            case .move: return "No calories shared yet."
            case .calories, .time, .rides: return "No rides yet."
            }
        }
        if winners.count > 1 {
            if winners.contains(me) { return "You’re tied for first." }
            return "\(gapText(for: me)) behind the leaders."
        }
        if leader == me { return "You lead by \(marginText)." }
        return "You’re \(gapText(for: me)) behind \(leader.name)."
    }

    /// The one sentence under the race. Nobody leads somebody whose iPhone hasn't shared a number yet.
    func sentence(for me: Rider, at now: Date = Date()) -> String {
        if !move.isEmpty, let missing = missing(at: now) { return missing }
        return standing(for: me)
    }

    /// Under a rider's bar on Ride: what their number is made of, and on the Move ring when their iPhone counted it.
    func note(for rider: Rider) -> String? {
        let share = rule.multiplier(rider)
        if scoring == .move {
            guard let total = move[rider] else { return "Not shared yet" }
            let counted = "counted " + CalorieNotice.when(total.read)
            guard let share else { return counted.prefix(1).uppercased() + counted.dropFirst() }
            return "\(MoveMonths.text(total.calories)) cal × \(share) · \(counted)"
        }
        let part = share.map { "\(formatted(own(rider))) × \($0)" }, earned = bonusScore(rider)
        return earned > 0 ? "\(part ?? scoreText(rider)) riding  +  \(formatted(earned)) from challenges" : part
    }

    /// "Waiting for Sam’s iPhone." while one still owes this month's number, or its final one once the month is over.
    func missing(at now: Date) -> String? {
        let names = waiting(at: now).map { $0.name + "’s iPhone" }
        return names.isEmpty ? nil : "Waiting for \(names.formatted(.list(type: .and)))."
    }
}

/// The section of a race on the red Move ring. In the month before the first such month: what changes, and whether this
/// iPhone is ready. After that only while this iPhone's calories don't count yet.
struct CalorieNotice: View {
    let settings: HouseholdSettings
    let month: Prize.Month
    let me: Rider
    @ObservedObject private var share = CalorieShare.shared
    @EnvironmentObject private var store: PhoneStore

    /// Whose calories this iPhone's Health holds: whoever wears its Watch.
    private var wearer: Rider { share.owner ?? store.watchOwner ?? me }
    private var started: Bool { month.scoring == .move }
    private var next: RaceRules.Rule { settings.race.rule(on: month.end) }

    static func needed(_ settings: HouseholdSettings, month: Prize.Month, me: Rider, share: CalorieShare.State) -> Bool {
        guard settings.race.racers(in: settings.riders).contains(me) else { return false }
        return month.scoring == .move ? share != .shared : settings.race.rule(on: month.end).counts == .move
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Gym.SectionHeader(title: started ? "Your Calories Don’t Count Yet" : "Calories From \(Self.day(month.end))")
            if !started {
                Text(Self.words(next, month.ranked)).font(.subheadline).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            setup
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var setup: some View {
        switch share.state {
        case .off:
            button("Count \(wearer.name)’s Calories")
            Text("Do this once on each iPhone.").font(.footnote).foregroundStyle(Theme.secondary)
        case .nothing:
            Text(Self.help).font(.subheadline).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            button("Try Again")
        case .waiting(let why):
            Text("Counted, but not shared. \(why).").font(.subheadline).foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .shared:
            Text("\(Image(systemName: "checkmark.circle.fill")) This iPhone is ready").font(.subheadline).foregroundStyle(Theme.connected)
        }
    }

    private func button(_ title: String) -> some View {
        Button(title) { Task { await share.turnOn(wearer) } }
            .buttonStyle(.filledPill)
            .disabled(share.working)
            .padding(.top, 6)
    }

    static let help = "Apple Health shows no active calories. In the Health app, tap your picture, then Apps, then Pelotonal, and turn on Active Energy and Activity."

    /// "January 1"
    static func day(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(timeZone: HomeTime.zone).month(.wide).day())
    }

    /// What counts, and whose share is adjusted.
    static func words(_ rule: RaceRules.Rule, _ riders: [Rider]) -> String {
        "The race counts all the active calories on the red Move ring, all day, not just rides." + riders.compactMap { rider in
            rule.multiplier(rider).map { " \(rider.name)’s count\u{00A0}×\u{00A0}\($0) to make it a fair race." }
        }.joined()
    }

    /// "4:12 PM" today, "Dec 27" before.
    static func when(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened)
                                             : date.formatted(.dateTime.month(.abbreviated).day())
    }
}

/// One challenge on Ride: its title, where it stands on the right ("45 / 85" together, else each rider's face with their
/// "2/5" or "58%", a green "Done"), and a bar under it: the person's color filling toward a shared target, or the two
/// riders' colors for a head-to-head.
struct ChallengeLine: View {
    let progress: Challenges.Progress
    let members: [Rider]
    @Environment(\.dynamicTypeSize) private var type
    @RowScale private var scale

    var body: some View {
        let done = progress.status == "done"
        let words = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                             : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        VStack(alignment: .leading, spacing: 9) {
            words {
                Text(progress.challenge.title).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if done {
                    Text("\(Image(systemName: "checkmark")) \(progress.state)").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.connected)
                } else {
                    standing.font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(1).layoutPriority(1)
                }
            }
            if progress.challenge.kind == Challenges.coop {
                Gym.Meter(fraction: Double(progress.percent) / 100, color: done ? Theme.connected : Theme.accent, height: 6)
            } else if members.count == 2 {
                Theme.SplitBar(share: Double(progress.percent) / 100, left: Theme.rider(members[0]),
                               right: Theme.rider(members[1]), height: 6, gap: 3)
                    .opacity(ChallengeStyle.anyScore(progress) ? 1 : 0.35)
            }
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([progress.challenge.title, ChallengeStyle.spoken(progress, members: members),
                             ChallengeStyle.display(progress.state, members: members)].joined(separator: ", "))
    }

    @ViewBuilder private var standing: some View {
        if progress.finished {
            Text(ChallengeStyle.display(progress.state, members: members))
        } else if progress.challenge.target > 0 {
            Text(ChallengeStyle.together(progress))
        } else {
            HStack(spacing: 12) {
                ForEach(members) { rider in
                    HStack(spacing: 6) {
                        RiderAvatar(rider: rider, size: 20 * scale, ring: false)
                        Text(ChallengeStyle.short(rider, of: progress))
                    }
                }
            }
        }
    }
}

/// A race month's name in the home's own time zone, so it reads the same on every phone.
func prizeMonthName(_ date: Date, year: Bool = false) -> String {
    var style = Date.FormatStyle(timeZone: HomeTime.zone).month(.wide)
    if year { style = style.year() }
    return date.formatted(style)
}

/// Results use immutable server IDs. Human-readable summaries substitute
/// display names only at the presentation boundary.
enum ChallengeStyle {
    static func display(_ text: String, members: [Rider]) -> String {
        members.sorted { $0.id.count > $1.id.count }.reduce(text) {
            $0.replacingOccurrences(of: $1.id, with: $1.name)
        }
    }
    /// A challenge's bonus is kept in hundredths of a mile; a month for points counts each mile as ten.
    static func bonusUnit(_ counts: RaceRules.Counts) -> (name: String, text: (Int64) -> String) {
        counts == .points ? ("pts", Challenges.bonusPointsText) : ("mi", Challenges.bonusText)
    }
    static func anyScore(_ p: Challenges.Progress) -> Bool { p.relative.values.contains { $0 > 0 } }

    /// Where a challenge with one target for both stands: "45 / 85", "12.4 / 20 mi".
    static func together(_ p: Challenges.Progress) -> String {
        let target = p.challenge.target
        return p.challenge.type == "coop-miles" ? "\(Challenges.miles(p.combined)) / \(target / 100) mi" : "\(p.combined) / \(target)"
    }

    /// One rider's part in a few characters, for beside their face: "2/5", "58%" of their usual, "3".
    static func short(_ rider: Rider, of p: Challenges.Progress) -> String {
        let value = p.values[rider.id] ?? 0
        if let target = p.challenge.targets[rider.id] { return "\(min(value, target))/\(target)" }
        return p.challenge.baselines.isEmpty ? "\(value)" : "\((p.relative[rider.id] ?? 0) / 10)%"
    }

    /// The same in full, in the challenge's own unit (the bike's ChallengeViews.value): "2" "of 5 days", "91" "min" and
    /// "67% of usual".
    static func part(_ rider: Rider, of progress: Challenges.Progress) -> (value: String, unit: String, more: String?) {
        let challenge = progress.challenge, value = progress.values[rider.id] ?? 0, target = challenge.targets[rider.id]
        let usual = "\((progress.relative[rider.id] ?? 0) / 10)% of usual"
        switch challenge.type {
        case "coop-minutes": return ("\(value / 60000)", "min", nil)
        case "coop-miles": return (Challenges.miles(value), "mi", nil)
        case "wild-zone": return ("\(value / 60000)", "min", "zones 3–5")
        case "coop-days": return ("\(min(value, target ?? value))", "of \(target ?? value) days", nil)
        case "wild-streak": return ("\(value)", "of \(target ?? 0) in a row", nil)
        case "h2h-days": return ("\(value)", value == 1 ? "day" : "days", nil)
        case "h2h-miles": return (Challenges.miles(value), "mi", usual)
        default: return ("\(value / 60000)", "min", usual)
        }
    }

    /// "Alex 2 of 5 days, Sam 3 of 4 days", or "45 of 85 min" for one target.
    static func spoken(_ p: Challenges.Progress, members: [Rider]) -> String {
        if p.challenge.target > 0 { return p.line }
        return members.map { rider in
            let part = part(rider, of: p)
            return ["\(rider.name) \(part.value) \(part.unit)", part.more].compactMap { $0 }.joined(separator: ", ")
        }
        .joined(separator: ", ")
    }

    /// "6 days left" / "1 day left" / "Ends tonight" (days at home, as the bike counts them).
    static func resets(_ week: Challenges.Week, now: Date) -> String {
        let today = Challenges.day(Int64((now.timeIntervalSince1970 * 1000).rounded()))
        let left = Challenges.day(week.endMs) - today - 1
        return left <= 0 ? "Ends tonight" : left == 1 ? "1 day left" : "\(left) days left"
    }

    /// "Oct 12 – 18" (or "Sep 28 – Oct 4"), at home.
    static func range(_ week: Challenges.Week) -> String {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        style.timeZone = HomeTime.zone
        let start = Challenges.date(week.startMs), end = Challenges.date(week.endMs - 1)
        let a = Challenges.civil(week.monday), b = Challenges.civil(week.monday + 6)
        return start.formatted(style) + " – " + (a.month == b.month ? "\(b.day)" : end.formatted(style))
    }
}
