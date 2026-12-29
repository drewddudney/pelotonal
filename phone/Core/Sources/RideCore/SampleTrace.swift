import Foundation

/// A made-up chart for a made-up ride: a warm-up, efforts and recoveries, heart rate lagging the work, a pause
/// and a short sensor dropout (a gap, never zeros). Deterministic per ride, scaled to the figures the ride itself has.
public enum SampleTrace {
    public static func make(for ride: HouseholdRide) -> RideTrace {
        var rng = SeededRandom(seed: ride.id.unicodeScalars.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1.value)) &* 1099511628211 })
        let step = 5
        let n = max(12, Int((Double(ride.durationMs) / 1000 / Double(step)).rounded(.up)))
        let target = ride.averageWatts ?? 150
        let easier = ride.rider.bikeSlot == 1
        let maxHeart = ride.zoneMax ?? (easier ? 182 : 187)
        let restHeart = easier ? 92.0 : 84.0

        // Effort shape over the ride (1.0 ≈ the ride's average), with intervals or with steady blocks.
        var shape: [Double] = []
        var resistanceBase: [Double] = []
        for i in 0 ..< n {
            let f = Double(i) / Double(n)
            let warm = min(1, f / 0.12)
            let cool = f > 0.9 ? max(0.55, 1 - (f - 0.9) / 0.1 * 0.45) : 1
            let block = easier ? (sin(f * .pi * 6) * 0.14) : ((Int(f * 10) % 2 == 1 && f > 0.15 && f < 0.88) ? 0.3 : -0.12)
            let wobble = (rng.next() - 0.5) * 0.12
            shape.append(max(0.25, (0.55 + 0.45 * warm) * cool * (1 + block + wobble)))
            resistanceBase.append(easier ? 34 + 10 * sin(f * .pi * 6) : (block > 0 ? 48 : 36))
        }
        let mean = shape.reduce(0, +) / Double(n)
        let watts = shape.map { $0 / mean * target }

        // A Bluetooth dropout: about 40 seconds with no power, cadence or resistance.
        let dropStart = Int(Double(n) * 0.42), dropLength = 8
        // Heart rate follows the work with a lag.
        var heart: [Int?] = []
        var hr = restHeart + 10
        for i in 0 ..< n {
            let drive = Double(maxHeart) * (0.55 + 0.33 * min(1.25, watts[i] / target) * min(1, Double(i) / Double(n) * 3 + 0.3))
            hr += (drive - hr) * 0.08 + (rng.next() - 0.5) * 1.2
            heart.append(i < 3 || (i >= n / 3 && i < n / 3 + 3) ? nil : Int(hr.rounded())) // late strap, a brief miss
        }
        var power: [Int?] = [], peak: [Int?] = [], cadence: [Int?] = [], resistance: [Int?] = []
        for i in 0 ..< n {
            if i >= dropStart && i < dropStart + dropLength {
                power.append(nil); peak.append(nil); cadence.append(nil); resistance.append(nil); continue
            }
            let w = Int(watts[i].rounded())
            power.append(w)
            let best = w + Int(8 + rng.next() * 36)
            peak.append(ride.maxWatts > target ? max(w, min(best, Int(ride.maxWatts))) : best)
            cadence.append(Int(((ride.averageCadence > 0 ? ride.averageCadence - 18 : 72) + 18 * min(1.3, watts[i] / target) + (rng.next() - 0.5) * 6).rounded()))
            resistance.append(Int((resistanceBase[i] + (rng.next() - 0.5) * 2).rounded()))
        }
        if let average = ride.averageHeart, let highest = ride.maxHeart, highest > average {
            let heard = heart.compactMap { $0 }, mean = Double(heard.reduce(0, +)) / Double(max(1, heard.count)), top = Double(heard.max() ?? 0)
            let stretch = Double(highest - average) / max(1, top - mean)
            heart = heart.map { $0.map { Int((Double(average) + (Double($0) - mean) * stretch).rounded()) } }
        }
        let pauseAt = Int(Double(n * step) * 0.63)
        var marks: [RideTrace.Mark] = [.init(second: 0, kind: .segment(mode: ride.mode, title: ride.title))]
        marks.append(.init(second: pauseAt, kind: .pause(seconds: 95)))
        marks.append(.init(second: Int(Double(n * step) * (easier ? 0.55 : 0.7)), kind: .segment(mode: ride.mode, title: "Second set")))
        return RideTrace(step: step, count: n, durationMs: ride.durationMs, power: power, powerMax: peak, cadence: cadence,
                         resistance: resistance, heart: heart, marks: marks, zoneMax: maxHeart)
    }

    /// SplitMix64, so a sample ride always draws the same chart.
    private struct SeededRandom {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> Double {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
        }
    }
}
