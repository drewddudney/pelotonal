import Foundation
import CloudKit
import RideCore

/// Loads a bike ride's chart from the home's server, decodes it with RideCore's TraceCodec, and keeps decoded charts in
/// memory and in Caches. The household this build came with has them in the build's own iCloud container as long as its
/// server sends no rides (`RideTrace` record `trace-<ride id>`): there a ride without one is `.notRecorded` once its
/// rider has any, and `.notYet` before. Preview builds draw made-up charts for made-up rides and never touch iCloud.
@MainActor
final class RideTraceStore: ObservableObject {
    static let shared = RideTraceStore()
    static let recordType = "RideTrace"

    enum State: Equatable, Sendable {
        case loading
        case loaded(RideTrace)
        /// No charts of this rider yet: they come with a bike update.
        case notYet
        /// This ride was saved without one.
        case notRecorded
        /// Couldn't load or read it; the message says why, under the page's "Couldn’t Load the Charts". Retry is offered.
        case failed(String)
    }

    @Published private(set) var states: [String: State] = [:]
    /// Riders known to have at least one trace in iCloud (so a missing one means "not recorded", not "not yet").
    private var ridersWithTraces: Set<Rider> = []
    private var inFlight: Set<String> = []
    private let files = TraceFiles()

    private enum Source { case server(HomeGymClient), cloud(CKDatabase) }

    private func source(of ride: HouseholdRide) -> Source? {
        if ride.trace == true { return PhoneStore.shared.gymSession.map { .server($0.client) } }
        #if PREVIEW
        return nil
        #else
        guard ride.trace == nil, ride.rider.isSeeded, HouseholdDirectory.cached()?.ridesFromCloud == true else { return nil }
        return HouseholdCloud.database.map { .cloud($0) }
        #endif
    }

    func state(for ride: HouseholdRide) -> State {
        #if PREVIEW
        if ride.trace != true { return Self.sample(for: ride) } // there at once, so that a picture can start further down the page
        #endif
        return states[ride.id] ?? (source(of: ride) == nil ? .notRecorded : .loading)
    }

    /// Loads the ride's chart unless it's already loaded (or loading). `retry` asks again even after a failure.
    func load(_ ride: HouseholdRide, retry: Bool = false) async {
        guard let source = source(of: ride) else { return }
        if case .loaded? = states[ride.id] { return }
        guard !inFlight.contains(ride.id) else { return }
        inFlight.insert(ride.id); defer { inFlight.remove(ride.id) }
        if retry || states[ride.id] == nil { states[ride.id] = .loading }

        if let cached = await files.read(ride.id) { states[ride.id] = .loaded(cached); return }
        switch source {
        case .server(let client): states[ride.id] = await fetch(ride, from: client)
        case .cloud(let database): states[ride.id] = await fetch(ride, from: database)
        }
    }

    /// Fallback for Watches that send heart rate without a zone. Prefer
    /// the bike's zone setting in a summary, then a previously opened chart.
    /// A live workout never needs to download an older ride's trace.
    func knownMaxHeart(for rider: Rider, rides: [HouseholdRide]) async -> Int? {
        let recent = rides.lazy.filter { $0.rider == rider }.prefix(20)
        if let max = recent.compactMap(\.zoneMax).first(where: Effort.validMax) { return max }
        for ride in recent {
            guard !Task.isCancelled else { return nil }
            if case .loaded(let trace)? = states[ride.id] {
                if let max = trace.zoneMax, Effort.validMax(max) { return max }
                continue
            }
            if let trace = await files.read(ride.id), let max = trace.zoneMax, Effort.validMax(max) { return max }
        }
        return nil
    }

    // MARK: The home's server

    private func fetch(_ ride: HouseholdRide, from client: HomeGymClient) async -> State {
        do {
            guard let bytes = try await client.trace(ride: ride.id) else { return .notRecorded }
            return await files.decode(bytes, asset: nil, id: ride.id)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    // MARK: iCloud

    private func fetch(_ ride: HouseholdRide, from database: CKDatabase) async -> State {
        do {
            let record = try await database.record(for: CKRecord.ID(recordName: "trace-" + ride.id))
            ridersWithTraces.insert(ride.rider)
            let field = record["trace"]
            defer { withExtendedLifetime(record) {} } // Keep the temporary CKAsset file available through the read.
            return await files.decode(field as? Data, asset: (field as? CKAsset)?.fileURL, id: ride.id)
        } catch {
            if Self.isMissing(error) { return await missingState(for: ride.rider, in: database) }
            return .failed(Self.describe(error))
        }
    }

    /// No record for this ride: "not recorded" when the rider has other traces, otherwise "not yet".
    private func missingState(for rider: Rider, in database: CKDatabase) async -> State {
        if ridersWithTraces.contains(rider) { return .notRecorded }
        let query = CKQuery(recordType: Self.recordType, predicate: NSPredicate(format: "rider == %@", rider.rawValue))
        do {
            let page = try await database.records(matching: query, desiredKeys: ["rideId"], resultsLimit: 1)
            guard !page.matchResults.isEmpty else { return .notYet }
            ridersWithTraces.insert(rider)
            return .notRecorded
        } catch {
            return .notYet // The record type isn't deployed yet, or the query failed: charts are still to come.
        }
    }

    /// The record (or its record type) doesn't exist.
    static func isMissing(_ error: Error) -> Bool {
        if let ck = error as? CKError {
            if ck.code == .unknownItem { return true }
            if let partial = ck.partialErrorsByItemID?.values.first, isMissing(partial) { return true }
        }
        return error.localizedDescription.localizedCaseInsensitiveContains("did not find record type")
    }

    private static func describe(_ error: Error) -> String {
        switch (error as? CKError)?.code {
        case .networkUnavailable?, .networkFailure?, .serviceUnavailable?, .requestRateLimited?, .zoneBusy?:
            return "You’re offline or iCloud is busy."
        default:
            return "iCloud didn’t answer as expected."
        }
    }
}

/// Disk access and decompression run away from the main actor, including the Ride tab's search for a zone max.
private actor TraceFiles {
    func decode(_ inline: Data?, asset: URL?, id: String) -> RideTraceStore.State {
        guard let bytes = inline ?? asset.flatMap({ try? Data(contentsOf: $0) }), !bytes.isEmpty else {
            return .failed("They came through empty.")
        }
        do {
            let trace = try TraceCodec.decode(bytes)
            writeCache(bytes, id: id)
            return .loaded(trace)
        } catch TraceCodec.Failure.unsupportedVersion {
            return .failed("They need a newer version of Pelotonal.")
        } catch {
            return .failed("They can’t be read.")
        }
    }

    // MARK: Disk cache (Caches/ride-traces/<ride id>.trace: the bike's bytes, decoded again on read)

    private var cacheFolder: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("ride-traces", isDirectory: true)
    }

    private func cacheURL(_ id: String) -> URL? {
        let safe = id.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" ? String($0) : "_" }.joined()
        guard !safe.isEmpty else { return nil }
        return cacheFolder?.appendingPathComponent(safe + ".trace")
    }

    func read(_ id: String) -> RideTrace? {
        guard let url = cacheURL(id), let data = try? Data(contentsOf: url) else { return nil }
        return try? TraceCodec.decode(data)
    }

    private func writeCache(_ data: Data, id: String) {
        guard let folder = cacheFolder, let url = cacheURL(id) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

#if PREVIEW
// MARK: - Preview build: made-up traces

extension RideTraceStore {
    private static var samples: [String: State] = [:]

    fileprivate static func sample(for ride: HouseholdRide) -> State {
        if let known = samples[ride.id] { return known }
        let state = previewState(for: ride)
        samples[ride.id] = state
        return state
    }

    /// `-demoTraceState notYet|notRecorded|failed|loading` shows that state instead, for simulator screenshots.
    private static func previewState(for ride: HouseholdRide) -> State {
        switch Demo.value("demoTraceState") {
        case "notYet": return .notYet
        case "notRecorded": return .notRecorded
        case "failed": return .failed("You’re offline or iCloud is busy.")
        case "loading": return .loading
        default: break
        }
        // Every ride of a preview build is made up (the app's own or the stage's), so each may have a made-up chart.
        // Run the sample through the real codec, so previews go the way of real ones.
        guard let bytes = try? TraceCodec.encode(SampleTrace.make(for: ride)), let trace = try? TraceCodec.decode(bytes) else {
            return .failed("The sample couldn’t be built.")
        }
        return .loaded(trace)
    }
}
#endif
