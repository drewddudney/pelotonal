import Foundation
import os

// The household's AI coach, whichever one it runs, with the name it gave it. Contract: COACH_API.md (v1) in the public
// project's `coach` folder.
//
// - `GET    /v1/status`                        is it up, is its model reachable, is Oura set up
// - `GET    /v1/profiles/{p}/today`            the plan, its version (tier), Oura, the coach's brief, the last workout's report,
//                                              the person's planning notes
// - `POST   /v1/profiles/{p}/today/tier`       {"tier": "lower" | "higher"} puts that version on the trainer -> today
// - `GET    /v1/profiles/{p}/chat?limit=50`    the conversation, oldest first
// - `POST   /v1/profiles/{p}/chat`             {"text"} -> {"reply", "messages"}; can take about 30 seconds
// - `DELETE /v1/profiles/{p}/chat`             clears it (204)
// - `GET    /v1/profiles/{p}/oura`             {"configured", "connected", "connectURL", "latest"}
// - `POST   /v1/profiles/{p}/oura/connect`     {"url"}: where this person signs in at Oura, for one sign-in
// - `POST   /v1/profiles/{p}/oura/disconnect`  forgets the person's Oura connection (204)
// - `GET    /v1/profiles/{p}/notes`            the planning notes that still count, newest first
// - `DELETE /v1/profiles/{p}/notes/{id}`       removes one (204; 404 for an id it doesn't know)
//
// The phone asks its home server, which passes the question on (`GymMe.coach`): the base URL is the server's address and
// that path, and the phone signs in as it does for everything else there. A home server that doesn't know coaches yet
// leaves the address to the phone; such a coach goes by the Tailscale login and gets no key of the server.
//
// Read tolerantly, as Daily Lift is: a field may be null or missing (it takes its default), a value of the wrong type
// reads as missing, an unreadable list entry is skipped, and unknown fields are ignored.

/// What the household calls its coach. The words on every page use it.
public enum Coach {
    public static let standard = "Coach"
    private static let current = OSAllocatedUnfairLock<String?>(initialState: HouseholdDirectory.cached()?.coachName)
    public static var name: String { current.withLock { $0 } ?? standard }
    public static func rename(_ name: String?) { current.withLock { $0 = name } }
}

/// What the coach's things are saved under, on the phone and as records in iCloud. The words are older than the coach's own
/// name: another one would lose somebody's coach, their read notes or their alerts.
public enum CoachKeys {
    /// The Event kind of its morning note, and the phone's switch for it.
    public static let note = "aster"
    public static let category = "homegym.aster"
    /// An address typed on this phone: the first household's, and any other's with the server after it.
    public static let server = "asterServer"
    public static func server(_ scope: String) -> String { server + "." + scope }
    public static func seen(_ scope: String) -> String { "asterSeen." + scope }
    public static let subscriptions = "aster-me-"
}

// MARK: - Today

/// A profile as the coach names it.
public struct CoachProfile: Decodable, Equatable, Sendable {
    public var key: String
    public var name: String?
    public init(key: String, name: String? = nil) { self.key = key; self.name = name }

    enum CodingKeys: String, CodingKey { case key, name }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        name = c.soft(String.self, .name)
    }
}

/// Words the coach wrote, and when: the morning brief, a workout's report. Without text there's no note.
///
/// The coach also sends the words in pieces the app lays out: a `headline` of a few words, one `line`, and the brief's
/// `tips` (up to two, a few words each) or the report's `next` ("Keep the rests short."). `text` is all of it joined;
/// an older coach's notes have only `text`.
public struct CoachNote: Decodable, Equatable, Sendable {
    public var text: String
    public var at: Date?
    public var headline: String?
    public var line: String?
    public var tips: [String]
    public var next: String?
    public init(text: String, at: Date? = nil, headline: String? = nil, line: String? = nil, tips: [String] = [], next: String? = nil) {
        self.text = text; self.at = at; self.headline = headline; self.line = line; self.tips = tips; self.next = next
    }

    /// Laid out in pieces: a headline and its line.
    public var isShort: Bool { headline != nil && line != nil }

    enum CodingKeys: String, CodingKey { case text, at, headline, line, tips, next }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let text = (c.soft(String.self, .text) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw DecodingError.dataCorruptedError(forKey: .text, in: c, debugDescription: "No text") }
        self.text = text
        at = c.softDate(.at)
        headline = c.softWords(.headline)
        line = c.softWords(.line)
        tips = c.softList(String.self, .tips).compactMap(Self.words)
        next = c.softWords(.next)
    }

    static func words(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// A finished workout's figures: today's, or (`compare`) the last one of the same kind, with its day and title.
public struct CoachWorkoutFigures: Decodable, Equatable, Sendable {
    public var minutes: Int?
    public var volumeLb: Double?
    public var sets: Int?
    public var reps: Int?
    public var date: String?
    public var title: String?
    public init(minutes: Int? = nil, volumeLb: Double? = nil, sets: Int? = nil, reps: Int? = nil, date: String? = nil, title: String? = nil) {
        self.minutes = minutes; self.volumeLb = volumeLb; self.sets = sets; self.reps = reps; self.date = date; self.title = title
    }

    enum CodingKeys: String, CodingKey { case minutes, volumeLb, sets, reps, date, title }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        minutes = c.softInt(.minutes)
        volumeLb = c.softDouble(.volumeLb)
        sets = c.softInt(.sets)
        reps = c.softInt(.reps)
        date = c.soft(String.self, .date)
        title = c.soft(String.self, .title)
    }
}

/// A movement worth a look in a finished workout, from the numbers alone: heavier or lighter than last time, faded
/// across its sets, or held steady ("Bench Press", up, "54 lb, up from 50").
public struct CoachStandout: Decodable, Equatable, Sendable {
    public enum Kind: String, Sendable { case up, faded, down, held }
    public var name: String
    /// Nil for a kind this app doesn't know (shown plainly).
    public var kind: Kind?
    public var text: String
    public init(name: String, kind: Kind?, text: String) { self.name = name; self.kind = kind; self.text = text }

    enum CodingKeys: String, CodingKey { case name, kind, text }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let name = c.softWords(.name), let text = c.softWords(.text) else {
            throw DecodingError.dataCorruptedError(forKey: .name, in: c, debugDescription: "No name or text")
        }
        self.name = name
        self.text = text
        kind = c.soft(String.self, .kind).flatMap(Kind.init(rawValue:))
    }
}

/// Today's trainer assignment or a day-specific gym workout on the phone.
public struct CoachPlan: Decodable, Equatable, Sendable {
    /// A movement in a block: its name, reps, and mode words.
    public struct Item: Decodable, Equatable, Sendable {
        public var name: String
        public var reps: Int?
        /// Display words: Warm-up, Burnout, Drop set, Eccentric, Chains, Spotter.
        public var modes: [String]
        public var imageAssetId: String?
        public var loadHint: String?
        public var basis: String?
        public init(name: String, reps: Int? = nil, modes: [String] = []) { self.name = name; self.reps = reps; self.modes = modes }

        enum CodingKeys: String, CodingKey { case name, reps, modes, imageAssetId, loadHint, basis }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let name = (c.soft(String.self, .name) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw DecodingError.dataCorruptedError(forKey: .name, in: c, debugDescription: "No name") }
            self.name = name
            reps = c.softInt(.reps)
            imageAssetId = c.soft(String.self, .imageAssetId)
            loadHint = c.soft(String.self, .loadHint)
            basis = c.soft(String.self, .basis)
            modes = c.softList(String.self, .modes).filter { !$0.isEmpty }
        }
    }

    public struct Block: Decodable, Equatable, Sendable {
        public var rounds: Int?
        public var items: [Item]
        public init(rounds: Int? = nil, items: [Item] = []) { self.rounds = rounds; self.items = items }

        enum CodingKeys: String, CodingKey { case rounds, items }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            rounds = c.softInt(.rounds)
            items = c.softList(Item.self, .items)
        }
    }

    public enum Status {
        public static let planned = "planned", inProgress = "in_progress", completed = "completed"
    }

    /// `Status`: planned, in_progress, completed.
    public var status: String?
    /// Travel plans use ordinary equipment and have no trainer assignment.
    public var kind: String? = nil
    public var equipment: String? = nil
    public var cardId: String?
    public var restSec: Int?
    public var isGym: Bool { kind == "gym" }
    public var workoutId: String?
    public var title: String?
    /// The length at the person's own pace.
    public var minutes: Int?
    /// The length the trainer shows.
    public var trainerMinutes: Int?
    public var sets: Int?
    public var blocks: [Block]

    public init(status: String? = nil, workoutId: String? = nil, title: String? = nil, minutes: Int? = nil,
                trainerMinutes: Int? = nil, sets: Int? = nil, blocks: [Block] = []) {
        self.status = status; self.workoutId = workoutId; self.title = title; self.minutes = minutes
        self.trainerMinutes = trainerMinutes; self.sets = sets; self.blocks = blocks
    }

    enum CodingKeys: String, CodingKey { case status, workoutId, title, minutes, trainerMinutes, sets, blocks, kind, equipment, cardId, restSec }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = c.soft(String.self, .status)
        kind = c.soft(String.self, .kind)
        equipment = c.soft(String.self, .equipment)
        cardId = c.soft(String.self, .cardId)
        restSec = c.softInt(.restSec)
        workoutId = c.soft(String.self, .workoutId)
        title = c.soft(String.self, .title)
        minutes = c.softInt(.minutes)
        trainerMinutes = c.softInt(.trainerMinutes)
        sets = c.softInt(.sets)
        blocks = c.softList(Block.self, .blocks).filter { !$0.items.isEmpty }
    }
}

/// Which version of today's plan is on the trainer, which one the coach recommends and why, and the other one.
public struct CoachTier: Decodable, Equatable, Sendable {
    public static let higher = "higher", lower = "lower"

    /// The version that isn't on the trainer, as saved for the day.
    public struct Alternate: Decodable, Equatable, Sendable {
        public var tier: String?
        public var minutes: Int?
        public var sets: Int?
        public init(tier: String? = nil, minutes: Int? = nil, sets: Int? = nil) { self.tier = tier; self.minutes = minutes; self.sets = sets }

        enum CodingKeys: String, CodingKey { case tier, minutes, sets }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            tier = c.soft(String.self, .tier)
            minutes = c.softInt(.minutes)
            sets = c.softInt(.sets)
        }
    }

    /// higher or lower.
    public var current: String?
    /// higher or lower; nil without Oura numbers for the day.
    public var recommended: String?
    public var reason: String?
    /// False once the workout started or was done, or without a saved alternate.
    public var canSwitch: Bool
    public var alternate: Alternate?

    public init(current: String? = nil, recommended: String? = nil, reason: String? = nil, canSwitch: Bool = false,
                alternate: Alternate? = nil) {
        self.current = current; self.recommended = recommended; self.reason = reason; self.canSwitch = canSwitch
        self.alternate = alternate
    }

    enum CodingKeys: String, CodingKey { case current, recommended, reason, canSwitch, alternate }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        current = c.soft(String.self, .current)
        recommended = c.soft(String.self, .recommended)
        reason = c.soft(String.self, .reason).flatMap { $0.isEmpty ? nil : $0 }
        canSwitch = c.soft(Bool.self, .canSwitch) ?? false
        alternate = c.soft(Alternate.self, .alternate)
    }

    /// The version a switch puts on the trainer: the saved alternate's (the other one when it doesn't say), nil when
    /// the day can't switch.
    public var switchTarget: String? {
        guard canSwitch, let alternate else { return nil }
        if let tier = alternate.tier, Self.known(tier) { return tier != current ? tier : nil }
        switch current {
        case Self.higher: return Self.lower
        case Self.lower: return Self.higher
        default: return nil
        }
    }

    /// The coach recommends the version that isn't on the trainer.
    public var recommendsSwitch: Bool {
        guard let recommended, let current, Self.known(recommended), Self.known(current) else { return false }
        return recommended != current
    }

    public static func known(_ tier: String) -> Bool { tier == higher || tier == lower }

    /// "Full version", "Lighter version".
    public static func name(_ tier: String) -> String {
        switch tier {
        case higher: return "Full version"
        case lower: return "Lighter version"
        default: return tier.prefix(1).uppercased() + tier.dropFirst() + " version"
        }
    }

    /// "Switch to the lighter version · 44 min".
    public static func switchLabel(to tier: String, minutes: Int?) -> String {
        let words = "Switch to the \(name(tier).lowercased())"
        guard let minutes, minutes > 0 else { return words }
        return "\(words) · \(minutes) min"
    }
}

/// A day's Oura scores, for a person who connected Oura. `{"connected": false}` for one who hasn't, and no `day` or
/// numbers while the day's scores aren't in yet (the ring syncs after waking).
public struct CoachOura: Decodable, Equatable, Sendable {
    public var connected: Bool
    public var day: String?
    public var readiness: Int?
    public var sleep: Int?
    /// Milliseconds.
    public var hrv: Double?
    public var restingHr: Double?
    public var resilience: String?
    /// Degrees from the person's baseline.
    public var temperature: Double?

    public init(connected: Bool, day: String? = nil, readiness: Int? = nil, sleep: Int? = nil, hrv: Double? = nil,
                restingHr: Double? = nil, resilience: String? = nil, temperature: Double? = nil) {
        self.connected = connected; self.day = day; self.readiness = readiness; self.sleep = sleep; self.hrv = hrv
        self.restingHr = restingHr; self.resilience = resilience; self.temperature = temperature
    }

    /// The day has at least one of the three numbers the app shows.
    public var hasScores: Bool { connected && (readiness != nil || sleep != nil || hrv != nil) }

    enum CodingKeys: String, CodingKey { case connected, day, readiness, sleep, hrv, restingHr, resilience, temperature }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        connected = c.soft(Bool.self, .connected) ?? false
        day = c.soft(String.self, .day)
        readiness = c.softInt(.readiness)
        sleep = c.softInt(.sleep)
        hrv = c.softDouble(.hrv)
        restingHr = c.softDouble(.restingHr)
        resilience = c.soft(String.self, .resilience)
        temperature = c.softDouble(.temperature)
    }
}

/// The last workout and the coach's report on it.
public struct CoachLastWorkout: Decodable, Equatable, Sendable {
    public var activityId: String?
    public var title: String?
    /// The trainer's calendar day, "2026-12-10".
    public var date: String?
    public var minutes: Int?
    public var volumeLb: Double?
    public var sets: Int?
    /// Nil while the coach writes it (`reportPending`) or when the model is offline.
    public var report: CoachNote?
    public var reportPending: Bool
    /// With the report: the workout's figures, the last one of the same kind (nil for a first), and up to three movements
    /// worth a look, best news first.
    public var stats: CoachWorkoutFigures?
    public var compare: CoachWorkoutFigures?
    public var standouts: [CoachStandout]

    public init(activityId: String? = nil, title: String? = nil, date: String? = nil, minutes: Int? = nil,
                volumeLb: Double? = nil, sets: Int? = nil, report: CoachNote? = nil, reportPending: Bool = false,
                stats: CoachWorkoutFigures? = nil, compare: CoachWorkoutFigures? = nil, standouts: [CoachStandout] = []) {
        self.activityId = activityId; self.title = title; self.date = date; self.minutes = minutes; self.volumeLb = volumeLb
        self.sets = sets; self.report = report; self.reportPending = reportPending
        self.stats = stats; self.compare = compare; self.standouts = standouts
    }

    /// The figures to show: the report's when it has them, else the workout list's.
    public var figures: CoachWorkoutFigures {
        CoachWorkoutFigures(minutes: stats?.minutes ?? minutes, volumeLb: stats?.volumeLb ?? volumeLb,
                            sets: stats?.sets ?? sets, reps: stats?.reps)
    }

    enum CodingKeys: String, CodingKey {
        case activityId, title, date, minutes, volumeLb, sets, report, reportPending, stats, compare, standouts
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        activityId = c.soft(String.self, .activityId)
        title = c.soft(String.self, .title)
        date = c.soft(String.self, .date)
        minutes = c.softInt(.minutes)
        volumeLb = c.softDouble(.volumeLb)
        sets = c.softInt(.sets)
        report = c.soft(CoachNote.self, .report)
        reportPending = c.soft(Bool.self, .reportPending) ?? false
        stats = c.soft(CoachWorkoutFigures.self, .stats)
        compare = c.soft(CoachWorkoutFigures.self, .compare)
        standouts = c.softList(CoachStandout.self, .standouts)
    }
}

/// `GET /v1/profiles/{p}/today`: what the coach says about today. It answers at once; text the coach still has to write is
/// marked pending and written in the background.
public struct CoachToday: Decodable, Equatable, Sendable {
    /// The trainer's calendar day.
    public var date: String?
    public var profile: CoachProfile?
    /// Nil when the day has no Daily Lift yet.
    public var plan: CoachPlan?
    /// Nil when the day's plan has no versions (made by hand, on the phone, or before tiers existed).
    public var tier: CoachTier?
    public var oura: CoachOura?
    /// Nil while pending or when the model is offline.
    public var brief: CoachNote?
    public var briefPending: Bool
    public var lastWorkout: CoachLastWorkout?
    /// The person's planning notes that still count (until today or later), newest first. Nil from a service older
    /// than notes.
    public var notes: [CoachPlanningNote]?
    /// The person's time away, today or coming (nil: none).
    public var away: CoachAway?
    /// The service sent `away` (null when there's none). False from a service older than away.
    public var awayKnown: Bool

    public init(date: String? = nil, profile: CoachProfile? = nil, plan: CoachPlan? = nil, tier: CoachTier? = nil,
                oura: CoachOura? = nil, brief: CoachNote? = nil, briefPending: Bool = false, lastWorkout: CoachLastWorkout? = nil,
                notes: [CoachPlanningNote]? = nil, away: CoachAway? = nil, awayKnown: Bool = false) {
        self.date = date; self.profile = profile; self.plan = plan; self.tier = tier; self.oura = oura; self.brief = brief
        self.briefPending = briefPending; self.lastWorkout = lastWorkout; self.notes = notes
        self.away = away; self.awayKnown = awayKnown || away != nil
    }

    /// The coach is still writing something: ask again in a few seconds.
    public var pending: Bool { briefPending || lastWorkout?.reportPending == true }

    /// When the coach last wrote something shown here (the brief or the report).
    public var newestWriting: Date? { [brief?.at, lastWorkout?.report?.at].compactMap { $0 }.max() }

    enum CodingKeys: String, CodingKey { case date, profile, plan, tier, oura, brief, briefPending, lastWorkout, notes, away }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = c.soft(String.self, .date)
        profile = c.soft(CoachProfile.self, .profile)
        plan = c.soft(CoachPlan.self, .plan)
        tier = c.soft(CoachTier.self, .tier)
        oura = c.soft(CoachOura.self, .oura)
        brief = c.soft(CoachNote.self, .brief)
        briefPending = c.soft(Bool.self, .briefPending) ?? false
        lastWorkout = c.soft(CoachLastWorkout.self, .lastWorkout)
        // Missing, null or not a list: a service without notes.
        notes = (try? c.nestedUnkeyedContainer(forKey: .notes)) == nil ? nil : c.softList(CoachPlanningNote.self, .notes)
        away = c.soft(CoachAway.self, .away)
        awayKnown = c.contains(.away)
    }
}

// MARK: - Away

/// Gym plans appear on the phone during the trip. The day back uses the trainer again.
public struct CoachAway: Decodable, Equatable, Sendable {
    /// The first day away and the day back ("yyyy-MM-dd"): Daily Lift starts again that morning.
    public var from: String
    public var back: String
    /// It has started (today is `from` or later).
    public var away: Bool
    /// Days until `back`.
    public var days: Int

    public init(from: String, back: String, away: Bool = true, days: Int = 0) {
        self.from = from; self.back = back; self.away = away; self.days = days
    }

    enum CodingKeys: String, CodingKey { case from, back, away, days }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let start = c.soft(String.self, .from), Self.day(start) != nil,
              let back = c.soft(String.self, .back), Self.day(back) != nil else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "no dates"))
        }
        from = start
        self.back = back
        away = c.soft(Bool.self, .away) ?? true
        days = max(0, c.softInt(.days) ?? 0)
    }

    /// The day back, as a calendar day in this phone's calendar.
    public var backDay: Date? { Self.day(back) }

    /// "yyyy-MM-dd" as the start of that day in `calendar`; nil for anything else.
    public static func day(_ text: String, calendar: Calendar = .current) -> Date? {
        let parts = text.split(separator: "-")
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        let components = DateComponents(year: year, month: month, day: day)
        guard components.isValidDate(in: calendar), let date = calendar.date(from: components) else { return nil }
        return date
    }

    /// A day as "yyyy-MM-dd" in `calendar`.
    public static func text(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

/// `…/away`: the person's time away, or none.
public struct CoachAwayAnswer: Decodable, Equatable, Sendable {
    public var away: CoachAway?
    public init(away: CoachAway?) { self.away = away }
    enum CodingKeys: String, CodingKey { case away }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        away = c.soft(CoachAway.self, .away)
    }
}

// MARK: - Planning notes

/// Something the person told the coach that the planner uses for their next Daily Lifts: a sore knee, a movement to leave
/// out or to have more of. Kept per profile by the coach; it counts from `from` to `until`. A saved one comes on the
/// coach's chat message (`noted`), in `today.notes` and from `…/notes`; a removed one on the message that removed it
/// (`forgot`, often with only its id and text). Without an id or text there's no note.
public struct CoachPlanningNote: Decodable, Equatable, Identifiable, Sendable {
    public var id: String
    public var text: String
    /// Movements or words the planner leaves out ("lunges").
    public var avoid: [String]
    /// Ones it favours.
    public var prefer: [String]
    /// The first Daily Lift day it counts for, "2026-12-11".
    public var from: String?
    /// The last one, inclusive.
    public var until: String?
    /// When the coach saved it.
    public var at: Date?

    public init(id: String, text: String, avoid: [String] = [], prefer: [String] = [], from: String? = nil,
                until: String? = nil, at: Date? = nil) {
        self.id = id; self.text = text; self.avoid = avoid; self.prefer = prefer; self.from = from; self.until = until
        self.at = at
    }

    enum CodingKeys: String, CodingKey { case id, text, avoid, prefer, from, until, at }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = (c.soft(String.self, .id) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let text = (c.soft(String.self, .text) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !text.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .text, in: c, debugDescription: "No id or text")
        }
        self.id = id
        self.text = text
        avoid = Self.terms(c.softList(String.self, .avoid))
        prefer = Self.terms(c.softList(String.self, .prefer))
        from = c.soft(String.self, .from)
        until = c.soft(String.self, .until)
        at = c.softDate(.at)
    }

    private static func terms(_ words: [String]) -> [String] {
        words.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}

/// `GET …/notes`.
public struct CoachPlanningNotes: Decodable, Equatable, Sendable {
    public var notes: [CoachPlanningNote]
    public init(notes: [CoachPlanningNote] = []) { self.notes = notes }

    enum CodingKeys: String, CodingKey { case notes }
    public init(from decoder: Decoder) throws {
        notes = try decoder.container(keyedBy: CodingKeys.self).softList(CoachPlanningNote.self, .notes)
    }
}

// MARK: - The conversation

/// A suggestion under one of the coach's messages, shown as a button. The coach never changes anything by itself from a chat
/// message: tapping the button calls the route the action names.
public struct CoachAction: Decodable, Equatable, Sendable {
    public static let switchTier = "switch_tier"

    /// `switch_tier` (→ `POST …/today/tier`); other types are kept and not shown.
    public var type: String
    public var tier: String?
    public var label: String?

    public init(type: String, tier: String? = nil, label: String? = nil) { self.type = type; self.tier = tier; self.label = label }

    /// This build can carry it out.
    public var isKnown: Bool { type == Self.switchTier && tier.map(CoachTier.known) == true }

    /// The button's words: the coach's own, else "Switch to the lighter version".
    public var title: String {
        if let label = label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty { return label }
        return tier.map { CoachTier.switchLabel(to: $0, minutes: nil) } ?? "Do it"
    }

    enum CodingKeys: String, CodingKey { case type, tier, label }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try c.decode(String.self, forKey: .type)
        tier = c.soft(String.self, .tier)
        label = c.soft(String.self, .label)
    }
}

public struct CoachWorkoutCard: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let day: String
    public let plan: CoachPlan
    /// A workout of its own for the Custom tab: it can't be added to Today.
    public let custom: Bool
    /// The Tonal workout this preview was saved as, once it's in Custom Workouts.
    public let savedWorkoutId: String?

    enum CodingKeys: String, CodingKey { case id, day, plan, custom, savedWorkoutId }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        day = try c.decode(String.self, forKey: .day)
        plan = try c.decode(CoachPlan.self, forKey: .plan)
        custom = c.soft(Bool.self, .custom) ?? false
        savedWorkoutId = c.soft(String.self, .savedWorkoutId)
    }
}

/// What `POST …/custom/add` saved.
public struct CoachSavedWorkout: Decodable, Equatable, Sendable {
    public let workoutId: String
    public let title: String?
}

public struct CoachMessage: Decodable, Equatable, Identifiable, Sendable {
    public enum Role {
        public static let user = "user", coach = "coach"
    }

    public var id: String
    /// `Role`: user or coach.
    public var role: String
    public var text: String
    public var at: Date?
    public var workout: CoachWorkoutCard?
    public var action: CoachAction?
    /// The planning note the coach saved from what the person said (on the coach's messages), if it saved one.
    public var noted: CoachPlanningNote?
    /// Notes the coach removed because the person asked it to.
    public var forgot: [CoachPlanningNote]

    public init(id: String, role: String, text: String, at: Date? = nil, action: CoachAction? = nil,
                noted: CoachPlanningNote? = nil, forgot: [CoachPlanningNote] = []) {
        self.id = id; self.role = role; self.text = text; self.at = at; self.action = action
        self.noted = noted; self.forgot = forgot
    }

    public var fromCoach: Bool { role != Role.user }

    /// The coach saved or removed a planning note with this message.
    public var changesNotes: Bool { noted != nil || !forgot.isEmpty }

    enum CodingKeys: String, CodingKey { case id, role, text, at, action, noted, forgot, workout }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = (c.soft(String.self, .text) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        role = c.soft(String.self, .role) ?? Role.coach
        guard !text.isEmpty else { throw DecodingError.dataCorruptedError(forKey: .text, in: c, debugDescription: "No text") }
        at = c.softDate(.at)
        workout = c.soft(CoachWorkoutCard.self, .workout)
        action = c.soft(CoachAction.self, .action)
        noted = c.soft(CoachPlanningNote.self, .noted)
        forgot = c.softList(CoachPlanningNote.self, .forgot)
        // Messages are listed by id; one without gets an id from what it is.
        id = c.soft(String.self, .id) ?? "\(role)-\(at?.timeIntervalSince1970 ?? 0)-\(text.unicodeScalars.count)-\(text.prefix(24))"
    }
}

/// `GET …/chat`: the thread, oldest first.
public struct CoachThread: Decodable, Equatable, Sendable {
    public var messages: [CoachMessage]
    public init(messages: [CoachMessage] = []) { self.messages = messages }

    enum CodingKeys: String, CodingKey { case messages }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        messages = c.softList(CoachMessage.self, .messages)
    }
}

/// `POST …/chat`: the coach's answer and the whole thread with it.
public struct CoachChatAnswer: Decodable, Equatable, Sendable {
    public var reply: CoachMessage?
    public var messages: [CoachMessage]
    public init(reply: CoachMessage? = nil, messages: [CoachMessage] = []) { self.reply = reply; self.messages = messages }

    enum CodingKeys: String, CodingKey { case reply, messages }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reply = c.soft(CoachMessage.self, .reply)
        messages = c.softList(CoachMessage.self, .messages)
    }
}

// MARK: - Oura and the service

/// `GET …/oura`: whether Oura is set up on the service, whether this person connected it, where to connect it.
public struct CoachOuraStatus: Decodable, Equatable, Sendable {
    /// False until the Oura API application is set up on the service.
    public var configured: Bool
    public var connected: Bool
    /// A web page (Oura's sign-in, through the service); nil while Oura isn't set up. Only http and https are kept.
    public var connectURL: URL?
    /// The latest scores, as `today.oura`.
    public var latest: CoachOura?

    public init(configured: Bool, connected: Bool, connectURL: URL? = nil, latest: CoachOura? = nil) {
        self.configured = configured; self.connected = connected; self.connectURL = connectURL; self.latest = latest
    }

    enum CodingKeys: String, CodingKey { case configured, connected, connectURL, latest }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        configured = c.soft(Bool.self, .configured) ?? false
        connected = c.soft(Bool.self, .connected) ?? false
        connectURL = c.soft(String.self, .connectURL).flatMap(URL.init(string:)).flatMap { url in
            ["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host != nil ? url : nil
        }
        latest = c.soft(CoachOura.self, .latest)
    }
}

/// `GET /v1/status`.
public struct CoachServiceStatus: Decodable, Equatable, Sendable {
    public var ok: Bool
    public var version: String?
    /// The local model answers.
    public var modelReachable: Bool?
    /// The Oura API application is set up on the service.
    public var ouraConfigured: Bool?
    public var profiles: [CoachProfile]

    public init(ok: Bool = true, version: String? = nil, modelReachable: Bool? = nil, ouraConfigured: Bool? = nil,
                profiles: [CoachProfile] = []) {
        self.ok = ok; self.version = version; self.modelReachable = modelReachable; self.ouraConfigured = ouraConfigured
        self.profiles = profiles
    }

    private struct Model: Decodable {
        var reachable: Bool?
        enum CodingKeys: String, CodingKey { case reachable }
        init(from decoder: Decoder) throws { reachable = try decoder.container(keyedBy: CodingKeys.self).soft(Bool.self, .reachable) }
    }
    private struct Oura: Decodable {
        var configured: Bool?
        enum CodingKeys: String, CodingKey { case configured }
        init(from decoder: Decoder) throws { configured = try decoder.container(keyedBy: CodingKeys.self).soft(Bool.self, .configured) }
    }

    enum CodingKeys: String, CodingKey { case ok, version, model, oura, profiles }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = c.soft(Bool.self, .ok) ?? true
        version = c.soft(String.self, .version)
        modelReachable = c.soft(Model.self, .model)?.reachable
        ouraConfigured = c.soft(Oura.self, .oura)?.configured
        profiles = c.softList(CoachProfile.self, .profiles)
    }
}

// MARK: - The coach's words on a phone

/// The coach's answers come as a lead sentence or two, then points on lines that start with "- ". Split for a phone: the
/// lead as paragraphs, then the points as a list ("- ", "* ", "• ", and "1. " numbered ones). An indented line under a
/// point carries on that point; blank lines end paragraphs.
public enum CoachWords {
    public enum Block: Equatable, Sendable {
        case paragraph(String)
        /// `marker` is "•", or the number with its full stop ("2.").
        case point(marker: String, text: String)
    }

    public static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var lines: [String] = []
        func endParagraph() {
            if !lines.isEmpty { blocks.append(.paragraph(lines.joined(separator: "\n"))) }
            lines = []
        }
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || ["-", "*", "•", "–"].contains(line) {
                // A blank line, or a marker with nothing after it.
                endParagraph()
            } else if let point = point(line) {
                endParagraph()
                if !point.text.isEmpty { blocks.append(point.block) }
            } else if raw.first == " " || raw.first == "\t", lines.isEmpty, case .point(let marker, let text)? = blocks.last {
                blocks[blocks.count - 1] = .point(marker: marker, text: text + " " + line)
            } else {
                lines.append(line)
            }
        }
        endParagraph()
        return blocks
    }

    private static func point(_ line: String) -> (block: Block, text: String)? {
        for marker in ["- ", "* ", "• ", "– "] where line.hasPrefix(marker) {
            let text = line.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
            return (.point(marker: "•", text: text), text)
        }
        let digits = line.prefix(while: \.isNumber)
        let rest = line.dropFirst(digits.count)
        if (1...2).contains(digits.count), rest.hasPrefix(". ") || rest.hasPrefix(") ") {
            let text = rest.dropFirst(2).trimmingCharacters(in: .whitespaces)
            return (.point(marker: digits + ".", text: text), text)
        }
        return nil
    }
}

// MARK: - Client

public enum CoachError: Error, LocalizedError, Equatable {
    /// No answer from the coach: on this phone that usually means Tailscale is off, or its computer is asleep or its coach
    /// service stopped. The detail is the system's text, for logs.
    case unreachable(String)
    /// The phone has no internet at all.
    case offline
    /// The coach answered with an error. `message` is its own plain sentence; `retryAfter` (seconds) comes with 503.
    case server(status: Int, message: String?, retryAfter: Double?)
    /// The answer didn't decode.
    case decoding(String)
    /// The address in Profile → Tonal isn't a web address.
    case badAddress
    /// A profile with characters a path can't carry, or a version that isn't higher or lower.
    case invalidIdentifier
    /// A message must be 1 to 1000 characters.
    case invalidMessage

    /// The coach didn't answer at all.
    public var isUnreachable: Bool {
        switch self {
        case .unreachable, .offline: return true
        default: return false
        }
    }

    public var status: Int? {
        if case .server(let status, _, _) = self { return status }
        return nil
    }

    /// 503: the model or the trainer isn't reachable right now.
    public var isUnavailable: Bool { status == 503 }

    /// The coach's own sentence, when it sent one.
    public var message: String? {
        guard case .server(_, let message, _) = self, let message, !message.isEmpty else { return nil }
        return message
    }

    /// A short headline.
    public var title: String {
        switch self {
        case .unreachable: return "Can’t reach \(Coach.name)"
        case .offline: return "This iPhone isn’t online"
        case .server(let status, _, _):
            switch status {
            case 503: return "\(Coach.name) can’t answer right now"
            case 401, 403: return "Not allowed"
            case 404: return "\(Coach.name) doesn’t know that"
            case 409: return "Can’t do that now"
            case 502: return "The Tonal or Oura answered badly"
            case 400: return "\(Coach.name) didn’t take that"
            default: return "Something went wrong"
            }
        case .decoding: return "\(Coach.name) sent something new"
        case .badAddress: return "Check \(Coach.name)’s address"
        case .invalidIdentifier: return "That can’t be sent"
        case .invalidMessage: return "Too long"
        }
    }

    public var errorDescription: String? {
        switch self {
        case .unreachable:
            return "Check \(Coach.name)’s address in Profile → Gym Server and connect to your household network."
        case .offline:
            return "\(Coach.name) answers again as soon as this iPhone is online."
        case .server(let status, _, let retryAfter):
            var words = message ?? {
                switch status {
                case 503: return "The model or the Tonal isn’t reachable right now."
                case 401, 403: return "This account doesn’t have access to \(Coach.name)."
                case 404: return "\(Coach.name) doesn’t know this profile."
                case 409: return "The workout started, or the plan changed somewhere else."
                case 502: return "The Tonal or Oura answered badly. Try again in a moment."
                default: return "\(Coach.name) answered with error \(status)."
                }
            }()
            if let end = words.last, !".!?…".contains(end) { words += "." }
            if let wait = retryAfter.flatMap(Self.waitWords) { words += " Try again in \(wait)." }
            return words
        case .decoding:
            return "\(Coach.name) sent something this version of the app doesn’t read. Update Pelotonal from TestFlight."
        case .badAddress: return "Enter a secure address without a password or extra parameters."
        case .invalidIdentifier: return "That can’t be sent to \(Coach.name)."
        case .invalidMessage: return "A message to \(Coach.name) is 1 to 1000 characters."
        }
    }

    /// "30 s", "2 min".
    static func waitWords(_ seconds: Double) -> String? {
        guard seconds.isFinite, seconds > 0 else { return nil }
        let whole = Int(seconds.rounded(.up))
        return whole < 90 ? "\(whole) s" : "\(Int((Double(whole) / 60).rounded())) min"
    }

    /// The error for a failed request: no internet at all, or the coach not answering.
    public static func transport(_ error: Error) -> CoachError {
        switch (error as? URLError)?.code {
        case .notConnectedToInternet?, .dataNotAllowed?, .internationalRoamingOff?: return .offline
        default: return .unreachable((error as NSError).localizedDescription)
        }
    }
}

/// The coach service. Stateless: every call is one request; nothing here stores data.
public struct CoachClient: Sendable {
    public let baseURL: URL
    private let session: any CompanionTransport
    private let token: String?

    /// A message is 1 to 1000 characters (Unicode scalars, as the service counts them).
    public static let messageLength = 1...1000

    public init(baseURL: URL, session: (any CompanionTransport)? = nil) {
        self.init(baseURL: baseURL, session: session, token: nil)
    }

    /// `HomeGymClient.coach(at:)` decides when the server's key may go along.
    init(baseURL: URL, session: (any CompanionTransport)?, token: String?) {
        self.baseURL = baseURL
        self.session = session ?? CompanionRequestPolicy.transport
        self.token = token
    }

    public static func make(_ address: String, session: (any CompanionTransport)? = nil) -> CoachClient? {
        guard let endpoint = try? CompanionAddress(address) else { return nil }
        return CoachClient(baseURL: endpoint.url, session: session)
    }

    public func status() async throws -> CoachServiceStatus { try await send(request("/v1/status")) }

    public func today(profile: String) async throws -> CoachToday {
        try await send(request("/v1/profiles/\(Self.checked(profile))/today"))
    }

    /// Puts that version of today's plan on the trainer (it replaces the other one); answers with the new today. 409
    /// when the workout started, the day has no saved alternate, or the plan changed somewhere else.
    public func switchTier(profile: String, to tier: String) async throws -> CoachToday {
        guard CoachTier.known(tier) else { throw CoachError.invalidIdentifier }
        var request = try self.request("/v1/profiles/\(Self.checked(profile))/today/tier", method: "POST", timeout: 60)
        try Self.json(["tier": tier], into: &request)
        return try await send(request)
    }

    /// The conversation, oldest first (`limit` 1–200).
    public func chat(profile: String, limit: Int = 50) async throws -> [CoachMessage] {
        let thread: CoachThread = try await send(request("/v1/profiles/\(Self.checked(profile))/chat",
                                                         query: [URLQueryItem(name: "limit", value: String(min(max(limit, 1), 200)))]))
        return thread.messages
    }

    /// Asks the coach. The answer can take about 30 seconds; 503 when the model is offline.
    public func send(profile: String, text: String) async throws -> CoachChatAnswer {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.messageLength.contains(text.unicodeScalars.count) else { throw CoachError.invalidMessage }
        var request = try self.request("/v1/profiles/\(Self.checked(profile))/chat", method: "POST", timeout: 90)
        try Self.json(["text": text, "cards": "2"], into: &request)
        return try await send(request)
    }

    public func addWorkout(profile: String, id: String) async throws -> CoachToday {
        var request = try self.request("/v1/profiles/\(Self.checked(profile))/today/add", method: "POST", timeout: 60)
        try Self.json(["id": try Self.checked(id)], into: &request)
        return try await send(request)
    }

    /// Saves a Tonal preview to the profile's Custom Workouts. Today's Daily Lift stays as it is.
    public func saveCustom(profile: String, id: String) async throws -> CoachSavedWorkout {
        var request = try self.request("/v1/profiles/\(Self.checked(profile))/custom/add", method: "POST", timeout: 60)
        try Self.json(["id": try Self.checked(id)], into: &request)
        return try await send(request)
    }

    public func clearChat(profile: String) async throws {
        let _: Empty? = try await send(request("/v1/profiles/\(Self.checked(profile))/chat", method: "DELETE"), allowEmpty: true)
    }

    public func oura(profile: String) async throws -> CoachOuraStatus {
        try await send(request("/v1/profiles/\(Self.checked(profile))/oura"))
    }

    /// Where this person signs in at Oura, for one sign-in. 404 from a coach that only has `connectURL`.
    public func connectOura(profile: String) async throws -> URL {
        let link: CoachLink = try await send(request("/v1/profiles/\(Self.checked(profile))/oura/connect", method: "POST"))
        guard link.url.scheme == "https" else { throw CoachError.decoding("not a web address") }
        return link.url
    }

    /// Forgets the person's Oura connection on the service.
    public func disconnectOura(profile: String) async throws {
        let _: Empty? = try await send(request("/v1/profiles/\(Self.checked(profile))/oura/disconnect", method: "POST"),
                                       allowEmpty: true)
    }

    /// The person's planning notes that still count, newest first (as `today.notes`).
    public func notes(profile: String) async throws -> [CoachPlanningNote] {
        let list: CoachPlanningNotes = try await send(request("/v1/profiles/\(Self.checked(profile))/notes"))
        return list.notes
    }

    /// Removes one of the person's planning notes, so the planner stops using it. 404 for an id the service doesn't
    /// know (already removed, or expired).
    public func removeNote(profile: String, id: String) async throws {
        let _: Empty? = try await send(request("/v1/profiles/\(Self.checked(profile))/notes/\(Self.checked(id))", method: "DELETE"),
                                       allowEmpty: true)
    }

    /// The person's time away, or nil.
    public func away(profile: String) async throws -> CoachAway? {
        let answer: CoachAwayAnswer = try await send(request("/v1/profiles/\(Self.checked(profile))/away"))
        return answer.away
    }

    /// Away from today until the morning of `back` ("yyyy-MM-dd"): no Daily Lift and no morning note until then.
    /// Replaces an earlier time away. 400 with the coach's words for a day it won't take (today or earlier, over 90 days).
    public func setAway(profile: String, back: String) async throws -> CoachAway? {
        guard CoachAway.day(back) != nil else { throw CoachError.invalidIdentifier }
        var request = try self.request("/v1/profiles/\(Self.checked(profile))/away", method: "PUT")
        try Self.json(["back": back], into: &request)
        let answer: CoachAwayAnswer = try await send(request)
        return answer.away
    }

    /// Back (early): Daily Lift plans again from the next morning's run.
    public func clearAway(profile: String) async throws {
        let _: Empty? = try await send(request("/v1/profiles/\(Self.checked(profile))/away", method: "DELETE"),
                                       allowEmpty: true)
    }

    // MARK: Plumbing

    private struct Empty: Decodable {}

    private struct ErrorBody: Decodable {
        var error: String?
        var retryAfter: Double?
        enum CodingKeys: String, CodingKey { case error, retryAfter }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            error = c.soft(String.self, .error)
            retryAfter = c.softDouble(.retryAfter) ?? c.soft(String.self, .retryAfter).flatMap(Double.init)
        }
    }

    static func checked(_ value: String) throws -> String {
        do { return try HomeGymClient.checked(value) } catch { throw CoachError.invalidIdentifier }
    }

    private static func json(_ body: [String: String], into request: inout URLRequest) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
    }

    func request(_ path: String, method: String = "GET", query: [URLQueryItem] = [], timeout: TimeInterval = 20) throws -> URLRequest {
        var parts = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        let basePath = parts?.path ?? ""
        parts?.path = (basePath.hasSuffix("/") ? String(basePath.dropLast()) : basePath) + path
        parts?.queryItems = query.isEmpty ? nil : query
        guard let url = parts?.url else { throw CoachError.badAddress }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return request
    }

    private func send<T: Decodable>(_ request: URLRequest) async throws -> T {
        guard let value: T = try await send(request, allowEmpty: false) else { throw CoachError.decoding("empty reply") }
        return value
    }

    private func send<T: Decodable>(_ request: URLRequest, allowEmpty: Bool) async throws -> T? {
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.companionData(for: request)
        } catch {
            throw CoachError.transport(error)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let body = try? JSONDecoder().decode(ErrorBody.self, from: data)
            let message = body?.error?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw CoachError.server(status: status, message: message?.isEmpty == false ? message : nil, retryAfter: body?.retryAfter)
        }
        if allowEmpty && (status == 204 || data.isEmpty) { return nil }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch let DecodingError.keyNotFound(key, context) {
            throw CoachError.decoding("missing \(key.stringValue) at \(context.codingPath.map(\.stringValue).joined(separator: "."))")
        } catch let DecodingError.typeMismatch(_, context) {
            throw CoachError.decoding("wrong type at \(context.codingPath.map(\.stringValue).joined(separator: "."))")
        } catch {
            throw CoachError.decoding(String(describing: type(of: error)))
        }
    }
}

private struct CoachLink: Decodable { let url: URL }

// MARK: - Tolerant reading

private struct CoachSkipped: Decodable { init(from decoder: Decoder) throws {} }

extension KeyedDecodingContainer {
    /// The value, or nil when it's missing, null or of another type.
    fileprivate func soft<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }

    /// A whole number, also from 45.0.
    fileprivate func softInt(_ key: Key) -> Int? {
        if let value = soft(Int.self, key) { return value }
        if let value = soft(Double.self, key), value.isFinite, abs(value) < 1e9 { return Int(value.rounded()) }
        return nil
    }

    fileprivate func softDouble(_ key: Key) -> Double? {
        soft(Double.self, key).flatMap { $0.isFinite ? $0 : nil }
    }

    /// A string with something in it, trimmed.
    fileprivate func softWords(_ key: Key) -> String? {
        soft(String.self, key).flatMap(CoachNote.words)
    }

    /// An ISO 8601 time ("2026-12-11T13:05:00Z"), whatever the decoder's own date setting.
    fileprivate func softDate(_ key: Key) -> Date? {
        soft(String.self, key).flatMap(HomeGymDecoding.parseDate)
    }

    /// The entries that read; the others are skipped. Missing or not a list: empty.
    fileprivate func softList<T: Decodable>(_ type: T.Type, _ key: Key) -> [T] {
        guard var list = try? nestedUnkeyedContainer(forKey: key) else { return [] }
        var out: [T] = []
        while !list.isAtEnd {
            if let value = try? list.decode(T.self) {
                out.append(value)
            } else if (try? list.decode(CoachSkipped.self)) == nil {
                break
            }
        }
        return out
    }
}
