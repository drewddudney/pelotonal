import Foundation
import CryptoKit

// HOMEGYM partner code: with nothing banked, the only way into the locked apps besides the daily emergency pass is a
// code from the other person. Sam's Pelotonal shows the code for Alex's phone and Alex's shows the code for Sam's; a
// person's own app never shows their own code. The same code also guards any change that weakens the lock
// (`LockPolicy`).
//
// The two phones are paired once: one makes a random key and shows it as a QR code and as text, the other scans or
// types it. Both keep it in the Keychain. A code is a time-based one-time code from that key (HMAC-SHA256 of the
// owner's name and the three-minute step, cut to six digits), so nothing travels between the phones when a code is
// used: one person reads it out, the other types it. Each code works once.
//
// The phone showing a code has New Code, which shows the next code at once instead of after the rest of its three
// minutes (`PartnerCodeShowing`). The phones still never talk: New Code works because the phone being opened takes a few
// codes ahead of its clock (`PartnerCode.mostAhead`). A code typed to get in is a grant of time whose length is picked
// after it is accepted, a minute up to four hours (`PartnerCode.longest`; `LockState.enterCode`, `openWithCode`).

/// The secret two paired phones share: 80 random bits.
public struct PartnerKey: Equatable, Sendable {
    public let bytes: Data
    public static let byteCount = 10

    public init?(bytes: Data) {
        guard bytes.count == Self.byteCount else { return nil }
        self.bytes = bytes
    }

    public static func random() -> PartnerKey {
        var generator = SystemRandomNumberGenerator()
        return PartnerKey(bytes: Data((0..<byteCount).map { _ in UInt8.random(in: .min ... .max, using: &generator) }))!
    }

    /// Four digits both phones show once paired, so the two people can see they hold the same key.
    public var check: String {
        String(format: "%04d", PartnerCode.number(key: self, message: "homegym-pair-check-v1") % 10_000)
    }
}

/// What one phone hands the other to pair: the key, and whose phone made it. The phone that scans or types it is the
/// other person's, so the two can never both think they're Alex's.
public struct PartnerInvite: Equatable, Sendable {
    public let key: PartnerKey
    public let from: Rider

    public init(key: PartnerKey, from: Rider) { self.key = key; self.from = from }

    /// A fresh invite must identify exactly one member when entered on the other phone.
    public static func make(from: Rider) -> PartnerInvite? {
        make(from: from, keys: PartnerKey.random)
    }

    static func make(from: Rider, keys: () -> PartnerKey) -> PartnerInvite? {
        guard from.hasPartner, from != from.partner else { return nil }
        for _ in 0..<4 {
            let invite = PartnerInvite(key: keys(), from: from)
            if PartnerInvite(text: invite.text, members: from.pair) == invite { return invite }
        }
        return nil
    }

    /// The invite as text to read across or type: four groups of five characters, "04106-1050R-3GG28-V6ECD". The
    /// last four are a checksum over the key and who made it, so a mistyped key is refused instead of quietly
    /// pairing wrong, and the text alone says whose phone it came from.
    public var text: String {
        let all = Base32.encode(key.bytes) + Base32.encode(Self.checksum(key, from: from), bits: 20)
        return stride(from: 0, to: all.count, by: 5).map { i in
            String(all[all.index(all.startIndex, offsetBy: i)..<all.index(all.startIndex, offsetBy: min(i + 5, all.count))])
        }.joined(separator: "-")
    }

    /// Reads a typed invite. Spaces, dashes and case don't matter; O reads as 0 and I or L as 1.
    public init?(text: String, members: [Rider]) {
        guard members.count == 2, members[0].partner == members[1], members[0] != members[1] else { return nil }
        let symbols = text.uppercased().compactMap { Base32.value(of: $0) }
        let typed = text.filter { !$0.isWhitespace && $0 != "-" }
        guard symbols.count == 20, typed.count == 20 else { return nil }
        guard let bytes = Base32.bytes(Array(symbols.prefix(16))), let key = PartnerKey(bytes: bytes) else { return nil }
        let sum = Array(symbols.suffix(4))
        let makers = members.filter { Base32.values(Self.checksum(key, from: $0), bits: 20) == sum }
        guard makers.count == 1 else { return nil }
        self.init(key: key, from: makers[0])
    }

    public static let qrPrefix = "homegym-pair:"
    /// What the pairing QR code carries.
    public var qrPayload: String { Self.qrPrefix + text }
    public init?(qrPayload: String, members: [Rider]) {
        guard qrPayload.hasPrefix(Self.qrPrefix) else { return nil }
        self.init(text: String(qrPayload.dropFirst(Self.qrPrefix.count)), members: members)
    }

    /// 20 bits of SHA-256 over who made the key and the key, in three bytes (the last four bits unused).
    static func checksum(_ key: PartnerKey, from: Rider) -> Data {
        Data(SHA256.hash(data: Data("homegym-pair-v1|\(from.codeIdentity)|".utf8) + key.bytes).prefix(3))
    }
}

/// Crockford base32: digits and letters without I, L, O and U, so nothing looks like something else.
enum Base32 {
    static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    static func value(of character: Character) -> UInt8? {
        switch character {
        case "O": return 0
        case "I", "L": return 1
        default: return alphabet.firstIndex(of: character).map(UInt8.init)
        }
    }

    /// The first `bits` bits of `data` as five-bit values (`bits` a multiple of 5).
    static func values(_ data: Data, bits: Int? = nil) -> [UInt8] {
        let total = bits ?? data.count * 8
        var out: [UInt8] = []
        var buffer = 0, held = 0, taken = 0
        for byte in data {
            buffer = (buffer << 8) | Int(byte); held += 8
            while held >= 5, taken < total {
                out.append(UInt8((buffer >> (held - 5)) & 0x1F)); held -= 5; taken += 5
            }
        }
        return out
    }

    static func encode(_ data: Data, bits: Int? = nil) -> String {
        String(values(data, bits: bits).map { alphabet[Int($0)] })
    }

    /// Five-bit values back into bytes (the count must make whole bytes).
    static func bytes(_ values: [UInt8]) -> Data? {
        guard values.count * 5 % 8 == 0 else { return nil }
        var out = Data()
        var buffer = 0, held = 0
        for value in values {
            buffer = (buffer << 5) | Int(value & 0x1F); held += 5
            if held >= 8 { out.append(UInt8((buffer >> (held - 8)) & 0xFF)); held -= 8 }
        }
        return out
    }
}

public enum PartnerCode {
    /// A fresh code every three minutes.
    public static let step: TimeInterval = 180
    public static let digits = 6
    /// How many steps ahead of its clock a phone takes a code: New Code on the other phone can show that many at once
    /// (`PartnerCodeShowing`). More would leave more codes good at any moment for someone guessing.
    public static let mostAhead: Int64 = 3
    /// How long a code accepted to get in waits for its length to be picked (`LockState.openWithCode`).
    public static let grantLife: TimeInterval = 600
    /// The longest one code opens, in seconds: four hours.
    public static let longest = 4 * 60 * 60
    /// `longest` in words, for the lock screen and its notification: "4 hours".
    public static var longestWords: String { "\(longest / 3600) hours" }
    /// What a code opens when `seconds` is picked: a minute at least (the least Screen Time counts), `longest` at most.
    public static func length(_ seconds: Int) -> Int { min(max(seconds, EarnedTime.leastBank), longest) }

    public static func stepIndex(at date: Date) -> Int64 { Int64((date.timeIntervalSince1970 / step).rounded(.down)) }

    /// Whether a code accepted at `accepted` can still have its length picked at `now`. A time in the future is ignored.
    public static func grantIsFresh(_ accepted: Date?, now: Date) -> Bool {
        accepted.map { (0..<grantLife).contains(now.timeIntervalSince($0)) } ?? false
    }

    /// Seconds until the next code.
    public static func secondsLeft(at date: Date) -> Int {
        let into = date.timeIntervalSince1970 - Double(stepIndex(at: date)) * step
        return max(1, Int((step - into).rounded(.up)))
    }

    /// The code that opens `owner`'s phone during `step`. Only the other person's phone shows it.
    public static func code(key: PartnerKey, for owner: Rider, step: Int64) -> String {
        let value = number(key: key, message: "homegym-unlock-v1|\(owner.codeIdentity)|\(step)") % 1_000_000
        return String(format: "%06d", value)
    }

    public static func code(key: PartnerKey, for owner: Rider, at date: Date) -> String {
        code(key: key, for: owner, step: stepIndex(at: date))
    }

    /// "482 915": a code spaced for reading aloud.
    public static func spaced(_ code: String) -> String {
        code.count == digits ? code.prefix(3) + " " + code.suffix(3) : code
    }

    /// A 31-bit number from HMAC-SHA256, cut the way one-time passwords are (RFC 4226's dynamic truncation).
    static func number(key: PartnerKey, message: String) -> Int {
        let mac = Array(HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: key.bytes)))
        let offset = Int(mac[mac.count - 1] & 0x0F)
        return (Int(mac[offset] & 0x7F) << 24) | (Int(mac[offset + 1]) << 16) | (Int(mac[offset + 2]) << 8) | Int(mac[offset + 3])
    }
}

/// The code a phone is showing for its partner's phone. It follows the clock, a fresh one every three minutes, until
/// New Code is pressed: that shows the next code at once, ahead of the clock, and keeps showing it until the clock
/// has caught up.
///
/// Nothing reaches the other phone when it's pressed: New Code works because that phone takes codes up to
/// `PartnerCode.mostAhead` steps ahead of its clock (`PartnerCodeGate`), so it can go no further than that. It can't
/// take back the code that was showing either: that one still works until a newer one is used there (which spends
/// every older one) or its few minutes are up.
public struct PartnerCodeShowing: Codable, Equatable, Sendable {
    /// The step of the newest code New Code made, shown until the clock passes it.
    public private(set) var madeStep: Int64?
    /// When New Code made it, so its ring can run down from there.
    public private(set) var madeAt: Date?

    public init() {}

    /// The step whose code shows at `date`: the clock's, or the one New Code made if that is later.
    public func step(at date: Date) -> Int64 { max(PartnerCode.stepIndex(at: date), madeStep ?? .min) }

    /// The code showing at `date`: the one that opens `owner`'s phone.
    public func code(key: PartnerKey, for owner: Rider, at date: Date) -> String {
        PartnerCode.code(key: key, for: owner, step: step(at: date))
    }

    /// Whether the code showing was made by New Code, ahead of the clock.
    public func isAhead(at date: Date) -> Bool { step(at: date) > PartnerCode.stepIndex(at: date) }

    /// Whether New Code can make another now: one more step ahead would still be taken by the other phone.
    public func canMakeNew(at date: Date) -> Bool { step(at: date) < PartnerCode.stepIndex(at: date) + PartnerCode.mostAhead }

    /// New Code: the next code, at once. Returns false, changing nothing, when codes are as far ahead as they go.
    @discardableResult
    public mutating func makeNew(at date: Date) -> Bool {
        guard canMakeNew(at: date) else { return false }
        madeStep = step(at: date) + 1
        madeAt = date
        return true
    }

    /// Seconds until the code showing changes by itself: when the clock passes its step.
    public func secondsLeft(at date: Date) -> Int {
        let end = Double(step(at: date) + 1) * PartnerCode.step
        return max(1, Int((end - date.timeIntervalSince1970).rounded(.up)))
    }

    /// How much of its time the code showing has left, 1 to 0, for the ring around the countdown: of its three
    /// minutes, or of the time since New Code made it.
    public func fraction(at date: Date) -> Double {
        let left = Double(secondsLeft(at: date))
        var whole = PartnerCode.step
        if step(at: date) == madeStep, let madeAt {
            whole = max(whole, Double(step(at: date) + 1) * PartnerCode.step - madeAt.timeIntervalSince1970)
        }
        return min(1, max(0, left / whole))
    }

    /// Seconds until New Code can make another, 0 when it can now. At the limit that is when the clock moves on a step.
    public func secondsUntilNew(at date: Date) -> Int {
        guard !canMakeNew(at: date) else { return 0 }
        return PartnerCode.secondsLeft(at: date)
    }
}

/// Checks typed codes on the phone being unlocked: a code works once, and wrong guesses run out.
public struct PartnerCodeGate: Codable, Equatable, Sendable {
    /// The newest step whose code has been used; that code and every older one are spent.
    public private(set) var lastStep: Int64?
    public private(set) var failures = 0
    public private(set) var blockedUntil: Date?

    public init() {}

    public static let tries = 5
    public static let blockSeconds: TimeInterval = 300

    public enum Result: Equatable, Sendable {
        case accepted
        /// Not a code that's showing now.
        case wrong(triesLeft: Int)
        /// Right, but already used (or older than one that was): New Code on the partner's phone shows a fresh one at
        /// once, and one appears there by itself at the next step.
        case used
        /// Too many wrong codes; try again at `until`.
        case blocked(until: Date)
        /// Not six digits.
        case malformed
    }

    /// The steps whose codes are taken at `now`: the one before (it was read a moment ago), this one, and up to
    /// `PartnerCode.mostAhead` after it (New Code on the other phone, or its clock a little ahead).
    public static func window(at now: Date) -> ClosedRange<Int64> {
        let current = PartnerCode.stepIndex(at: now)
        return (current - 1)...(current + PartnerCode.mostAhead)
    }

    /// Checks what was typed against the codes of `window`. An accepted code can never be used again, and nor can any
    /// older one: using a code from New Code retires the one that was showing before it.
    public mutating func check(_ typed: String, key: PartnerKey, owner: Rider, now: Date) -> Result {
        let code = typed.filter { $0.isASCII && $0.isNumber }
        guard code.count == PartnerCode.digits, typed.allSatisfy({ $0.isNumber || $0.isWhitespace || $0 == "-" }) else { return .malformed }
        if let until = blockedUntil {
            if until > now { return .blocked(until: until) }
            blockedUntil = nil
        }
        let matches = Self.window(at: now).filter { PartnerCode.code(key: key, for: owner, step: $0) == code }
        // The oldest step it can be, should two steps ever share a code: that spends the fewest.
        if let fresh = matches.first(where: { $0 > (lastStep ?? .min) }) {
            lastStep = fresh
            failures = 0
            return .accepted
        }
        if !matches.isEmpty { return .used }
        failures += 1
        if failures >= Self.tries {
            failures = 0
            let until = now.addingTimeInterval(Self.blockSeconds)
            blockedUntil = until
            return .blocked(until: until)
        }
        return .wrong(triesLeft: Self.tries - failures)
    }
}

private extension Rider {
    /// Older pairings use lowercase; new keys are case-sensitive on the companion.
    var codeIdentity: String { isSeeded ? id.lowercased() : id }
}
