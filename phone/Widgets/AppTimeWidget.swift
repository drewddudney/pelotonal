import SwiftUI
import WidgetKit
import AppIntents
import RideCore

/// App Time on the home screen and the lock screen: earned time's dial with the bank in it, or what's left while the locked
/// apps are open, and buttons that open them for a "Use Now" length or lock them again (App Intents the app performs). A
/// tap anywhere else opens Pelotonal's Screen Time page.
struct AppTimeWidget: Widget {
    static let families: [WidgetFamily] = [.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline]

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: AppTime.widgetKind, provider: AppTimeProvider()) { entry in
            AppTimeWidgetView(entry: entry)
        }
        .configurationDisplayName("App Time")
        .description("Your earned app time, with Use and Lock Now.")
        .supportedFamilies(Self.families)
    }
}

struct AppTimeEntry: TimelineEntry {
    let date: Date
    let status: AppTimeStatus
}

struct AppTimeProvider: TimelineProvider {
    func placeholder(in context: Context) -> AppTimeEntry { AppTimeEntry(date: .now, status: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (AppTimeEntry) -> Void) {
        if context.isPreview { completion(placeholder(in: context)); return }
        let now = Date()
        let source = AppTimeSnapshot.current()
        completion(AppTimeEntry(date: now, status: .make(source.state, hasLock: source.hasLock, at: now)))
    }

    /// Now; then the moment an open unlock ends by the clock, and midnight (a bank that doesn't carry over empties).
    /// Read again in 20 minutes, sooner whenever the app says the bank changed. The lock-screen button and the
    /// monitor extension change the bank without the app, and they can't ask for a redraw (WidgetKit alone costs
    /// about 1.1 MB in a process, and Apple gives the monitor 6), so the 20 minutes is how stale this can get. While
    /// an unlock that counts use is open it's 5: that one ends when its use runs out, which no clock here knows.
    func getTimeline(in context: Context, completion: @escaping (Timeline<AppTimeEntry>) -> Void) {
        let now = Date()
        let source = AppTimeSnapshot.current()
        var dates = [now]
        let first = AppTimeStatus.make(source.state, hasLock: source.hasLock, at: now)
        if let end = first.end, end > now {
            dates.append(end.addingTimeInterval(1))
            // By the clock the figure counts down on its own and the dial follows it: a step a minute, 30 at most.
            let left = end.timeIntervalSince(now), step = max(60, left / 30)
            if !first.countsUse { dates += stride(from: step, to: left, by: step).map { now.addingTimeInterval($0) } }
        }
        if let midnight = Calendar.current.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0, second: 5), matchingPolicy: .nextTime),
           midnight.timeIntervalSince(now) < 20 * 60 {
            dates.append(midnight)
        }
        let entries = dates.sorted().map { AppTimeEntry(date: $0, status: .make(source.state, hasLock: source.hasLock, at: $0)) }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval((first.isOpen && first.countsUse ? 5 : 20) * 60))))
    }
}

struct AppTimeWidgetView: View {
    let entry: AppTimeEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var mode

    private var status: AppTimeStatus { entry.status }
    private var ink: Ink { Ink(mode: mode) }
    /// The bank's owner's own color; on the lock screen and a tinted home screen the system's.
    private var person: Color { ink.full ? WidgetBrand.rgb(status.color) : .primary }

    var body: some View {
        Group {
            switch family {
            case .accessoryInline: inline
            case .accessoryCircular: circular
            case .accessoryRectangular: rectangular
            case .systemMedium: medium
            default: small
            }
        }
        .widgetURL(AppTime.pageURL)
        .containerBackground(for: .widget) { Color.black }
    }

    // MARK: Home screen

    private var small: some View {
        VStack(spacing: 10) {
            dial(line: 9)
            if status.isOpen {
                lockButton
            } else if status.phase == .locked, let first = status.use(0) {
                useButton(first, filled: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var medium: some View {
        HStack(spacing: 20) {
            // With no bank the words are beside it.
            dial(line: 12, said: lock != nil)
            VStack(alignment: .leading, spacing: 8) {
                if status.isOpen {
                    Text(openNote).font(.caption).foregroundStyle(ink.tertiary).lineLimit(2).minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    lockButton
                    if let add = status.use(0) { useButton(add, filled: false, adding: true) }
                } else if status.phase == .locked, status.hasBank {
                    if let first = status.use(0) { useButton(first, filled: true) }
                    if let second = status.use(1) { useButton(second, filled: false) }
                    Link(destination: AppTime.pickerURL) { pill("Other", filled: false) }
                } else {
                    Text(quiet.title).font(.headline).foregroundStyle(ink.primary)
                    Text(quiet.detail).font(.footnote).foregroundStyle(ink.tertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func dial(line: CGFloat, said: Bool = true) -> some View {
        AppTimeDial(share: status.phase == .off ? 0 : status.share, color: person, track: ink.track, line: line) { side in
            VStack(spacing: 0) {
                figure(size: side * 0.215)
                if said {
                    Text(words).font(.system(size: 7 + side * 0.043)).foregroundStyle(ink.tertiary)
                        .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
                }
            }
        } foot: { side in
            if let lock {
                Image(systemName: lock)
                    .font(.system(size: side * 0.09, weight: .semibold))
                    .foregroundStyle(status.isOpen ? person : ink.tertiary)
                    .widgetAccentable(status.isOpen)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    /// The bank, or what is left, the numbers heavy and the units small.
    @ViewBuilder private func figure(size: CGFloat) -> some View {
        Group {
            if status.isOpen, status.useLeft == nil, let start = status.start, let end = status.end {
                Text(timerInterval: start...end, countsDown: true).font(.system(size: size, weight: .bold)).monospacedDigit()
                    .multilineTextAlignment(.center)
            } else if let seconds = status.shown(at: entry.date) {
                Self.figure(seconds, size: size, units: ink.tertiary)
            } else {
                Image(systemName: "hourglass").font(.system(size: size, weight: .semibold))
            }
        }
        .foregroundStyle(ink.primary)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    /// "1h 50m", "45 min".
    private static func figure(_ seconds: Int, size: CGFloat, units: Color) -> Text {
        let hours = max(0, seconds) / 3600, minutes = max(0, seconds) / 60 % 60
        func part(_ value: Int, _ unit: String) -> Text {
            Text("\(Text("\(value)").font(.system(size: size, weight: .bold)))\(Text(unit).font(.system(size: size * 0.52, weight: .semibold)).foregroundStyle(units))")
        }
        if hours == 0 { return part(minutes, " min") }
        return minutes == 0 ? part(hours, " h") : Text("\(part(hours, "h")) \(part(minutes, "m"))")
    }

    /// The lock as it stands: closed, or open for a while or for good. Nil before there is one.
    private var lock: String? {
        switch status.phase {
        case .locked: "lock.fill"
        case .open, .off: "lock.open.fill"
        case .notSetUp, .unavailable: nil
        }
    }

    /// Under the figure.
    private var words: String {
        switch status.phase {
        case .unavailable: return "Needs the lock build"
        case .notSetUp: return "Set up in Pelotonal"
        case .off: return "lock is off"
        case .locked: return "banked"
        case .open: return status.useLeft == nil ? "left" : "of use left"
        }
    }

    /// Beside the dial while the apps are open: the bank, and for an unlock that counts use the latest it can end.
    private var openNote: String {
        let bank = "\(AppTimeText.long(status.balance)) still banked"
        guard status.countsUse, let end = status.end else { return bank }
        return "\(bank)\nlocks by \(end.formatted(date: .omitted, time: .shortened))"
    }

    /// Beside the dial when there is nothing to press.
    private var quiet: (title: String, detail: String) {
        switch status.phase {
        case .unavailable: return ("No Lock Here", "Needs the Pelotonal lock build.")
        case .notSetUp: return ("Earn Your Screen Time", "Set it up in Pelotonal.")
        case .off: return ("The Lock Is Off", "Nothing is locked. The bank still fills.")
        case .locked, .open: return ("Nothing Banked", "A lift, a ride or a walk earns app time.")
        }
    }

    private var spoken: String {
        let time = AppTimeText.long(status.shown(at: entry.date) ?? 0)
        switch status.phase {
        case .unavailable, .notSetUp: return "App Time. \(quiet.detail)"
        case .off: return "\(time) banked. The lock is off."
        case .locked: return "\(time) banked. Your apps are locked."
        case .open: return "Your apps are open. \(time) \(words)."
        }
    }

    private var lockButton: some View {
        Button(intent: LockAppTimeIntent(origin: "the widget")) { pill("Lock Now", symbol: "lock.fill", filled: true) }
            .buttonStyle(.plain)
    }

    private func useButton(_ seconds: Int, filled: Bool, adding: Bool = false) -> some View {
        Button(intent: UseAppTimeIntent(minutes: max(1, seconds / 60), origin: "the widget", adding: adding)) {
            pill((adding ? "Add " : filled ? "Use " : "") + AppTimeText.long(seconds), symbol: adding ? "plus" : nil, filled: filled)
        }
        .buttonStyle(.plain)
        .accessibilityLabel((adding ? "Add " : "Use ") + AppTimeText.long(seconds))
    }

    /// The person's color for the one next thing, letters on it black or white by the gym's one rule. Tinted, a pill is only
    /// a lighter patch, or its words would vanish in it.
    private func pill(_ title: String, symbol: String? = nil, filled: Bool) -> some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).imageScale(.small) }
            Text(title)
        }
        .font(.footnote.weight(.semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .foregroundStyle(filled && ink.full ? WidgetBrand.rgb(PersonColor.ink(on: status.color)) : .primary)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 34)
        .background(ink.full ? (filled ? person : WidgetBrand.fill) : .primary.opacity(filled ? 0.3 : 0.15), in: .capsule)
        .widgetAccentable(filled)
    }

    // MARK: Lock screen

    private var rectangular: some View {
        HStack(spacing: 10) {
            AppTimeDial(share: status.phase == .off ? 0 : status.share, color: person, track: ink.track, line: 6) { _ in
                Image(systemName: lock ?? "hourglass").font(.system(size: 15, weight: .semibold))
            } foot: { _ in
                EmptyView()
            }
            .frame(width: 50)
            VStack(alignment: .leading, spacing: 0) {
                if lock == nil { Text("App Time").font(.headline) } else { figure(size: 23) }
                Text(status.phase == .open && status.countsUse ? words : detail).font(.caption).foregroundStyle(ink.secondary).lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    /// The line under the lock screen's figure.
    private var detail: String {
        switch status.phase {
        case .open: return "left · \(AppTimeText.short(status.balance)) banked"
        case .locked: return status.hasBank ? "banked" : "Nothing banked yet"
        case .off: return "banked · lock is off"
        case .unavailable, .notSetUp: return words
        }
    }

    private var circular: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            AppTimeDial(share: status.phase == .off ? 0 : status.share, color: person, track: ink.track, line: side * 0.1) { side in
                figure(size: side * 0.27)
            } foot: { side in
                if let lock { Image(systemName: lock).font(.system(size: side * 0.16, weight: .bold)) }
            }
            .frame(width: side)
            .offset(y: side * (1 - AppTimeArc.height) / 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var inline: some View {
        switch status.phase {
        case .open:
            if let use = status.useLeft { return Text("Apps open · \(AppTimeText.short(use + 59)) left") }
            if let start = status.start, let end = status.end { return Text("Apps open · \(Text(timerInterval: start...end, countsDown: true))") }
            return Text("Apps open")
        case .locked, .off: return Text("\(AppTimeText.short(status.balance)) banked")
        case .notSetUp, .unavailable: return Text("App Time")
        }
    }
}

private extension AppTimeStatus {
    /// The seconds the figure shows: the use left, up to the next whole minute, or the bank. Nil with no bank to show.
    func shown(at date: Date) -> Int? {
        switch phase {
        case .open: return useLeft.map { $0 + 59 } ?? end.map { max(0, Int($0.timeIntervalSince(date))) } ?? balance
        case .locked, .off: return balance
        case .notSetUp, .unavailable: return nil
        }
    }
}

// MARK: - The dial

/// Earned time's dial as the app draws it (`DialArc`, in files the widget extension doesn't compile): three quarters of a
/// circle, open at the foot.
struct AppTimeArc: Shape {
    var to: Double
    /// How much of its width the dial is high, ends and all.
    static let height = 0.87
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.addArc(center: CGPoint(x: rect.midX, y: rect.minY + rect.width / 2), radius: rect.width / 2,
                        startAngle: .degrees(135), endAngle: .degrees(135 + 270 * to), clockwise: false)
        }
    }
}

struct AppTimeDial<Middle: View, Foot: View>: View {
    let share: Double
    let color: Color
    let track: Color
    let line: CGFloat
    /// The figure, given how wide the dial came out.
    @ViewBuilder var middle: (CGFloat) -> Middle
    /// Something small between the ends.
    @ViewBuilder var foot: (CGFloat) -> Foot

    var body: some View {
        let style = StrokeStyle(lineWidth: line, lineCap: .round)
        ZStack {
            AppTimeArc(to: 1).stroke(track, style: style)
            if share > 0 { AppTimeArc(to: min(1, max(0.01, share))).stroke(color, style: style).widgetAccentable() }
        }
        .padding(line / 2)
        .aspectRatio(1 / AppTimeArc.height, contentMode: .fit)
        .overlay {
            GeometryReader { proxy in
                let side = proxy.size.width
                middle(side)
                    .frame(width: max(0, side - 2 * line - side * 0.08))
                    .position(x: side / 2, y: side / 2)
                foot(side)
                    .fixedSize()
                    .position(x: side / 2, y: side / 2 + (side - line) / 2 * 0.707)
            }
        }
    }
}
