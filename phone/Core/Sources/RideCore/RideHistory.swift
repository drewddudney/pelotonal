import Foundation

/// A bike ride from the household iCloud backup, or a workout the paired watch recorded.
public enum RideEntry: Identifiable, Sendable {
    case bike(HouseholdRide)
    case watch(RideRecord)

    public var id: String {
        switch self {
        case .bike(let ride): return "bike-\(ride.id)"
        case .watch(let record): return "watch-\(record.id.uuidString)"
        }
    }
    /// When the ride finished, for ordering and grouping.
    public var date: Date? {
        switch self {
        case .bike(let ride): return ride.completedAt
        case .watch(let record): return record.started.addingTimeInterval(max(0, record.duration))
        }
    }
    public var title: String {
        switch self {
        case .bike(let ride): return ride.title
        case .watch(let record): return record.title
        }
    }
    public var isWatch: Bool { if case .watch = self { return true } else { return false } }
    public var rider: Rider {
        switch self {
        case .bike(let ride): return ride.rider
        case .watch(let record): return record.rider
        }
    }

    fileprivate func searchText(month: String) -> String {
        let day = date?.formatted(.dateTime.weekday(.wide).month(.wide).day()) ?? ""
        // A ride is found by the name it shows and by the one the bike saved.
        var words = [title, rider.name, isWatch ? "Apple Watch workout" : "bike ride", month, day]
        if case .bike(let ride) = self, ride.shownTitle != ride.title { words.append(ride.shownTitle) }
        return words.joined(separator: " ")
    }
}

/// One profile's History screen. The date strings used only by search are built on the first query.
public final class RideHistory {
    public struct Month: Identifiable {
        public let start: Date?
        public fileprivate(set) var entries: [RideEntry]
        public var id: Date { start ?? .distantPast }
        public var title: String {
            start?.formatted(Date.FormatStyle(timeZone: HomeTime.zone).month(.wide).year()) ?? "Date not recorded"
        }

        public var meters: Double {
            entries.reduce(0) { sum, entry in
                guard case .bike(let ride) = entry, ride.hasMeasuredDistance else { return sum }
                return sum + ride.distanceMeters
            }
        }
    }

    public let rider: Rider
    private let months: [Month]
    private lazy var searchable = months.map { month in
        let name = month.start == nil ? "" : month.title
        return month.entries.map { $0.searchText(month: name) }
    }

    public init(rides: [HouseholdRide], records: [RideRecord], rider: Rider) {
        self.rider = rider
        var seen = Set<String>()
        var entries: [RideEntry] = []
        for ride in rides where ride.rider == rider && seen.insert(ride.id).inserted {
            entries.append(.bike(ride))
        }
        for record in records where record.rider == rider { entries.append(.watch(record)) }
        entries.sort { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }

        // Sorted rides stay in the same month at home until they cross its first midnight.
        var groups: [Month] = []
        for entry in entries {
            if let last = groups.indices.last, (entry.date ?? .distantPast) >= groups[last].id {
                groups[last].entries.append(entry)
            } else {
                groups.append(Month(start: entry.date.map(Prize.monthStart(containing:)), entries: [entry]))
            }
        }
        months = groups
    }

    public func groups(matching query: String) -> [Month] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return months }
        return zip(months, searchable).compactMap { month, labels in
            let matches = month.entries.indices.compactMap { index in
                labels[index].localizedCaseInsensitiveContains(text) ? month.entries[index] : nil
            }
            return matches.isEmpty ? nil : Month(start: month.start, entries: matches)
        }
    }
}

public extension RideRecord {
    /// A watch can send one finished workout, then the same workout in a full sync.
    /// Later copies replace earlier fields, preserving the order of workouts with equal start times.
    static func merging(_ incoming: [RideRecord], into saved: [RideRecord]) -> [RideRecord] {
        var positions: [UUID: Int] = [:]
        var merged: [RideRecord] = []
        positions.reserveCapacity(saved.count)
        merged.reserveCapacity(saved.count)
        for batch in [saved, incoming] {
            for record in batch {
                if let index = positions[record.id] {
                    merged[index] = record
                } else {
                    positions[record.id] = merged.count
                    merged.append(record)
                }
            }
        }
        merged.sort { $0.started > $1.started }
        return merged
    }
}
