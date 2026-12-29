import Foundation

/// The eight digits that let a machine into the gym, and what became of them. The server says them once, to the phone that
/// asked; afterwards it only tells whether a code is open. So the phone keeps them while they count and reads their fate
/// from the gym as it is (`MyGym`).
public struct MachineCode: Equatable, Sendable {
    public let machine: String
    public let digits: String
    public let until: Date
    /// The machine was connected already. Then nobody can tell whether it took the code or a wrong try used it up.
    public let wasOn: Bool
    /// The server's name for it: that is how the phone knows its code from somebody else's newer one, and drops no other.
    public let pairing: String?
    /// What the machine asks for besides the digits, and the number it shows for them to be compared (`MyGym.Pairing`).
    public let address: String?
    public let check: String?
    /// The server's own time for it, which does the same where a code has no name.
    private let expiresAt: Date

    /// A code is open for ten minutes. Where the two clocks are too far apart to say when that ends, it counts from now.
    public static let life: TimeInterval = 600

    /// From the answer to `.add` or `.newCode`; nil when the machine needs none.
    public init?(_ answer: MyGym, now: Date = Date()) {
        guard let digits = answer.code, let open = answer.pairing,
              let machine = answer.machines.first(where: { $0.id == open.machine }) else { return nil }
        self.machine = machine.id
        self.digits = digits
        wasOn = machine.state == .on
        pairing = open.id
        address = answer.address ?? open.address
        check = answer.check ?? open.check
        expiresAt = open.expiresAt
        let left = open.expiresAt.timeIntervalSince(now)
        until = now.addingTimeInterval((1...Self.life).contains(left) ? left : Self.life)
    }

    public enum Fate: Equatable, Sendable {
        case open
        /// The machine has signed in.
        case connected
        /// Somebody used it: the machine, which was on before, or somebody with wrong digits.
        case used
        /// There is a newer one, or somebody dropped it.
        case gone
        case expired
        /// The machine isn't in the gym any more.
        case removed
    }

    public func fate(in gym: MyGym, at now: Date = Date()) -> Fate {
        guard let machine = gym.machines.first(where: { $0.id == machine }) else { return .removed }
        if let open = gym.pairing, open.machine == machine.id {
            let mine = if let pairing, let other = open.id { pairing == other } else { expiresAt == open.expiresAt }
            guard mine else { return .gone }
            return now < until ? .open : .expired
        }
        guard machine.state == .on else { return now < until ? .gone : .expired }
        return wasOn ? .used : .connected
    }

    /// How much of its time is left, 1 to 0.
    public func share(at now: Date = Date()) -> Double { min(max(until.timeIntervalSince(now) / Self.life, 0), 1) }
    /// "9:58"
    public func left(at now: Date = Date()) -> String {
        let seconds = max(0, Int(until.timeIntervalSince(now).rounded(.up)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
