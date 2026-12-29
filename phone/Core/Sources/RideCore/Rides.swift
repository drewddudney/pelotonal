import Foundation

public struct RideCue: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var second: Int
    public var resistance: Int
    public var note: String
    public init(id: UUID = UUID(), second: Int, resistance: Int, note: String = "") {
        self.id = id; self.second = second; self.resistance = resistance; self.note = note
    }
}

public struct RidePlan: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var duration: Int
    public var classURL: String?
    public var cues: [RideCue]
    public init(id: UUID = UUID(), title: String, duration: Int, classURL: String? = nil, cues: [RideCue]) {
        self.id = id; self.title = title; self.duration = duration; self.classURL = classURL; self.cues = cues
    }
    private static let durations = 30...10_800
    private static let cueCounts = 1...500

    /// Shortening the class must leave every existing cue on its clock. It stops at a whole minute, unless an imported
    /// class is shorter already.
    public var validDurations: ClosedRange<Int> {
        let last = cues.map(\.second).max() ?? 0
        let end = Self.durations.upperBound
        let least = max(Self.durations.lowerBound, min(last, end - 1) + 1)
        return min(max(duration, least), (least + 59) / 60 * 60)...end
    }

    /// Prefer one minute after the last cue. If the final second is taken, use the last
    /// free second and keep the resistance already in effect there, even during an unsorted edit.
    public var suggestedCue: (second: Int, resistance: Int)? {
        guard Self.durations.contains(duration), cues.count < Self.cueCounts.upperBound else { return nil }
        let times = Set(cues.map(\.second))
        let last = min(times.max() ?? 0, duration - 1)
        let preferred = times.contains(0) ? min(last + 60, duration - 1) : 0
        guard let second = stride(from: preferred, through: 0, by: -1).first(where: { !times.contains($0) }) else { return nil }
        let previous = cues.filter { $0.second < second }.max { $0.second < $1.second }
        return (second, previous?.resistance ?? cues.min { $0.second < $1.second }?.resistance ?? 25)
    }

    public func validated() throws -> RidePlan {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.count <= 120 else {
            throw PlanError.invalid("Give the class a title of 1–120 characters.")
        }
        guard Self.durations.contains(duration), Self.cueCounts.contains(cues.count) else {
            throw PlanError.invalid("Use a duration of 30 seconds to 3 hours and 1–500 cues.")
        }
        let ordered = cues.sorted { $0.second < $1.second }
        guard ordered.first?.second == 0 else { throw PlanError.invalid("Add a cue at the beginning, 0 seconds.") }
        guard Set(ordered.map(\.second)).count == ordered.count,
              Set(ordered.map(\.id)).count == ordered.count else {
            throw PlanError.invalid("Each cue needs its own time and identifier.")
        }
        for cue in ordered {
            guard (0..<duration).contains(cue.second), (0...100).contains(cue.resistance), cue.note.count <= 300 else {
                throw PlanError.invalid("Cue times must fall within the class; resistance must be 0–100.")
            }
        }
        if let classURL, !classURL.isEmpty {
            guard let url = URL(string: classURL), url.scheme == "https", url.host?.isEmpty == false,
                  url.user == nil, url.password == nil else {
                throw PlanError.invalid("Use an HTTPS class link.")
            }
        }
        var result = self; result.cues = ordered
        if result.classURL?.isEmpty == true { result.classURL = nil }
        return result
    }
    public func cue(at elapsed: TimeInterval) -> RideCue? {
        guard elapsed >= 0, elapsed < Double(duration) else { return nil }
        return cues.last { Double($0.second) <= elapsed }
    }
}

public enum PlanError: LocalizedError {
    case invalid(String)
    public var errorDescription: String? { if case let .invalid(message) = self { return message }; return nil }
}

public struct RideClock {
    private var anchor: Date?
    private var accumulated: TimeInterval = 0
    public init() {}
    public var running: Bool { anchor != nil }
    public func elapsed(at date: Date) -> TimeInterval { accumulated + max(0, anchor.map { date.timeIntervalSince($0) } ?? 0) }
    public mutating func resume(at date: Date) { if anchor == nil { anchor = date } }
    public mutating func pause(at date: Date) { accumulated = elapsed(at: date); anchor = nil }
    public mutating func seek(to second: TimeInterval, at date: Date) {
        accumulated = max(0, second); if anchor != nil { anchor = date }
    }
}

public struct RideRecord: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var rider: Rider
    public var started: Date
    public var duration: Double
    public var title: String
    public var activeCalories: Double?
    public var averageWatts: Double?
    public var healthSaved: Bool
    public init(id: UUID = UUID(), rider: Rider, started: Date, duration: Double,
                title: String, activeCalories: Double?, averageWatts: Double?, healthSaved: Bool) {
        self.id = id; self.rider = rider; self.started = started; self.duration = duration
        self.title = title; self.activeCalories = activeCalories; self.averageWatts = averageWatts; self.healthSaved = healthSaved
    }
}

public struct WatchSnapshot: Codable, Sendable {
    public var rider: Rider
    public var state: String
    public var elapsed: Double
    public var heartRate: Double?
    public var activeCalories: Double?
    public var bike: BikeReading
    public var timestamp: Date
    /// What the watch is recording: nil for a ride (older watches send nothing), "tonal" for strength on the Tonal.
    public var activity: String?
    /// A recent frame from a previous ride cannot confirm a new launch.
    public var bikeSession: UInt32?
    /// Send the current zone, never the wearer's birth date or max heart
    /// setting. Older Watches omit it and can use the last known bike zone.
    private var watchZone: Int?
    public init(rider: Rider, state: String, elapsed: Double, heartRate: Double?,
                activeCalories: Double?, bike: BikeReading, timestamp: Date, activity: String? = nil,
                maxHeart: Int? = nil, bikeSession: UInt32? = nil) {
        self.rider = rider; self.state = state; self.elapsed = elapsed; self.heartRate = heartRate
        self.activeCalories = activeCalories; self.bike = bike; self.timestamp = timestamp; self.activity = activity
        self.bikeSession = bikeSession
        if activity != Self.tonalActivity, let heartRate, let maxHeart {
            let current = Effort.zone(bpm: heartRate, maxHeart: maxHeart)
            if current > 0 { watchZone = current }
        }
    }

    public func ridingZone(fallbackMax: Int? = nil) -> Int? {
        guard activity != Self.tonalActivity, let heartRate, Effort.validHeart(heartRate) else { return nil }
        if let watchZone, (1...5).contains(watchZone) { return watchZone }
        guard let fallbackMax else { return nil }
        let zone = Effort.zone(bpm: heartRate, maxHeart: fallbackMax)
        return zone > 0 ? zone : nil
    }

    public static let tonalActivity = "tonal"
}
