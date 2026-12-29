import Foundation
import WidgetKit
import RideCore

/// What the home-screen, lock-screen and watch widgets show: the race at home from this device's point of view.
///
/// The iPhone and watch apps write it to the shared App Group whenever HouseholdCloud loads its cache or refreshes. The
/// widget extensions read it. Where the rides come from the build's own iCloud container and it's older than 15 minutes,
/// they rebuild it from a quick fetch of recent rides (`refreshed(with:since:updated:now:)`). Every number comes from RideCore's
/// Prize and RiderSummary rules, so the widgets match the apps and the bike.
struct WidgetSnapshot: Codable, Equatable, Sendable {
    static let appGroup = AppBuild.group
    static let storageKey = "widget-snapshot-v1"
    static let revocationKey = "widget-revoked-before"

    /// Old transfers can arrive after a server revokes history access. Use
    /// the phone's clock for both the snapshot and the cutoff on both devices.
    static func revokedBefore(_ scope: String) -> Date {
        UserDefaults.standard.object(forKey: revocationKey + "." + scope) as? Date ?? .distantPast
    }

    static func revoke(_ scope: String, at date: Date) {
        guard date > revokedBefore(scope) else { return }
        UserDefaults.standard.set(date, forKey: revocationKey + "." + scope)
        if let snapshot = load(), snapshot.updated <= date { clear() }
    }
    /// The WidgetKit kind of the household race widget, on iPhone and watch.
    static let widgetKind = "HouseholdRace"
    /// How old the snapshot may get before a widget looks for new rides itself.
    static let freshFor: TimeInterval = 15 * 60

    struct RecentRide: Codable, Equatable, Sendable, Identifiable {
        var id: String
        var title: String
        var completedAt: Date?
        var durationMs: Int64
        /// Nil when the bike had no measured distance for the ride.
        var meters: Double?
        var calories: Double?
        var averageHeart: Int?
    }

    /// One rider's side of the race, kept for both riders so the snapshot can follow a rider change.
    struct RiderLine: Codable, Equatable, Sendable {
        var rider: Rider
        /// This month's measured distance (Prize.current).
        var monthMeters: Double
        /// This month's heart-zone points, hundredths, in a month raced on them.
        var monthPoints: Int64? = nil
        /// This month on the red Move ring, after the rider's percentage. Nil until their iPhone has sent it.
        var monthCalories: Int64? = nil
        /// This month's total by another measure: whole calories of the rides, seconds, or rides.
        var monthTotal: Int64? = nil
        /// Countable rides this month (RiderSummary over this month's rides).
        var monthRides: Int
        /// Ride time this week, Monday to Sunday at home, as the bike counts weekly goals.
        var weekMs: Int64
        /// Countable rides this week (same rule as `weekMs`); nil in a snapshot of an older version.
        var weekRides: Int?
        var goalMinutes: Int64?
        var fundName: String
        /// Dollars won in the months that are over.
        var fundWon: Int
        var fundTarget: Int64?
        var monthsWon: Int
        /// Newest first, at most three.
        var recent: [RecentRide]

        /// The month's score in the race's own unit.
        func score(_ scoring: RaceRules.Counts) -> Double {
            switch scoring {
            case .distance: monthMeters
            case .points: Double(monthPoints ?? 0)
            case .move: Double(monthCalories ?? 0)
            case .calories, .time, .rides: Double(monthTotal ?? 0)
            }
        }
    }

    var me: Rider
    var monthStart: Date
    var weekStart: Date
    var riders: [RiderLine]
    /// This month's leader, both riders on a tie, or empty before anyone has ridden.
    var winners: [Rider]
    /// The race's rules, month by month. Nil in an older version's snapshot of the household this build came with.
    var race: RaceRules? = nil
    /// Days and months are this zone's. Nil: the build's own household's, or this device's.
    var timeZone: String? = nil
    /// An extension can refresh after midnight but before the phones send their final scores.
    var pendingMoveMonths: [Date]? = nil
    var daysLeft: Int
    /// When these rides were read.
    var updated: Date
    /// Labelled sample data for the widget gallery; never stored.
    var sample: Bool
    /// The rides are in the build's own iCloud container, where a widget can look for new ones itself.
    var legacySource: Bool? = nil

    func line(_ rider: Rider) -> RiderLine {
        riders.first { $0.rider == rider }
            ?? RiderLine(rider: rider, monthMeters: 0, monthRides: 0, weekMs: 0, goalMinutes: nil,
                         fundName: HouseholdSettings().name(for: rider), fundWon: 0, fundTarget: nil, monthsWon: 0, recent: [])
    }
    /// Small complications compare the wearer with the highest-scoring other member. Without a race there's nobody to compare with.
    var them: Rider {
        let scoring = scoring(for: monthStart)
        let racers = settings.racers(on: monthStart)
        guard racers.contains(me) else { return .unassigned }
        return riders.filter { $0.rider != me && racers.contains($0.rider) }.max { $0.score(scoring) < $1.score(scoring) }?.rider ?? .unassigned
    }
    /// The rules behind this race, without anybody's numbers.
    private var settings: HouseholdSettings {
        var settings = HouseholdSettings()
        settings.participants = riders.map(\.rider)
        settings.race = race ?? (legacySource == true ? HouseholdSeed.current?.race : nil) ?? .off
        return settings
    }
    /// What the month containing `date` is raced on here.
    func scoring(for date: Date) -> RaceRules.Counts { settings.scoring(for: date) }
    func isStale(at date: Date) -> Bool { date.timeIntervalSince(updated) > Self.freshFor }
}

// MARK: - Computing

extension WidgetSnapshot {
    /// Builds the snapshot from the rides and settings, exactly as the app computes them.
    static func make(rides: [HouseholdRide], settings: HouseholdSettings, me: Rider, updated: Date,
                     now: Date, standings: Prize.Standings) -> WidgetSnapshot {
        let month = standings.current
        let completed = standings.completed
        let won = Prize.totals(completed)
        let week = weekStart(containing: now)
        let inMonth = rides.filter { ride in ride.completedAt.map { $0 >= month.start && $0 < month.end } ?? false }
        let lines = settings.riders.map { rider in
            let riding = RideWeek(rider, rides: rides, now: now)
            return RiderLine(rider: rider,
                      monthMeters: month.scoring == .distance ? Double(month.total(rider)) * 16.09344 : month.meters[rider] ?? 0,
                      monthPoints: month.scoring == .points ? month.total(rider) : 0,
                      monthCalories: month.move[rider] == nil ? nil : month.total(rider),
                      monthTotal: [.calories, .time, .rides].contains(month.scoring) ? month.total(rider) : nil,
                      monthRides: RiderSummary.of(rider, rides: inMonth, now: now).rides,
                      weekMs: riding.durationMs,
                      weekRides: riding.rides,
                      goalMinutes: settings.goalMinutes[rider].flatMap { $0 > 0 ? $0 : nil },
                      fundName: settings.name(for: rider),
                      fundWon: won[rider] ?? 0,
                      fundTarget: settings.fundTarget[rider].flatMap { $0 > 0 ? $0 : nil },
                      monthsWon: completed.filter { $0.complete && $0.winners.contains(rider) }.count,
                      recent: recent(rider, rides: rides, now: now))
        }
        return WidgetSnapshot(me: me, monthStart: month.start, weekStart: week, riders: lines, winners: month.winners,
                              race: settings.race, pendingMoveMonths: standings.pendingMoveMonths,
                              daysLeft: Prize.daysLeft(now: now), updated: updated, sample: false)
    }

    /// The race rebuilt from rides (and shared Move months) a widget fetched itself. `since` must reach back to the start of
    /// this month, this week and this snapshot's month; older history (fund totals, older rides) carries over from the
    /// snapshot.
    func refreshed(with fetched: [HouseholdRide], move: [MoveMonths.Total] = [], since: Date, updated: Date,
                   now: Date = Date()) -> WidgetSnapshot {
        var settings = settings
        settings.move = MoveMonths(move)
        for line in riders {
            settings.fundName[line.rider] = line.fundName
            if let goal = line.goalMinutes { settings.goalMinutes[line.rider] = goal }
            if let target = line.fundTarget { settings.fundTarget[line.rider] = target }
        }
        let visible = fetched.filter { settings.riders.contains($0.rider) }
        // Include late final scores exactly once alongside newly finished months.
        let standings = Prize.Standings(rides: visible, settings: settings, now: now, since: monthStart,
                                        pendingMoveMonths: pendingMoveMonths ?? [])
        var next = Self.make(rides: visible, settings: settings, me: me, updated: updated, now: now, standings: standings)
        next.legacySource = legacySource
        next.timeZone = timeZone
        next.riders = next.riders.map { fresh in
            var line = fresh
            let old = self.line(fresh.rider)
            line.fundWon += old.fundWon
            line.monthsWon += old.monthsWon
            let older = old.recent.filter { ($0.completedAt ?? .distantPast) < since }
            line.recent = Array((fresh.recent + older).prefix(3))
            return line
        }
        return next
    }

    /// Monday 00:00 at home, the start of the bike's goal week.
    static func weekStart(containing date: Date) -> Date { RideWeek.start(containing: date) }

    /// The next midnight at home, when "days left" changes.
    static func nextMidnight(after date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = HomeTime.zone
        return calendar.nextDate(after: date, matching: DateComponents(hour: 0, minute: 0, second: 0), matchingPolicy: .nextTime)
            ?? date.addingTimeInterval(86_400)
    }

    private static func recent(_ rider: Rider, rides: [HouseholdRide], now: Date) -> [RecentRide] {
        var seen = Set<String>()
        return rides
            .filter { $0.rider == rider && ($0.completedAt.map { $0 <= now } ?? false) && seen.insert($0.id).inserted }
            .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
            .prefix(3)
            .map { ride in
                RecentRide(id: ride.id, title: ride.shownTitle, completedAt: ride.completedAt, durationMs: ride.durationMs,
                           meters: ride.hasMeasuredDistance && ride.distanceMeters > 0 ? ride.distanceMeters : nil,
                           calories: ride.activeCalories, averageHeart: ride.averageHeart)
            }
    }
}

// MARK: - Storage

extension WidgetSnapshot {
    private static var store: UserDefaults? { UserDefaults(suiteName: appGroup) }

    static func load() -> WidgetSnapshot? {
        guard let data = store?.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    /// For an extension, which knows the home only from here: what it shows next goes by the home's days.
    static func loadHome() -> WidgetSnapshot? {
        let snapshot = load()
        HomeTime.use(snapshot?.timeZone)
        return snapshot
    }

    func save() {
        guard !sample, let data = try? JSONEncoder().encode(self) else { return }
        Self.store?.set(data, forKey: Self.storageKey)
    }

    /// Saves unless the stored snapshot already has data at least as new (another widget or the app got there first).
    @discardableResult
    func saveIfNewer() -> Bool {
        guard me.isAssigned, riders.contains(where: { $0.rider == me }) else { return false }
        if let stored = Self.load(), stored.me == me {
            if stored.updated > updated { return false }
            if stored.updated == updated, stored.monthStart >= monthStart, stored.weekStart >= weekStart,
               stored.race == race, stored.timeZone == timeZone, stored.looks == looks, stored.pendingMoveMonths == pendingMoveMonths,
               stored.riders.map(\.monthCalories) == riders.map(\.monthCalories) { return false }
        }
        save(); return true
    }

    static var deviceRider: Rider { HouseholdDirectory.savedRider("rider") ?? .unassigned }

    static func clear() {
        store?.removeObject(forKey: storageKey)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Switches whose race the widgets show (call after the rider changes on this device).
    /// Returns true when the stored snapshot changed.
    @discardableResult
    static func setMe(_ rider: Rider) -> Bool {
        guard var stored = load(), stored.me != rider, stored.riders.contains(where: { $0.rider == rider }) else { return false }
        stored.me = rider; stored.save(); return true
    }

    /// Names and colors. Two riders are equal by ID, whatever they look like.
    private var looks: [String] { ([me] + riders.map(\.rider)).map { "\($0.name)#\($0.color)" } }

    /// The same race with somebody's new color or name. Returns true when the stored snapshot changed.
    @discardableResult
    static func restyle(_ people: [Rider]) -> Bool {
        guard let stored = load() else { return false }
        let current = Dictionary(people.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func now(_ rider: Rider) -> Rider { current[rider.id] ?? rider }
        var next = stored
        next.me = now(next.me)
        next.winners = next.winners.map(now)
        for index in next.riders.indices { next.riders[index].rider = now(next.riders[index].rider) }
        guard next.looks != stored.looks else { return false }
        next.save()
        return true
    }
}

// MARK: - What a widget shows at a given moment

extension WidgetSnapshot {
    /// The race as of `date`. Past the snapshot's month, it's a fresh month with no score yet;
    /// past its week, the weekly goal starts again.
    struct Race: Equatable, Sendable {
        var me: Rider
        var them: Rider
        /// Each side's score by `scoring`: meters, hundredths of a heart-zone point, calories, seconds or rides.
        var mine: Double
        var theirs: Double
        var winners: [Rider]
        /// The two members displayed may be first and third, or joint leaders.
        var margin: Double { abs(mine - theirs) }
        var scoring = RaceRules.Counts.distance
        var monthStart: Date
        var daysLeft: Int
        var prize: Int
        var myLine: RiderLine
        var theirLine: RiderLine
        var weekMs: Int64
        /// My countable rides this week; nil when the snapshot predates counting them.
        var weekRides: Int?
        var sample: Bool

        var total: Double { mine + theirs }
        var empty: Bool { winners.isEmpty }
        var tied: Bool { winners.count > 1 && winners.contains(me) }
        var leader: Rider? { winners.count == 1 ? winners[0] : nil }
        func leads(_ rider: Rider) -> Bool { them.isAssigned && leader == rider }
        var title: String { them.isAssigned || scoring == .move ? "race" : "riding" }
        /// My share of the month's score (0.5 before anyone rides).
        var share: Double { awaitingCalories ? 0 : total > 0 ? mine / total : 0.5 }
        var monthName: String { monthStart.formatted(Date.FormatStyle(timeZone: HomeTime.zone).month(.wide)) }
        var monthShort: String { monthStart.formatted(Date.FormatStyle(timeZone: HomeTime.zone).month(.abbreviated)) }
        /// A rider's score in the race's unit (calories, hundredths of a point, or meters).
        func score(_ rider: Rider) -> Double { rider == me ? mine : theirs }
        // Previously a missing reading was saved as zero. A shared calorie total is always positive.
        var awaitingCalories: Bool { scoring == .move && (mine == 0 || (them.isAssigned && theirs == 0)) }
        /// "8,039" cal, "152" pts, "12.40" mi, or "3 h 52" min.
        func figure(_ rider: Rider) -> String {
            scoring == .move && score(rider) == 0 ? "—" : text(score(rider))
        }
        /// Keep fractional points in the small Watch and lock screen widgets too.
        func compactFigure(_ rider: Rider) -> String {
            switch scoring {
            case .distance: WidgetText.compactMiles(score(rider))
            case .points: figure(rider)
            case .move: score(rider) == 0 ? "—" : WidgetText.compactCalories(score(rider))
            case .calories: WidgetText.compactCalories(score(rider))
            case .time: WidgetText.clock(score(rider))
            case .rides: figure(rider)
            }
        }
        /// What `figure` is of. A ride time has its hours in it already.
        func unit(_ rider: Rider) -> String {
            switch scoring {
            case .distance: "mi"
            case .points: "pts"
            case .move, .calories: "cal"
            case .time: RideTime.text(seconds: Int64(score(rider))).split(separator: " ").last.map(String.init) ?? ""
            case .rides: score(rider) == 1 ? "ride" : "rides"
            }
        }
        /// What `compactFigure` is of.
        var compactUnit: String { scoring == .time ? "h" : unit(me) }
        /// True when the race is within about a mile, 10 heart-zone points, 300 calories, 10 minutes or a ride.
        var close: Bool {
            switch scoring {
            case .distance: margin < Distance.metersPerMile
            case .points: margin < 1000
            case .move, .calories: margin < 300
            case .time: margin < 600
            case .rides: margin <= 1
            }
        }
        private func text(_ value: Double) -> String {
            switch scoring {
            case .distance: Distance.miles(value)
            case .points: ZoneScore.text(Int64(value.rounded()))
            case .move, .calories, .rides: MoveMonths.text(Int64(value.rounded()))
            case .time: RideTime.text(seconds: Int64(value)).split(separator: " ").dropLast().joined(separator: " ")
            }
        }
        /// "4.41 mi", "19 min": how far the first is ahead.
        private var gap: String {
            switch scoring {
            case .time: RideTime.text(seconds: RideTime.lead(Int64(max(mine, theirs)), Int64(min(mine, theirs))))
            case .rides: "\(text(margin)) \(margin == 1 ? "ride" : "rides")"
            default: "\(text(margin)) \(unit(me))"
            }
        }

        var standing: String { standing(compact: false) }
        var standingShort: String { standing(compact: true) }

        private func standing(compact: Bool) -> String {
            if !them.isAssigned {
                return "\(myLine.monthRides) ride\(myLine.monthRides == 1 ? "" : "s") this month"
            }
            if awaitingCalories && total > 0 {
                let rider = mine == 0 ? me : them
                return compact ? "Waiting for \(rider.name)" : "Waiting for \(rider.name)’s iPhone"
            }
            if empty { return switch scoring { case .points: "No points yet"; case .move: "No calories yet"; case .distance, .calories, .time, .rides: "No rides yet" } }
            if tied { return "Tied for first" }
            if mine > theirs { return compact ? "You +\(gap)" : "You lead by \(gap)" }
            return compact ? "\(gap) behind" : "You’re \(gap) behind first"
        }
        var daysLeftText: String { daysLeft == 0 ? "Last day" : "\(daysLeft) day\(daysLeft == 1 ? "" : "s") left" }
        var daysLeftShort: String { daysLeft == 0 ? "last day" : "\(daysLeft)d left" }
        var prizeText: String { "$\(prize)" }

        var weekMinutes: Int { RideWeek.minutes(for: weekMs) }
        var goalMinutes: Int? { myLine.goalMinutes.map { Int($0) } }
        var goalProgress: Double? { goalMinutes.map { $0 > 0 ? min(1, Double(weekMinutes) / Double($0)) : 0 } }
    }

    func race(at date: Date) -> Race {
        // A month past the snapshot's starts fresh, scored by the rule for that month.
        let scoring = scoring(for: date)
        let sameMonth = Prize.monthStart(containing: date) == monthStart
        let waiting = scoring == .move && riders.contains { ($0.monthCalories ?? 0) == 0 }
        let sameWeek = Self.weekStart(containing: date) == weekStart
        var mine = line(me), theirs = line(them)
        if !sameMonth {
            mine.monthRides = 0
            theirs.monthRides = 0
        }
        return Race(me: me, them: them,
                    mine: sameMonth ? mine.score(scoring) : 0, theirs: sameMonth ? theirs.score(scoring) : 0,
                    winners: sameMonth && !waiting ? winners : [],
                    scoring: scoring,
                    monthStart: Prize.monthStart(containing: date), daysLeft: Prize.daysLeft(now: date), prize: settings.prize(for: date),
                    myLine: mine, theirLine: theirs, weekMs: sameWeek ? mine.weekMs : 0,
                    weekRides: sameWeek ? mine.weekRides : 0, sample: sample)
    }
}

// MARK: - Formatting shared by the widgets

enum WidgetText {
    /// One decimal under 100 mi, whole miles above, for tight spots (circular and corner complications).
    static func compactMiles(_ meters: Double) -> String {
        let miles = max(0, meters) / Distance.metersPerMile
        return String(format: miles >= 100 ? "%.0f" : "%.1f", miles)
    }
    /// "8,039", and "12.3k" from ten thousand.
    static func compactCalories(_ calories: Double) -> String {
        calories < 10_000 ? MoveMonths.text(Int64(calories.rounded())) : String(format: "%.1fk", (calories / 100).rounded(.down) / 10)
    }
    /// "3:52" hours.
    static func clock(_ seconds: Double) -> String {
        let minutes = Int(max(0, seconds)) / 60
        return "\(minutes / 60):" + String(format: "%02d", minutes % 60)
    }
    static func dollars(_ value: Int) -> String { "$\(value.formatted(.number.grouping(.automatic)))" }
    /// As the app and the bike count a ride's minutes.
    static func minutes(_ ms: Int64) -> String { "\(RideWeek.minutes(for: max(0, ms))) min" }
    static func rideDate(_ date: Date?) -> String {
        guard let date else { return "Date not recorded" }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
}

// MARK: - Sample data for the widget gallery

extension WidgetSnapshot {
    /// Clearly labelled sample numbers, shown only in the widget gallery before the app has run.
    static func sample(now: Date = Date(), me: Rider = Rider.gallery[0]) -> WidgetSnapshot {
        let mile = Distance.metersPerMile
        func ride(_ id: Int, _ title: String, daysAgo: Double, minutes: Double, miles: Double, kcal: Double, heart: Int?) -> RecentRide {
            RecentRide(id: "sample-\(id)", title: "Sample · \(title)", completedAt: now.addingTimeInterval(-daysAgo * 86_400),
                       durationMs: Int64(minutes * 60_000), meters: miles * mile, calories: kcal, averageHeart: heart)
        }
        let first = RiderLine(rider: Rider.gallery[0], monthMeters: 31.42 * mile, monthPoints: 41_250, monthRides: 6, weekMs: 62 * 60_000, goalMinutes: 90,
                             fundName: "Bike", fundWon: 500, fundTarget: 2000, monthsWon: 2,
                             recent: [ride(1, "Free Ride", daysAgo: 0.4, minutes: 31, miles: 9.12, kcal: 388, heart: 148),
                                      ride(2, "Free Ride", daysAgo: 2.2, minutes: 22, miles: 6.48, kcal: 301, heart: nil),
                                      ride(3, "Free Ride", daysAgo: 4.1, minutes: 27, miles: 7.75, kcal: 342, heart: 139)])
        let second = RiderLine(rider: Rider.gallery[1], monthMeters: 29.18 * mile, monthPoints: 38_675, monthRides: 7, weekMs: 84 * 60_000, goalMinutes: 120,
                              fundName: "Travel", fundWon: 250, fundTarget: nil, monthsWon: 1,
                              recent: [ride(4, "30 Minute Hill Ride", daysAgo: 1.1, minutes: 36, miles: 8.9, kcal: 362, heart: 136),
                                       ride(5, "20 Minute Hill Ride", daysAgo: 3.3, minutes: 24, miles: 5.83, kcal: 238, heart: 131),
                                       ride(6, "Free Ride", daysAgo: 5.0, minutes: 20, miles: 4.6, kcal: 190, heart: nil)])
        return WidgetSnapshot(me: me, monthStart: Prize.monthStart(containing: now), weekStart: weekStart(containing: now),
                              riders: [first, second], winners: [Rider.gallery[0]],
                              race: RaceRules(counts: .distance), daysLeft: Prize.daysLeft(now: now), updated: now, sample: true)
    }
}

// MARK: - Rider photos on this device

/// Each rider's profile photo, cached in the App Group as a square JPEG so the apps and the widgets on this device can
/// draw it without a network call. `RiderPhotos` (HouseholdCloud.swift) keeps it in step with the gym's own server and
/// the household's RiderPhoto records in iCloud; widgets only read it.
enum RiderPhotoStore {
    /// The CloudKit record type: one record per rider per iCloud user (see `RiderPhotos`).
    static let recordType = "RiderPhoto"
    /// Photos are saved as JPEGs this many pixels square (about 50 KB).
    static let pixelSize = 512
    /// Anything larger than this isn't one of our photos.
    static let maximumBytes = 2_000_000

    struct Entry: Codable, Equatable, Sendable {
        /// When the photo was chosen or removed. Across devices, the newest change wins.
        var updatedAt: Date
        var removed = false
        /// The RiderPhoto record it came from or was saved to; nil until it reaches iCloud.
        var recordName: String?
        /// Chosen on this device and not saved to iCloud yet.
        var pending = false
        /// A labelled sample portrait in a preview build; never uploaded.
        var sample = false
        // Whatever is added here has to be optional: an index an older version wrote must still read.
        /// The name the gym's server has for this picture (`PersonPhoto.etag`); nil when it came from somewhere else.
        var etag: String?
        /// Chosen or taken away on this device, and the gym's server hasn't said yes to it yet.
        var home: Bool?
    }

    /// The App Group container (shared with the widgets), or the app's own support folder when there's no group (preview builds).
    static var directory: URL? {
        let files = FileManager.default
        let base = files.containerURL(forSecurityApplicationGroupIdentifier: WidgetSnapshot.appGroup)
            ?? files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        guard let folder = base?.appendingPathComponent("RiderPhotos", isDirectory: true) else { return nil }
        if !files.fileExists(atPath: folder.path) { try? files.createDirectory(at: folder, withIntermediateDirectories: true) }
        return folder
    }
    static func fileURL(_ rider: Rider) -> URL? { directory?.appendingPathComponent("\(rider.rawValue).jpg") }
    private static var indexURL: URL? { directory?.appendingPathComponent("index.json") }

    /// What this device knows about each rider's photo, keyed by rider name.
    static func index() -> [String: Entry] {
        guard let url = indexURL, let data = try? Data(contentsOf: url),
              let index = try? JSONDecoder().decode([String: Entry].self, from: data) else { return [:] }
        return index
    }

    /// The rider's JPEG, or nil when there's no photo (never set, removed, or missing).
    static func data(_ rider: Rider) -> Data? {
        guard index()[rider.rawValue]?.removed != true, let url = fileURL(rider),
              let data = try? Data(contentsOf: url), !data.isEmpty, data.count <= maximumBytes else { return nil }
        return data
    }

    /// Saves (or, with nil, deletes) the rider's photo and records `entry` for it. Returns false if it couldn't be written.
    @discardableResult
    static func write(_ jpeg: Data?, entry: Entry, for rider: Rider) -> Bool {
        guard let url = fileURL(rider) else { return false }
        do {
            if let jpeg { try jpeg.write(to: url, options: .atomic) }
            else if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        } catch { return false }
        return update(entry, for: rider)
    }

    /// Records `entry` without touching the image (e.g. once a chosen photo reaches iCloud).
    @discardableResult
    static func update(_ entry: Entry, for rider: Rider) -> Bool {
        guard let url = indexURL else { return false }
        var all = index()
        all[rider.rawValue] = entry
        guard let data = try? JSONEncoder().encode(all) else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }
}
