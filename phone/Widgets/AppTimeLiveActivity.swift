import SwiftUI
import WidgetKit
import ActivityKit
import AppIntents
import RideCore

/// The Live Activity while the locked apps are open: on the Lock Screen and in the Dynamic Island, what's left and a
/// Lock Now button (an App Intent the app performs), in the color of the person whose bank it is.
///
/// By the clock it counts down by itself. When the unlock counts use, Screen Time does the counting where the app
/// can't see it, so the figure is the use left as of the last time Pelotonal ran ("as of 3:10 PM"), with the latest
/// it can lock. It goes stale at that latest end and reads "Locked".
struct AppTimeLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AppTimeAttributes.self) { context in
            let rgb = AppTimeStatus.savedColor
            AppTimeActivityView(state: context.state, stale: context.isStale, rgb: rgb)
                .activityBackgroundTint(.black)
                .activitySystemActionForegroundColor(WidgetBrand.rgb(rgb))
                .widgetURL(AppTime.pageURL)
        } dynamicIsland: { context in
            let state = context.state
            let over = context.isStale || state.locked
            let rgb = AppTimeStatus.savedColor, person = WidgetBrand.rgb(rgb)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    AppTimeActivitySign(over: over)
                        .fixedSize()
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !over {
                        AppTimeActivityFigure(state: state, side: .trailing)
                            .font(.title2.bold())
                            .padding(.trailing, 4)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(alignment: .center, spacing: 12) {
                        Text(AppTimeActivityView.note(state, stale: over))
                            .font(.footnote)
                            .foregroundStyle(WidgetBrand.tertiary)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if !over { AppTimeLockButton(rgb: rgb) }
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                AppTimeActivityRing(state: state, over: over, color: person)
            } compactTrailing: {
                if over {
                    Text("Locked").font(.caption2.weight(.semibold))
                } else {
                    AppTimeActivityFigure(state: state, compact: true, side: .trailing)
                        .font(.caption.bold())
                        .foregroundStyle(person)
                        .frame(maxWidth: 46)
                }
            } minimal: {
                AppTimeActivityRing(state: state, over: over, color: person)
            }
            .widgetURL(AppTime.pageURL)
            .keylineTint(person)
        }
    }
}

/// The Lock Screen banner, on the gym's black whatever the wallpaper is.
struct AppTimeActivityView: View {
    let state: AppTimeAttributes.ContentState
    let stale: Bool
    let rgb: UInt32

    private var over: Bool { stale || state.locked }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                AppTimeActivitySign(over: over)
                Spacer(minLength: 8)
                Text("Pelotonal").font(.caption).foregroundStyle(WidgetBrand.tertiary)
            }
            if over {
                Text(Self.note(state, stale: over)).font(.subheadline).foregroundStyle(WidgetBrand.secondary).lineLimit(2)
            } else {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        AppTimeActivityFigure(state: state).font(.largeTitle.bold())
                        Text(Self.note(state, stale: over)).font(.footnote).foregroundStyle(WidgetBrand.tertiary).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    AppTimeLockButton(rgb: rgb)
                }
                if state.useLeft == nil {
                    ProgressView(timerInterval: state.start...state.end, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
                        .tint(WidgetBrand.rgb(rgb))
                }
            }
        }
        .padding(16)
        .foregroundStyle(WidgetBrand.text)
        .environment(\.colorScheme, .dark)
    }

    /// The words under the figure, or under "Locked".
    static func note(_ state: AppTimeAttributes.ContentState, stale: Bool) -> String {
        let banked = "\(AppTimeText.long(state.banked)) still banked"
        // True however it ended (Lock Now, used up, run out by the clock): with nothing unused, nothing came back.
        if state.locked { return state.free ? "Your apps are locked again." : "Anything you didn’t use is back in the bank." }
        if stale { return "Time’s up. Open Pelotonal to see the bank." }
        if state.useLeft != nil {
            let by = state.end.formatted(date: .omitted, time: .shortened)
            let asOf = state.asOf.formatted(date: .omitted, time: .shortened)
            return "of use left as of \(asOf)\nlocks by \(by)"
        }
        return banked
    }
}

/// "Apps Open" with the page's green dot, or "Locked".
struct AppTimeActivitySign: View {
    let over: Bool
    var body: some View {
        HStack(spacing: 6) {
            if over {
                Image(systemName: "lock.fill").imageScale(.small)
            } else {
                Circle().fill(WidgetBrand.connected).frame(width: 8, height: 8).accessibilityHidden(true)
            }
            Text(over ? "Locked" : "Apps Open")
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(WidgetBrand.secondary)
        .lineLimit(1)
    }
}

/// The open lock in a ring that empties by itself while the unlock runs by the clock.
struct AppTimeActivityRing: View {
    let state: AppTimeAttributes.ContentState
    let over: Bool
    let color: Color
    var body: some View {
        if over || state.useLeft != nil {
            Image(systemName: over ? "lock.fill" : "lock.open.fill").foregroundStyle(over ? WidgetBrand.secondary : color)
        } else {
            ProgressView(timerInterval: state.start...state.end, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
                .progressViewStyle(.circular)
                .tint(color)
                .frame(width: 24, height: 24)
                .overlay { Image(systemName: "lock.open.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(color) }
                .accessibilityLabel("Apps open")
        }
    }
}

/// What's left: a countdown by the clock, or the minutes of use left.
struct AppTimeActivityFigure: View {
    let state: AppTimeAttributes.ContentState
    var compact = false
    /// Where it stands: a running time takes all the width there is.
    var side = TextAlignment.leading

    var body: some View {
        Group {
            if let use = state.useLeft {
                Text(compact ? AppTimeText.short(use + 59) : "Up to \(AppTimeText.long(use + 59))")
            } else {
                Text(timerInterval: state.start...state.end, countsDown: true)
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .multilineTextAlignment(side)
    }
}

struct AppTimeLockButton: View {
    let rgb: UInt32
    var body: some View {
        Button(intent: LockAppTimeIntent(origin: "the Live Activity")) {
            HStack(spacing: 6) {
                Image(systemName: "lock.fill").imageScale(.small)
                Text("Lock Now")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(WidgetBrand.rgb(PersonColor.ink(on: rgb)))
            .padding(.horizontal, 18)
            .frame(minHeight: 40)
            .background(WidgetBrand.rgb(rgb), in: .capsule)
        }
        .buttonStyle(.plain)
    }
}
