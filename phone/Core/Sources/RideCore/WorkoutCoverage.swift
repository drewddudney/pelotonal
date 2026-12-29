import Foundation

/// Both Health exporters add up the overlap with each workout, stopping at half the machine session.
struct WorkoutCoverage {
    private let workouts: [DateInterval]
    private let latestEnds: [Date]

    init(_ intervals: [DateInterval], checks: Int) {
        // For just a few new sessions a direct scan costs less than sorting Health's history.
        guard checks >= 8 else {
            workouts = intervals
            latestEnds = []
            return
        }
        workouts = intervals.sorted { $0.start < $1.start }
        // A long workout may contain several shorter ones. Its end must stay visible to later searches.
        var latest = Date.distantPast
        latestEnds = workouts.map {
            latest = max(latest, $0.end)
            return latest
        }
    }

    private func firstPossibleOverlap(after start: Date) -> Int {
        var low = 0, high = latestEnds.count
        while low < high {
            let mid = (low + high) / 2
            if latestEnds[mid] <= start { low = mid + 1 }
            else { high = mid }
        }
        return low
    }

    func coversHalf(of span: DateInterval, including accepted: [DateInterval] = []) -> Bool {
        let threshold = span.duration / 2
        var covered = 0.0
        for workout in workouts[firstPossibleOverlap(after: span.start)...] {
            if !latestEnds.isEmpty && workout.start >= span.end { break }
            guard workout.end > span.start && workout.start < span.end else { continue }
            covered += span.intersection(with: workout)?.duration ?? 0
            if covered >= threshold { return true }
        }
        for workout in accepted {
            covered += span.intersection(with: workout)?.duration ?? 0
            if covered >= threshold { return true }
        }
        return false
    }
}
