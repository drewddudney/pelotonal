import Foundation
import CloudKit
import WidgetKit
import RideCore

struct RaceEntry: TimelineEntry {
    let date: Date
    /// Nil until the app has run once on this device.
    let snapshot: WidgetSnapshot?
    var relevance: TimelineEntryRelevance?

    var race: WidgetSnapshot.Race? { snapshot?.race(at: date) }

    init(date: Date, snapshot: WidgetSnapshot?) {
        self.date = date
        self.snapshot = snapshot
        // Smart Stacks: bring the race forward when it's close or the month is ending.
        if let race = snapshot?.race(at: date), !race.empty {
            let close = race.close
            relevance = TimelineEntryRelevance(score: race.daysLeft <= 2 ? (close ? 80 : 60) : close ? 40 : 10)
        }
    }
}

/// Reads the snapshot the apps write. Where the rides are in the build's own iCloud container and it's more than 15 minutes
/// old, tries a quick fetch first (iPhone only: on the watch the app refreshes it, WeekReader, so a complication never
/// waits on iCloud). Reloads every 30 minutes, plus an entry at the home's midnight so "days left" ticks over on time.
struct RaceProvider: TimelineProvider {
    static let reloadInterval: TimeInterval = 30 * 60

    func placeholder(in context: Context) -> RaceEntry {
        RaceEntry(date: Date(), snapshot: .sample())
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (RaceEntry) -> Void) {
        let now = Date()
        completion(RaceEntry(date: now, snapshot: WidgetSnapshot.loadHome() ?? (context.isPreview ? .sample(now: now) : nil)))
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<RaceEntry>) -> Void) {
        Task {
            let now = Date()
            var snapshot = WidgetSnapshot.loadHome()
            #if !os(watchOS)
            if let stored = snapshot, stored.legacySource == true, stored.me.isSeeded, AppBuild.cloudContainer != nil, stored.isStale(at: now) {
                if let fresh = await RaceFetch.refresh(stored, now: now), WidgetSnapshot.load() == stored {
                    fresh.saveIfNewer()
                }
                snapshot = WidgetSnapshot.loadHome()
            }
            #endif
            let reload = now.addingTimeInterval(Self.reloadInterval)
            var dates = [now]
            let midnight = WidgetSnapshot.nextMidnight(after: now)
            if midnight < reload { dates.append(midnight) }
            completion(Timeline(entries: dates.map { RaceEntry(date: $0, snapshot: snapshot) }, policy: .after(reload)))
        }
    }
}

/// The widget's own quick look at the bike's backup in the build's own iCloud container: Ride records since the start of this month
/// (or this week, or the snapshot's month, whichever is earliest), from the public database, parsed by
/// HouseholdCloud so the fields match the apps.
enum RaceFetch {
    static let timeout: TimeInterval = 8

    static func refresh(_ snapshot: WidgetSnapshot, now: Date) async -> WidgetSnapshot? {
        // The first challenge week can begin before the month. Its targets need the four weeks before that.
        let first = min(Prize.monthStart(containing: now), snapshot.monthStart)
        let since = WidgetSnapshot.weekStart(containing: first).addingTimeInterval(-29 * 86_400)
        async let shared = withTimeout(timeout, { try await moveMonths() })
        guard let rides = await withTimeout(timeout, { try await rides(since: since) }), let move = await shared else { return nil }
        return snapshot.refreshed(with: rides, move: move, since: since, updated: Date(), now: now)
    }

    private static var quick: CKOperation.Configuration {
        let configuration = CKOperation.Configuration()
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.qualityOfService = .userInitiated
        return configuration
    }

    @MainActor
    static func moveMonths() async throws -> [MoveMonths.Total] {
        guard let database = HouseholdCloud.database else { return [] }
        return try await database.configuredWith(configuration: quick) { try await HouseholdCloud.fetchMoveMonths($0) }
    }

    @MainActor
    static func rides(since: Date) async throws -> [HouseholdRide] {
        guard let database = HouseholdCloud.database else { return [] }
        let fetched = try await database.configuredWith(configuration: quick) { db in
            do {
                return try await HouseholdCloud.fetchRides(db, since: since, pageLimit: 10)
            } catch let error as CKError where error.code == .invalidArguments {
                // completedAt isn't queryable in this container's schema: list rides the way the app does.
                return try await HouseholdCloud.fetchRides(db, pageLimit: 10)
            }
        }
        return fetched.filter { ($0.completedAt ?? .distantPast) >= since }
    }

    /// Runs `work`, giving up (nil) after `seconds` even if the work doesn't respond to cancellation.
    static func withTimeout<T: Sendable>(_ seconds: TimeInterval, _ work: @escaping @Sendable () async throws -> T) async -> T? {
        await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let once = Once()
            let worker = Task {
                let value = try? await work()
                if once.claim() { continuation.resume(returning: value) }
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                if once.claim() { worker.cancel(); continuation.resume(returning: nil) }
            }
        }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }
}
