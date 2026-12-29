import SwiftUI
import Charts
import RideCore

/// The ride moment by moment: power, cadence, resistance and heart rate over one ride time, then the minutes in each heart
/// zone. A finger anywhere on them reads all four at that moment. A missing reading is a gap in the line, never a zero.
struct RideChartsSection: View {
    let ride: HouseholdRide
    /// What the ride's month is raced on: only a zone month gives a ride points.
    let scoring: RaceRules.Counts?
    @ObservedObject private var store = RideTraceStore.shared

    var body: some View {
        content(store.state(for: ride))
            .task(id: ride.id) { await store.load(ride) }
    }

    @ViewBuilder private func content(_ state: RideTraceStore.State) -> some View {
        switch state {
        case .loaded(let trace):
            VStack(alignment: .leading, spacing: 28) {
                TraceCharts(trace: trace, color: Theme.rider(ride.rider))
                zones(ride.usableZones ?? trace.timeInZones, max: trace.zoneMax ?? ride.zoneMax)
            }
        case .loading:
            VStack(alignment: .leading, spacing: 14) {
                SkeletonBlock(width: 84, height: 20, fill: Theme.card)
                SkeletonBlock(width: 150, height: 30, fill: Theme.card)
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card).frame(height: 132)
                SkeletonBlock(height: 40, fill: Theme.card)
                SkeletonBlock(height: 40, fill: Theme.card)
            }
            .shimmering()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading the ride’s charts")
        case .notYet, .notRecorded:
            if let zones = ride.usableZones, zones.contains(where: { $0 > 0 }) {
                self.zones(zones, max: ride.zoneMax)
            } else {
                Text("This ride was saved without a timeline, so it has no charts.").font(.subheadline).foregroundStyle(Theme.secondary)
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 28) {
                Gym.Notice(title: "Couldn’t Load the Charts", detail: message, retry: { Task { await store.load(ride, retry: true) } })
                zones(ride.usableZones, max: ride.zoneMax)
            }
        }
    }

    @ViewBuilder private func zones(_ zones: [Int64]?, max: Int?) -> some View {
        if let zones, zones.contains(where: { $0 > 0 }) {
            ZoneTimes(zones: zones, max: max.flatMap { Effort.validMax($0) ? $0 : nil },
                      points: scoring == .points ? ZoneScore.ridePoints(zoneMs: ride.usableZones, durationMs: ride.durationMs) : nil)
        }
    }
}

/// The five heart zones as bars with their times, and the highest heart rate they are shares of. Their colors are those of
/// the heart rate's line above.
private struct ZoneTimes: View {
    let zones: [Int64]
    /// The rider's setting on the bike.
    let max: Int?
    /// What the zones earned in the month's race: the page has it among its figures, so here it is only spoken.
    let points: Int64?
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(alignment: .leading, spacing: Gym.under) {
            Gym.SectionHeader(title: "Heart Zones", qualifier: max.map { "Max \($0) bpm" })
            Group {
                if type.isAccessibilitySize {
                    ForEach((1...5).reversed(), id: \.self) { zone in VStack(alignment: .leading, spacing: 6) { line(zone) } }
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 14) {
                        ForEach((1...5).reversed(), id: \.self) { zone in GridRow { line(zone) } }
                    }
                }
            }
            .font(.subheadline).lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Time in heart zones")
        .accessibilityValue((1...5).map { "zone \($0), \(Effort.zoneNames[$0 - 1]), \(durationText(seconds($0)))" }.joined(separator: "; ")
                            + (points.map { ". \(ZoneScore.text($0)) points" } ?? ""))
    }

    private func seconds(_ zone: Int) -> Double { zones.indices.contains(zone - 1) ? Double(zones[zone - 1]) / 1000 : 0 }

    /// "Z4 Threshold" as on the bike (challenges count "Zone 3+"), its bar, and its time.
    @ViewBuilder private func line(_ zone: Int) -> some View {
        let time = seconds(zone), most = Swift.max(1, (1...5).map(seconds).max() ?? 1), lit = time > 0
        HStack(spacing: 8) {
            Text("Z\(zone)").fontWeight(.semibold).monospacedDigit().foregroundStyle(lit ? Theme.zone(zone) : Theme.secondary)
            Text(Effort.zoneNames[zone - 1]).foregroundStyle(lit ? Theme.text : Theme.secondary)
        }
        .fixedSize(horizontal: !type.isAccessibilitySize, vertical: false) // the bar takes what is left
        GeometryReader { proxy in
            Capsule().fill(lit ? Theme.zone(zone) : Theme.unlit)
                .frame(width: lit ? Swift.max(8, proxy.size.width * time / most) : 8, height: 8)
                .frame(maxHeight: .infinity)
        }
        .frame(height: 20)
        Text(durationText(time)).fontWeight(.semibold).monospacedDigit().foregroundStyle(lit ? Theme.text : Theme.secondary)
            .fixedSize().gridColumnAlignment(.trailing)
    }
}

// MARK: - One kind of reading

/// What the bike and the strap measured of one kind, ready to draw. Its line lies on a field of 1 by 1, so that following a
/// finger never builds it again.
private struct Lane: Identifiable, Equatable {
    enum Kind: CaseIterable { case power, cadence, resistance, heart }

    let kind: Kind
    let stats: RideTrace.Stats
    /// The best second, which can be above everything the line shows: each of its points is an average of a few seconds.
    let peak: Int
    let line: Path
    /// Under the line, for the two large ones.
    let area: Path
    /// Single readings between two gaps.
    let lone: [CGPoint]
    let highest: CGPoint?
    /// How often nothing was heard for a while.
    let gaps: Int
    /// The gray lines across, with their figures at the right.
    let rules: [(value: Int, y: CGFloat)]
    private let range: ClosedRange<Double>

    var id: Kind { kind }
    static func == (a: Lane, b: Lane) -> Bool { a.kind == b.kind && a.stats == b.stats && a.line == b.line }

    init?(_ kind: Kind, of trace: RideTrace, total: Double) {
        let plot = trace.plot(kind.channel)
        guard let stats = plot.stats else { return nil }
        let low = Double(stats.minimum), top = Double(stats.maximum)
        let range: ClosedRange<Double>
        switch kind { // power starts at zero; the others stay near their readings and use the height they have
        case .power: range = 0...max(100, top * 1.08)
        case .cadence: range = max(0, low - 12)...max(low + 30, top + 6)
        case .resistance: range = max(0, low - 8)...max(low + 20, top + 4)
        case .heart: range = max(30, low - 10)...max(low + 40, top + 6)
        }
        func y(_ value: Double) -> CGFloat { 1 - (value - range.lowerBound) / (range.upperBound - range.lowerBound) }
        func place(_ point: RideTrace.Point) -> CGPoint { CGPoint(x: point.second / total, y: y(Double(point.value))) }

        var line = Path(), area = Path(), lone: [CGPoint] = []
        for run in plot.runs {
            let points = run.map(place)
            guard let first = points.first, let last = points.last, points.count > 1 else { lone += points; continue }
            line.addLines(points)
            if kind.large {
                area.addLines([CGPoint(x: first.x, y: 1)] + points + [CGPoint(x: last.x, y: 1)])
                area.closeSubpath()
            }
        }
        let readings = plot.runs.joined()
        // For power the moment of the best second, on the line.
        let best = kind == .power ? readings.max { (trace.powerMax[$0.index] ?? 0, $0.value) < (trace.powerMax[$1.index] ?? 0, $1.value) }
                                  : readings.max { $0.value < $1.value }
        let step = [10, 20, 40, 50, 100, 200, 500].first { (range.upperBound - range.lowerBound) / Double($0) <= (kind.large ? 3.6 : 2.4) } ?? 1000
        self.kind = kind
        self.stats = stats
        self.range = range
        self.line = line
        self.area = area
        self.lone = lone
        peak = plot.peak ?? stats.maximum
        highest = best.map(place)
        gaps = plot.runs.count - 1
        rules = stride(from: 0, through: 1500, by: step).map { ($0, y(Double($0))) }.filter { (0.04...1).contains($0.1) }
    }

    /// Where a value stands, from the top.
    func y(_ value: Double) -> CGFloat { 1 - (value - range.lowerBound) / (range.upperBound - range.lowerBound) }
}

private extension Lane.Kind {
    var channel: RideTrace.Channel {
        switch self {
        case .power: return .power
        case .cadence: return .cadence
        case .resistance: return .resistance
        case .heart: return .heart
        }
    }
    var title: String {
        switch self {
        case .power: return "Power"
        case .cadence: return "Cadence"
        case .resistance: return "Resistance"
        case .heart: return "Heart Rate"
        }
    }
    var unit: String {
        switch self {
        case .power: return "W"
        case .cadence: return "rpm"
        case .resistance: return ""
        case .heart: return "bpm"
        }
    }
    var spoken: String {
        switch self {
        case .power: return " watts"
        case .cadence: return " revolutions per minute"
        case .resistance: return ""
        case .heart: return " beats per minute"
        }
    }
    /// Power and heart rate have a large figure and a high chart; the other two are one line each between them.
    var large: Bool { self == .power || self == .heart }
    var height: CGFloat { self == .power ? 132 : self == .heart ? 116 : 46 }
}

// MARK: - The charts

private struct TraceCharts: View {
    let trace: RideTrace
    let color: Color
    private let lanes: [Lane]
    private let total: Double
    @State private var finger: Double?
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Room at the right for the figures of the gray lines, the same for all four, so that a moment is at the same place.
    static let margin: CGFloat = 34

    init(trace: RideTrace, color: Color) {
        self.trace = trace
        self.color = color
        let total = max(trace.duration, Double(trace.count * trace.step), 1)
        self.total = total
        lanes = Lane.Kind.allCases.compactMap { Lane($0, of: trace, total: total) }
    }

    var body: some View {
        let at = finger.map { min(max($0, 0), total) }
        VStack(alignment: .leading, spacing: 20) {
            ForEach(lanes) { lane in
                VStack(alignment: .leading, spacing: lane.kind.large ? 10 : 6) {
                    LaneWords(lane: lane, finger: at.map { ($0, trace.value(lane.kind.channel, at: $0)) })
                    LaneDrawing(lane: lane, color: color, zoneMax: trace.zoneMax, parts: trace.segments.dropFirst().map { $0.start / total },
                                pauses: trace.pauses.map { Double($0.second) / total }, drawn: drawn || reduceMotion, touched: at != nil)
                        .equatable()
                        .overlay {
                            if let at { LaneFinger(x: at / total, y: trace.value(lane.kind.channel, at: at).map { lane.y(Double($0)) }) }
                        }
                        .padding(.trailing, Self.margin)
                        .frame(height: lane.kind.height)
                }
                .padding(.top, lane.kind == .heart ? 10 : 0)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(lane.kind.title)
                .accessibilityValue("average \(Int(lane.stats.average.rounded()))\(lane.kind.spoken), highest \(lane.peak)"
                                    + (lane.gaps > 0 ? ", \(lane.gaps) gap\(lane.gaps == 1 ? "" : "s") without readings" : ""))
            }
            if !lanes.isEmpty { TimeAxis(total: total).padding(.trailing, Self.margin).padding(.top, -12) }
            if let missing { Text(missing).font(.footnote).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .overlay {
            // Nothing to see: the system's own way to follow a finger along a chart, for all of them at once. It leaves
            // scrolling and the swipe back alone.
            Chart { RuleMark(x: .value("Time", 0.0)).foregroundStyle(.clear) }
                .chartXScale(domain: 0...total)
                .chartXAxis(.hidden).chartYAxis(.hidden).chartLegend(.hidden)
                .chartXSelection(value: $finger)
                .padding(.trailing, Self.margin)
                .accessibilityHidden(true)
        }
        .sensoryFeedback(.selection, trigger: at.map { Int($0 / 60) })
        .task {
            if let fraction = Demo.value("demoScrub").flatMap(Double.init) { finger = total * min(max(fraction, 0), 1) }
            try? await Task.sleep(for: .milliseconds(200))
            withAnimation(Motion.choose(.easeInOut(duration: 0.9), reduce: reduceMotion)) { drawn = true }
        }
    }

    /// What the bike sent nothing about. (The page itself says when no heart rate was heard.)
    private var missing: String? {
        let names = [Lane.Kind.power, .cadence, .resistance].filter { kind in !lanes.contains { $0.kind == kind } }.map { $0.title.lowercased() }
        return names.isEmpty ? nil : "No \(names.formatted(.list(type: .or))) was measured on this ride."
    }
}

/// What a lane is and its average; under a finger the reading at that moment.
private struct LaneWords: View {
    let lane: Lane
    let finger: (second: Double, value: Int?)?

    var body: some View {
        let kind = lane.kind
        let value = finger.map { $0.value.map(String.init) ?? "—" } ?? "\(Int(lane.stats.average.rounded()))"
        if kind.large {
            VStack(alignment: .leading, spacing: Gym.close) {
                Gym.SectionHeader(title: kind.title, qualifier: kind == .power ? "Best \(lane.peak) W" : "\(lane.stats.minimum) to \(lane.peak)")
                Gym.Headline(value: value, words: kind.unit + (finger.map { " at " + durationText($0.second) } ?? " average"))
                    .monospacedDigit(finger != nil)
            }
        } else {
            let figure = Text(value).fontWeight(.semibold).foregroundStyle(Theme.text)
            let words = Text((kind.unit.isEmpty ? "" : " " + kind.unit) + (finger == nil ? " average" : "")).foregroundStyle(Theme.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(kind.title).font(.headline).foregroundStyle(Theme.text)
                Spacer(minLength: 0)
                Text("\(figure)\(words)").font(.subheadline).monospacedDigit(finger != nil)
            }
            .lineLimit(1)
        }
    }
}

private extension View {
    /// Figures of one width only while they change under a finger.
    @ViewBuilder func monospacedDigit(_ changing: Bool) -> some View { if changing { monospacedDigit() } else { self } }
}

/// A lane without a finger on it: gray lines, the reading's line and its highest point. It is drawn once.
private struct LaneDrawing: View, Equatable {
    let lane: Lane
    let color: Color
    let zoneMax: Int?
    /// Where one part of the ride gave way to the next (a class after a free ride, say).
    let parts: [CGFloat]
    /// Where the rider paused. The ride's time stops then, so a pause is a moment here.
    let pauses: [CGFloat]
    let drawn: Bool
    /// A finger is on the charts: it has the filled dot, and the highest point becomes a ring.
    let touched: Bool

    var body: some View {
        let ink = style
        ZStack(alignment: .topLeading) {
            GeometryReader { proxy in
                let size = proxy.size
                ForEach(lane.rules, id: \.value) { rule in
                    Rectangle().fill(Theme.rowRule).frame(height: 1).offset(y: size.height * rule.y - 0.5)
                    Text("\(rule.value)").font(.caption2).foregroundStyle(Theme.secondary)
                        .frame(width: TraceCharts.margin - 6, height: 14, alignment: .trailing)
                        .offset(x: size.width + 6, y: size.height * rule.y - 7)
                }
                ForEach(parts, id: \.self) { x in
                    Rectangle().fill(Theme.unlit).frame(width: 1).offset(x: size.width * x - 0.5)
                }
                ForEach(pauses, id: \.self) { x in
                    FieldShape(path: Path { $0.addLines([CGPoint(x: x, y: 0), CGPoint(x: x, y: 1)]) })
                        .stroke(Theme.chevron, style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    if lane.kind == .power {
                        Image(systemName: "pause.fill").font(.system(size: 9)).foregroundStyle(Theme.secondary)
                            .position(x: size.width * x + 9, y: size.height - 9)
                    }
                }
            }
            if lane.kind == .power {
                FieldShape(path: lane.area).fill(color.opacity(0.16)).opacity(drawn ? 1 : 0)
                FieldShape(path: Path { path in
                    let y = lane.y(lane.stats.average)
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: 1, y: y))
                })
                .stroke(Theme.secondary, style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            }
            FieldShape(path: lane.line).trim(from: 0, to: drawn ? 1 : 0)
                .stroke(ink, style: StrokeStyle(lineWidth: lane.kind.large ? 2.5 : 2, lineCap: .round, lineJoin: .round))
            GeometryReader { proxy in
                ForEach(lane.lone.indices, id: \.self) { index in
                    Circle().fill(ink).frame(width: 3, height: 3)
                        .position(x: proxy.size.width * lane.lone[index].x, y: proxy.size.height * lane.lone[index].y)
                }
                if lane.kind.large, let point = lane.highest {
                    Circle().fill(touched ? Theme.background : Theme.text).stroke(Theme.text, lineWidth: touched ? 2 : 0)
                        .frame(width: touched ? 7 : 9, height: touched ? 7 : 9)
                        .padding(2).background(Theme.background, in: .circle)
                        .position(x: proxy.size.width * point.x, y: proxy.size.height * point.y)
                        .opacity(drawn ? 1 : 0)
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// The rider's color for power, white and gray for the bike's two, and for the heart the zone it is in.
    private var style: AnyShapeStyle {
        switch lane.kind {
        case .power: return AnyShapeStyle(color)
        case .cadence: return AnyShapeStyle(Theme.text)
        case .resistance: return AnyShapeStyle(Theme.soft)
        case .heart:
            guard let zoneMax, Effort.validMax(zoneMax) else { return AnyShapeStyle(Theme.heart) }
            var stops: [Gradient.Stop] = []
            for zone in 1...5 {
                let from = zone == 1 ? 0 : 1 - lane.y(Double(Effort.zoneFloor(zone, maxHeart: zoneMax)))
                let to = zone == 5 ? 1 : 1 - lane.y(Double(Effort.zoneFloor(zone + 1, maxHeart: zoneMax)))
                stops.append(.init(color: Theme.zone(zone), location: min(max(from, 0), 1)))
                stops.append(.init(color: Theme.zone(zone), location: min(max(to, 0), 1)))
            }
            return AnyShapeStyle(LinearGradient(stops: stops, startPoint: .bottom, endPoint: .top))
        }
    }
}

/// A path on a field of 1 by 1, stretched over the whole space. (The gradient of a stroke covers the shape's frame, so a
/// zone's color starts at the same height as its bpm.)
private struct FieldShape: Shape {
    let path: Path
    func path(in rect: CGRect) -> Path {
        path.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width, y: rect.height))
    }
}

private struct LaneFinger: View {
    let x: CGFloat
    let y: CGFloat?
    var body: some View {
        GeometryReader { proxy in
            Rectangle().fill(Theme.text.opacity(0.55)).frame(width: 1).offset(x: proxy.size.width * x - 0.5)
            if let y {
                Circle().fill(Theme.text).frame(width: 10, height: 10)
                    .padding(2).background(Theme.background, in: .circle)
                    .position(x: proxy.size.width * x, y: proxy.size.height * y)
            }
        }
        .allowsHitTesting(false)
    }
}

/// "0:00", a few round minutes, and the ride's length.
private struct TimeAxis: View {
    let total: Double
    var body: some View {
        let step = [5, 10, 15, 20, 30, 60, 120].map { Double($0 * 60) }.first { total / $0 <= 4.5 } ?? total
        let marks = [0] + stride(from: step, to: total * 0.86, by: step) + [total]
        GeometryReader { proxy in
            ForEach(marks, id: \.self) { second in
                Text(durationText(second)).font(.caption2).foregroundStyle(Theme.secondary).fixedSize()
                    .alignmentGuide(.leading) { size in
                        second == 0 ? 0 : second == total ? size.width - proxy.size.width : size.width / 2 - proxy.size.width * second / total
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(height: 14)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityHidden(true)
    }
}

extension RideChartsSection {
    /// `-demoChartsAnchor center|bottom` (PREVIEW build only) starts the ride's page scrolled down to the charts.
    /// A number from 0 to 1 anchors that far down the page.
    static var demoAnchor: UnitPoint? {
        switch Demo.value("demoChartsAnchor") {
        case "center": return .center
        case "bottom": return .bottom
        case let value?: return Double(value).map { UnitPoint(x: 0.5, y: min(max($0, 0), 1)) }
        default: return nil
        }
    }
}
