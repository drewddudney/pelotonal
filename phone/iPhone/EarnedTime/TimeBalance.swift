import SwiftUI
import RideCore

/// Store changes refresh the balance immediately. An idle display only
/// needs a clock for day rollover. Active unlocks still tick every second.
struct ScreenTimeClock<Content: View>: View {
    let ledger: EarnedTime?
    @ViewBuilder var content: (Date) -> Content

    var body: some View {
        if ledger?.isOpen(at: .now) == true {
            TimelineView(.periodic(from: .now, by: 1)) { content($0.date) }
        } else {
            TimelineView(.everyMinute) { content($0.date) }
        }
    }
}

// MARK: - The dial

/// A stretch of earned time's dial, from 0 at its lower left end to 1 at its lower right one: three quarters of a circle,
/// open at the foot, like the Tonal's weight dial and the gauge on the lock screen (`LockDialPicture`). It takes its size
/// from the width; the foot has no empty space under it.
struct DialArc: Shape {
    var from = 0.0
    var to: Double
    /// How much of its width the dial is high, ends and all.
    static let height = 0.87

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(from, to) }
        set { from = newValue.first; to = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.addArc(center: CGPoint(x: rect.midX, y: rect.minY + rect.width / 2), radius: rect.width / 2,
                        startAngle: .degrees(135 + 270 * from), endAngle: .degrees(135 + 270 * to), clockwise: false)
        }
    }

    /// Where a place on the dial is, from the middle of a circle of this radius.
    static func point(_ place: Double, radius: Double) -> CGSize {
        let angle = (135 + 270 * place) * .pi / 180
        return CGSize(width: radius * cos(angle), height: radius * sin(angle))
    }
}

/// The dial with something in its middle and something small between its ends.
struct TimeDial<Lit: View, Middle: View, Foot: View>: View {
    var line: CGFloat = 20
    /// The lit stretches, `DialArc`s with `dialStroke(_:line:)`.
    @ViewBuilder var lit: Lit
    @ViewBuilder var middle: Middle
    @ViewBuilder var foot: Foot

    var body: some View {
        ZStack {
            DialArc(to: 1).dialStroke(Theme.unlit, line: line)
            lit
        }
        .padding(line / 2)
        .aspectRatio(1 / DialArc.height, contentMode: .fit)
        .overlay {
            GeometryReader { proxy in
                let side = proxy.size.width, radius = (side - line) / 2
                middle
                    .frame(width: max(0, side - 2 * line - 28))
                    .position(x: side / 2, y: side / 2)
                foot
                    .fixedSize()
                    .position(x: side / 2, y: side / 2 + DialArc.point(0, radius: radius).height)
            }
        }
    }
}

/// Puts something on a dial's ring, at a place from 0 to 1. A new place is reached along the ring.
struct OnDial: ViewModifier, Animatable {
    var place: Double
    var animatableData: Double {
        get { place }
        set { place = newValue }
    }
    func body(content: Content) -> some View {
        GeometryReader { proxy in
            let radius = proxy.size.width / 2, at = DialArc.point(place, radius: radius)
            content.position(x: radius + at.width, y: radius + at.height)
        }
    }
}

extension DialArc {
    func dialStroke(_ color: Color, line: CGFloat, cap: CGLineCap = .round) -> some View {
        stroke(color, style: StrokeStyle(lineWidth: line, lineCap: cap))
    }
}

/// "2 h 15 min" as the gym writes its figures: the numbers large and heavy, the units small and grey beside them. The one
/// way a time stands on these pages, in the dial, a row or a chart.
struct TimeFigure: View {
    let text: String
    let size: CGFloat
    /// The units' size, about a third of the numbers' unless they are small themselves.
    var unit: CGFloat?
    /// It counts down while one looks: every digit keeps its width.
    var runs = false

    var body: some View {
        let number = Font.system(size: size, weight: .bold)
        Self.line(text, number: runs ? number.monospacedDigit() : number,
                  unit: .system(size: unit ?? size * 0.34, weight: unit == nil ? .semibold : .regular), space: .system(size: size * 0.5))
            .foregroundStyle(Theme.text)
            .contentTransition(.numericText())
    }

    /// The same as a piece of text in the fonts around it. Only words of letters are units: "—", "<1" and "−1" are figures.
    static func line(_ text: String, number: Font, unit: Font = .footnote, space: Font = .footnote) -> Text {
        text.split(separator: " ").enumerated().reduce(Text(verbatim: "")) { line, part in
            let gap = part.offset == 0 ? "" : " ", word = String(part.element)
            return word.allSatisfy(\.isLetter)
                ? Text("\(line)\(Text(verbatim: gap + word).font(unit).foregroundStyle(Theme.secondary))")
                : Text("\(line)\(Text(verbatim: gap).font(space))\(Text(verbatim: word).font(number))")
        }
    }
}

// MARK: - The top of the page

/// The bank, or what is left of an open unlock, as one large figure in its dial, and what can be done with it.
struct TimeHero: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var large: CGFloat = 60
    @RowScale private var scale
    @ObservedObject var earned: EarnedTimeStore
    let state: LockState
    let now: Date
    let partner: Rider
    let enterCode: () -> Void
    let openSettings: () -> Void
    let openLengths: () -> Void

    /// What the dial says.
    private struct Face {
        var figure: String
        var words: String
        var fraction: Double
        var color: Color
        var lock: Lock
        var runs = false
    }
    private enum Lock { case locked, open, off }

    var body: some View {
        // As of this second: at midnight, with carry-over off, yesterday's time goes while the screen is up.
        let ledger = state.ledger.rolled(now: now)
        let left = ledger.remaining(at: now)
        VStack(spacing: 22) {
            dial(face(ledger, left: left), ledger)
            if left > 0 {
                open(ledger)
            } else if !state.enabled {
                off
            } else if ledger.hasBank {
                VStack(spacing: 14) {
                    UseButtons(earned: earned, ledger: ledger, openLengths: openLengths)
                    if ledger.countsNextUnlock {
                        caption("Only time in your locked apps counts. The rest comes back.")
                    } else if ledger.settings.countsUse {
                        caption("Today’s unlocks ended with no time counted in your locked apps, so they run by the clock until tomorrow.")
                    }
                }
            } else {
                empty(ledger)
            }
        }
        .frame(maxWidth: .infinity)
        .sensoryFeedback(.success, trigger: left > 0)
    }

    // MARK: The dial

    private func face(_ ledger: EarnedTime, left: Int) -> Face {
        let person = Theme.rider(ledger.owner), share = ledger.dialShare(at: now)
        if left > 0 {
            let use = ledger.useLeft(at: now)
            return Face(figure: use.map { EarnedTime.minutesText($0 + 59) } ?? EarnedTime.clockText(left), words: use == nil ? "left" : "of use left",
                        fraction: share, color: person, lock: .open, runs: use == nil)
        }
        let color = state.enabled ? person : Theme.chevron, lock: Lock = state.enabled ? .locked : .off
        guard ledger.hasBank else { return Face(figure: "0 min", words: "Nothing banked", fraction: 0, color: color, lock: lock) }
        return Face(figure: EarnedTime.minutesText(ledger.balance), words: bankNote(ledger.settings), fraction: share, color: color, lock: lock)
    }

    /// The dial opens the picker for any length, as "Other" does.
    @ViewBuilder private func dial(_ face: Face, _ ledger: EarnedTime) -> some View {
        if state.enabled, ledger.hasBank {
            Button { earned.wantsPicker = true } label: { drawing(face).contentShape(Rectangle()) }
                .buttonStyle(.pressable)
                .accessibilityHint(face.lock == .open ? "Picks how much time to add" : "Picks how long to open your apps")
        } else {
            drawing(face)
        }
    }

    /// At large text sizes the figure and its words stand outside the dial, which becomes a bar.
    @ViewBuilder private func drawing(_ face: Face) -> some View {
        if textSize >= .xxLarge {
            VStack(alignment: .leading, spacing: 10) {
                TimeFigure(text: face.figure, size: large, runs: face.runs).lineLimit(1).minimumScaleFactor(0.5)
                Text(face.words).font(.body).foregroundStyle(Theme.secondary)
                Gym.Meter(fraction: face.fraction, color: face.color, height: 6)
                sign(face.lock)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        } else {
            TimeDial(line: 22) {
                DialArc(to: min(1, max(0.001, face.fraction))).dialStroke(face.color, line: 22)
                    .opacity(face.fraction > 0 ? 1 : 0)
                    // By whole percents: a running clock moves it too little each second to be worth an animation.
                    .animation(Motion.choose(Motion.fill, reduce: reduceMotion), value: (face.fraction * 100).rounded())
                    .animation(Motion.fade, value: face.lock)
            } middle: {
                VStack(spacing: 2) {
                    TimeFigure(text: face.figure, size: large, runs: face.runs).lineLimit(1).minimumScaleFactor(0.5)
                        .animation(Motion.fade, value: face.figure)
                    Text(face.words).font(.subheadline).foregroundStyle(Theme.secondary)
                        .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
                }
            } foot: {
                sign(face.lock)
            }
            .frame(maxWidth: 300)
            .accessibilityElement(children: .combine)
        }
    }

    private func sign(_ lock: Lock) -> some View {
        HStack(spacing: 6) {
            switch lock {
            case .locked: Gym.Mark(.lock, size: 17)
            case .open: Theme.Dot(color: Theme.connected, size: 8 * scale)
            case .off: EmptyView()
            }
            Text(lock == .locked ? "Locked" : lock == .open ? "Apps Open" : "Lock Off")
        }
        .font(.subheadline.weight(.semibold)).foregroundStyle(lock == .off ? Theme.secondary : Theme.soft)
    }

    /// Under the banked figure: whether it lasts, and how much it can hold.
    private func bankNote(_ settings: EarnSettings) -> String {
        let limit = settings.capSeconds.map { "Limit \(EarnedTime.minutesText($0))" }
        return [settings.carryOver ? "Banked" : "Banked until midnight", limit].compactMap { $0 }.joined(separator: "\n")
    }

    // MARK: What can be done

    @ViewBuilder private func open(_ ledger: EarnedTime) -> some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            Button { earned.lockNow() } label: { PillLabel("Lock Now", mark: .lock) }.buttonStyle(.filledPill)
            if ledger.hasBank { AddTimeMenu(earned: earned, ledger: ledger) }
        }
        let back = ledger.lockRefund(at: now)
        let free = (ledger.window?.paid ?? 0) == 0
        let end = ledger.window.map { $0.end.formatted(date: .omitted, time: .shortened).split(whereSeparator: \.isWhitespace).map(String.init) } ?? []
        let figures: [Gym.Stat?] = [
            stat(EarnedTime.minutesText(ledger.balance), "still banked"),
            Gym.Stat(value: end.first ?? "—", unit: end.count > 1 ? end.dropFirst().joined(separator: " ") : nil,
                     label: ledger.useLeft(at: now) == nil ? "locks" : "locks at the latest"),
            free ? nil : stat(back > 0 && back < 60 ? "<1 min" : EarnedTime.minutesText(back), "back if you lock"),
        ]
        VStack(spacing: 14) {
            Gym.Stats(figures.compactMap { $0 })
                // Side by side they have room up to here: larger, each one shrank to a size of its own.
                .dynamicTypeSize(textSize.isAccessibilitySize ? textSize : min(textSize, .xLarge))
            if free {
                // The emergency pass and the partner's code.
                caption("This time isn’t from the bank, so locking gives nothing back.")
            } else if ledger.useLeft(at: now) != nil {
                caption("Only time in your locked apps counts. The rest comes back.")
            }
        }
        .padding(.top, 6)
    }

    /// "1 h 45 min" with its last unit small, as the other figures have it.
    private func stat(_ time: String, _ label: String) -> Gym.Stat {
        let parts = time.split(separator: " ")
        return Gym.Stat(value: parts.dropLast().joined(separator: " "), unit: parts.last.map(String.init), label: label, spoken: "\(time) \(label)")
    }

    @ViewBuilder private var off: some View {
        VStack(spacing: 14) {
            if earned.access == .allowed && !earned.locked.isEmpty {
                Button { earned.setEnabled(true) } label: { PillLabel("Turn On the Lock", mark: .lock) }.buttonStyle(.filledPill)
            } else {
                Button(action: openSettings) { PillLabel("Set Up the Lock", mark: .lock) }.buttonStyle(.filledPill)
            }
            caption("Nothing is locked. The bank still fills.")
        }
    }

    @ViewBuilder private func empty(_ ledger: EarnedTime) -> some View {
        let pass = ledger.emergencyAvailable(now: now)
        let minutes = ledger.settings.emergencyMinutes
        VStack(spacing: 10) {
            Button { earned.useEmergencyPass() } label: {
                PillLabel(minutes == 0 ? "Emergency Pass Is Off" : pass ? "Emergency Pass · \(minutes) min" : "Emergency Pass Used Today", systemImage: "bolt")
            }
            .buttonStyle(.pill).disabled(!pass)
            if partner.isAssigned {
                Button(action: enterCode) { PillLabel("\(partner.name)’s Code", mark: .key) }
                    .buttonStyle(.pill).disabled(!earned.isPaired)
            }
            caption(earned.isPaired || !partner.isAssigned ? "A lift, a ride or a walk earns app time."
                    : "A lift, a ride or a walk earns app time. Pair with \(partner.name)’s iPhone to use their code.")
                .padding(.top, 4)
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A pill's words over its whole width, with one of the gym's marks before them.
struct PillLabel: View {
    let text: String
    var mark: GymMark?
    var systemImage: String?
    @Environment(\.dynamicTypeSize) private var type
    init(_ text: String, mark: GymMark? = nil, systemImage: String? = nil) {
        self.text = text
        self.mark = mark
        self.systemImage = systemImage
    }
    var body: some View {
        HStack(spacing: 8) {
            if let mark { Gym.Mark(mark, size: 21) }
            if let systemImage { Image(systemName: systemImage).accessibilityHidden(true) }
            // The largest words get a second line: "Emergency Pass · 5 min" was cut off before its minutes.
            Text(text).lineLimit(type.isAccessibilitySize ? 2 : 1).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }
}

/// One button per Use Now length the bank covers (opens the apps at once), "All" for a bank smaller than a length,
/// and "Other" for the picker. The first is the one next thing on the page. Holding any of them leads to the lengths.
struct UseButtons: View {
    @ObservedObject var earned: EarnedTimeStore
    let ledger: EarnedTime
    let openLengths: () -> Void

    private struct Choice: Identifiable {
        let title: String
        let seconds: Int
        var id: Int { seconds }
    }

    var body: some View {
        let quick = UnlockChoices.buttons(balance: ledger.balance, presets: ledger.settings.presetMinutes)
        let choices = quick.minutes.map { Choice(title: EarnedTime.minutesText($0 * 60), seconds: $0 * 60) }
            + (quick.all ? [Choice(title: "All \(EarnedTime.minutesText(ledger.balance))", seconds: ledger.balance)] : [])
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                if let first = choices.first { button(first, first: true) }
                ForEach(choices.dropFirst()) { button($0).fixedSize() }
                other.fixedSize()
            }
            VStack(spacing: 10) {
                if let first = choices.first { button(first, first: true) }
                HStack(spacing: 10) {
                    ForEach(choices.dropFirst()) { button($0) }
                    other
                }
            }
            VStack(spacing: 10) {
                ForEach(choices) { button($0, first: $0.id == choices.first?.id) }
                other
            }
        }
        .contextMenu {
            Button(action: openLengths) { Label("Change Lengths", systemImage: "slider.horizontal.3") }
        }
    }

    private func button(_ choice: Choice, first: Bool = false) -> some View {
        Button { earned.unlock(seconds: choice.seconds) } label: {
            Text(first ? "Use \(choice.title)" : choice.title).frame(maxWidth: .infinity)
        }
        .buttonStyle(PillStyle(filled: first))
        .accessibilityLabel("Use \(choice.title)")
    }

    private var other: some View {
        Button { earned.wantsPicker = true } label: { Text("Other").frame(maxWidth: .infinity) }
            .buttonStyle(.pill)
            .accessibilityLabel("Other Amount")
    }
}

/// "Add Time" while the apps are open: the lengths the bank still covers, then Other.
private struct AddTimeMenu: View {
    @ObservedObject var earned: EarnedTimeStore
    let ledger: EarnedTime
    var body: some View {
        let quick = UnlockChoices.buttons(balance: ledger.balance, presets: ledger.settings.presetMinutes)
        Menu {
            ForEach(quick.minutes, id: \.self) { minutes in
                Button("Add \(EarnedTime.minutesText(minutes * 60))") { earned.unlock(seconds: minutes * 60) }
            }
            if quick.all { Button("Add All \(EarnedTime.minutesText(ledger.balance))") { earned.unlock(seconds: ledger.balance) } }
            Button("Other Amount…") { earned.wantsPicker = true }
        } label: {
            PillLabel("Add Time", systemImage: "plus")
        }
        .menuStyle(.button)
        .buttonStyle(.pill)
    }
}
