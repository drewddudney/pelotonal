import Foundation

// MARK: - Ride trace v1 (the bike's per-moment readings for post-ride charts)
//
// Shared contract with the bike's RideTrace.java: raw DEFLATE (no zlib or gzip header) of UTF-8 JSON
// `{"v":1,"step":5,"n":540,"durationMs":…,"w":[…],"wMax":[…],"rpm":[…],"res":[…],"hr":[…],"marks":[…],"zoneMax":185,"zoneMs":[…]}`.
// Channel arrays hold integer deltas or null; null is a missing reading and is never shown as 0 or filled in.

/// One ride's readings over ride time (pauses excluded), one point per `step` seconds.
/// Every channel has exactly `count` entries; nil is a moment the bike didn't measure.
public struct RideTrace: Equatable, Sendable {
    /// The trace's channels, by their JSON keys.
    public enum Channel: String, CaseIterable, Sendable {
        /// Average power in the point, whole watts.
        case power = "w"
        /// Highest power reading in the point, whole watts.
        case powerMax = "wMax"
        /// Average cadence, whole rpm.
        case cadence = "rpm"
        /// Average resistance the bike reported, 0–100.
        case resistance = "res"
        /// Average heart rate from fresh readings, whole bpm.
        case heart = "hr"
    }

    /// Something that happened during the ride, at a whole ride second.
    public struct Mark: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// A new part of the ride started (free ride, a class, watching something…).
            case segment(mode: String, title: String)
            /// The rider paused here for `seconds` of wall-clock time (ride time doesn't advance).
            case pause(seconds: Int)
        }
        public var second: Int
        public var kind: Kind
        public init(second: Int, kind: Kind) { self.second = second; self.kind = kind }
    }

    /// A stretch of ride time between two segment marks (or the ride's end).
    public struct Segment: Equatable, Sendable {
        public var start: Double
        public var end: Double
        public var mode: String
        public var title: String
    }

    /// A present reading at one point, for drawing a line.
    public struct Point: Equatable, Sendable {
        public var index: Int
        /// Ride seconds at the middle of the point.
        public var second: Double
        public var value: Int
    }

    /// Average, highest and lowest of the points that have a reading.
    public struct Stats: Equatable, Sendable {
        public var average: Double
        public var maximum: Int
        public var minimum: Int
        /// How many points had a reading.
        public var points: Int
        public init(average: Double, maximum: Int, minimum: Int, points: Int) {
            self.average = average; self.maximum = maximum; self.minimum = minimum; self.points = points
        }
    }

    /// Seconds of ride time per point (at least 1).
    public var step: Int
    /// Number of points; point i covers ride seconds [i*step, (i+1)*step).
    public var count: Int
    /// Ride time in ms (the ride's own durationMs).
    public var durationMs: Int64
    public var power: [Int?]
    public var powerMax: [Int?]
    public var cadence: [Int?]
    public var resistance: [Int?]
    public var heart: [Int?]
    /// Segment and pause marks, ordered by second.
    public var marks: [Mark]
    /// The rider's max heart rate used for zones, when set.
    public var zoneMax: Int?
    /// ms in heart zones 1–5 from the ride's own summary, when it had zones (always 5 entries).
    public var zoneMs: [Int64]?

    /// Channels shorter than `count` are padded with missing readings; longer ones are cut to `count`.
    public init(step: Int, count: Int, durationMs: Int64, power: [Int?] = [], powerMax: [Int?] = [], cadence: [Int?] = [],
                resistance: [Int?] = [], heart: [Int?] = [], marks: [Mark] = [], zoneMax: Int? = nil, zoneMs: [Int64]? = nil) {
        let n = max(0, count)
        func fit(_ values: [Int?]) -> [Int?] {
            values.count >= n ? Array(values.prefix(n)) : values + Array(repeating: nil, count: n - values.count)
        }
        self.step = max(1, step); self.count = n; self.durationMs = max(0, durationMs)
        self.power = fit(power); self.powerMax = fit(powerMax); self.cadence = fit(cadence)
        self.resistance = fit(resistance); self.heart = fit(heart)
        self.marks = marks.enumerated().sorted { ($0.element.second, $0.offset) < ($1.element.second, $1.offset) }.map(\.element)
        self.zoneMax = zoneMax
        self.zoneMs = zoneMs.flatMap { $0.count == 5 ? $0 : nil }
    }

    public subscript(_ channel: Channel) -> [Int?] {
        switch channel {
        case .power: return power
        case .powerMax: return powerMax
        case .cadence: return cadence
        case .resistance: return resistance
        case .heart: return heart
        }
    }

    /// Ride time in seconds.
    public var duration: Double { Double(durationMs) / 1000 }
    /// Ride seconds at the middle of point `index`, never past the end of the ride.
    public func second(at index: Int) -> Double {
        let mid = (Double(index) + 0.5) * Double(step)
        return durationMs > 0 ? min(mid, duration) : mid
    }
    /// The point covering ride second `second`, or nil outside the ride.
    public func index(at second: Double) -> Int? {
        guard count > 0, second.isFinite, second >= 0 else { return nil }
        let i = Int(second / Double(step))
        return i < count ? i : (second <= duration ? count - 1 : nil)
    }
    /// The reading at a ride second; nil when the bike didn't measure that moment.
    public func value(_ channel: Channel, at second: Double) -> Int? {
        index(at: second).flatMap { self[channel][$0] }
    }

    /// Whether the channel has at least one reading.
    public func has(_ channel: Channel) -> Bool { self[channel].contains { $0 != nil } }

    /// Runs of consecutive readings; a missing point ends a run, so lines break at gaps instead of dropping to 0.
    public func runs(_ channel: Channel) -> [[Point]] {
        var out: [[Point]] = [], run: [Point] = []
        for (i, value) in self[channel].enumerated() {
            if let value { run.append(Point(index: i, second: second(at: i), value: value)) }
            else if !run.isEmpty { out.append(run); run = [] }
        }
        if !run.isEmpty { out.append(run) }
        return out
    }

    /// Mean (unrounded), max and min of the channel's points with a reading; nil when the channel is missing.
    public func stats(_ channel: Channel) -> Stats? {
        var total = 0, count = 0
        var low = Int.max, high = Int.min
        for case let value? in self[channel] {
            low = min(low, value)
            high = max(high, value)
            total += value
            count += 1
        }
        guard count > 0 else { return nil }
        return Stats(average: Double(total) / Double(count), maximum: high, minimum: low, points: count)
    }

    /// A channel's fixed chart data. Selection reads the trace directly without rebuilding its lines.
    public struct Plot: Sendable {
        public let runs: [[Point]]
        public let stats: Stats?
        public let peak: Int?
    }

    public func plot(_ channel: Channel) -> Plot {
        let summary = stats(channel)
        let peak = channel == .power ? stats(.powerMax)?.maximum ?? summary?.maximum : summary?.maximum
        return Plot(runs: runs(channel), stats: summary, peak: peak)
    }

    /// The ride's highest power: the per-point highs (`wMax`) when the bike sent them, else the averages.
    public var peakPower: Int? { stats(.powerMax)?.maximum ?? stats(.power)?.maximum }

    /// Segment marks as spans of ride time, each running to the next segment mark or the end of the ride.
    public var segments: [Segment] {
        let starts = marks.compactMap { mark -> (Int, String, String)? in
            if case .segment(let mode, let title) = mark.kind { return (mark.second, mode, title) }
            return nil
        }
        let end = durationMs > 0 ? duration : Double(count * step)
        return starts.enumerated().compactMap { i, s in
            let from = Swift.min(Double(s.0), end)
            let to = i + 1 < starts.count ? Swift.min(Double(starts[i + 1].0), end) : end
            return to > from ? Segment(start: from, end: to, mode: s.1, title: s.2) : nil
        }
    }

    /// Pause marks: where in ride time, and for how long (wall-clock seconds).
    public var pauses: [(second: Int, seconds: Int)] {
        marks.compactMap { mark in
            if case .pause(let d) = mark.kind { return (mark.second, d) }
            return nil
        }
    }

    // MARK: Heart zones and effort

    /// Zone 1–5 for a heart reading and max heart rate (the bike's Effort rules), or 0 when either is unusable.
    public static func zone(bpm: Int, max: Int) -> Int { Effort.zone(bpm: Double(bpm), maxHeart: max) }

    /// ms in heart zones 1–5: the ride's own `zoneMs` when present; otherwise, with a usable `zoneMax`, from the heart
    /// points (each adds `step` seconds, capped at the end of the ride). nil when there's no heart rate or max heart rate.
    public var timeInZones: [Int64]? {
        if let zoneMs { return zoneMs }
        guard let zoneMax, Effort.validMax(zoneMax), has(.heart) else { return nil }
        var out = [Int64](repeating: 0, count: 5)
        let stepMs = Int64(step) * 1000
        for (i, bpm) in heart.enumerated() {
            guard let bpm else { continue }
            let zone = Self.zone(bpm: bpm, max: zoneMax)
            guard zone > 0 else { continue }
            out[zone - 1] += Swift.max(0, Swift.min(stepMs, durationMs - Int64(i) * stepMs))
        }
        return out
    }

    /// Effort score: minutes in each zone × 0.2 × zone number, summed. nil when time in zones is missing.
    public var effortScore: Double? { timeInZones.map(Self.effortScore(zoneMs:)) }

    public static func effortScore(zoneMs: [Int64]) -> Double {
        zoneMs.prefix(5).enumerated().reduce(0) { sum, z in sum + Double(z.element) / 60_000 * 0.2 * Double(z.offset + 1) }
    }

    /// One decimal, as both apps show it ("27.4").
    /// Rounds half up from the shortest decimal form, like the bike's `String.format("%.1f")`, so both show the same digit.
    public static func effortText(_ score: Double) -> String {
        guard score.isFinite else { return "—" }
        guard var exact = Decimal(string: "\(score)") else { return String(format: "%.1f", score) }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &exact, 1, score < 0 ? .down : .plain)
        return String(format: "%.1f", NSDecimalNumber(decimal: rounded).doubleValue)
    }
}

// MARK: - Codec

/// Reads and writes the bike's ride-trace bytes.
public enum TraceCodec {
    public static let version = 1
    /// Generous ceilings so a damaged trace can't ask for unbounded memory: 24 h at 1 s per point.
    static let maximumPoints = 86_400

    public enum Failure: Error, Equatable, Sendable {
        /// The bytes weren't raw DEFLATE.
        case notCompressed
        /// The inflated bytes weren't a JSON object.
        case notJSON
        /// A format version this build doesn't read (nil when "v" is missing).
        case unsupportedVersion(Int?)
        /// A required field is missing or out of range.
        case invalid(String)
    }

    /// Raw DEFLATE → JSON → trace.
    public static func decode(_ data: Data) throws -> RideTrace {
        guard !data.isEmpty, let json = try? (data as NSData).decompressed(using: .zlib) as Data else { throw Failure.notCompressed }
        return try decodeJSON(json)
    }

    /// The trace JSON (already inflated). Unknown keys are ignored.
    public static func decodeJSON(_ json: Data) throws -> RideTrace {
        guard let object = try? JSONSerialization.jsonObject(with: json), let root = object as? [String: Any] else { throw Failure.notJSON }
        let v = integer(root["v"])
        guard v == version else { throw Failure.unsupportedVersion(v) }
        guard let step = integer(root["step"]), step >= 1, step <= 3600 else { throw Failure.invalid("step") }
        guard let n = integer(root["n"]), n >= 0, n <= maximumPoints else { throw Failure.invalid("n") }
        let durationMs = integer(root["durationMs"]).map(Int64.init) ?? Int64(n * step) * 1000
        guard durationMs >= 0 else { throw Failure.invalid("durationMs") }
        func channel(_ c: RideTrace.Channel) -> [Int?] { undelta(root[c.rawValue], count: n) }
        let zoneMs: [Int64]? = (root["zoneMs"] as? [Any]).flatMap { list in
            let values = list.compactMap(integer)
            return values.count == 5 && list.count == 5 && values.allSatisfy({ $0 >= 0 }) ? values.map(Int64.init) : nil
        }
        return RideTrace(step: step, count: n, durationMs: durationMs,
                         power: channel(.power), powerMax: channel(.powerMax), cadence: channel(.cadence),
                         resistance: channel(.resistance), heart: channel(.heart),
                         marks: marks(root["marks"]), zoneMax: integer(root["zoneMax"]), zoneMs: zoneMs)
    }

    /// Trace → JSON → raw DEFLATE (for tests and previews; the bike writes the real ones).
    public static func encode(_ trace: RideTrace) throws -> Data {
        let json = try encodeJSON(trace)
        return try (json as NSData).compressed(using: .zlib) as Data
    }

    /// The trace as v1 JSON, channels delta-coded; channels with no readings are left out.
    public static func encodeJSON(_ trace: RideTrace) throws -> Data {
        var root: [String: Any] = ["v": version, "step": trace.step, "n": trace.count, "durationMs": trace.durationMs]
        for c in RideTrace.Channel.allCases where trace.has(c) {
            root[c.rawValue] = deltas(trace[c]).map { $0.map { $0 as Any } ?? NSNull() }
        }
        if !trace.marks.isEmpty {
            root["marks"] = trace.marks.map { mark -> [String: Any] in
                switch mark.kind {
                case .segment(let mode, let title): return ["t": mark.second, "k": "segment", "mode": mode, "title": title]
                case .pause(let d): return ["t": mark.second, "k": "pause", "d": d]
                }
            }
        }
        if let zoneMax = trace.zoneMax { root["zoneMax"] = zoneMax }
        if let zoneMs = trace.zoneMs { root["zoneMs"] = zoneMs }
        return try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    }

    /// Absolute values → deltas from the previous present value (nil stays nil). Trailing missing points are dropped.
    public static func deltas(_ values: [Int?]) -> [Int?] {
        var prev = 0
        var out = values.map { value -> Int? in
            guard let value else { return nil }
            defer { prev = value }
            return value - prev
        }
        while let last = out.last, last == nil { out.removeLast() }
        return out
    }

    /// Delta entries → `count` absolute values. Missing key, null or [] → all missing; a shorter array leaves the rest
    /// missing; entries past `count` are ignored; a null (or anything that isn't a whole number) is a missing reading.
    public static func undelta(_ raw: Any?, count: Int) -> [Int?] {
        var out = [Int?](repeating: nil, count: max(0, count))
        guard let entries = raw as? [Any] else { return out }
        var prev = 0
        for (i, entry) in entries.prefix(out.count).enumerated() {
            guard let delta = integer(entry) else { continue }
            let (value, overflow) = prev.addingReportingOverflow(delta)
            guard !overflow else { continue }
            out[i] = value; prev = value
        }
        return out
    }

    /// A JSON whole number (not a bool, not fractional); nil otherwise.
    static func integer(_ any: Any?) -> Int? {
        guard let number = any as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let d = number.doubleValue
        guard d.isFinite, d == d.rounded(), abs(d) < 9.0e15 else { return nil }
        return number.intValue
    }

    static func marks(_ raw: Any?) -> [RideTrace.Mark] {
        guard let list = raw as? [Any] else { return [] }
        return list.compactMap { item in
            guard let mark = item as? [String: Any], let t = integer(mark["t"]), t >= 0, let k = mark["k"] as? String else { return nil }
            switch k {
            case "segment":
                return RideTrace.Mark(second: t, kind: .segment(mode: mark["mode"] as? String ?? "", title: mark["title"] as? String ?? ""))
            case "pause":
                return RideTrace.Mark(second: t, kind: .pause(seconds: max(0, integer(mark["d"]) ?? 0)))
            default:
                return nil // Unknown kinds are for newer builds.
            }
        }
    }
}

// MARK: - Last ride like this

/// This ride against the rider's most recent comparable ride: output, average power and (when both had it) heart rate.
public struct RideComparison: Equatable, Sendable {
    public var previous: HouseholdRide
    /// kJ of output, this ride minus the previous one, rounded like the bike (Java Math.round).
    public var outputKJ: Int
    /// Average watts difference, rounded like the bike.
    public var averageWatts: Int?
    /// Average bpm difference; nil unless both rides heard heart rate.
    public var averageHeart: Int?

    /// The most recent earlier ride by the same rider with measured work that's "like" this one:
    /// (1) the same class (classUrl); else (2) the same mode and title at 0.5–2× the duration;
    /// else (3) the same mode within ±25% of the duration. nil when none qualifies.
    public static func lastRideLike(_ ride: HouseholdRide, in rides: [HouseholdRide]) -> HouseholdRide? {
        guard let at = ride.completedAt else { return nil }
        let url = ride.classURL?.trimmingCharacters(in: .whitespaces) ?? ""
        let length = Double(ride.durationMs)
        var best: HouseholdRide?
        var bestPriority = 0

        for other in rides {
            guard other.rider == ride.rider, other.id != ride.id, other.hasMeasuredWork,
                  let finished = other.completedAt, finished < at else { continue }

            let duration = Double(other.durationMs)
            let priority: Int
            if !url.isEmpty && other.classURL?.trimmingCharacters(in: .whitespaces) == url {
                priority = 3
            } else if other.mode == ride.mode && other.title == ride.title && duration >= length * 0.5 && duration <= length * 2 {
                priority = 2
            } else if other.mode == ride.mode && abs(duration - length) <= length * 0.25 {
                priority = 1
            } else {
                continue
            }
            // Keep the first input on a tie, just like a stable newest-first sort.
            if priority > bestPriority || (priority == bestPriority && finished > (best?.completedAt ?? .distantPast)) {
                best = other
                bestPriority = priority
            }
        }
        return best
    }

    /// The comparison for `ride`, when it had measured work and a ride like it exists.
    public static func make(for ride: HouseholdRide, in rides: [HouseholdRide]) -> RideComparison? {
        guard ride.hasMeasuredWork, let previous = lastRideLike(ride, in: rides) else { return nil }
        // The bike's rounding: Java Math.round of each difference.
        var watts: Int?, heart: Int?
        if let a = ride.averageWatts, let b = previous.averageWatts { watts = javaRound(a - b) }
        if let a = ride.averageHeart, let b = previous.averageHeart { heart = a - b }
        return RideComparison(previous: previous, outputKJ: javaRound((ride.workJoules - previous.workJoules) / 1000),
                              averageWatts: watts, averageHeart: heart)
    }

    /// "Compared with your last ride like this (Oct 3): +38 kJ output  ·  +6 W avg power  ·  −3 bpm avg heart rate"
    /// (the bike's text: two spaces around each dot, U+2212 for minus, "same …" for no change).
    public func line(timeZone: TimeZone = .current) -> String {
        var parts = [Self.change(outputKJ, unit: "kJ", what: "output")]
        if let averageWatts { parts.append(Self.change(averageWatts, unit: "W", what: "avg power")) }
        if let averageHeart { parts.append(Self.change(averageHeart, unit: "bpm", what: "avg heart rate")) }
        var day = ""
        if let at = previous.completedAt {
            var style = Date.FormatStyle(timeZone: timeZone).month(.abbreviated).day()
            style.locale = Locale(identifier: "en_US")
            day = " (\(at.formatted(style)))"
        }
        return "Compared with your last ride like this\(day): " + parts.joined(separator: "  ·  ")
    }

    /// "+38 kJ output", "−3 bpm avg heart rate", or "same output" for no change.
    static func change(_ delta: Int, unit: String, what: String) -> String {
        delta == 0 ? "same \(what)" : "\(delta > 0 ? "+" : "\u{2212}")\(delta.magnitude) \(unit) \(what)"
    }

    /// Java's Math.round: half up, toward positive infinity.
    static func javaRound(_ x: Double) -> Int {
        guard x.isFinite else { return 0 }
        return Int((x + 0.5).rounded(.down))
    }
}
