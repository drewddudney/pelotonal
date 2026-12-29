import SwiftUI
import Charts
import RideCore

/// Screen Time is available both as a tab and from the profile picker
/// for an existing bank or partner pairing. Its rules live in RideCore.
struct ScreenTimeView: View {
    @ObservedObject var earned: EarnedTimeStore
    @ObservedObject var gym: HomeGymStore
    @ObservedObject var cloud: HouseholdCloud
    var close: (() -> Void)? = nil
    @EnvironmentObject private var phone: PhoneStore
    @State private var path: [Route] = []
    @State private var settingUp = false

    enum Route: Hashable { case settings, rates, lengths, partner }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                Gym.Column {
                    if !EarnedTimeStore.hasLock {
                        noLock
                    } else if let state = earned.state {
                        ScreenTimeClock(ledger: state.ledger) { now in
                            TimeHero(earned: earned, state: state, now: now, partner: partner, enterCode: { earned.wantsCode = true },
                                     openSettings: { path.append(.settings) }, openLengths: { path = [.settings, .lengths] })
                        }
                        if earned.access != .allowed || !earned.notificationsAllowed { permissions }
                        let now = Date(), ledger = state.ledger.rolled(now: now)
                        EarnedToday(earned: earned, ledger: ledger, now: now)
                        UsedToday(ledger: ledger, now: now)
                        EarnedDays(ledger: ledger, now: now)
                    } else {
                        setUp
                    }
                }
            }
            .defaultScrollAnchor(Demo.anchor)
            .background(Theme.background)
            .navigationTitle("Screen Time")
            .coachStar()
            .ownPicture()
            .toolbar {
                if let close {
                    ToolbarItem(placement: .cancellationAction) { Gym.CloseSign(action: close) }
                }
                if EarnedTimeStore.hasLock, earned.state != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { path.append(.settings) } label: { Image(systemName: "gearshape") }
                            .tint(Theme.text)
                            .accessibilityLabel("Screen Time settings")
                    }
                }
            }
            .refreshable {
                await gym.refresh()
                await cloud.refresh()
                await earned.sync(gym: gym, rides: cloud.rides)
            }
            .task { await earned.sync(gym: gym, rides: cloud.rides) }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .settings: ScreenTimeSettingsView(earned: earned)
                case .rates: EarnedRatesView(earned: earned)
                case .lengths: UseLengthsView(earned: earned)
                case .partner: PartnerCodeView(earned: earned)
                }
            }
            // The store holds whether it is up: a lock-screen or deep link asks for it too, and on a cold start these
            // pages may be made again before the first one is seen.
            .sheet(isPresented: $earned.wantsCode) {
                let settings = earned.ledger?.settings ?? EarnSettings()
                let most = PartnerCode.longest
                CodeEntrySheet(title: "\(partnerName)’s Code",
                               message: "It’s on \(partnerName)’s iPhone.\nOne code opens your apps for up to \(PartnerCode.longestWords).",
                               partner: partner, submit: earned.enterPartnerCode,
                               time: CodeTime(waiting: earned.hasCodeGrant, most: most, presets: settings.presetMinutes,
                                              adding: earned.ledger?.isOpen(at: Date()) ?? false,
                                              open: { earned.openWithCode(seconds: $0) }))
            }
            // One sheet for the whole stack: a change that weakens the lock waits here for the partner's code.
            .approvalSheet(earned)
            .task { demo() }
        }
    }

    private var partner: Rider { earned.pairingOwner(in: phone).partner }
    private var partnerName: String { partner.name }

    /// `-demoPush settings|rates|lengths|partner` (preview build) opens a settings page.
    private func demo() {
        switch Demo.value("demoPush") {
        case "settings": path = [.settings]
        case "rates": path = [.settings, .rates]
        case "lengths": path = [.settings, .lengths]
        case "partner": path = [.settings, .partner]
        default: break
        }
    }

    // MARK: The plain build (no lock)

    @ViewBuilder private var noLock: some View {
        Gym.Notice(title: "No Lock in This Build", detail: "The Pelotonal on TestFlight can lock apps.\nThis one can’t.", mark: .time)
        if partner.isAssigned {
            NavigationLink(value: Route.partner) {
                Gym.Row(.mark(.key), "Partner Code", detail: "The code that opens \(partnerName)’s iPhone", words: earned.isPaired ? "Paired" : "Not paired", rule: false)
            }
            .buttonStyle(.row)
        }
    }

    // MARK: Not set up yet

    @ViewBuilder private var setUp: some View {
        let owner = earned.owner ?? phone.rider
        VStack(spacing: 26) {
            // The dial as it will be, lit by what fills it.
            TimeDial(line: 22) {
                ForEach(Array([LockDial.Source.lift, .ride, .workout, .steps].enumerated()), id: \.offset) { index, source in
                    DialArc(from: [0, 0.36, 0.5, 0.64][index], to: [0.348, 0.488, 0.628, 1][index])
                        .dialStroke(EarnColor.of(source, for: owner), line: 22, cap: .butt)
                }
                ForEach([0.0, 1.0], id: \.self) { end in
                    Circle().fill(EarnColor.of(end == 0 ? .lift : .steps, for: owner)).frame(width: 22, height: 22)
                        .modifier(OnDial(place: end))
                }
            } middle: {
                Gym.Mark(.lock, size: 92, grows: false).foregroundStyle(Theme.text)
            } foot: {
                EmptyView()
            }
            .frame(maxWidth: 250)
            .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text("Earn Your Screen Time").font(.title.bold()).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                Text("Lock the apps you choose. Every lift, ride and walk earns minutes to open them.")
                    .font(.subheadline).foregroundStyle(Theme.secondary)
            }
            VStack(spacing: 14) {
                Button {
                    settingUp = true
                    Task {
                        await earned.setUp(owner: phone.rider)
                        await earned.sync(gym: gym, rides: cloud.rides)   // today's workouts so far count from the start
                        settingUp = false
                    }
                } label: {
                    PillLabel(settingUp ? "Setting Up…" : "Set Up Screen Time")
                }
                .buttonStyle(.filledPill)
                .disabled(settingUp || phone.isDemo)
                Text(phone.isDemo ? "Connect your own gym to set it up." : "From \(owner.name)’s workouts.\nNothing is locked until you turn the lock on.")
                    .font(.footnote).foregroundStyle(Theme.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        VStack(alignment: .leading, spacing: Gym.close) {
            Gym.SectionHeader(title: "What Earns")
            EarnRates(settings: EarnSettings(), owner: owner)
            Text("Unused time expires at midnight, and an emergency pass opens your apps once a day. You can change all of it.")
                .font(.footnote).foregroundStyle(Theme.secondary).padding(.top, 6)
        }
    }

    // MARK: What needs permission

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 0) {
            if earned.access != .allowed {
                AskRow(mark: .time, title: "Allow Screen Time", detail: "The lock can’t hold without it", rule: !earned.notificationsAllowed) { await earned.requestAccess() }
            }
            if !earned.notificationsAllowed {
                AskRow(mark: .bell, title: "Allow Notifications", detail: "Lets a locked app ask how long", rule: false) { await earned.allowNotifications() }
            }
        }
    }
}

// MARK: - Colors and marks

/// The color of what earned app time, on the page, the bar and the dial (`LockDial.Source.rgb`): the Tonal's amber, the
/// person's own for the bike, green for steps, violet for tracked workouts. One too close to the person's own steps
/// aside. It follows a new color while the page is open.
enum EarnColor {
    static func of(_ source: LockDial.Source, for owner: Rider) -> Color {
        Color(uiColor: UIColor { _ in UIColor(rgb: source.rgb(person: People.rgb(of: owner))) })
    }
}

extension EarnSource {
    var onDial: LockDial.Source {
        switch self {
        case .tension: return .lift
        case .bike: return .ride
        case .steps: return .steps
        case .workout: return .workout
        }
    }
    /// Where minutes come from.
    var name: String {
        switch self {
        case .tension: return "Tonal"
        case .bike: return "Peloton"
        case .steps: return "Steps"
        case .workout: return "Tracked"
        }
    }
    /// Beside a rate, steps say where they are read. The dot stays with the first word where the two don't fit on one
    /// line.
    var rateName: String { self == .steps ? "Watch\u{00A0}· Health" : name }
    /// Tracked rides and lifts come from the Watch, so that they and the bike don't share one mark.
    var mark: GymMark {
        switch self {
        case .tension: return .lift
        case .bike: return .ride
        case .steps: return .walk
        case .workout: return .watch
        }
    }
    /// What the rate is for.
    var unit: String {
        switch self {
        case .tension: return "1 min under tension"
        case .bike: return "1 bike mile"
        case .steps: return "1,000 steps"
        case .workout: return "1 min of a ride or lift"
        }
    }
    fileprivate init?(_ kind: EarnedTime.Entry.Kind) {
        switch kind {
        case .lift: self = .tension
        case .ride: self = .bike
        case .workout: self = .workout
        case .steps: self = .steps
        case .unlock, .refund, .emergency, .partner, .expired: return nil
        }
    }
    /// The dial's order: Tonal, Peloton, tracked, steps.
    static let inOrder: [EarnSource] = [.tension, .bike, .workout, .steps]
}

// MARK: - Earned today

/// What today brought in: a bar in the colors of what earned it, read by running a finger along it, and a line for
/// each lift, ride and walk. Before there is any, what a lift, a ride and a walk would earn.
private struct EarnedToday: View {
    @ObservedObject var earned: EarnedTimeStore
    let ledger: EarnedTime
    let now: Date
    @State private var finger: Double?

    private struct Part: Identifiable {
        let source: EarnSource
        let from: Int
        let seconds: Int
        var id: String { source.rawValue }
    }

    var body: some View {
        let entries = ledger.today(now: now).filter { EarnSource($0.kind) != nil }
        let parts = parts(entries)
        let sum = parts.last.map { $0.from + $0.seconds } ?? 0
        let chosen = finger.flatMap { at in parts.last { Double($0.from) <= max(0, at) } }
        VStack(alignment: .leading, spacing: Gym.close) {
            Gym.SectionHeader(title: entries.isEmpty ? "What Earns" : "Earned Today") {
                if let chosen {
                    Text("\(chosen.source.name) · \(EarnedTime.minutesText(chosen.seconds))").fontWeight(.semibold).foregroundStyle(Theme.text)
                } else if sum >= 60 {
                    Text(EarnedTime.minutesText(sum))
                }
            }
            if sum > 0 { bar(parts, sum: sum, chosen: chosen).padding(.top, Gym.under - Gym.close) }
            VStack(alignment: .leading, spacing: 0) {
                if entries.isEmpty {
                    EarnRates(settings: ledger.settings, owner: ledger.owner, more: asks)
                } else {
                    let lines = EarnSource.inOrder.flatMap { source in entries.filter { EarnSource($0.kind) == source } }
                    ForEach(Array(lines.enumerated()), id: \.element.id) { index, entry in
                        line(entry, rule: index < lines.count - 1 || asks)
                    }
                }
                if earned.stepsAccess == .notAsked {
                    AskRow(mark: .walk, title: "Count My Steps", detail: "From Apple Health", rule: earned.workoutsAccess == .notAsked) { await earned.allowSteps() }
                }
                if earned.workoutsAccess == .notAsked {
                    AskRow(mark: .watch, title: "Count My Rides and Lifts", detail: "Apple Health, tracked anywhere", rule: false) { await earned.allowWorkouts() }
                }
            }
            Group {
                if let gone = ledger.today(now: now).last(where: { $0.kind == .expired && $0.title != EarnedTime.Entry.trimTitle }) {
                    Text("\(EarnedTime.minutesText(-gone.seconds)) from yesterday expired at midnight.")
                }
                if let note = earned.note {
                    Gym.QuietLine(text: note)
                } else if let steps = earned.stepsToday, steps == 0, earned.stepsAccess != .notAsked {
                    Text("No steps from Apple Health today. If you’ve walked, allow Pelotonal to read Steps in Settings → Health → Data Access & Devices.")
                }
            }
            .font(.footnote).foregroundStyle(Theme.secondary).padding(.top, 10)
        }
        .sensoryFeedback(.selection, trigger: chosen?.id)
    }

    private var asks: Bool { earned.stepsAccess == .notAsked || earned.workoutsAccess == .notAsked }

    private func parts(_ entries: [EarnedTime.Entry]) -> [Part] {
        var at = 0
        return EarnSource.inOrder.compactMap { source in
            let seconds = entries.filter { EarnSource($0.kind) == source }.reduce(0) { $0 + max(0, $1.seconds) }
            guard seconds > 0 else { return nil }
            defer { at += seconds }
            return Part(source: source, from: at, seconds: seconds)
        }
    }

    /// Each part as long as its share of the day. The touch area is higher than the bar.
    private func bar(_ parts: [Part], sum: Int, chosen: Part?) -> some View {
        Chart(parts) { part in
            BarMark(xStart: .value("From", Double(part.from) + (part.from == 0 ? 0 : Double(sum) * 0.004)),
                    xEnd: .value("To", Double(part.from + part.seconds) - (part.id == parts.last?.id ? 0 : Double(sum) * 0.004)),
                    y: .value("Day", ""), height: .fixed(14))
                .foregroundStyle(EarnColor.of(part.source.onDial, for: ledger.owner).opacity(chosen == nil || chosen?.id == part.id ? 1 : 0.35))
        }
        .chartXScale(domain: 0...Double(sum), range: .plotDimension(padding: 0))
        .chartXAxis(.hidden).chartYAxis(.hidden)
        .chartXSelection(value: $finger)
        .chartPlotStyle { $0.frame(height: 14).clipShape(.capsule) }
        .frame(height: 36)
        .padding(.vertical, -11)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Earned today, " + parts.map { "\($0.source.name) \(EarnedTime.minutesText($0.seconds))" }.joined(separator: ", "))
    }

    private func line(_ entry: EarnedTime.Entry, rule: Bool) -> some View {
        let source = EarnSource(entry.kind) ?? .steps
        let capped = entry.capped >= 60 ? "\(EarnedTime.minutesText(entry.capped)) over the limit" : nil
        let amount: String
        switch source {
        case .tension: amount = "\(EarnedTime.clockText(Int(entry.amount))) under tension"
        case .bike: amount = "\(RideWords.miles(entry.amount)) mi"
        case .workout: amount = EarnedTime.clockText(Int(entry.amount))
        case .steps: amount = "\(entry.amount.formatted(.number.precision(.fractionLength(0)))) steps"
        }
        return TimeRow(sign: .mark(source.mark, EarnColor.of(source.onDial, for: ledger.owner)), title: source.name,
                       detail: source == .steps ? amount : entry.title,
                       more: source == .steps ? capped : [amount, capped].compactMap { $0 }.joined(separator: " · "),
                       // Under a minute still shows as something, so a short walk isn't "0".
                       figure: entry.seconds > 0 && entry.seconds < 60 ? "<1 min" : EarnedTime.minutesText(entry.seconds), rule: rule)
    }
}

/// What each source is worth, before there is anything to show.
private struct EarnRates: View {
    let settings: EarnSettings
    let owner: Rider
    /// Something follows under the last one.
    var more = false
    var body: some View {
        VStack(spacing: 0) {
            ForEach(EarnSource.inOrder, id: \.self) { source in
                TimeRow(sign: .mark(source.mark, EarnColor.of(source.onDial, for: owner)), title: source.rateName, detail: source.unit,
                        figure: Rates.text(settings.rate(source)) + " min", rule: source != EarnSource.inOrder.last || more)
            }
        }
    }
}

// MARK: - Used today

/// What today took out of the bank, newest first: unlocks, what came back, a pass, a partner's code.
private struct UsedToday: View {
    let ledger: EarnedTime
    let now: Date
    @State private var all = false
    private static let few = 4

    var body: some View {
        let entries = ledger.today(now: now).filter { EarnSource($0.kind) == nil && ($0.kind != .expired || $0.title == EarnedTime.Entry.trimTitle) }
        if !entries.isEmpty {
            let shown = all || entries.count <= Self.few + 1 ? entries : Array(entries.prefix(Self.few))
            // What an open unlock would still give back isn't used yet.
            let used = -entries.filter { $0.kind == .unlock || $0.kind == .refund }.reduce(0) { $0 + $1.seconds } - ledger.lockRefund(at: now)
            VStack(alignment: .leading, spacing: Gym.close) {
                Gym.SectionHeader(title: "Used Today", qualifier: used >= 60 ? EarnedTime.minutesText(used) : nil)
                VStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, entry in line(entry, rule: index < shown.count - 1) }
                }
                if shown.count < entries.count {
                    Button { withAnimation(Motion.fade) { all = true } } label: { Text("Show All \(entries.count)").frame(maxWidth: .infinity) }
                        .buttonStyle(.pill).padding(.top, 6)
                }
            }
        }
    }

    private func line(_ entry: EarnedTime.Entry, rule: Bool) -> some View {
        let time = entry.date.formatted(date: .omitted, time: .shortened)
        let length = EarnedTime.minutesText(Int(entry.amount))
        let sign: TimeRow.Sign, detail: String
        switch entry.kind {
        case .emergency: (sign, detail) = (.symbol("bolt", Theme.text), "\(length) at \(time)")
        case .partner: (sign, detail) = (.mark(.key, Theme.rider(ledger.owner.partner)), "\(length) at \(time)")
        case .refund: (sign, detail) = (.mark(.lock, Theme.text), time)
        case .expired: (sign, detail) = (.symbol("arrow.down.to.line", Theme.text), time)
        default: (sign, detail) = (.symbol("lock.open", Theme.text), time)
        }
        let free = entry.kind == .emergency || entry.kind == .partner
        let seconds = abs(entry.seconds)
        return TimeRow(sign: sign, title: entry.title, detail: detail,
                       figure: free ? nil : (entry.seconds < 0 ? "−" : "+") + (0 < seconds && seconds < 60 ? "<1 min" : EarnedTime.minutesText(seconds)),
                       words: free ? "Free" : nil, rule: rule)
    }
}

// MARK: - The last two weeks

/// Minutes earned on each of the last 14 days, once there are a few to compare.
private struct EarnedDays: View {
    let ledger: EarnedTime
    let now: Date

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let earned = ledger.entries.reduce(into: [Date: Int]()) { days, entry in
            if EarnSource(entry.kind) != nil { days[calendar.startOfDay(for: entry.date), default: 0] += max(0, entry.seconds) }
        }
        let days = (0..<14).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        // From the first day there was a bank: the days before it say nothing about a usual day.
        let counted = days.drop { earned[$0] == nil }
        if counted.filter({ (earned[$0] ?? 0) >= 60 }).count >= 3 {
            let minutes = counted.map { (earned[$0] ?? 0) / 60 }
            let average = minutes.reduce(0, +) / max(1, minutes.count)
            VStack(alignment: .leading, spacing: Gym.close) {
                Gym.SectionHeader(title: "Last Two Weeks")
                Gym.Bars(bars: days.enumerated().map { index, day in
                    let seconds = earned[day] ?? 0
                    return Gym.Bar(id: index, value: Double(seconds / 60), figure: EarnedTime.minutesText(seconds),
                                   words: "on \(day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))", tick: day.formatted(.dateTime.weekday(.narrow)))
                }, headline: (EarnedTime.minutesText(average * 60), "earned a day"), height: 96,
                summary: "Time earned a day, last two weeks. \(EarnedTime.minutesText(average * 60)) on average, \(EarnedTime.minutesText((minutes.max() ?? 0) * 60)) at most.")
            }
        }
    }
}

// MARK: - Rows

/// A line of the page: its mark on a tile, in the color it has on the bar and the dial, what it was, and minutes at the right.
struct TimeRow: View {
    enum Sign {
        case mark(GymMark, Color)
        /// Where the gym has no mark of its own.
        case symbol(String, Color)
    }
    let sign: Sign
    let title: String
    let detail: String
    /// The rest of the facts: beside the first where the line is long enough, else under it.
    var more: String?
    /// "39 min", "−1 h 15 min".
    var figure: String?
    /// Instead of a time: "Free".
    var words: String?
    var rule = true
    @Environment(\.dynamicTypeSize) private var type
    @RowScale private var scale

    var body: some View {
        let large = type.isAccessibilitySize
        HStack(spacing: 14) {
            tile
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(large ? nil : 1)
                facts.font(.footnote).foregroundStyle(Theme.secondary)
                if large { result }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !large { result.layoutPriority(1) }
        }
        .rowShape(lead: 42 * scale, rule: rule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, detail, more].compactMap { $0 }.joined(separator: ", "))
        .accessibilityValue(words ?? figure ?? "")
    }

    @ViewBuilder private var facts: some View {
        if let more {
            ViewThatFits(in: .horizontal) {
                Text("\(detail) · \(more)").lineLimit(1)
                VStack(alignment: .leading, spacing: 0) { Text(detail).lineLimit(type.isAccessibilitySize ? nil : type > .xLarge ? 2 : 1); Text(more) }
            }
        } else {
            Text(detail).lineLimit(type.isAccessibilitySize ? nil : 2)
        }
    }

    @ViewBuilder private var tile: some View {
        Group {
            switch sign {
            case .mark(let mark, let color): Gym.Mark(mark, size: 26 * scale, grows: false).foregroundStyle(color)
            case .symbol(let name, let color): Image(systemName: name).font(.system(size: 19 * scale, weight: .medium)).foregroundStyle(color)
            }
        }
        .frame(width: 42 * scale, height: 42 * scale)
        .background(Theme.card, in: .rect(cornerRadius: 12 * scale, style: .continuous))
    }

    @ViewBuilder private var result: some View {
        if let figure {
            TimeFigure.line(figure, number: .title3.bold()).foregroundStyle(Theme.text).lineLimit(1)
        } else if let words {
            Text(words).font(.subheadline).foregroundStyle(Theme.secondary)
        }
    }
}

/// Something the phone has to be asked for. The whole line is the button.
struct AskRow: View {
    let mark: GymMark
    let title: String
    let detail: String
    var rule = true
    let ask: () async -> Void
    @Environment(\.dynamicTypeSize) private var type
    @RowScale private var scale

    var body: some View {
        // Beside the largest words the chip would break them in the middle.
        let under = type.isAccessibilitySize
        Button { Task { await ask() } } label: {
            HStack(spacing: 14) {
                Gym.Mark(mark, size: 26 * scale, grows: false).foregroundStyle(Theme.text)
                    .frame(width: 42 * scale, height: 42 * scale)
                    .background(Theme.card, in: .rect(cornerRadius: 12 * scale, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                    Text(detail).font(.footnote).foregroundStyle(Theme.secondary)
                    if under { allow.padding(.top, 8) }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                if !under { allow }
            }
            .rowShape(lead: 42 * scale, rule: rule)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.row)
    }

    private var allow: some View {
        Text("Allow").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).fixedSize()
            .padding(.horizontal, 15).frame(minHeight: 32).background(Theme.card, in: .capsule)
    }
}
