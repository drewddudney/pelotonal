import Foundation

/// A workout being built: blocks of movements, each block repeated `rounds` times, with a rest after every movement.
public struct WorkoutDraft: Equatable, Sendable {
    public struct Block: Equatable, Identifiable, Sendable {
        public let id = UUID()
        public var rounds: Int
        public var restSec: Int
        public var items: [Item]
        public init(rounds: Int = 3, restSec: Int = 30, items: [Item] = []) {
            self.rounds = rounds; self.restSec = restSec; self.items = items
        }
    }

    public struct Item: Equatable, Identifiable, Sendable {
        public let id = UUID()
        public var movementId: String
        /// One of the two: repetitions, or seconds for a movement that isn't counted.
        public var amount: Amount
        public private(set) var modes: Set<LiftMode> = []

        public init(movementId: String, amount: Amount = .reps(10)) { self.movementId = movementId; self.amount = amount }
        public init(_ movement: GymMovement) { self.init(movementId: movement.id, amount: movement.countReps ? .reps(10) : .seconds(45)) }

        /// Turns a mode on or off. Modes the trainer can't combine replace each other.
        public mutating func set(_ mode: LiftMode, _ on: Bool) {
            guard on else { modes.remove(mode); return }
            let apart: [Set<LiftMode>] = [[.eccentric, .chains], [.burnout, .dropSet]]
            for pair in apart where pair.contains(mode) { modes.subtract(pair) }
            modes.insert(mode)
        }
    }

    public enum Amount: Equatable, Sendable { case reps(Int), seconds(Int) }

    public static let rounds = 1...10, rest = 0...180, reps = 1...30, seconds = 10...300
    public static let mostBlocks = 20, mostMovements = 12, mostSets = 512

    public var title: String
    public var notes: String
    public var blocks: [Block]
    public init(title: String = "", notes: String = "", blocks: [Block] = [Block()]) {
        self.title = title; self.notes = notes; self.blocks = blocks
    }

    /// What is still missing, in words for the screen. Nil when it can be saved.
    public var problem: String? {
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Give the workout a name" }
        if title.count > 200 { return "Use a shorter name" }
        if notes.count > 2000 { return "Use shorter notes" }
        for (index, block) in blocks.enumerated() {
            if block.items.isEmpty { return "Add a movement to block \(index + 1)" }
            if block.items.count > Self.mostMovements { return "Block \(index + 1) has too many movements" }
            if block.rounds < 2, block.items.contains(where: { $0.modes.contains(.warmUp) }) {
                return "Block \(index + 1) needs 2 rounds for a warm-up set"
            }
        }
        if blocks.isEmpty || blocks.count > Self.mostBlocks { return "Use 1 to \(Self.mostBlocks) blocks" }
        if stepCount > Self.mostSets { return "That’s more than one workout can hold" }
        return nil
    }

    /// The sets somebody lifts, without the rests.
    public var setCount: Int { blocks.reduce(0) { $0 + $1.rounds * $1.items.count } }
    private var stepCount: Int { blocks.reduce(0) { $0 + $1.rounds * $1.items.count * ($1.restSec > 0 ? 2 : 1) } }

    /// The request the server's builder reads. It never carries a weight: the server proposes those.
    public var request: Request {
        let words = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        return Request(title: title.trimmingCharacters(in: .whitespacesAndNewlines), description: words.isEmpty ? nil : words,
                       blocks: blocks.map { block in
            Request.Block(rounds: block.rounds, restSec: block.restSec, items: block.items.map { item in
                var out = Request.Item(movementId: item.movementId)
                switch item.amount {
                case .reps(let n): out.reps = n
                case .seconds(let n): out.seconds = n
                }
                if item.modes.contains(.warmUp) { out.warmUpSet = true }
                if item.modes.contains(.eccentric) { out.eccentric = true }
                if item.modes.contains(.chains) { out.chains = true }
                if item.modes.contains(.spotter) { out.spotter = true }
                if item.modes.contains(.burnout) { out.lastSet = "burnout" }
                if item.modes.contains(.dropSet) { out.lastSet = "dropSet" }
                return out
            })
        })
    }

    public struct Request: Codable, Equatable, Sendable {
        public struct Block: Codable, Equatable, Sendable { public var rounds: Int, restSec: Int, items: [Item] }
        public struct Item: Codable, Equatable, Sendable {
            public var movementId: String
            public var reps: Int?, seconds: Int?
            public var warmUpSet: Bool?, eccentric: Bool?, chains: Bool?, spotter: Bool?
            public var lastSet: String?
        }
        public var title: String
        public var description: String?
        public var blocks: [Block]
    }
}
