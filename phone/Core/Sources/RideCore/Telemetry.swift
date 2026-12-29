import Foundation

public enum PacketError: Error {
    case truncated
    /// A packet of a type, or with a value, this app doesn't understand.
    case unexpected
}

/// Little-endian Bluetooth fields. The cursor stays in the original Data, even for a nonzero-based slice.
struct PacketReader {
    private let bytes: Data
    private var position: Data.Index

    init(_ data: Data) {
        bytes = data
        position = data.startIndex
    }

    mutating func skip(_ count: Int) throws {
        guard count >= 0, count <= bytes.endIndex - position else { throw PacketError.truncated }
        position += count
    }

    mutating func u8() throws -> UInt8 {
        let index = position
        try skip(1)
        return bytes[index]
    }

    mutating func u16() throws -> UInt16 {
        let index = position
        try skip(2)
        return UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8
    }

    mutating func i16() throws -> Int16 { Int16(bitPattern: try u16()) }

    mutating func u32() throws -> UInt32 {
        let low = try u16()
        let high = try u16()
        return UInt32(low) | UInt32(high) << 16
    }
}

public struct CrankEvent: Equatable, Sendable {
    public let revolutions: UInt16
    public let ticks: UInt16
    public init(revolutions: UInt16, ticks: UInt16) {
        self.revolutions = revolutions; self.ticks = ticks
    }
}

public struct PowerPacket: Sendable {
    public let watts: Double
    public let crank: CrankEvent?
}

public struct IndoorBikePacket: Sendable {
    public var watts: Double?
    public var cadence: Double?
    public var resistance: Double?
}

public enum BikePackets {
    /// Ride Together's heart-rate input on the bike: version 1, rider slot (0 or 1), bpm. Nil for implausible readings.
    public static func watchHeart(bpm: Double, rider: Rider) -> Data? {
        guard bpm.isFinite, bpm >= 30, bpm <= 230 else { return nil }
        guard let slot = rider.bikeSlot else { return nil }
        return Data([1, slot, UInt8(bpm.rounded())])
    }
    /// The wearer's max heart rate from Apple Health (220 minus age) for the bike's zones (C0DE0006, bike 0.36.11 on):
    /// version 4, rider slot (0 or 1), max. Nil outside 120–230.
    public static func watchProfile(maxHeart: Int, rider: Rider) -> Data? {
        guard Effort.validMax(maxHeart) else { return nil }
        guard let slot = rider.bikeSlot else { return nil }
        return Data([4, slot, UInt8(maxHeart)])
    }
    public static func cyclingPower(_ data: Data) throws -> PowerPacket {
        var r = PacketReader(data)
        let flags = try r.u16()
        let watts = Double(try r.i16())
        if flags & 1 != 0 { try r.skip(1) }
        if flags & 4 != 0 { try r.skip(2) }
        if flags & 16 != 0 { try r.skip(6) }
        var crank: CrankEvent?
        if flags & 32 != 0 {
            crank = CrankEvent(revolutions: try r.u16(), ticks: try r.u16())
        }
        for (mask, count): (UInt16, Int) in [(64,4),(128,4),(256,3),(512,2),(1024,2),(2048,2)] {
            if flags & mask != 0 { try r.skip(count) }
        }
        return PowerPacket(watts: max(0, watts), crank: crank)
    }

    public static func cyclingCadence(_ data: Data) throws -> CrankEvent? {
        var r = PacketReader(data)
        let flags = try r.u8()
        if flags & 1 != 0 { try r.skip(6) }
        guard flags & 2 != 0 else { return nil }
        return CrankEvent(revolutions: try r.u16(), ticks: try r.u16())
    }

    // Grupetto v0.0.42 emits whole Peloton levels in Indoor Bike Data.
    // Standard FTMS sensors use tenths. The receiver lets the rider choose.
    public static func indoorBike(_ data: Data, grupettoLevels: Bool) throws -> IndoorBikePacket {
        var r = PacketReader(data)
        let flags = try r.u16()
        var packet = IndoorBikePacket()
        if flags & 1 == 0 { try r.skip(2) } // Instantaneous speed
        if flags & 2 != 0 { try r.skip(2) } // Average speed
        if flags & 4 != 0 { packet.cadence = Double(try r.u16()) / 2 }
        if flags & 8 != 0 { try r.skip(2) }
        if flags & 16 != 0 { try r.skip(3) }
        if flags & 32 != 0 { packet.resistance = Double(try r.i16()) / (grupettoLevels ? 1 : 10) }
        if flags & 64 != 0 { packet.watts = max(0, Double(try r.i16())) }
        if flags & 128 != 0 { try r.skip(2) }
        if flags & 256 != 0 { try r.skip(5) }
        if flags & 512 != 0 { try r.skip(1) }
        if flags & 1024 != 0 { try r.skip(1) }
        if flags & 2048 != 0 { try r.skip(2) }
        if flags & 4096 != 0 { try r.skip(2) }
        return packet
    }
}

public struct CadenceTracker {
    private var previous: CrankEvent?
    private var lastMovement: Date?
    public init() {}
    public mutating func update(_ event: CrankEvent, at date: Date) -> Double? {
        defer { previous = event }
        guard let old = previous else { lastMovement = date; return nil }
        let revs = event.revolutions &- old.revolutions
        let ticks = event.ticks &- old.ticks
        if revs == 0 {
            return date.timeIntervalSince(lastMovement ?? date) >= 2 ? 0 : nil
        }
        lastMovement = date
        guard ticks > 0 else { return nil }
        let rpm = Double(revs) * 60 * 1024 / Double(ticks)
        return rpm <= 250 ? rpm : nil // Counter resets are not a valid cadence spike.
    }
}

public struct TimedMetric: Codable, Equatable, Sendable {
    public let value: Double
    public let timestamp: Date
    public init(_ value: Double, at timestamp: Date) { self.value = value; self.timestamp = timestamp }
    public func fresh(at now: Date, maximumAge: TimeInterval = 5) -> Double? {
        let age = now.timeIntervalSince(timestamp)
        return age >= -1 && age <= maximumAge ? value : nil
    }
}

public struct BikeReading: Codable, Sendable {
    public var watts: TimedMetric?
    public var cadence: TimedMetric?
    public var resistance: TimedMetric?
    public init() {}
}
