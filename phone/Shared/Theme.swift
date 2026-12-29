import SwiftUI
import RideCore

/// Pelotonal colors and layout. The iPhone draws the gym's one look: a black page, the system's own letters, the
/// person's color for the next thing to do and for that person's own data (Person.swift). The Watch keeps the colors and
/// the Barlow it has always had.
enum Theme {
    // MARK: Palette

    #if os(iOS)
    /// The page: black, and a step lighter in a sheet, as the system draws it.
    static let background = Color(uiColor: .systemGroupedBackground)
    /// #1C1C1E: quiet pills, fields, a mark's tile, a picture that is still loading.
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    /// #2C2C2E: the same on top of a card.
    static let sheet = Color(uiColor: .tertiarySystemGroupedBackground)
    /// #2C2C2E: the empty part of a bar, a ring or a chart.
    static let unlit = sheet
    /// #131316: the ground of a drawing or a movement's picture, a shade lighter than the page.
    static let ground = Color(hex: 0x131316)
    /// #55555A: the chosen one of a few, as the thumb of a segmented control.
    static let chosen = Color(hex: 0x55555A)
    /// #29292C: the one line there may be, between two rows. A step lighter in a sheet, where the ground is.
    static let rowRule = Color(uiColor: UIColor { UIColor(rgb: $0.userInterfaceLevel == .elevated ? 0x3A3A3D : 0x29292C) })

    static let text = Color.white
    /// #C7C7CC: words of a second rank inside a sentence.
    static let soft = Color(hex: 0xC7C7CC)
    /// #98989F: second lines, units, labels, captions.
    static let secondary = Color(hex: 0x98989F)
    /// #5F5F65: a chevron, a scale's marks. Never words that have to be read.
    static let chevron = Color(hex: 0x5F5F65)

    /// The person the app is showing, in exactly their color. It follows a switch or a new color at once, on every open
    /// page. For the one next thing to do and for that person's own data.
    static let accent = Color(uiColor: People.accent)
    /// Letters and marks on a surface of `accent`. On any other color: `.foregroundStyle(.ink(on: color))`.
    static let onAccent = Color(uiColor: People.onAccent)
    /// 55 % of it over black: the bars that aren't the best or the chosen one.
    static let accentDim = Color(uiColor: People.accentDim)
    /// #FFC83D, whoever is shown: a warning, the middle of a scale, the Tonal's row in Screen Time.
    static let amber = Color(hex: 0xFFC83D)
    /// #F29A1F, a step down from it.
    static let amberDeep = Color(hex: 0xF29A1F)

    /// #FFC83D: the prize.
    static let gold = amber
    static let goldLight = Color(hex: 0xFBDC8E)
    /// #30D158: done, connected. A dot, a tick or a word, never a surface.
    static let connected = Color(hex: 0x30D158)
    /// #FF6961: what went wrong, and the words of whatever deletes or ends something.
    static let red = Color(hex: 0xFF6961)
    /// #FF4D49: the dot of something being recorded right now.
    static let live = Color(hex: 0xFF4D49)
    /// #A98BFF, violet: a tracked ride or lift, as on the lock screen's dial.
    static let tracked = Color(hex: 0xA98BFF)
    /// Heart zones 1-5, the same on every device that shows them.
    static let zones = [Color(hex: 0x50A5FF), Color(hex: 0x38EF97), Color(hex: 0xFFD449), Color(hex: 0xFFA416), Color(hex: 0xFF4D49)]

    static func rider(_ rider: Rider) -> Color { People.color(of: rider) }
    static func riderFill(_ rider: Rider) -> Color { People.color(of: rider) }

    /// The widest a reading column gets on iPad and in landscape.
    static let readableWidth: CGFloat = 700
    #else
    static let background = Color(hex: 0x0D0F12)
    /// #000000, the watch's canvas.
    static let watchBackground = Color.black
    /// #23272E, between sections.
    static let hairline = Color(hex: 0x23272E)
    /// Between the rows of a list or a card.
    static let rowRule = Color(hex: 0x22262D)
    /// #FFFFFF, primary type and figures.
    static let text = Color(hex: 0xFFFFFF)
    /// #BBC2CC, secondary type and text links.
    static let secondary = Color(hex: 0xBBC2CC)
    /// #8B93A0, eyebrows, units, captions (the Tonal's muted grey).
    static let tertiary = Color(hex: 0x8B93A0)
    /// #6B7079, a row's chevron.
    static let chevron = Color(hex: 0x6B7079)
    /// #2C323C, an unlit zone segment and chart guides.
    static let unlit = Color(hex: 0x2C323C)
    static let card = Color(hex: 0x171A20)
    static let sheet = Color(hex: 0x1D2127)
    /// #FFC83D, the accent: the selected tab and pill, chart lines, new bests, a card's spine.
    static let accent = Color(hex: 0xFFC83D)
    /// #26292E, the watch's round buttons.
    static let control = Color(hex: 0x26292E)
    /// #1C2026, the watch's ring track.
    static let ringTrack = Color(hex: 0x1C2026)

    /// Prize gold #F5C451.
    static let gold = Color(hex: 0xF5C451)
    /// Connected green #3DD68C.
    static let connected = Color(hex: 0x3DD68C)
    /// #E5243B: the recording dot and destructive actions, nothing else.
    static let red = Color(hex: 0xE5243B)
    /// Heart zones 1–5: #2A3A52, #2E7D5B, #F5C451, #FF9A3D, #E5243B.
    static let zones: [Color] = [Color(hex: 0x2A3A52), Color(hex: 0x2E7D5B), Color(hex: 0xF5C451), Color(hex: 0xFF9A3D), Color(hex: 0xE5243B)]

    static func rider(_ rider: Rider) -> Color { Color(hex: rider.foregroundRGB) }
    static func riderFill(_ rider: Rider) -> Color { Color(hex: rider.avatarRGB) }
    #endif
    /// #FF5C6C: the heart glyph and the heart-rate line.
    static let heart = Color(hex: 0xFF5C6C)
    /// Zone 1–5's colour (clamped).
    static func zone(_ zone: Int) -> Color { zones[min(max(zone, 1), 5) - 1] }
}

func dollars(_ value: Int) -> String { value.formatted(.currency(code: "USD").precision(.fractionLength(0))) }

extension Color {
    /// A colour from 0xRRGGBB.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

// MARK: - The Watch's letters

#if os(watchOS)
private enum Typeface {
    static func barlow(_ weight: Font.Weight) -> String {
        switch weight {
        case .bold, .heavy, .black: return "Barlow-Bold"
        case .semibold: return "Barlow-SemiBold"
        case .medium: return "Barlow-Medium"
        default: return "Barlow-Regular"
        }
    }

    static func condensed(_ weight: Font.Weight) -> String {
        switch weight {
        case .bold, .heavy, .black: return "BarlowCondensed-Bold"
        case .medium, .regular, .light, .thin, .ultraLight: return "BarlowCondensed-Medium"
        default: return "BarlowCondensed-SemiBold"
        }
    }
}

extension Font {
    static func barlow(_ size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(Typeface.barlow(weight), size: size, relativeTo: style)
    }
    /// A figure.
    static func barlowCondensed(_ size: CGFloat, _ weight: Font.Weight = .semibold, relativeTo style: Font.TextStyle = .largeTitle) -> Font {
        .custom(Typeface.condensed(weight), size: size, relativeTo: style)
    }
}

extension Theme {
    /// The small uppercase label over a section or a figure: "OCTOBER RACE".
    struct Eyebrow: View {
        let text: String
        var color: Color = Theme.tertiary
        var size: CGFloat = 12
        var tracking: CGFloat = 1
        init(_ text: String, color: Color = Theme.tertiary, size: CGFloat = 12, tracking: CGFloat = 1) {
            self.text = text; self.color = color; self.size = size; self.tracking = tracking
        }
        var body: some View {
            Text(text.uppercased())
                .font(.barlow(size, .semibold, relativeTo: .footnote))
                .tracking(tracking)
                .foregroundStyle(color)
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// A 1 pt rule: `hairline` between sections, `rowRule` between rows.
    struct Rule: View {
        var color: Color = Theme.hairline
        var body: some View {
            Rectangle().fill(color).frame(height: 1).frame(maxWidth: .infinity).accessibilityHidden(true)
        }
    }

    /// A big figure in Barlow Condensed SemiBold, with the mockups' tight line box, and an optional unit in Barlow
    /// on the same baseline ("6.82 mi").
    struct Figure: View {
        let value: String
        var unit: String = ""
        var size: CGFloat
        /// The line box as a multiple of `size` (CSS line-height): 0.9 to 1.
        var lineHeight: CGFloat = 1
        var unitSize: CGFloat = 15
        var unitWeight: Font.Weight = .medium
        var color: Color = Theme.text
        var unitColor: Color = Theme.tertiary
        /// Drop the unit's leading space ("147BPM" is spaced with `unitGap` instead).
        var unitGap: CGFloat? = nil
        var body: some View {
            Group {
                if let unitGap, !unit.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: unitGap) {
                        Text(value).font(.barlowCondensed(size)).foregroundStyle(color)
                        Text(unit).font(.barlow(unitSize, unitWeight, relativeTo: .footnote)).foregroundStyle(unitColor)
                    }
                } else {
                    (Text(value).font(.barlowCondensed(size)).foregroundStyle(color)
                     + Text(unit.isEmpty ? "" : " " + unit).font(.barlow(unitSize, unitWeight, relativeTo: .footnote)).foregroundStyle(unitColor))
                }
            }
            .monospacedDigit()
            .lineLimit(1)
            // Barlow's line box is 1.2 × its size: this trims it to `lineHeight`, as CSS does.
            .padding(.vertical, -(1.2 - lineHeight) / 2 * size)
        }
    }
}
#endif

// MARK: - Components

extension Theme {
    /// One bar split between two colours with a gap, for the race: the selected profile from the left, the other rider from the right.
    struct SplitBar: View {
        /// The left colour's share, 0–1.
        var share: Double
        var left: Color
        var right: Color
        var height: CGFloat = 8
        var gap: CGFloat = 3
        var body: some View {
            let s = share.isFinite ? min(max(share, 0), 1) : 0.5
            GeometryReader { proxy in
                let usable = max(0, proxy.size.width - (s > 0 && s < 1 ? gap : 0))
                HStack(spacing: s > 0 && s < 1 ? gap : 0) {
                    if s > 0 { Rectangle().fill(left).frame(width: usable * s) }
                    if s < 1 { Rectangle().fill(right) }
                }
            }
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: height / 2, style: .continuous))
            .accessibilityHidden(true)
        }
    }

    /// Five zone segments: lit in their colours up to the current zone, dark above it, none lit without a zone.
    struct ZoneBar: View {
        var zone: Int?
        var height: CGFloat = 5
        var gap: CGFloat = 3
        var body: some View {
            HStack(spacing: gap) {
                ForEach(1...5, id: \.self) { z in
                    RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                        .fill(zone.map { z <= $0 } == true ? Theme.zone(z) : Theme.unlit)
                }
            }
            .frame(height: height)
            .accessibilityHidden(true)
        }
    }

    /// A small status dot: red while recording, green when connected, grey otherwise.
    struct Dot: View {
        var color: Color
        var size: CGFloat = 8
        var body: some View {
            Circle().fill(color).frame(width: size, height: size).accessibilityHidden(true)
        }
    }

    /// A row that leads somewhere ends in it.
    struct Chevron: View {
        var body: some View {
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.chevron)
                .accessibilityHidden(true)
        }
    }
}
