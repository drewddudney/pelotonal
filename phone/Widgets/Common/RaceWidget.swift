import SwiftUI
import WidgetKit
import RideCore

/// The household race widget: home screen and lock screen on iPhone; complications and the Smart Stack on the watch.
/// Tapping it opens Ride Companion.
struct HouseholdRaceWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.widgetKind, provider: RaceProvider()) { entry in
            RaceWidgetView(entry: entry)
        }
        .configurationDisplayName("Household Race")
        .description(Self.summary)
        .supportedFamilies(Self.families)
    }

    /// A plain string on purpose: an interpolated description literal becomes formatted text, which WidgetKit rejects
    /// with a fatal error while listing the extension's widgets, so none of them can be added.
    static let summary = "Your score and the household standings for this month’s race."

    #if os(watchOS)
    static let families: [WidgetFamily] = [.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner]
    #else
    static let families: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline]
    #endif
}


struct RaceWidgetView: View {
    let entry: RaceEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        content
            // The type scales with the text size; past this the layouts would clip.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .containerBackground(for: .widget) { background }
    }

    @ViewBuilder private var content: some View {
        let race = entry.race
        switch family {
        #if os(iOS)
        case .systemSmall: SmallRaceView(race: race).environment(\.colorScheme, .dark)
        case .systemMedium: MediumRaceView(race: race).environment(\.colorScheme, .dark)
        case .systemLarge: LargeRaceView(race: race).environment(\.colorScheme, .dark)
        #endif
        case .accessoryCircular: CircularRaceView(race: race)
        case .accessoryInline: InlineRaceView(race: race)
        #if os(watchOS)
        case .accessoryCorner: CornerRaceView(race: race)
        default: RectangularRaceView(race: race)
        #else
        default: LockScreenRaceView(race: race)
        #endif
        }
    }

    @ViewBuilder private var background: some View {
        switch family {
        case .accessoryCircular, .accessoryInline: Color.clear
        #if os(watchOS)
        case .accessoryCorner: Color.clear
        case .accessoryRectangular: RaceBackground()   // shown in the Smart Stack
        #else
        case .accessoryRectangular: Color.clear
        #endif
        default: RaceBackground()
        }
    }
}

// MARK: - Accessory families (lock screen and watch)
//
// Monochrome-friendly: white and grey type with one accent, this device's rider's colour, in full colour; `.primary`
// with that one element `widgetAccentable` on tinted faces and the lock screen.

/// My share of the month's miles as a ring in my colour, my miles in the middle.
struct CircularRaceView: View {
    let race: WidgetSnapshot.Race?
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        if let race {
            let ink = Ink(mode: mode)
            GeometryReader { geometry in
                let side = min(geometry.size.width, geometry.size.height)
                ZStack {
                    ShareRing(race: race, lineWidth: max(3, side * 0.09))
                    VStack(spacing: 0) {
                        Text(race.compactFigure(race.me))
                            .raceFigure(side * 0.34, value: race.mine, lineHeight: 0.9)
                            .minimumScaleFactor(0.5)
                            .foregroundStyle(ink.primary)
                        Text(race.compactUnit.widgetLabel)
                            .font(.widgetUnit(side))
                            #if !os(iOS)
                            .tracking(0.6)
                            #endif
                            .foregroundStyle(ink.tertiary)
                    }
                    .frame(width: side * 0.66)
                }
                .frame(width: side, height: side)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(race.accessibilitySummary)
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "figure.indoor.cycle").font(.system(size: 18, weight: .medium))
            }
            .accessibilityLabel("Open Pelotonal once to load the household race")
        }
    }
}

#if os(watchOS)
/// The app's race in miniature: "OCTOBER RACE  $100 · 17d left", both riders' miles, one split bar, the lead. The iPhone's
/// lock screen has its own (`LockScreenRaceView`).
struct RectangularRaceView: View {
    let race: WidgetSnapshot.Race?
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        let ink = Ink(mode: mode)
        if let race {
            // The eyebrow goes first where the face's slot is short.
            ViewThatFits(in: .vertical) {
                content(race, ink, eyebrow: true)
                content(race, ink, eyebrow: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(race.accessibilitySummary)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                WidgetEyebrow("Pelotonal", size: 10, tracking: 1)
                Text("Open the app once to load the household race.")
                    .font(.widgetText(13, relativeTo: .footnote))
                    .foregroundStyle(ink.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func content(_ race: WidgetSnapshot.Race, _ ink: Ink, eyebrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if eyebrow {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    ViewThatFits(in: .horizontal) {
                        WidgetEyebrow("\(race.monthName) \(race.title)", size: 10, tracking: 1)
                        WidgetEyebrow("\(race.monthShort) \(race.title)", size: 10, tracking: 1)
                    }
                    .layoutPriority(1)
                    Spacer(minLength: 4)
                    Text(race.prize > 0 ? "\(race.prizeText) · \(race.daysLeftShort)" : race.daysLeftShort)
                        .font(.widgetText(11, .semibold, relativeTo: .caption2))
                        .monospacedDigit()
                        .foregroundStyle(ink.tertiary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                score(race.me, race, ink)
                Spacer(minLength: 6)
                if race.them.isAssigned { score(race.them, race, ink) }
            }
            SplitBar(race: race, height: 4, gap: 2, oneAccent: true)
                .padding(.vertical, 1)
            ViewThatFits(in: .horizontal) {
                Text(race.standing)
                Text(race.standingShort)
            }
            .font(.widgetText(12, relativeTo: .caption))
            .foregroundStyle(ink.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
        }
    }

    /// "Alex 31.42": my name in the accent, theirs in grey, both figures white.
    private func score(_ rider: Rider, _ race: WidgetSnapshot.Race, _ ink: Ink) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(rider.name)
                .font(.widgetText(12, .semibold, relativeTo: .caption))
                .foregroundStyle(rider == race.me ? ink.accent(race.me) : ink.tertiary)
                .widgetAccentable(rider == race.me)
            // Two five-digit calorie counts don't fit side by side here, nor two times: "21.4k", "3:52". The line below has the exact lead.
            Text([.move, .calories, .time].contains(race.scoring) ? race.compactFigure(rider) : race.figure(rider))
                .raceFigure(20, value: race.score(rider), lineHeight: 0.9)
                .foregroundStyle(ink.primary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}
#endif

/// "Alex +1.20 mi · 20d left", in the face's own type.
struct InlineRaceView: View {
    let race: WidgetSnapshot.Race?
    var body: some View {
        if let race {
            Label {
                Text("\(race.standingShort) · \(race.daysLeftShort)")
            } icon: {
                Image(systemName: "figure.indoor.cycle")
            }
        } else {
            Label("Open Pelotonal", systemImage: "figure.indoor.cycle")
        }
    }
}

#if os(watchOS)
/// My miles in the corner in white, with a curved bar of my share, in my colour, between our initials.
struct CornerRaceView: View {
    let race: WidgetSnapshot.Race?
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        let ink = Ink(mode: mode)
        if let race {
            Text(race.compactFigure(race.me))
                .raceFigure(22, value: race.mine, lineHeight: 1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(ink.primary)
                .widgetCurvesContent()
                .widgetAccentable()
                .widgetLabel {
                    Gauge(value: race.total > 0 ? race.share : 0) {
                        Text("Share")
                    } currentValueLabel: {
                        Text(race.standingShort)
                    } minimumValueLabel: {
                        Text(String(race.me.name.prefix(1)))
                    } maximumValueLabel: {
                        Text(race.them.isAssigned ? String(race.them.name.prefix(1)) : "")
                    }
                    .tint(ink.accent(race.me))
                }
                .accessibilityLabel(race.accessibilitySummary)
        } else {
            Image(systemName: "figure.indoor.cycle")
                .font(.system(size: 20, weight: .medium))
                .widgetLabel("Open Pelotonal")
        }
    }
}
#endif
