import SwiftUI
import WidgetKit
import RideCore

/// The gym's palette: the same values as Shared/Theme.swift, kept here so the widget extensions don't compile the apps'
/// UI code. Flat colours only: no gradients, glows, shadows or tinted chips. The iPhone's widgets have the gym's one look
/// (black, San Francisco, the person's own colour); the watch keeps the studio palette and the Barlow it has always had.
enum WidgetBrand {
    #if os(iOS)
    static let background = Color.black
    /// #29292C, the one line there may be, between two rows.
    static let hairline = rgb(0x29292C)
    /// #1C1C1E, a quiet button; #2C2C2E, the empty part of a bar, a ring or the dial.
    static let fill = rgb(0x1C1C1E)
    static let track = rgb(0x2C2C2E)
    static let ringTrack = track
    static let text = Color.white
    /// #C7C7CC, words of a second rank; #98989F, second lines, units and captions.
    static let secondary = rgb(0xC7C7CC)
    static let tertiary = rgb(0x98989F)
    /// #FFC83D: the prize.
    static let gold = rgb(0xFFC83D)
    /// #30D158: open, connected. A dot, never a surface.
    static let connected = rgb(0x30D158)

    /// Exactly the colour the server sends (`PersonColor.legible` only touches one too dark to read).
    static func rider(_ rider: Rider) -> Color { rgb(PersonColor.legible(rider.color)) }
    #else
    /// #0B0C0E, the canvas.
    static let background = rgb(0x0B0C0E)
    /// #1E2126, hairlines and the empty part of a bar.
    static let hairline = rgb(0x1E2126)
    static let track = hairline
    /// #1C2026, the watch's ring track.
    static let ringTrack = rgb(0x1C2026)
    /// #F4F4F5, #C9CCD1, #9AA0A8: primary, secondary and tertiary type.
    static let text = rgb(0xF4F4F5)
    static let secondary = rgb(0xC9CCD1)
    static let tertiary = rgb(0x9AA0A8)
    /// #F5C451: the prize.
    static let gold = rgb(0xF5C451)
    /// #3DD68C: connected.
    static let connected = rgb(0x3DD68C)

    static func rider(_ rider: Rider) -> Color { rgb(rider.foregroundRGB) }
    #endif
    static func rgb(_ hex: UInt32) -> Color {
        Color(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// Colours for the current rendering mode. In full colour: the palette. On the lock screen (vibrant) and on tinted
/// home screens and watch faces (accented), the system supplies the colour, so greys become opacities of `.primary`
/// and the one important mark is `widgetAccentable`.
struct Ink {
    var mode: WidgetRenderingMode
    var full: Bool { mode == .fullColor }
    var primary: Color { full ? WidgetBrand.text : .primary }
    var secondary: Color { full ? WidgetBrand.secondary : .primary.opacity(0.8) }
    var tertiary: Color { full ? WidgetBrand.tertiary : .primary.opacity(0.6) }
    /// The empty part of a bar, and the hairlines between sections.
    var track: Color { full ? WidgetBrand.track : .primary.opacity(0.2) }
    /// The empty part of a ring.
    var ringTrack: Color { full ? WidgetBrand.ringTrack : .primary.opacity(0.2) }
    var gold: Color { full ? WidgetBrand.gold : .primary }
    /// Home-screen widgets: each rider in their own colour. Tinted, my side takes the accent and theirs is dimmed.
    func rider(_ rider: Rider, me: Rider) -> Color {
        full ? WidgetBrand.rider(rider) : (rider == me ? .primary : .primary.opacity(0.5))
    }
    /// Complications and the lock screen allow one accent: this device's rider's colour in full colour, `.primary`
    /// (marked `widgetAccentable`) otherwise.
    func accent(_ me: Rider) -> Color { full ? WidgetBrand.rider(me) : .primary }
    /// The other rider in a complication: a quiet grey beside the accent.
    var quiet: Color { full ? Color.white.opacity(0.3) : .primary.opacity(0.4) }
}

// MARK: - Type

/// Barlow's two text faces, bundled in the watch's widget extension (UIAppFonts). SemiBold stands in for bold.
enum WidgetWeight { case medium, semibold }

extension Font {
    #if os(iOS)
    /// San Francisco at the size of a text style, so that it follows the text size by itself. `size` is the watch's.
    static func widgetText(_ size: CGFloat, _ weight: WidgetWeight = .medium, relativeTo style: Font.TextStyle = .footnote) -> Font {
        .system(style, weight: weight == .semibold ? .semibold : .regular)
    }
    /// Large and heavy, for every number that matters.
    static func widgetFigure(_ size: CGFloat, relativeTo style: Font.TextStyle = .title) -> Font { .system(size: size, weight: .bold) }
    /// The unit under the figure of a round complication `side` points wide.
    static func widgetUnit(_ side: CGFloat) -> Font { .system(size: max(8, side * 0.14), weight: .semibold) }
    #else
    /// Barlow, scaling with Dynamic Type from `style`.
    static func widgetText(_ size: CGFloat, _ weight: WidgetWeight = .medium, relativeTo style: Font.TextStyle = .footnote) -> Font {
        .custom(weight == .semibold ? "Barlow-SemiBold" : "Barlow-Medium", size: size, relativeTo: style)
    }
    /// Barlow Condensed SemiBold, for every big number.
    static func widgetFigure(_ size: CGFloat, relativeTo style: Font.TextStyle = .title) -> Font {
        .custom("BarlowCondensed-SemiBold", size: size, relativeTo: style)
    }
    /// The unit under the figure of a round complication `side` points wide.
    static func widgetUnit(_ side: CGFloat) -> Font { .widgetText(max(8, side * 0.13), .semibold, relativeTo: .caption2) }
    #endif
}

extension String {
    /// A unit in the watch's small capitals. The iPhone writes no word in capitals.
    var widgetLabel: String {
        #if os(iOS)
        self
        #else
        uppercased()
        #endif
    }
}

extension View {
    /// A big number that rolls between timeline entries, its line box trimmed to `lineHeight` times its size (Barlow's
    /// and San Francisco's are 1.2) so figures sit as tightly as the mockups'.
    func raceFigure(_ size: CGFloat, value: Double, lineHeight: CGFloat = 0.95) -> some View {
        font(.widgetFigure(size))
            .monospacedDigit()
            .contentTransition(.numericText(value: value))
            .lineLimit(1)
            .padding(.vertical, -(1.2 - lineHeight) / 2 * size)
    }
}

/// The small uppercase label over a section: "OCTOBER RACE" (the watch's; the iPhone writes no word in capitals).
struct WidgetEyebrow: View {
    let text: String
    var size: CGFloat
    var tracking: CGFloat
    @Environment(\.widgetRenderingMode) private var mode
    init(_ text: String, size: CGFloat = 11, tracking: CGFloat = 1.2) {
        self.text = text; self.size = size; self.tracking = tracking
    }
    var body: some View {
        Text(text.uppercased())
            .font(.widgetText(size, .semibold, relativeTo: .caption2))
            .tracking(tracking)
            .foregroundStyle(Ink(mode: mode).tertiary)
            .lineLimit(1)
    }
}

/// A 1 pt rule between sections or rows.
struct WidgetRule: View {
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        Rectangle().fill(Ink(mode: mode).track).frame(height: 1).frame(maxWidth: .infinity).accessibilityHidden(true)
    }
}

// MARK: - Pieces

/// A flat ring: `color` sweeping clockwise from the top over the dim ring track. The sweep takes the accent on
/// tinted faces; the track doesn't.
struct ProgressRing: View {
    var fraction: Double
    var color: Color
    var lineWidth: CGFloat
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        let f = fraction.isFinite ? min(max(fraction, 0), 1) : 0
        ZStack {
            Circle().stroke(Ink(mode: mode).ringTrack, lineWidth: lineWidth)
            if f > 0 {
                Circle()
                    .trim(from: 0, to: max(0.01, f))
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .widgetAccentable()
            }
        }
        .padding(lineWidth / 2)
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// My share of the month's miles as a ring in my colour (the one accent), for the circular complication.
struct ShareRing: View {
    var race: WidgetSnapshot.Race
    var lineWidth: CGFloat
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        ProgressRing(fraction: race.total > 0 ? race.share : 0, color: Ink(mode: mode).accent(race.me), lineWidth: lineWidth)
    }
}

/// A flat progress bar: `color` over the track, rounded ends.
struct RaceBar: View {
    var fraction: Double
    var color: Color
    var height: CGFloat
    var accent: Bool
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        let f = fraction.isFinite ? min(max(fraction, 0), 1) : 0
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height / 2, style: .continuous).fill(Ink(mode: mode).track)
                if f > 0 {
                    RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                        .fill(color)
                        .frame(width: max(height, geometry.size.width * f))
                        .widgetAccentable(accent)
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Compare the wearer with the highest scoring other member.
/// On the home screen each rider has their colour. In a complication (`oneAccent`) only this device's rider is
/// coloured and the other is grey, so there's never more than one accent on the face.
struct SplitBar: View {
    var race: WidgetSnapshot.Race
    var height: CGFloat
    var gap: CGFloat = 3
    var oneAccent = false
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        let ink = Ink(mode: mode)
        let left = race.me, right = race.them
        let a = race.score(left), b = race.score(right)
        GeometryReader { geometry in
            if !race.awaitingCalories && a + b > 0 {
                let both = a > 0 && b > 0
                let usable = max(0, geometry.size.width - (both ? gap : 0))
                HStack(spacing: both ? gap : 0) {
                    if a > 0 {
                        segment(left, ink).frame(width: both ? max(0, min(usable - 1, max(1, usable * a / (a + b)))) : geometry.size.width)
                    }
                    if b > 0 { segment(right, ink) }
                }
            } else {
                Rectangle().fill(ink.track)
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: height / 2, style: .continuous))
        .accessibilityHidden(true)
    }
    private func segment(_ rider: Rider, _ ink: Ink) -> some View {
        let color = oneAccent ? (rider == race.me ? ink.accent(race.me) : ink.quiet) : ink.rider(rider, me: race.me)
        return Rectangle().fill(color).widgetAccentable(rider == race.me)
    }
}

/// The widget canvas, flat.
struct RaceBackground: View {
    var body: some View { WidgetBrand.background }
}

extension WidgetSnapshot.Race {
    var accessibilitySummary: String {
        func unit(_ rider: Rider) -> String {
            switch scoring { case .distance: "miles"; case .points: "heart-zone points"; case .move, .calories: "calories"; case .time, .rides: self.unit(rider) }
        }
        let comparison = them.isAssigned ? ", \(them.name) \(figure(them)) \(unit(them))" : ""
        let reward = prize > 0 ? " \(prizeText) prize." : ""
        return "\(me.name) \(figure(me)) \(unit(me))\(comparison). \(standing). \(daysLeftText).\(reward)"
    }
}
