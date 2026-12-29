import SwiftUI
import RideCore

/// "Weekly Challenges", the sheet behind Ride's three lines: each challenge with what both people have done for it and what
/// it pays, this month's bonus, and the weeks before with who won what. A month whose race takes no bonus shows none.
struct ChallengesView: View {
    let rides: [HouseholdRide]
    let settings: HouseholdSettings
    /// The preview build's labelled sample rides.
    var sample = false
    @Environment(\.dismiss) private var dismiss
    /// Goes through all rides and twelve weeks of them: worked out once for a list, not for every redraw.
    @State private var overview: Overview?

    private struct Overview {
        let now: Date
        let current: Challenges.Result
        let past: [Challenges.Result]
        let bonus: [Rider: Int64]
        let record: Challenges.Record

        init(rides: [HouseholdRide], settings: HouseholdSettings) {
            now = Date()
            let members = settings.pair(on: now)
            (current, past, bonus) = Challenges.overview(rides: rides, now: now, race: settings.race, members: members)
            record = Challenges.record(past, riders: members.map(\.id))
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let overview { page(overview) }
            }
            .defaultScrollAnchor(Demo.value("demoChallengesAnchor") == "bottom" ? .bottom : nil)
            .background(Theme.background)
            .navigationTitle("Weekly Challenges")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
        .presentationBackground(Theme.background)
        .onChange(of: rides, initial: true) { overview = Overview(rides: rides, settings: settings) }
    }

    private func page(_ overview: Overview) -> some View {
        let week = overview.current.week, members = settings.pair(on: overview.now)
        return Gym.Column(spacing: 40) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Weekly Challenges").font(.largeTitle.bold()).foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .titleWhenGone("Weekly Challenges")
                Text([ChallengeStyle.range(week), ChallengeStyle.resets(week, now: overview.now), sample ? "Sample rides" : nil]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(Theme.secondary)
            }
            ForEach(overview.current.progress) { progress in
                ChallengeSection(progress: progress, members: members, pays: settings.pays(progress, in: week, now: overview.now) ? settings.scoring(for: overview.now) : nil)
            }
            if settings.race.rule(on: overview.now).paysBonus { bonus(overview) }
            before(overview)
        }
    }

    // MARK: The bonus

    /// What the challenges brought this month: part of the race, shown apart from what was ridden.
    private func bonus(_ overview: Overview) -> some View {
        let unit = ChallengeStyle.bonusUnit(settings.scoring(for: overview.now))
        return VStack(alignment: .leading, spacing: Gym.under) {
            Gym.SectionHeader(title: "\(prizeMonthName(overview.now)) Bonus", qualifier: "Already in the race")
            PeopleSideBySide(members: settings.pair(on: overview.now)) { rider in
                let bonus = overview.bonus[rider] ?? 0
                return .init(value: bonus > 0 ? "+\(unit.text(bonus))" : "0", unit: unit.name, note: rider.name)
            }
        }
    }

    // MARK: The weeks before

    private func before(_ overview: Overview) -> some View {
        let record = overview.record
        return VStack(alignment: .leading, spacing: Gym.under) {
            Gym.SectionHeader(title: "Past Weeks")
            if overview.past.isEmpty {
                Text("The first results land here on Monday.").font(.subheadline).foregroundStyle(Theme.secondary)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    Gym.Stats(settings.pair(on: overview.now).map { .init(value: "\(record.wins[$0.id] ?? 0)", label: "won by \($0.name)") }
                              + [.init(value: "\(record.coopDone) of \(record.coopTotal)", label: "co-ops done")])
                    if record.ties > 0 {
                        Text(record.ties == 1 ? "Tied once" : "Tied \(record.ties) times").font(.footnote).foregroundStyle(Theme.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(overview.past) { week in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(ChallengeStyle.range(week.week)).font(.headline).foregroundStyle(Theme.text)
                            ForEach(week.progress) { ResultLine(progress: $0, members: settings.pair(on: overview.now)) }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.top, 6)
            }
        }
    }
}

/// One challenge of this week in full.
private struct ChallengeSection: View {
    let progress: Challenges.Progress
    let members: [Rider]
    /// What the month counts, when this challenge adds to it.
    let pays: RaceRules.Counts?

    var body: some View {
        let challenge = progress.challenge, coop = challenge.kind == Challenges.coop
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text((challenge.slot == Challenges.wild ? "Wildcard · " : "") + (coop ? "Co-op" : "Head-to-head"))
                        .foregroundStyle(Theme.secondary)
                    Spacer(minLength: 0)
                    state
                }
                .font(.subheadline)
                Text(challenge.title).font(.title2.weight(.semibold)).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                Text(rule).font(.footnote).foregroundStyle(Theme.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            if coop {
                HStack(spacing: 12) {
                    Gym.Meter(fraction: Double(progress.percent) / 100,
                              color: progress.status == "missed" ? Theme.secondary : progress.status == "done" ? Theme.connected : Theme.accent, height: 6)
                    if challenge.target > 0 { Text(ChallengeStyle.together(progress)).font(.footnote).foregroundStyle(Theme.secondary) }
                }
            } else if members.count == 2 {
                Theme.SplitBar(share: Double(progress.percent) / 100, left: Theme.rider(members[0]), right: Theme.rider(members[1]), height: 6, gap: 3)
                    .opacity(ChallengeStyle.anyScore(progress) ? 1 : 0.35)
            }
            PeopleSideBySide(members: members) { rider in
                let part = ChallengeStyle.part(rider, of: progress)
                return .init(value: part.value, unit: part.unit, note: [rider.name, part.more].compactMap { $0 }.joined(separator: ", "))
            }
            if let pays {
                let unit = ChallengeStyle.bonusUnit(pays)
                let both = unit.text(Challenges.coopBonus), win = unit.text(Challenges.winBonus), tie = unit.text(Challenges.tieBonus)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Gym.Mark(.cup, size: 17).alignmentGuide(.firstTextBaseline) { $0.height * 0.8 }
                    Text(coop ? "+\(both) \(unit.name) for each of you" : "+\(win) \(unit.name) for the winner, \(tie) each in a tie")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.footnote).foregroundStyle(Theme.gold)
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// What counts, in the bike's words. Everybody's own goal ("Alex 5 days · Sam 4 days · …") stands beside what they have
    /// done, so it isn't said twice.
    private var rule: String {
        let detail = progress.challenge.detail
        guard progress.challenge.type == "coop-days", let last = detail.components(separatedBy: " · ").last else {
            return ChallengeStyle.display(detail, members: members)
        }
        return last.prefix(1).uppercased() + last.dropFirst()
    }

    @ViewBuilder private var state: some View {
        let words = ChallengeStyle.display(progress.state, members: members)
        switch progress.status {
        case "done":
            Text("\(Text(Image(systemName: "checkmark")).foregroundStyle(Theme.connected)) \(words)").fontWeight(.semibold).foregroundStyle(Theme.text)
        case "won":
            Text(words).fontWeight(.semibold).foregroundStyle(Theme.gold)
        default:
            // A challenge for both says how far it is right under it.
            if progress.challenge.kind != Challenges.coop || progress.finished { Text(words).foregroundStyle(Theme.secondary) }
        }
    }
}

/// Two people beside each other, each with a face, a figure and a few words. One below the other at the accessibility sizes.
private struct PeopleSideBySide: View {
    struct Part {
        let value: String
        let unit: String
        let note: String
    }
    let members: [Rider]
    let part: (Rider) -> Part
    @Environment(\.dynamicTypeSize) private var type
    @RowScale private var scale

    var body: some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            ForEach(members) { rider in
                let part = part(rider)
                let value = Text(part.value).font(.title2.bold()).foregroundStyle(Theme.text)
                let unit = Text(" " + part.unit).font(.footnote).foregroundStyle(Theme.secondary)
                HStack(spacing: 10) {
                    RiderAvatar(rider: rider, size: 42 * scale, ring: false)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(value)\(unit)").lineLimit(1).minimumScaleFactor(0.75)
                        Text(part.note).font(.footnote).foregroundStyle(Theme.secondary)
                            .lineLimit(type.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.8)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// How one challenge of an earlier week ended: the winner's face, a tick for one done together.
private struct ResultLine: View {
    let progress: Challenges.Progress
    let members: [Rider]

    var body: some View {
        let nothing = progress.status == "missed" || progress.status == "none"
        HStack(alignment: .center, spacing: 10) {
            Text(progress.challenge.title).foregroundStyle(nothing ? Theme.secondary : Theme.soft).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(ChallengeStyle.display(progress.state, members: members)).foregroundStyle(nothing ? Theme.secondary : Theme.text)
            sign.frame(width: 22, height: 22)
        }
        .font(.subheadline)
    }

    @ViewBuilder private var sign: some View {
        if progress.status == "won", let winner = members.first(where: { $0.id == progress.winner }) {
            RiderAvatar(rider: winner, size: 22, ring: false)
        } else if progress.status == "done" {
            Image(systemName: "checkmark").fontWeight(.bold).foregroundStyle(Theme.connected).accessibilityHidden(true)
        } else if progress.status == "tied" {
            Image(systemName: "equal").fontWeight(.bold).foregroundStyle(Theme.secondary).accessibilityHidden(true)
        } else {
            Image(systemName: "minus").foregroundStyle(Theme.secondary).accessibilityHidden(true)
        }
    }
}
