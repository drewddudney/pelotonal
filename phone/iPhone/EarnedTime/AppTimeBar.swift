import SwiftUI
import RideCore

// MARK: - The bar over the tab bar

/// Screen Time on every tab, over the tab bar (the tab view's bottom accessory on iOS 26): the bank or the time left,
/// and the one button that matters (Use, with the person's lengths; Lock while open). Tapping the words opens the tab.
struct AppTimeBar: View {
    @ObservedObject var earned: EarnedTimeStore
    let open: () -> Void
    var body: some View {
        if #available(iOS 26.0, *) {
            PlacedAppTimeBar(earned: earned, open: open)
        } else {
            AppTimeBarContent(earned: earned, open: open, compact: false)
        }
    }
}

@available(iOS 26.0, *)
private struct PlacedAppTimeBar: View {
    @ObservedObject var earned: EarnedTimeStore
    let open: () -> Void
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    var body: some View {
        AppTimeBarContent(earned: earned, open: open, compact: placement == .inline)
    }
}

private struct AppTimeBarContent: View {
    @ObservedObject var earned: EarnedTimeStore
    let open: () -> Void
    /// Folded into the shrunken tab bar: one short line, and the same button.
    let compact: Bool

    var body: some View {
        ScreenTimeClock(ledger: earned.state?.ledger) { now in
            row(now: now)
        }
    }

    private struct Look {
        /// How much of the small dial is lit, and in what color.
        var share = 0.0
        var color = Theme.accent
        var title = ""
        var short = ""
        var detail: String?
    }

    private func look(now: Date) -> (Look, EarnedTime?) {
        guard let state = earned.state else {
            return (Look(title: "Screen Time", short: "Set up", detail: "Set up earned app time"), nil)
        }
        let ledger = state.ledger.rolled(now: now)
        let left = ledger.remaining(at: now)
        let share = ledger.dialShare(at: now), color = Theme.rider(ledger.owner), banked = EarnedTime.minutesText(ledger.balance)
        if left > 0 {
            let use = ledger.useLeft(at: now).map { EarnedTime.minutesText($0 + 59) }
            return (Look(share: share, color: color, title: use.map { "\($0) of use left" } ?? "\(EarnedTime.clockText(left)) left",
                         short: use ?? EarnedTime.clockText(left), detail: "Apps open · \(banked) still banked"), ledger)
        }
        if !state.enabled {
            return (Look(share: share, color: Theme.secondary, title: "Lock off", short: "Off", detail: "\(banked) banked"), ledger)
        }
        if ledger.hasBank {
            return (Look(share: share, color: color, title: banked, short: banked,
                         detail: ledger.settings.carryOver ? "Banked" : "Banked until midnight"), ledger)
        }
        return (Look(title: "Nothing banked", short: "0 min", detail: "A lift, a ride or a walk earns time"), ledger)
    }

    private func row(now: Date) -> some View {
        let (look, ledger) = look(now: now)
        return HStack(spacing: 10) {
            Button(action: open) {
                HStack(spacing: 12) {
                    SmallDial(share: look.share, color: look.color, side: compact ? 22 : 28)
                    if compact {
                        Text(look.short).font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(look.title).font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1)
                            if let detail = look.detail { Text(detail).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1) }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.text)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel([look.title, look.detail].compactMap { $0 }.joined(separator: ", "))
            .accessibilityHint("Opens Screen Time")
            if let ledger { action(ledger, now: now) }
        }
        .padding(.leading, compact ? 10 : 14)
        .padding(.trailing, 8)
    }

    @ViewBuilder private func action(_ ledger: EarnedTime, now: Date) -> some View {
        if ledger.remaining(at: now) > 0 {
            Button { earned.lockNow() } label: { chip("Lock") }
                .buttonStyle(.plain)
                .accessibilityLabel("Lock Now")
        } else if earned.isOn && ledger.hasBank {
            let quick = UnlockChoices.buttons(balance: ledger.balance, presets: ledger.settings.presetMinutes)
            Menu {
                Section("Open your locked apps for") {
                    ForEach(quick.minutes, id: \.self) { minutes in
                        Button(EarnedTime.minutesText(minutes * 60)) { earned.unlock(seconds: minutes * 60, from: "the bar") }
                    }
                    if quick.all { Button("All \(EarnedTime.minutesText(ledger.balance))") { earned.unlock(seconds: ledger.balance, from: "the bar") } }
                    Button("Other Amount…") { earned.wantsPicker = true }
                }
            } label: {
                chip("Use")
            }
            .accessibilityLabel("Use earned time")
        }
    }

    private func chip(_ title: String) -> some View {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
            .padding(.horizontal, 16).frame(minHeight: 32)
            .background(.white.opacity(0.12), in: .capsule)
            // As high as a finger needs, within the bar's own height.
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .fixedSize()
    }
}

/// Earned time's dial at the size of a mark.
private struct SmallDial: View {
    let share: Double
    let color: Color
    let side: CGFloat
    var body: some View {
        let line = side / 6
        ZStack {
            DialArc(to: 1).dialStroke(.white.opacity(0.18), line: line)
            if share > 0 { DialArc(to: max(0.02, share)).dialStroke(color, line: line) }
        }
        .padding(line / 2)
        .frame(width: side, height: side * DialArc.height)
        .accessibilityHidden(true)
    }
}
