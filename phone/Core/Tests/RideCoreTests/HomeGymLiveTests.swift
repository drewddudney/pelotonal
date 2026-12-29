import XCTest
@testable import RideCore

/// Every endpoint of a running companion, through the app's own client and types (real data of the home). Skipped unless
/// HOMEGYM_LIVE_URL is set.
///
/// Reads only, for every profile the login can see: health, me, the movement catalog, then per profile the summary,
/// every page of the history, every workout's detail, every movement record and its detail, every Custom workout and
/// its detail, and a sample of pictures. Each request is counted; any that fails is listed and the test fails.
///
///     HOMEGYM_LIVE_URL=https://gym.example.ts.net swift test --filter HomeGymLiveTests
///
/// The write round trip (create a workout, find it in the Tonal's Custom tab, delete it) runs only against a
/// server on this computer and refuses any other host:
///
///     HOMEGYM_LIVE_URL=http://127.0.0.1:8745 HOMEGYM_LIVE_ROUNDTRIP=1 swift test --filter HomeGymLiveTests
final class HomeGymLiveTests: HomeTestCase {
    private var base: URL {
        get throws {
            guard let text = ProcessInfo.processInfo.environment["HOMEGYM_LIVE_URL"], let url = URL(string: text) else {
                throw XCTSkip("HOMEGYM_LIVE_URL not set")
            }
            return url
        }
    }

    /// Counts per route, and what failed.
    private actor Tally {
        var ok: [String: Int] = [:]
        var failed: [String] = []
        func pass(_ route: String) { ok[route, default: 0] += 1 }
        func fail(_ route: String, _ what: String) { failed.append("\(route) \(what)") }
        var total: Int { ok.values.reduce(0, +) }
    }

    /// Runs `body` for every item, `width` at a time (gentle on the server), recording each result under `route`.
    private func each<T: Sendable, R: Sendable>(_ items: [T], route: String, width: Int = 3, tally: Tally,
                                                 label: @escaping @Sendable (T) -> String,
                                                 _ body: @escaping @Sendable (T) async throws -> R) async -> [R] {
        var out: [R] = []
        var index = 0
        while index < items.count {
            let chunk = items[index..<min(index + width, items.count)]
            index += width
            let results = await withTaskGroup(of: R?.self) { group in
                for item in chunk {
                    group.addTask {
                        do { let r = try await body(item); await tally.pass(route); return r } catch {
                            await tally.fail(route, "\(label(item)): \(error)"); return nil
                        }
                    }
                }
                var got: [R] = []
                for await r in group { if let r { got.append(r) } }
                return got
            }
            out += results
        }
        return out
    }

    func testEveryReadEndpointForEveryProfile() async throws {
        let url = try base
        let client = HomeGymClient(baseURL: url)
        let tally = Tally()
        let started = Date()

        let health = await each([()], route: "GET /v1/health", tally: tally, label: { _ in "" }) { _ in try await client.health() }
        XCTAssertEqual(health.first?.backend, true, "the Tonal backend should answer")
        guard let me = await each([()], route: "GET /v1/me", tally: tally, label: { _ in "" }, { _ in try await client.me() }).first else {
            let failed = await tally.failed
            return XCTFail("me failed: \(failed)")
        }
        XCTAssertFalse(me.profiles.isEmpty)
        let catalog = await each([()], route: "GET /v1/movements", tally: tally, label: { _ in "" }) { _ in try await client.movements() }.first ?? []
        XCTAssertFalse(catalog.isEmpty)
        var report: [String] = []

        for profile in me.profiles {
            let key = profile.key
            _ = await each([()], route: "GET summary", tally: tally, label: { _ in key }) { _ in try await client.summary(profile: key) }

            // Every page of the history.
            var lifts: [GymActivity] = []
            var offset = 0
            var total: Int?
            repeat {
                let at = offset
                guard let page = await each([()], route: "GET activities page", tally: tally, label: { _ in "\(key) offset \(at)" }, { _ in
                    try await client.activities(profile: key, limit: 100, offset: at)
                }).first else { break }
                lifts += page.items
                offset += page.items.count
                total = page.total
                if page.items.isEmpty { break }
            } while offset < (total ?? 0)
            XCTAssertEqual(lifts.count, total, "\(key): every page together should hold every workout")
            XCTAssertEqual(Set(lifts.map(\.id)).count, lifts.count, "\(key): no workout on two pages")

            // Every workout's detail.
            let details = await each(lifts, route: "GET activity detail", tally: tally, label: { "\(key) \($0.id)" }) { lift in
                let detail = try await client.activity(profile: key, id: lift.id)
                guard detail.id == lift.id else { throw HomeGymError.decoding("detail id \(detail.id) for \(lift.id)") }
                return detail
            }
            let withCalories = details.filter { ($0.calories ?? 0) > 0 }.count
            let withHeart = details.filter { $0.heartRate?.avg != nil }.count

            // Every movement record and its detail.
            let stats = await each([()], route: "GET movement stats", tally: tally, label: { _ in key }) { _ in
                try await client.movementStats(profile: key)
            }.first ?? []
            _ = await each(stats, route: "GET movement detail", tally: tally, label: { "\(key) \($0.movementId)" }) { stat in
                try await client.movement(profile: key, id: stat.movementId)
            }

            // Every Custom workout and its detail.
            let customs = await each([()], route: "GET custom workouts", tally: tally, label: { _ in key }) { _ in
                try await client.customWorkouts(profile: key)
            }.first ?? []
            _ = await each(customs, route: "GET custom detail", tally: tally, label: { "\(key) \($0.workoutId)" }) { custom in
                try await client.customWorkout(profile: key, id: custom.workoutId)
            }

            // Pictures: the movements this profile does most, and Custom workout art.
            let pictures = Array(stats.compactMap(\.imageAssetId).prefix(12)) + Array(customs.compactMap(\.assetId).prefix(6))
            _ = await each(pictures.compactMap { client.assetURL($0, size: 120) }, route: "GET asset", tally: tally,
                           label: { $0.path }) { url in
                let (data, response) = try await URLSession.shared.data(from: url)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                let type = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? ""
                guard status == 200, type.hasPrefix("image/"), data.count > 100 else {
                    throw HomeGymError.server(status: status, message: "\(type), \(data.count) bytes")
                }
                return data.count
            }
            report.append("\(key): \(lifts.count) workouts (\(withCalories) with calories, \(withHeart) with heart rate), "
                          + "\(stats.count) movements, \(customs.count) custom, \(pictures.count) pictures")
        }

        let ok = await tally.ok, failed = await tally.failed, count = await tally.total
        print("HOMEGYM live \(url.host ?? "") in \(Int(Date().timeIntervalSince(started))) s: \(count) requests OK, \(failed.count) failed")
        for line in report { print("HOMEGYM live   \(line)") }
        for (route, n) in ok.sorted(by: { $0.key < $1.key }) { print("HOMEGYM live   \(route): \(n)") }
        for line in failed.prefix(40) { print("HOMEGYM live   FAILED \(line)") }
        XCTAssertEqual(failed.count, 0, "requests that failed: \(failed.prefix(10))")
    }

    /// What only a server of the shared kind has: every ride with its chart, everybody's week, the machines and pictures.
    func testRidesWeekMachinesAndPictures() async throws {
        let client = HomeGymClient(baseURL: try base), me = try await client.me()
        guard me.rideFeed == true, me.gym == true else { throw XCTSkip("an older server") }
        let directory = try client.directory(for: me)
        XCTAssertEqual(directory.riders.map(\.profileKey), me.profiles.map(\.key))
        XCTAssertNotNil(directory.timeZone)
        XCTAssertFalse(directory.ridesFromCloud)
        let feed = try await client.rideFeed(for: directory)
        XCTAssertFalse(feed.rides.isEmpty)
        XCTAssertEqual(feed.raceIsShared, feed.settings.race.isOn)
        var charts = 0
        for ride in feed.rides {
            let trace = try await client.trace(ride: ride.id)
            XCTAssertEqual(trace != nil, ride.trace == true, ride.id)
            if let trace { XCTAssertNotNil(try? TraceCodec.decode(trace), ride.id); charts += 1 }
        }
        let gym = try await client.myGym()
        XCTAssertFalse(gym.machines.isEmpty || gym.kinds.isEmpty)
        XCTAssertNil(gym.code, "digits come only once")
        XCTAssertEqual(Set(gym.people.map(\.key)), Set(me.profiles.map(\.key)))
        XCTAssertTrue(gym.people.allSatisfy { $0.week != nil })
        var pictures = 0
        for person in gym.people {
            guard let etag = person.photo?.etag else { continue }
            let picture = try await client.photo(profile: person.key, etag: etag)
            XCTAssertEqual(picture.count, person.photo?.bytes)
            pictures += 1
        }
        print("HOMEGYM live   \(feed.rides.count) rides, \(charts) charts, \(gym.machines.count) machines, \(pictures) pictures; race \(feed.settings.race)")
    }

    /// Create → the Tonal's Custom tab → delete, on this computer only (never a home's own server).
    func testCreateFindDeleteOnTheMacOnly() async throws {
        let url = try base
        guard ProcessInfo.processInfo.environment["HOMEGYM_LIVE_ROUNDTRIP"] == "1" else { throw XCTSkip("HOMEGYM_LIVE_ROUNDTRIP not set") }
        guard url.host == "127.0.0.1" || url.host == "localhost" else {
            throw XCTSkip("the write round trip runs only against a server on this computer, not \(url.host ?? "?")")
        }
        let client = HomeGymClient(baseURL: url)
        let me = try await client.me()
        guard let profile = me.profiles.first(where: { $0.canWrite }) else { throw XCTSkip("no profile this login can build for") }
        let catalog = try await client.movements()
        let picks = catalog.filter { $0.onMachine && $0.countReps && !$0.twoSided }.prefix(2)
        XCTAssertEqual(picks.count, 2)
        let title = "HOMEGYM live test \(Int(Date().timeIntervalSince1970))"
        var draft = GymWorkoutDraft(title: title, blocks: [.init(rounds: 2, restSec: 30, items: picks.map { .init(movementId: $0.id, reps: 8) })])
        draft.description = "Made and removed by HomeGymLiveTests"
        XCTAssertNil(draft.problem)

        let created = try await client.create(profile: profile.key, draft: draft)
        var removed = false
        defer { if !removed { print("HOMEGYM live: \(created.workoutId) left in \(profile.key)'s Custom tab; delete it from the app") } }
        XCTAssertEqual(created.title, title)
        XCTAssertGreaterThan(created.sets, 0)

        // The list is the Tonal's own Custom tab route (/v6/api/explore/custom-workouts), so this is what the Tonal shows.
        let listed = try await client.customWorkouts(profile: profile.key)
        let mine = listed.first { $0.workoutId == created.workoutId }
        XCTAssertNotNil(mine, "the new workout should be in the Tonal's Custom tab")
        XCTAssertEqual(mine?.madeHere, true)
        XCTAssertEqual(listed.first?.workoutId, created.workoutId, "workouts made here lead the Custom tab")
        let detail = try await client.customWorkout(profile: profile.key, id: created.workoutId)
        XCTAssertEqual(detail.blocks.count, 1)
        XCTAssertEqual(detail.blocks.first?.rounds, 2)
        XCTAssertEqual(detail.blocks.first?.items.map(\.movementId), picks.map(\.id))

        try await client.delete(profile: profile.key, workoutId: created.workoutId)
        removed = true
        let after = try await client.customWorkouts(profile: profile.key)
        XCTAssertFalse(after.contains { $0.workoutId == created.workoutId }, "deleted workouts leave the Custom tab")
        print("HOMEGYM live round trip on \(url.host ?? ""): created \(created.workoutId) (\(created.sets) sets) in \(profile.key), found first in Custom, deleted")
    }
}
