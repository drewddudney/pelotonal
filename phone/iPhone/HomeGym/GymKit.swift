import SwiftUI
import Charts
import RideCore

// The pieces the pages are made of. There are no boxes: a black page, space, one large picture or figure, few words.

extension Gym {
    /// From the screen's edge to the words, on every page.
    static let margin: CGFloat = 20
    /// Between two sections.
    static let gap: CGFloat = 36
    /// Under a section's heading, when a picture, a shelf, figures or words follow.
    static let under: CGFloat = 14
    /// The same over rows and over one large figure, which bring air of their own.
    static let close: CGFloat = 4

    /// What a page's ScrollView holds: its sections, with the gym's margins and the gym's space between them.
    struct Column<Content: View>: View {
        var spacing: CGFloat = Gym.gap
        @ViewBuilder var content: Content
        var body: some View {
            VStack(alignment: .leading, spacing: spacing) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Gym.margin).padding(.top, 8).padding(.bottom, 32)
                .readableColumn()
        }
    }
}

// MARK: - The top of a page

extension Gym {
    /// Home's first lines: the day, and a greeting by the clock.
    struct PageHeader: View {
        let name: String
        var zone: TimeZone = .current
        @State private var now = Date()
        @Environment(\.scenePhase) private var phase
        @Environment(\.dynamicTypeSize) private var type

        var body: some View {
            let calendar = LiftWeek.calendar(zone)
            VStack(alignment: .leading, spacing: 1) {
                Text(now.formatted(Date.FormatStyle(timeZone: zone).weekday(.wide).month(.wide).day()))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary)
                Text(DayGreeting.line(for: name, at: now, calendar: calendar))
                    .font(.largeTitle.bold()).foregroundStyle(Theme.text)
                    .lineLimit(type.isAccessibilitySize ? nil : 1).minimumScaleFactor(type.isAccessibilitySize ? 1 : 0.75)
                    .accessibilityAddTraits(.isHeader)
            }
            .onChange(of: phase) { _, phase in if phase == .active { now = Date() } }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in now = Date() }
            // One wait for noon, six o'clock or midnight, not a running clock.
            .task(id: now) {
                try? await Task.sleep(for: .seconds(max(1, DayGreeting.next(after: now, calendar: calendar).timeIntervalSinceNow + 1)))
                if !Task.isCancelled { now = Date() }
            }
        }
    }
}

private struct BarTitle: ViewModifier {
    let title: String
    @State private var passed = false

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView(axis: .vertical)).maxY < 0 } action: { passed = $0 }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title).font(.headline).lineLimit(1)
                        .opacity(passed ? 1 : 0)
                        .animation(.easeInOut(duration: 0.2), value: passed)
                        .accessibilityHidden(!passed)
                }
            }
    }
}

extension View {
    /// For a title that stands in the page (under a picture, or the greeting): the navigation bar shows `title` only once
    /// this view has scrolled away. The page itself says `.navigationTitle(…)` and `.navigationBarTitleDisplayMode(.inline)`.
    func titleWhenGone(_ title: String) -> some View { modifier(BarTitle(title: title)) }

    /// A page's large title of more than twelve letters or so. At the largest letters it would lose its end, and the bar has
    /// it small instead.
    func longTitle(_ title: String) -> some View { modifier(LongTitle(title: title)) }
}

private struct LongTitle: ViewModifier {
    let title: String
    @Environment(\.dynamicTypeSize) private var type
    func body(content: Content) -> some View {
        content.navigationTitle(title).navigationBarTitleDisplayMode(type.isAccessibilitySize ? .inline : .automatic)
    }
}

// MARK: - The hero

extension Gym {
    /// The page's one big thing: a picture, what it is, a few facts and where it leads. Never words on the picture. The
    /// whole of it is one button: the label of a `Button` or a `NavigationLink` with `.buttonStyle(.pressable)`.
    struct Hero<Picture: View>: View {
        enum End { case pill(String), arrow, none }

        let title: String
        /// "45 min · Upper Body · 11 movements". A `Text`, so that a tick or a colored word can stand in it.
        var facts: Text?
        var end = End.arrow
        @ViewBuilder var picture: Picture
        @Environment(\.dynamicTypeSize) private var type

        var body: some View {
            OpenHero(title: title, facts: facts) { picture } end: {
                switch end {
                case .pill(let word):
                    Text(word).pillShape(filled: false)
                case .arrow:
                    if !type.isAccessibilitySize { RoundSign(systemImage: "arrow.right") }
                case .none:
                    EmptyView()
                }
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
    }

    /// The same when it isn't one button: something to press stands at its right, `end`.
    struct OpenHero<Picture: View, End: View>: View {
        let title: String
        var facts: Text?
        @ViewBuilder let picture: Picture
        @ViewBuilder let end: End
        @Environment(\.dynamicTypeSize) private var type

        var body: some View {
            let large = type.isAccessibilitySize
            let words = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
            VStack(alignment: .leading, spacing: 16) {
                HeroFrame { picture }
                words {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.title2.bold()).foregroundStyle(Theme.text)
                            .lineLimit(large ? nil : 2).accessibilityAddTraits(.isHeader)
                        if let facts { facts.font(.subheadline).foregroundStyle(Theme.secondary) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    end.fixedSize(horizontal: !large, vertical: true)
                }
            }
        }
    }

    /// The shape of a page's large picture.
    struct HeroFrame<Picture: View>: View {
        @ViewBuilder let picture: Picture
        var body: some View {
            Theme.card.aspectRatio(1.85, contentMode: .fit).overlay { picture }
                .clipShape(.rect(cornerRadius: 24, style: .continuous))
                .accessibilityHidden(true)
        }
    }

    /// The hero's place while its answer is on the way, so that nothing jumps when it comes. `label` is for VoiceOver.
    struct HeroWaiting: View {
        let label: String
        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                HeroFrame {}
                VStack(alignment: .leading, spacing: 4) {
                    Text(" ").font(.title2.bold()).overlay(alignment: .leading) { SkeletonBlock(width: 190, height: 22, fill: Theme.card) }
                    Text(" ").font(.subheadline).overlay(alignment: .leading) { SkeletonBlock(width: 130, height: 14, fill: Theme.card) }
                }
            }
            .shimmering()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
        }
    }
}

extension Gym.Hero {
    init(_ title: String, facts: String?, end: End = .arrow, @ViewBuilder picture: () -> Picture) {
        self.init(title: title, facts: facts.map { Text($0) }, end: end, picture: picture)
    }
}

// MARK: - Figures

extension Gym {
    struct Stat: Identifiable {
        let value: String
        /// Small and grey beside the figure. Most figures say it in the label: "miles".
        var unit: String?
        let label: String
        /// The week row's sign of this sport, so that its dots and rings explain themselves.
        var mark: WeekMark?
        /// What VoiceOver says for a figure that is written short: "12,400 pounds lifted".
        var spoken: String?
        var action: (() -> Void)?
        var id: String { label }
    }

    /// Two or three figures with their labels, a thin line between them. Each may be a button. One below the other at the
    /// accessibility sizes.
    struct Stats: View {
        let items: [Stat]
        @Environment(\.dynamicTypeSize) private var type

        init(_ items: [Stat]) { self.items = items }

        var body: some View {
            if type.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 16) { ForEach(items) { item in part(item, alignment: .leading) } }
            } else {
                HStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                        if index > 0 { Rectangle().fill(Theme.rowRule).frame(width: 1, height: 42) }
                        part(item, alignment: .center).padding(.horizontal, 4).frame(maxWidth: .infinity)
                    }
                }
            }
        }

        @ViewBuilder private func part(_ item: Stat, alignment: HorizontalAlignment) -> some View {
            if let action = item.action {
                Button(action: action) { figure(item, alignment: alignment) }.buttonStyle(.pressable)
            } else {
                figure(item, alignment: alignment)
            }
        }

        private func figure(_ item: Stat, alignment: HorizontalAlignment) -> some View {
            VStack(alignment: alignment, spacing: 2) {
                Text("\(TimeFigure.line(item.value, number: .title.bold()))\(Text(item.unit.map { " " + $0 } ?? "").font(.footnote).foregroundStyle(Theme.secondary))")
                    .foregroundStyle(Theme.text)
                    .contentTransition(.numericText())
                HStack(spacing: 5) {
                    if let mark = item.mark { WeekSign(mark: mark) }
                    Text(item.label).font(.footnote).foregroundStyle(Theme.secondary)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, alignment: alignment == .center ? .center : .leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.spoken ?? [item.value, item.unit, item.label].compactMap { $0 }.joined(separator: " "))
        }
    }

    /// Results in columns, each with its name under it: a finished workout's large ones, two beside each other, and what
    /// else was measured `small`. One below the other at the accessibility sizes. "—" is what nobody measured.
    struct Figures: View {
        let items: [Stat]
        var columns = 2
        var small = false
        @Environment(\.dynamicTypeSize) private var type

        var body: some View {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .leading), count: type.isAccessibilitySize ? 1 : columns),
                      alignment: .leading, spacing: small ? 14 : 18) {
                ForEach(items) { item in
                    let known = item.value != "—"
                    let value = Text(item.value).font(small ? .title3.bold() : .largeTitle.bold()).foregroundStyle(known ? Theme.text : Theme.secondary)
                    let unit = Text(known ? item.unit.map { " " + $0 } ?? "" : "").font(small ? .footnote : .subheadline).foregroundStyle(Theme.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(value)\(unit)").minimumScaleFactor(0.7)
                        Text(item.label).font(small ? .footnote : .subheadline).foregroundStyle(Theme.secondary).minimumScaleFactor(0.8)
                    }
                    .lineLimit(1)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(item.label)
                    .accessibilityValue(item.spoken ?? (known ? [item.value, item.unit].compactMap { $0 }.joined(separator: " ") : "not measured"))
                }
            }
        }
    }

    /// What came of a finished workout, alike for a lift and a ride and as the Tonal shows it: four large figures in two
    /// columns, a line, and the rest small under it.
    struct Results: View {
        let large: [Stat]
        var small: [Stat] = []

        var body: some View {
            VStack(alignment: .leading, spacing: 18) {
                Figures(items: large)
                if !small.isEmpty {
                    Rectangle().fill(Theme.rowRule).frame(height: 1)
                    Figures(items: small, columns: 3, small: true)
                }
            }
        }
    }

    /// A section's one large figure, with a few grey words after it: "112" "min a week, last 12 weeks".
    struct Headline: View {
        let value: String
        var words = ""
        @Environment(\.dynamicTypeSize) private var type
        var body: some View {
            Text("\(TimeFigure.line(value, number: .largeTitle.bold(), unit: .subheadline).foregroundStyle(Theme.text))\(Text(words.isEmpty ? "" : "  " + words).font(.subheadline).foregroundStyle(Theme.secondary))")
                .lineLimit(type.isAccessibilitySize ? 3 : 1).minimumScaleFactor(0.7)
        }
    }
}

// MARK: - Bars

extension Gym {
    struct Bar: Identifiable, Equatable {
        let id: Int
        let value: Double
        /// What stands in the headline while a finger is on it: "96" and "min, week of November 2".
        let figure: String
        let words: String
        /// Under the bar, where a month begins: "Nov".
        var tick: String?
        /// Over the best bar, where its `figure` is too long for that: "124K".
        var short: String?

        /// The tick of a week that begins on `monday`: the month whose first day it holds.
        static func month(of monday: Date, _ calendar: Calendar) -> String? {
            guard let sunday = calendar.date(byAdding: .day, value: 6, to: monday), calendar.component(.day, from: sunday) <= 7 else { return nil }
            return sunday.formatted(Date.FormatStyle(timeZone: calendar.timeZone).month(.abbreviated))
        }
    }

    /// Days or weeks as bars: the best one in the person's color with what it was, the rest a step darker, an empty one a
    /// grey stub. A finger along it reads one bar after the other in the headline above.
    struct Bars: View {
        let bars: [Bar]
        /// Without a finger on the chart.
        let headline: (value: String, words: String)
        var height: CGFloat = 104
        /// The one that stands out while nothing is chosen; the highest when it isn't given.
        var lit: Int?
        /// What VoiceOver says about all of it: "Minutes a week. 112 on average, 180 at most." The bars follow one by one.
        let summary: String
        @State private var finger: String?

        var body: some View {
            let top = bars.map(\.value).max() ?? 0
            let chosen = finger.flatMap { name in bars.first { String($0.id) == name } }
            let best = chosen?.id ?? lit ?? bars.last { $0.value == top && top > 0 }?.id
            VStack(alignment: .leading, spacing: 24) {
                Headline(value: chosen?.figure ?? headline.value, words: chosen?.words ?? headline.words).accessibilityLabel(summary)
                Chart(bars) { bar in
                    BarMark(x: .value("When", String(bar.id)), y: .value("How much", bar.value > 0 ? max(bar.value, top * 0.04) : max(top, 1) * 3 / height),
                            width: .ratio(0.7))
                        .foregroundStyle(bar.id == best ? Theme.accent : bar.value > 0 ? Theme.accentDim : Theme.unlit)
                        .cornerRadius(3)
                        .annotation(position: .top, spacing: 3, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                            if bar.id == best, chosen == nil, bar.value > 0 {
                                Text(bar.short ?? bar.figure).font(.caption.weight(.semibold)).foregroundStyle(Theme.text).accessibilityHidden(true)
                            }
                        }
                        .accessibilityLabel("\(bar.figure) \(bar.words)").accessibilityValue("")
                }
                .chartYScale(domain: 0...max(top, 1))
                .chartYAxis(.hidden)
                .chartXAxis {
                    AxisMarks(values: bars.filter { $0.tick != nil }.map { String($0.id) }) { mark in
                        AxisValueLabel(centered: true) {
                            if let name = mark.as(String.self), let tick = bars.first(where: { String($0.id) == name })?.tick {
                                Text(tick).font(.caption).foregroundStyle(Theme.secondary).fixedSize()
                            }
                        }
                    }
                }
                .chartXSelection(value: $finger)
                .frame(height: height + (bars.contains { $0.tick != nil } ? 20 : 0))
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            }
            .sensoryFeedback(.selection, trigger: chosen?.id)
        }
    }
}

// MARK: - Rows

/// How much larger the mark or picture at the left of a row is than at the usual text size: `@RowScale private var scale`.
/// It grows with the words, but only by half, so that they keep their room.
@propertyWrapper
struct RowScale: DynamicProperty {
    @ScaledMetric(relativeTo: .body) private var em: CGFloat = 100
    var wrappedValue: CGFloat { min(max(em / 100, 1), 1.5) }
}

extension Gym {
    /// What stands at the left of a row.
    enum Lead {
        case none
        /// On a dark tile, for a workout or a machine.
        case mark(GymMark)
        /// Plain, for a line of settings.
        case sign(GymMark)
        /// The same with an SF Symbol, where the gym has no mark of its own.
        case symbol(String)
        case person(Rider)
        /// One of the app's own pictures for a ride.
        case ride(RideScene)
        /// A movement's picture from the server.
        case movement(String?, HomeGymClient?)

        /// Its column at the usual text size.
        var width: CGFloat {
            switch self {
            case .none: return 0
            case .sign, .symbol: return 28
            default: return 42
            }
        }

        @ViewBuilder fileprivate func view(_ scale: CGFloat) -> some View {
            let side = width * scale, tile = RoundedRectangle(cornerRadius: 12 * scale, style: .continuous)
            switch self {
            case .none: EmptyView()
            case .mark(let mark):
                Mark(mark, size: 26 * scale, grows: false).foregroundStyle(Theme.text).frame(width: side, height: side).background(Theme.card, in: tile)
            case .sign(let mark):
                Mark(mark, size: 26 * scale, grows: false).foregroundStyle(Theme.text).frame(width: side)
            case .symbol(let name):
                Image(systemName: name).font(.system(size: 20 * scale, weight: .medium)).foregroundStyle(Theme.text).frame(width: side).accessibilityHidden(true)
            case .person(let rider): RiderAvatar(rider: rider, size: side, ring: false)
            case .ride(let scene): RidePicture(scene).frame(width: side, height: side).clipShape(tile)
            case .movement(let asset, let client): MovementImage(asset: asset, client: client, size: side).background(Theme.card, in: tile)
            }
        }
    }

    /// One line of an open list: what it is, and its result at the right. The label of a `Button` or a `NavigationLink`
    /// with `.buttonStyle(.row)`. The line under it starts under the words; the last row has none (`rule: false`).
    struct Row: View {
        let lead: Lead
        let title: String
        var detail: String?
        /// "15.4" with a small grey "mi".
        var figure: String?
        var unit: String?
        /// Grey words instead of a figure: "On", "2 new".
        var words: String?
        var chevron = true
        var rule = true
        var busy = false
        /// In a `List` or `Form`, which brings its own space, line and chevron.
        var inList = false
        @Environment(\.dynamicTypeSize) private var type
        @RowScale private var scale

        init(_ lead: Lead = .none, _ title: String, detail: String? = nil, figure: String? = nil, unit: String? = nil,
             words: String? = nil, chevron: Bool = true, rule: Bool = true, busy: Bool = false, inList: Bool = false) {
            self.lead = lead
            self.title = title
            self.detail = detail
            self.figure = figure
            self.unit = unit
            self.words = words
            self.chevron = chevron
            self.rule = rule
            self.busy = busy
            self.inList = inList
        }

        var body: some View {
            let large = type.isAccessibilitySize
            HStack(spacing: 14) {
                if lead.width > 0 { lead.view(scale) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(lead.width == 42 ? .semibold : .regular)).foregroundStyle(Theme.text).lineLimit(large ? nil : 2)
                    if let detail { Text(detail).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(large ? nil : 2) }
                    if large { result }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                if busy { ProgressView().controlSize(.mini) }
                if !large { result.layoutPriority(1) }
                if chevron, !inList { Theme.Chevron() }
            }
            .rowShape(lead: lead.width * scale, rule: rule && !inList, air: inList ? 0 : 9, height: inList ? 30 : lead.width == 42 ? 60 : 52)
            .accessibilityElement(children: .combine)
        }

        @ViewBuilder private var result: some View {
            if let figure {
                Text("\(Text(figure).font(.title3.bold()).foregroundStyle(Theme.text))\(Text(unit.map { " " + $0 } ?? "").font(.footnote).foregroundStyle(Theme.secondary))")
                    .lineLimit(1)
            } else if let words {
                Text(words).font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(type.isAccessibilitySize ? nil : 1)
            }
        }
    }
}

extension View {
    /// What all rows of an open list share, also those that say more than `Gym.Row` can: their air, their height, and the
    /// line under them, which starts under the words. `lead` is how wide the picture or mark at the left is (`42 * scale`).
    func rowShape(lead: CGFloat = 0, rule: Bool = true, air: CGFloat = 9, height: CGFloat = 60) -> some View {
        padding(.vertical, air)
            .frame(minHeight: height)
            .overlay(alignment: .bottom) {
                if rule { Rectangle().fill(Theme.rowRule).frame(height: 1).padding(.leading, lead > 0 ? lead + 14 : 0) }
            }
            .contentShape(Rectangle())
    }
}

/// An open row under the finger: a soft light behind it, as the system's lists do.
struct RowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(configuration.isPressed ? 0.07 : 0))
                    .padding(.horizontal, -10)
            }
            .animation(configuration.isPressed ? nil : .easeOut(duration: 0.3), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == RowStyle {
    static var row: RowStyle { RowStyle() }
}

// MARK: - Things to press

private struct PillShape: ViewModifier {
    let filled: Bool
    @Environment(\.dynamicTypeSize) private var type
    func body(content: Content) -> some View {
        content.font(.body.weight(.semibold)).lineLimit(type.isAccessibilitySize ? 3 : 1).minimumScaleFactor(0.75)
            .multilineTextAlignment(.center)
            .foregroundStyle(filled ? Theme.onAccent : Theme.text)
            .padding(.horizontal, 20).padding(.vertical, 8).frame(minHeight: 44)
            .background(filled ? Theme.accent : Theme.card, in: .capsule)
            .contentShape(.capsule)
    }
}

private extension View {
    func pillShape(filled: Bool) -> some View { modifier(PillShape(filled: filled)) }
}

/// A round button 44 high: quiet, or filled with the person's color for the one next thing on a page. In a sheet the quiet
/// one is a step lighter by itself.
struct PillStyle: ButtonStyle {
    var filled = false
    func makeBody(configuration: Configuration) -> some View { Pill(configuration: configuration, filled: filled) }

    private struct Pill: View {
        let configuration: Configuration
        let filled: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            configuration.label.pillShape(filled: filled)
                .opacity(enabled ? configuration.isPressed ? 0.8 : 1 : 0.4)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .animation(Motion.press, value: configuration.isPressed)
        }
    }
}

extension ButtonStyle where Self == PillStyle {
    static var pill: PillStyle { PillStyle() }
    /// At most one on a page.
    static var filledPill: PillStyle { PillStyle(filled: true) }
}

/// One of a few to choose from: the chosen one is lighter, as the thumb of a segmented control. The person's color is for
/// the button that does something with it.
struct ChoiceStyle: ButtonStyle {
    let chosen: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
            .foregroundStyle(chosen ? Theme.text : Theme.soft)
            .padding(.horizontal, 12).padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 44)
            .background(chosen ? Theme.chosen : Theme.card, in: .capsule)
            .contentShape(.capsule)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.snappy, value: chosen)
    }
}

extension View {
    /// A form in the margins of the pages around it. One that begins with a picture stands closer to the bar.
    func gymForm(top: CGFloat? = nil) -> some View { modifier(FormMargins(top: top)) }

    /// A field to type in, on the page itself: a quiet ground, with the person's color around it while they type.
    func fieldShape(focused: Bool = false) -> some View {
        padding(.horizontal, 16).frame(minHeight: 52)
            .background(Theme.card, in: .rect(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(focused ? Theme.accent : .clear, lineWidth: 1.5) }
    }
}

private struct FormMargins: ViewModifier {
    let top: CGFloat?
    @Environment(\.horizontalSizeClass) private var width
    func body(content: Content) -> some View {
        // A wide iPad has margins of its own.
        content.contentMargins(.horizontal, width == .regular ? nil : Gym.margin, for: .scrollContent)
            .contentMargins(.top, top, for: .scrollContent)
    }
}

extension Gym {
    /// Places for a code's digits, three and three, as the other screen shows them. One text field lies over them. It holds
    /// the digits only and is never reshaped while typing: rewriting the text under the cursor drops keystrokes.
    struct CodeCells: View {
        @Binding var code: String
        var focused: FocusState<Bool>.Binding
        let digits: Int
        /// What VoiceOver calls the field.
        let label: String
        /// The last code didn't work, and a new one isn't being typed yet.
        let wrong: Bool
        @ScaledMetric(relativeTo: .title) private var height: CGFloat = 62

        var body: some View {
            HStack(spacing: 18) {
                ForEach([0, digits / 2], id: \.self) { first in
                    HStack(spacing: 8) { ForEach(first..<first + digits / 2, id: \.self) { cell($0) } }
                }
            }
            .accessibilityHidden(true)
            .overlay {
                TextField("", text: $code)
                    .font(.system(size: height * 0.5)).foregroundStyle(.clear).tint(.clear)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .focused(focused)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .accessibilityLabel(label)
            }
            .sensoryFeedback(.selection, trigger: code)
            .frame(maxWidth: 380)
            .frame(maxWidth: .infinity)
        }

        private func cell(_ place: Int) -> some View {
            let typed = Array(code)
            let next = place == min(typed.count, digits - 1) && focused.wrappedValue
            return Text(place < typed.count ? String(typed[place]) : "")
                .font(.system(size: height * 0.52, weight: .bold)).foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity).frame(height: height)
                .background(Theme.card, in: .rect(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(wrong && typed.isEmpty ? Theme.red : next ? Theme.accent : .clear, lineWidth: 1.5)
                }
        }
    }

    /// A sign on a quiet circle of 44: what a hero ends with, or the label of a `Button` with `.buttonStyle(.pressable)`.
    struct RoundSign: View {
        let systemImage: String
        var body: some View {
            Image(systemName: systemImage).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
                .frame(width: 44, height: 44).background(Theme.card, in: .circle)
        }
    }

    /// Leaves a page that stands over another one and has nothing to save. White like all signs in a bar: only what confirms
    /// ("Done", "Save") has the person's color there.
    struct CloseSign: View {
        let action: () -> Void
        var body: some View {
            Button(action: action) { Image(systemName: "xmark") }.tint(Theme.text).accessibilityLabel("Close")
        }
    }
}

// MARK: - Out of its picture

extension View {
    /// A picture that `zoomTarget`'s page opens out of, and goes back into (iOS 18; before that it is pushed). For a page
    /// opened by its picture; a row only pushes. `corner` is the picture's own.
    @ViewBuilder func zoomSource(_ picture: String, in space: Namespace.ID, corner: CGFloat) -> some View {
        if #available(iOS 18.0, *) {
            matchedTransitionSource(id: picture, in: space) { $0.clipShape(.rect(cornerRadius: corner, style: .continuous)) }
        } else {
            self
        }
    }

    @ViewBuilder func zoomTarget(_ picture: String, in space: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) { navigationTransition(.zoom(sourceID: picture, in: space)) } else { self }
    }
}

// MARK: - A shelf

extension Gym {
    /// Cards to swipe through. The next one looks in from the right; it stops at each. For a page with the gym's margins:
    /// the shelf reaches over them to the edges of the screen.
    struct Shelf<Content: View>: View {
        @ViewBuilder var content: Content
        @Environment(\.dynamicTypeSize) private var type
        var body: some View {
            ScrollView(.horizontal) {
                Group {
                    // Large letters take as many lines as they need, and the highest card says how high the shelf is. A lazy
                    // one only knows its first cards.
                    if type.isAccessibilitySize {
                        HStack(alignment: .top, spacing: 14) { content }
                    } else {
                        LazyHStack(alignment: .top, spacing: 14) { content }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()
            .contentMargins(.horizontal, Gym.margin, for: .scrollContent)
            .padding(.horizontal, -Gym.margin)
        }
    }

    /// One card of a shelf: the label of a `Button` or a `NavigationLink` with `.buttonStyle(.pressable)`.
    struct ShelfCard<Picture: View>: View {
        let title: String
        var line: String?
        @ViewBuilder var picture: Picture
        @Environment(\.dynamicTypeSize) private var type

        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                Theme.card.overlay { picture }.frame(width: 240, height: 135)
                    .clipShape(.rect(cornerRadius: 16, style: .continuous))
                    .accessibilityHidden(true)
                    .padding(.bottom, 8)
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(type.isAccessibilitySize ? 3 : 1)
                if let line {
                    // "46 min" stays together where the line breaks.
                    Text(line.replacingOccurrences(of: #"(\d) (?=\p{L}{1,3}\b)"#, with: "$1\u{00A0}", options: .regularExpression))
                        .font(.footnote).foregroundStyle(Theme.secondary).lineLimit(type.isAccessibilitySize ? 3 : 1)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(width: 240, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
    }
}
