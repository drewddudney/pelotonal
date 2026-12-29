import SwiftUI
import RideCore

/// How long to open the apps for, on earned time's dial: a finger moves it, the round buttons at its foot go one step at a
/// time. The same picker serves the bank, an existing unlock, and a partner grant. RideCore supplies the valid steps and
/// the upper bound.
struct UnlockPicker: View {
    enum Purpose { case bank, code }

    /// Available seconds in the bank or the maximum granted by a code.
    let balance: Int
    /// Quick choices in minutes.
    var presets: [Int] = EarnSettings.defaultPresets
    /// Add time to apps that are already open.
    var adding = false
    var purpose: Purpose = .bank
    let unlock: (Int) -> Void
    @State private var picked: Int?
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var large: CGFloat = 54
    @ScaledMetric(relativeTo: .body) private var quickWidth: CGFloat = 94

    /// The bank's steps, or a code's: the same to an hour, then quarter hours to four hours (`UnlockChoices.code`).
    private var options: [Int] {
        purpose == .code ? UnlockChoices.code(most: balance, presets: presets) : UnlockChoices.picker(balance: balance)
    }
    /// The pick, kept inside what the bank still holds. It starts at the first length, or all of a smaller bank.
    private func seconds(in options: [Int]) -> Int {
        if let picked, let match = options.last(where: { $0 <= picked }) { return match }
        return options.last(where: { $0 <= (presets.first ?? 15) * 60 }) ?? options.first ?? 0
    }

    var body: some View {
        let options = options
        let seconds = seconds(in: options)
        let index = options.firstIndex(of: seconds) ?? 0
        let last = options.count - 1
        let steps = HStack(spacing: 14) {
            step("minus", "Less") { picked = options[max(0, index - 1)] }.disabled(index <= 0)
            step("plus", "More") { picked = options[min(last, index + 1)] }.disabled(index >= last)
        }
        VStack(spacing: 20) {
            if textSize >= .xxLarge {
                VStack(spacing: 14) {
                    figure(seconds)
                    steps
                }
            } else {
                dial(seconds, options: options, steps: steps).frame(maxWidth: 264)
            }
            quick(seconds, options: options)
            Button {
                unlock(seconds)
                picked = nil
            } label: {
                Text("\(adding ? "Add" : purpose == .bank ? "Use" : "Open for") \(EarnedTime.minutesText(seconds))").frame(maxWidth: .infinity)
            }
            .buttonStyle(.filledPill)
            .disabled(seconds <= 0)
            if purpose == .code {
                Text("One code opens up to \(EarnedTime.minutesText(balance)). Your bank isn’t touched.")
                    .font(.footnote).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .sensoryFeedback(.selection, trigger: seconds)
    }

    // MARK: The dial

    private func dial(_ seconds: Int, options: [Int], steps: some View) -> some View {
        let share = Double(seconds) / Double(max(1, balance))
        return TimeDial(line: 20) {
            DialArc(to: max(0.001, share)).dialStroke(Theme.accent, line: 20)
            Circle().fill(.white).frame(width: 30, height: 30)
                .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
                .modifier(OnDial(place: share))
        } middle: {
            figure(seconds)
        } foot: {
            steps
        }
        .animation(Motion.choose(.snappy(duration: 0.25), reduce: reduceMotion), value: seconds)
        // Only the ring itself takes the finger, so that the sheet can still be pulled down by its middle.
        .overlay {
            GeometryReader { proxy in
                Color.clear
                    .contentShape(DialArc(to: 1).inset(line: 20).stroke(style: StrokeStyle(lineWidth: 64, lineCap: .butt)))
                    .gesture(DragGesture(minimumDistance: 0).onChanged { turn(to: $0.location, side: proxy.size.width, options: options) })
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func figure(_ seconds: Int) -> some View {
        VStack(spacing: 2) {
            TimeFigure(text: EarnedTime.minutesText(seconds), size: large).lineLimit(1).minimumScaleFactor(0.5)
            Text(purpose == .code ? "of \(EarnedTime.minutesText(balance))" : seconds >= balance ? "all of it" : "leaves \(EarnedTime.minutesText(balance - seconds))")
                .font(.subheadline).foregroundStyle(Theme.secondary)
        }
        .animation(Motion.fade, value: seconds)
        .accessibilityElement(children: .combine)
        .accessibilityAdjustableAction { direction in
            let options = options, index = options.firstIndex(of: seconds) ?? 0
            picked = options[min(options.count - 1, max(0, index + (direction == .increment ? 1 : -1)))]
        }
    }

    /// The step nearest to the finger. In the gap at the foot it stays at the end it came from.
    private func turn(to point: CGPoint, side: CGFloat, options: [Int]) {
        let degrees = atan2(point.y - side / 2, point.x - side / 2) * 180 / .pi
        let place = (degrees - 135 + 720).truncatingRemainder(dividingBy: 360) / 270
        let now = Double(seconds(in: options)) / Double(max(1, balance))
        let wanted = (place > 1 ? (now > 0.5 ? 1 : 0) : abs(place - now) > 0.75 ? now : place) * Double(balance)
        if let nearest = options.min(by: { abs(Double($0) - wanted) < abs(Double($1) - wanted) }), nearest != seconds(in: options) { picked = nearest }
    }

    private func step(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { StepSign(systemImage: symbol) }
            .buttonStyle(.pressable)
            .buttonRepeatBehavior(.enabled)
            .accessibilityLabel(name)
    }

    /// − and + look out of reach at the ends.
    private struct StepSign: View {
        let systemImage: String
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            Gym.RoundSign(systemImage: systemImage).opacity(enabled ? 1 : 0.4).contentShape(.circle)
        }
    }

    // MARK: Quick picks

    @ViewBuilder private func quick(_ seconds: Int, options: [Int]) -> some View {
        let quick = presets.map { $0 * 60 }.filter { options.contains($0) }
        // The bank's last one is "All"; a code's is its most, in minutes, unless a quick pick already says it.
        let top = options.last.flatMap { quick.contains($0) ? nil : $0 }
        if quick.count + (top == nil ? 0 : 1) > 1 {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: min(quickWidth, 260)), spacing: 10)], spacing: 10) {
                ForEach(quick, id: \.self) { length in chip(EarnedTime.minutesText(length), length, chosen: length == seconds) }
                if let top {
                    chip(purpose == .bank ? "All" : EarnedTime.minutesText(top), top, chosen: seconds == top)
                        .accessibilityLabel(purpose == .bank ? "All \(EarnedTime.minutesText(balance))" : "The most, \(EarnedTime.minutesText(top))")
                }
            }
        }
    }

    private func chip(_ title: String, _ length: Int, chosen: Bool) -> some View {
        Button(title) { picked = length }.buttonStyle(ChoiceStyle(chosen: chosen)).accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

private extension DialArc {
    /// The same arc where a dial with this line draws it.
    func inset(line: CGFloat) -> some Shape { InsetArc(arc: self, line: line) }
    struct InsetArc: Shape {
        let arc: DialArc
        let line: CGFloat
        func path(in rect: CGRect) -> Path { arc.path(in: rect.insetBy(dx: line / 2, dy: line / 2)) }
    }
}

/// The picker on its own: the lock screen's "How long?" notification, the bar's Other amount, a widget's Use time….
struct UnlockPickerSheet: View {
    @ObservedObject var earned: EarnedTimeStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var height: CGFloat = 400

    var body: some View {
        NavigationStack {
            ScrollView {
                ScreenTimeClock(ledger: earned.state?.ledger) { now in content(now: now) }
                    .padding(.horizontal, Gym.margin).padding(.top, 6).padding(.bottom, 16)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .navigationTitle(earned.ledger?.isOpen(at: .now) == true ? "Add Time" : "How Long?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Gym.CloseSign { dismiss() }
                }
            }
        }
        // As high as what's in it, under the bar.
        .presentationDetents(textSize.isAccessibilitySize ? [.large] : [.height(height + 72), .large])
        // Not the glass a low sheet has by itself: the day's colors would shine through behind the dial.
        .presentationBackground(Theme.background)
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        if let state = earned.state {
            let ledger = state.ledger.rolled(now: now)
            let left = ledger.remaining(at: now)
            let lengths = ledger.settings.presetMinutes
            if left > 0 {
                if ledger.hasBank {
                    VStack(spacing: 14) {
                        UnlockPicker(balance: ledger.balance, presets: lengths, adding: true) { earned.unlock(seconds: $0); dismiss() }
                        Text(ledger.useLeft(at: now) == nil ? "Your apps are open now." : "Your apps are open now. Only time in them counts.")
                            .font(.footnote).foregroundStyle(Theme.secondary)
                    }
                } else {
                    message("Your Apps Are Open", "There’s nothing left in the bank to add.")
                }
            } else if !state.enabled {
                message("The Lock Is Off", "Nothing is locked, so there’s nothing to open.")
            } else if ledger.hasBank {
                UnlockPicker(balance: ledger.balance, presets: lengths) { earned.unlock(seconds: $0); dismiss() }
            } else {
                message("Nothing Banked", "A lift, a ride or a walk earns app time. \(earned.isPaired ? "The emergency pass and your partner’s code are" : "The emergency pass is") on Screen Time.")
            }
        } else {
            message("Not Set Up Yet", "Earned time starts on the Screen Time tab.")
        }
    }

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 8) {
            Gym.Mark(.time, size: 52).foregroundStyle(Theme.secondary).padding(.bottom, 6)
            Text(title).font(.title2.weight(.semibold)).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
            Text(detail).font(.subheadline).foregroundStyle(Theme.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }
}

extension View {
    /// The sheet that asks for the partner's code when a change would weaken the lock.
    func approvalSheet(_ earned: EarnedTimeStore) -> some View {
        sheet(item: Binding(get: { earned.approval }, set: { earned.approval = $0 })) { approval in
            let partner = (earned.owner ?? .unassigned).partner
            CodeEntrySheet(title: "\(partner.name)’s Code Needed",
                           message: "This makes the lock easier to get past, so it waits for the code on \(partner.name)’s iPhone.",
                           changes: approval.changes.map(\.text), partner: partner, submit: earned.approve)
        }
    }
}
