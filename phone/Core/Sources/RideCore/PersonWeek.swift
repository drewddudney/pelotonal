import Foundation

/// One person's week on everything they train on, Monday to Sunday. Lifts and rides come from the app's own sources, which
/// are newer and carry the race's rules; `MachineWeek` only adds the machines the app doesn't read itself.
public struct PersonWeek: Equatable, Sendable {
    public struct Entry: Hashable, Sendable {
        public let mark: WeekMark
        /// "Lift", "Ride", "Run": a dot or a ring says nothing to VoiceOver.
        public let word: String
        public init(mark: WeekMark, word: String) { self.mark = mark; self.word = word }
        public static let lift = Entry(mark: .dot, word: "Lift")
        public static let ride = Entry(mark: .ring, word: "Ride")
    }
    public struct Day: Equatable, Identifiable, Sendable {
        public let date: Date
        public var entries: [Entry]
        public var id: Date { date }
        public init(date: Date, entries: [Entry]) { self.date = date; self.entries = entries }
    }

    /// Always seven, Monday first, each its midnight in the gym's time zone.
    public let days: [Day]
    public var activeDays: Int { days.filter { !$0.entries.isEmpty }.count }

    /// `cycling` says which week it is. A `machines` answer from another week adds nothing.
    public init(lifting: LiftWeek?, cycling: RideWeek, machines: MachineWeek? = nil, zone: TimeZone = .current) {
        let calendar = LiftWeek.calendar(zone)
        let others = Dictionary((machines?.beyond().days ?? []).map { ($0.date, $0.kinds) }, uniquingKeysWith: +)
        days = (0..<7).map { offset in
            let date = calendar.date(byAdding: .day, value: offset, to: cycling.start) ?? cycling.start
            var entries: [Entry] = []
            if (lifting?.days[offset] ?? 0) > 0 { entries.append(.lift) }
            if cycling.days[offset] > 0 { entries.append(.ride) }
            for kind in others[LiftWeek.day(date, calendar)] ?? [] {
                guard let machines else { break }
                let entry = Entry(mark: machines.mark(kind), word: machines.word(kind))
                if !entries.contains(entry) { entries.append(entry) }
            }
            // The lift first, then the ride, then the rest, whoever told of them: a source that answers later moves nothing.
            let first = [Entry.lift, .ride].filter(entries.contains)
            return Day(date: date, entries: first + entries.filter { !first.contains($0) })
        }
    }
}
