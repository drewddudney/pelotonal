import Foundation

/// One month's race. Points come from the time in each heart rate zone, and a household of two adds what its weekly
/// challenges paid. Everybody sees the same hundredths that decide it.
public struct RaceMonth: Equatable, Identifiable, Sendable {
    public struct Score: Equatable, Sendable {
        public let person: Person
        /// From riding, in hundredths of a point.
        public let riding: Int64
        /// From challenges.
        public let bonus: Int64
        public var total: Int64 { riding + bonus }
    }

    public let start: Date
    public let isOver: Bool
    /// The best first. People with the same total keep the household's order.
    public let scores: [Score]
    /// The prize for this month, or 0.
    public let prize: Int
    public var id: Date { start }

    public var leaders: [Person] {
        guard let best = scores.first?.total, best > 0 else { return [] }
        return scores.filter { $0.total == best }.map(\.person)
    }
    /// How far the first is ahead of the second.
    public var margin: Int64 { scores.count < 2 ? 0 : scores[0].total - scores[1].total }
    public func score(_ key: String) -> Score? { scores.first { $0.person.key == key } }
    /// Leaders share a prize.
    public func won(_ key: String) -> Int { isOver && leaders.contains { $0.key == key } ? prize / leaders.count : 0 }

    /// Where one person stands, in a sentence.
    public func standing(of key: String) -> String {
        guard let first = leaders.first, let mine = score(key) else { return "No points yet. Ride with a heart rate sensor to score." }
        let me = leaders.contains { $0.key == key }
        if scores.count == 1 { return "\(ZonePoints.text(mine.total)) points this month." }
        if leaders.count > 1 { return me ? "You share first place." : "You’re \(ZonePoints.text(scores[0].total - mine.total)) points behind the leaders." }
        return me ? "You lead by \(ZonePoints.text(margin)) points."
                  : "You’re \(ZonePoints.text(scores[0].total - mine.total)) points behind \(first.name)."
    }
}

/// The race now and every month before it, back to the first ride.
public struct Race: Equatable, Sendable {
    public let current: RaceMonth
    /// Newest first.
    public let past: [RaceMonth]

    public init(_ book: RideBook, people: [Person], now: Date) {
        let calendar = book.calendar
        let challenges = Challenges(book, people: people)
        var byMonth: [Date: [String: Int64]] = [:]
        for month in DatedGroup.by(calendar.month(of:), book.rides.filter { $0.completedAt <= now }, date: \.completedAt) {
            for ride in month.items { byMonth[month.start, default: [:]][ride.rider, default: 0] += ride.points }
        }
        // What a finished challenge pays belongs to the month it was earned in.
        for reward in challenges?.rewards(until: now) ?? [] {
            byMonth[calendar.month(of: reward.at).start, default: [:]]["+" + reward.person, default: 0] += reward.points
        }
        func month(_ start: Date) -> RaceMonth {
            let points = byMonth[start] ?? [:]
            let scores = people.map { RaceMonth.Score(person: $0, riding: points[$0.key] ?? 0, bonus: points["+" + $0.key] ?? 0) }
            let order = scores.enumerated().sorted { ($1.element.total, $0.offset) < ($0.element.total, $1.offset) }.map(\.element)
            return RaceMonth(start: start, isOver: calendar.adding(1, .month, to: start) <= now, scores: order, prize: book.prize(for: start))
        }
        let this = calendar.month(of: now).start
        current = month(this)
        var past: [RaceMonth] = []
        if let first = book.rides.last.map({ calendar.month(of: $0.completedAt).start }) {
            var start = calendar.adding(-1, .month, to: this)
            while start >= first {
                past.append(month(start))
                start = calendar.adding(-1, .month, to: start)
            }
        }
        self.past = past
    }

    /// Dollars won in finished months.
    public func won(_ key: String) -> Int { past.reduce(0) { $0 + $1.won(key) } }
}
