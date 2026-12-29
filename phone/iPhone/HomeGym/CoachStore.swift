import Foundation
import SwiftUI
import RideCore

/// Coach data is held in memory for the current household. Only explicit
/// service choices and read receipts persist across launches. A coach
/// failure never changes the gym connection or delays a workout.
@MainActor
final class CoachStore: ObservableObject {
    private var scope = ""
    private var profileKeys = Set<String>()
    private var serverKey: String { CoachKeys.server(scope) }
    private var seenKey: String { CoachKeys.seen(scope) }
    @Published private(set) var suggestedServer = ""
    /// The home server has the coach: its address and name come from there, and nothing is set up on the phone.
    @Published private(set) var fromServer = false
    private var gym: HomeGymClient?

    /// One thing loaded from the coach: the last answer (kept while a later load fails) and the last failure.
    struct Slot<Value: Equatable>: Equatable {
        var value: Value?
        var error: CoachError?
        var loading = false
        /// When `value` last loaded.
        var loaded: Date?
    }

    /// A message on its way to the coach: what was asked, since when, and why it failed.
    struct Ask: Equatable {
        var text: String
        var started: Date
        var problem: CoachError?
        var working: Bool { problem == nil }
    }

    /// The last press of a version switch: what's on the trainer now, or what was asked for and why it wasn't done.
    enum Switch: Equatable {
        case switched(String)
        case failed(tier: String, error: CoachError)
    }

    @Published private(set) var server = ""
    private(set) var client: CoachClient?
    @Published private(set) var service = Slot<CoachServiceStatus>()
    @Published private(set) var today: [String: Slot<CoachToday>] = [:]
    @Published private(set) var thread: [String: Slot<[CoachMessage]>] = [:]
    @Published private(set) var oura: [String: Slot<CoachOuraStatus>] = [:]
    /// Profile → the planning notes that still count, newest first (from `today`, and `…/notes` after a change).
    @Published private(set) var notes: [String: Slot<[CoachPlanningNote]>] = [:]
    /// Profile → the ids of notes being removed.
    @Published private(set) var removingNotes: [String: Set<String>] = [:]
    @Published private(set) var asking: [String: Ask] = [:]
    /// Profile → the version being put on the trainer.
    @Published private(set) var adding: [String: String] = [:]
    @Published private(set) var addError: [String: String] = [:]
    /// Previews saved to Custom Workouts since the chat was loaded (card ids).
    @Published private(set) var savedCustom: Set<String> = []
    /// The preview being saved to Custom Workouts, by profile.
    @Published private(set) var savingCustom: [String: String] = [:]
    @Published private(set) var switching: [String: String] = [:]
    @Published private(set) var switched: [String: Switch] = [:]
    /// Profiles whose brief or report was still being written after a minute of asking.
    @Published private(set) var stillWriting: Set<String> = []
    /// Profile → when the sheet last showed the coach's words.
    @Published private(set) var seen: [String: Date] = [:]
    /// Profile → their time away (from `today`, and `…/away` after a change); a loaded answer without one = not away.
    @Published private(set) var away: [String: Slot<CoachAwayAnswer>] = [:]
    /// Profiles whose time away is being saved or ended.
    @Published private(set) var savingAway: Set<String> = []

    private let defaults = UserDefaults.standard
    /// Bumped when the address changes, so answers from the old address are dropped.
    private var generation = 0
    private var todayRequests: [String: Int] = [:]

    func configure(for directory: HouseholdDirectory, over gym: HomeGymClient?) {
        reset()
        self.gym = gym
        Coach.rename(directory.coachName)
        fromServer = directory.hasServerCoach
        scope = directory.scope + (directory.accessID.map { "." + $0.uuidString } ?? "")
        profileKeys = Set(directory.riders.map(\.profileKey))
        suggestedServer = directory.coachAddress ?? ""
        let first = directory.isOwn ? defaults.string(forKey: CoachKeys.server) : nil
        #if PREVIEW
        let preview = defaults.string(forKey: CoachKeys.server)
        #else
        let preview: String? = nil
        #endif
        // An address typed on this phone counts only until the server has a coach of its own.
        let address = preview ?? (fromServer ? nil : defaults.string(forKey: serverKey) ?? first) ?? suggestedServer
        client = directory.riders.isEmpty ? nil : reach(address)
        server = client?.baseURL.absoluteString ?? ""
        let stored = defaults.dictionary(forKey: seenKey) as? [String: Double] ?? [:]
        seen = stored.mapValues { Date(timeIntervalSince1970: $0) }
    }

    private func reach(_ address: String) -> CoachClient? { gym?.coach(at: address) ?? CoachClient.make(address) }

    private struct ConfigurationProblem: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Keep the current coach and cached answers until the replacement
    /// responds. A household change invalidates a pending connection.
    func connect(to address: String) async throws -> CoachServiceStatus {
        guard let candidate = reach(address) else { throw CoachError.badAddress }
        let check = generation
        let status = try await candidate.status()
        try Task.checkCancellation()
        guard check == generation else { throw CancellationError() }
        guard status.ok, status.modelReachable != nil || status.ouraConfigured != nil else {
            throw ConfigurationProblem(message: "No AI coach answered at this address.")
        }
        if !status.profiles.isEmpty, profileKeys.isDisjoint(with: status.profiles.map(\.key)) {
            throw ConfigurationProblem(message: "The coach at this address doesn’t know anybody in your gym.")
        }
        if candidate.baseURL != client?.baseURL { reset() }
        client = candidate
        server = candidate.baseURL.absoluteString
        defaults.set(server, forKey: serverKey)
        service = Slot(value: status, loaded: Date())
        return status
    }

    func disconnect() {
        reset()
        client = nil
        server = ""
        // An explicit empty address suppresses an advertised default.
        defaults.set("", forKey: serverKey)
    }

    var modelDown: Bool { service.value?.modelReachable == false }

    private func reset() {
        generation += 1
        todayRequests.removeAll()
        adding = [:]; addError = [:]; savedCustom = []; savingCustom = [:]
        service = Slot(); today = [:]; thread = [:]; oura = [:]; notes = [:]; removingNotes = [:]; asking = [:]; switching = [:]
        switched = [:]; stillWriting = []; away = [:]; savingAway = []
    }

    // MARK: Loading

    /// What the sheet shows, all at once: the service's state, today and the conversation.
    func open(profile: String) async {
        async let status: Void = loadService()
        async let plan: Void = loadToday(profile: profile)
        async let conversation: Void = loadThread(profile: profile)
        _ = await (status, plan, conversation)
    }

    /// Today for Lift's dot, quietly and at most once a minute.
    func peek(profile: String) async {
        let slot = today[profile]
        if slot?.loading == true { return }
        if let loaded = slot?.loaded, Date().timeIntervalSince(loaded) < 60 { return }
        await loadToday(profile: profile, quiet: true)
    }

    func loadService() async {
        guard let client else { service.error = .badAddress; return }
        let generation = self.generation
        service.loading = true
        let result = await Self.outcome { try await client.status() }
        guard generation == self.generation else { return }
        service.loading = false
        // A load cancelled with the view that asked for it keeps what was shown, rather than an error.
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let value): service = Slot(value: value, loaded: Date())
        case .failure(let error): service.error = error
        }
    }

    /// `quiet` leaves `loading` alone, so a refresh under what's shown doesn't flicker.
    func loadToday(profile: String, quiet: Bool = false) async {
        guard let client else { today[profile, default: Slot()].error = .badAddress; return }
        let generation = self.generation
        // An earlier refresh must not replace a conversation edit or a new trip.
        todayRequests[profile, default: 0] += 1
        let request = todayRequests[profile]
        if !quiet { today[profile, default: Slot()].loading = true }
        let result = await Self.outcome { try await client.today(profile: profile) }
        guard generation == self.generation, request == todayRequests[profile] else { return }
        today[profile, default: Slot()].loading = false
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let value): take(value, profile: profile)
        case .failure(let error): today[profile, default: Slot()].error = error
        }
    }

    /// A fresh today, and the notes that came with it (a service older than notes sends none, and keeps what's shown).
    private func take(_ value: CoachToday, profile: String) {
        today[profile] = Slot(value: value, loaded: Date())
        if let list = value.notes { notes[profile] = Slot(value: list, loaded: Date()) }
        if value.awayKnown { away[profile] = Slot(value: CoachAwayAnswer(away: value.away), loaded: Date()) }
    }

    func loadThread(profile: String) async {
        guard let client else { thread[profile, default: Slot()].error = .badAddress; return }
        let generation = self.generation
        thread[profile, default: Slot()].loading = true
        let result = await Self.outcome { try await client.chat(profile: profile, limit: 50) }
        guard generation == self.generation else { return }
        thread[profile, default: Slot()].loading = false
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let value): thread[profile] = Slot(value: value, loaded: Date())
        case .failure(let error): thread[profile, default: Slot()].error = error
        }
    }

    /// While the brief or the report is still being written: ask again every 3 s, for up to a minute. Cancelled with
    /// the sheet.
    func pollWhilePending(profile: String) async {
        let generation = self.generation
        stillWriting.remove(profile)
        for _ in 0..<20 {
            guard today[profile]?.value?.pending == true else { return }
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, generation == self.generation else { return }
            await loadToday(profile: profile, quiet: true)
            guard generation == self.generation else { return }
        }
        if today[profile]?.value?.pending == true { stillWriting.insert(profile) }
    }

    // MARK: The conversation

    /// Sends a message. Not tied to the sheet: closing it doesn't stop the answer, which can take about 30 seconds.
    func send(_ text: String, profile: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, asking[profile]?.working != true else { return }
        guard let client else { asking[profile] = Ask(text: text, started: Date(), problem: .badAddress); return }
        let generation = self.generation
        asking[profile] = Ask(text: text, started: Date())
        Task { [weak self] in
            let result = await Self.outcome { try await client.send(profile: profile, text: text) }
            guard let self, generation == self.generation else { return }
            switch result {
            case .success(let answer):
                var messages = answer.messages
                if messages.isEmpty, let reply = answer.reply {
                    // An answer without the thread: what was there, the question and the reply.
                    let asked = CoachMessage(id: "local-\(UUID().uuidString)", role: CoachMessage.Role.user, text: text, at: Date())
                    messages = (self.thread[profile]?.value ?? []) + [asked, reply]
                }
                self.thread[profile] = Slot(value: messages, loaded: Date())
                self.asking[profile] = nil
                if self.away[profile]?.value?.away?.away == true || self.today[profile]?.value?.plan?.isGym == true {
                    await self.loadToday(profile: profile, quiet: true)
                }
                guard generation == self.generation else { return }
                // The coach saved or removed a planning note: the list under Today changes with it.
                if (answer.reply ?? messages.last(where: \.fromCoach))?.changesNotes == true { await self.loadNotes(profile: profile) }
            case .failure(let error):
                self.asking[profile]?.problem = error
                // A 503 here means the model is down: say so at the top too.
                if error.isUnavailable { await self.loadService() }
            }
        }
    }

    func sendAgain(profile: String) {
        guard let ask = asking[profile], !ask.working else { return }
        asking[profile] = nil
        send(ask.text, profile: profile)
    }

    func discardAsk(profile: String) {
        if asking[profile]?.working == false { asking[profile] = nil }
    }

    func clearThread(profile: String) async -> CoachError? {
        guard let client else { return .badAddress }
        let generation = self.generation
        let result = await Self.outcome { try await client.clearChat(profile: profile) }
        guard generation == self.generation else { return nil }
        if case .failure(let error) = result { return error }
        thread[profile] = Slot(value: [], loaded: Date())
        return nil
    }

    // MARK: Today's version

    /// Puts that version of today's plan on the trainer. Run it in a task of its own: it changes the trainer, so
    /// closing the sheet mustn't cancel it.
    func add(_ card: CoachWorkoutCard, profile: String, gym: HomeGymStore) async {
        guard let client, profile == gym.profileKey, adding[profile] == nil, switching[profile] == nil else { return }
        let generation = self.generation
        adding[profile] = card.id
        addError[card.id] = nil
        let result = await Self.outcome { try await client.addWorkout(profile: profile, id: card.id) }
        guard generation == self.generation else { return }
        adding[profile] = nil
        todayRequests[profile, default: 0] += 1
        switch result {
        case .success(let value):
            take(value, profile: profile)
            if !card.plan.isGym { await gym.refresh() }
        case .failure(let error):
            addError[card.id] = error.localizedDescription
            await loadToday(profile: profile)
        }
    }

    /// Saves the preview as a Custom workout; Today isn't touched.
    func saveCustom(_ card: CoachWorkoutCard, profile: String, gym: HomeGymStore) async {
        guard let client, profile == gym.profileKey, savingCustom[profile] == nil, adding[profile] == nil else { return }
        let generation = self.generation
        savingCustom[profile] = card.id
        addError[card.id] = nil
        let result = await Self.outcome { try await client.saveCustom(profile: profile, id: card.id) }
        guard generation == self.generation else { return }
        savingCustom[profile] = nil
        switch result {
        case .success:
            savedCustom.insert(card.id)
            await gym.reloadCustoms()
        case .failure(let error):
            addError[card.id] = error.localizedDescription
        }
    }

    func switchTier(to tier: String, profile: String) async {
        guard let client, adding[profile] == nil, switching[profile] == nil else { return }
        let generation = self.generation
        switching[profile] = tier
        switched[profile] = nil
        let result = await Self.outcome { try await client.switchTier(profile: profile, to: tier) }
        guard generation == self.generation else { return }
        switching[profile] = nil
        switch result {
        case .success(let value):
            take(value, profile: profile)
            switched[profile] = .switched(value.tier?.current ?? tier)
        case .failure(let error):
            switched[profile] = .failed(tier: tier, error: error)
            // The plan may have changed somewhere else: show what's on the trainer now.
            if error.status == 409 { await loadToday(profile: profile, quiet: true) }
        }
    }

    // MARK: Planning notes

    func loadNotes(profile: String) async {
        guard let client else { notes[profile, default: Slot()].error = .badAddress; return }
        let generation = self.generation
        notes[profile, default: Slot()].loading = true
        let result = await Self.outcome { try await client.notes(profile: profile) }
        guard generation == self.generation else { return }
        notes[profile, default: Slot()].loading = false
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let value): notes[profile] = Slot(value: value, loaded: Date())
        case .failure(let error): notes[profile, default: Slot()].error = error
        }
    }

    /// Removes a planning note, so the planner stops using it, then shows the list again. One the coach
    /// doesn't know any more (404) is gone already. The error when it couldn't. Run it in a task of its own: it changes
    /// what the planner reads, so closing the sheet mustn't cancel it.
    func removeNote(_ id: String, profile: String) async -> CoachError? {
        guard let client else { return .badAddress }
        guard removingNotes[profile]?.contains(id) != true else { return nil }
        let generation = self.generation
        removingNotes[profile, default: []].insert(id)
        defer { if generation == self.generation { removingNotes[profile]?.remove(id) } }
        let result = await Self.outcome { try await client.removeNote(profile: profile, id: id) }
        guard generation == self.generation else { return nil }
        if case .failure(let error) = result, error.status != 404 { return error }
        // Gone: off the list now, then the coach's list.
        notes[profile]?.value?.removeAll { $0.id == id }
        await loadNotes(profile: profile)
        return nil
    }

    // MARK: Away

    /// The person's time away, or none (the plane's state, for people whose today isn't loaded).
    func loadAway(profile: String) async {
        guard let client else { away[profile, default: Slot()].error = .badAddress; return }
        let generation = self.generation
        away[profile, default: Slot()].loading = true
        let result = await Self.outcome { try await client.away(profile: profile) }
        guard generation == self.generation else { return }
        away[profile, default: Slot()].loading = false
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let value): away[profile] = Slot(value: CoachAwayAnswer(away: value), loaded: Date())
        case .failure(let error): away[profile, default: Slot()].error = error
        }
    }

    /// Away from today until the morning of `back`, for each of `profiles`; or back (`back` nil). The first error,
    /// after trying them all. Run it in a task of its own: it changes what the planner does, so closing the sheet
    /// mustn't cancel it.
    func setAway(back: Date?, profiles: [String]) async -> CoachError? {
        guard let client else { return .badAddress }
        let generation = self.generation
        var first: CoachError?
        for profile in profiles where !savingAway.contains(profile) {
            guard generation == self.generation else { return nil }
            savingAway.insert(profile)
            let result: Result<CoachAway?, CoachError>
            if let back {
                let day = CoachAway.text(back)
                result = await Self.outcome { try await client.setAway(profile: profile, back: day) }
            } else {
                result = await Self.outcome { try await client.clearAway(profile: profile); return nil }
            }
            guard generation == self.generation else { return nil }
            savingAway.remove(profile)
            switch result {
            case .success(let value):
                away[profile] = Slot(value: CoachAwayAnswer(away: value), loaded: Date())
                today[profile] = Slot()
                await loadToday(profile: profile)
            case .failure(let error): first = first ?? error
            }
        }
        return first
    }

    // MARK: Oura

    func loadOura(profile: String) async {
        guard let client else { oura[profile, default: Slot()].error = .badAddress; return }
        let generation = self.generation
        oura[profile, default: Slot()].loading = true
        let result = await Self.outcome { try await client.oura(profile: profile) }
        guard generation == self.generation else { return }
        oura[profile, default: Slot()].loading = false
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let value): oura[profile] = Slot(value: value, loaded: Date())
        case .failure(let error): oura[profile, default: Slot()].error = error
        }
    }

    /// Oura's sign-in page for this person. A coach behind the home server hands out a link that works without the phone's
    /// key; an older one has a page of its own.
    func ouraPage(profile: String) async throws -> URL {
        guard let client else { throw CoachError.badAddress }
        if !fromServer, let page = oura[profile]?.value?.connectURL { return page }
        return try await client.connectOura(profile: profile)
    }

    func disconnectOura(profile: String) async -> CoachError? {
        guard let client else { return .badAddress }
        let generation = self.generation
        let result = await Self.outcome { try await client.disconnectOura(profile: profile) }
        guard generation == self.generation else { return nil }
        if case .failure(let error) = result { return error }
        await ouraChanged(profile: profile)
        return nil
    }

    /// After the Oura page closes (connected or not) or a disconnect: the connection and today's numbers again.
    func ouraChanged(profile: String) async {
        async let connection: Void = loadOura(profile: profile)
        async let scores: Void = loadToday(profile: profile, quiet: true)
        _ = await (connection, scores)
    }

    // MARK: Lift's dot

    /// The coach wrote something (a brief, a report) since the sheet last showed its words.
    func hasNews(profile: String) -> Bool {
        guard let newest = today[profile]?.value?.newestWriting else { return false }
        return newest > (seen[profile] ?? .distantPast)
    }

    /// The sheet is showing the coach's words: now (or the newest words' time, if the coach's clock is ahead). Nothing
    /// while nothing has loaded, so a sheet opened while the coach was away doesn't hide words it never showed.
    func markSeen(profile: String) {
        guard let shown = today[profile]?.value else { return }
        let mark = max(Date(), shown.newestWriting ?? .distantPast)
        guard mark != seen[profile] else { return }
        seen[profile] = mark
        defaults.set(seen.mapValues(\.timeIntervalSince1970), forKey: seenKey)
    }

    // MARK: Plumbing

    private nonisolated static func outcome<T: Sendable>(_ load: @Sendable () async throws -> T) async -> Result<T, CoachError> {
        do { return .success(try await load()) }
        catch let error as CoachError { return .failure(error) }
        catch { return .failure(.transport(error)) }
    }
}
